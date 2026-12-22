//! Windows game controls live on the authenticated desktop connection. Display names
//! come from the host, never from the peer.
use super::*;
use crate::platform;
use base::message_proto::{game_request::Action, game_result::Status, hdr_frame, HdrFrame, HdrPull};

type Size = (i32, i32);

pub(super) struct DisplayChange {
    original: Size,
    applied: Size,
}

pub(super) type DisplayChanges = HashMap<String, DisplayChange>;

fn current_mode(name: &str) -> Option<Size> {
    let mode = platform::current_resolution(name).ok()?;
    Some((mode.width, mode.height))
}

fn display_target(index: i32) -> Option<(String, Size)> {
    let displays = display_service::try_get_displays().ok()?;
    let name = displays.get(usize::try_from(index).ok()?)?.name();
    if name.is_empty() {
        return None;
    }
    let size = current_mode(&name)?;
    Some((name, size))
}

fn change_mode(name: &str, size: Size) -> bool {
    let (width, height) = size;
    if let Some(applied) =
        virtual_display_manager::rustdesk_idd::change_resolution_if_is_virtual_display(
            name,
            width as _,
            height as _,
        )
    {
        return applied;
    }
    platform::change_resolution(name, width as _, height as _).is_ok()
}

async fn set_mode(name: &str, size: Size, allow_fallback: bool) -> Option<Size> {
    let device = name.to_owned();
    let requested = tokio::task::spawn_blocking(move || {
        if change_mode(&device, size) {
            return Some(size);
        }
        if !allow_fallback {
            return None;
        }
        let target = Resolution {
            width: size.0,
            height: size.1,
            ..Default::default()
        };
        let nearest = closest_resolution(&target, &platform::resolutions(&device))?;
        let fallback = (nearest.width, nearest.height);
        (fallback != size && change_mode(&device, fallback)).then_some(fallback)
    })
    .await
    .ok()??;
    // IDD changes can complete after the driver call returns.
    for _ in 0..15 {
        if current_mode(name) == Some(requested) {
            return Some(requested);
        }
        tokio::time::sleep(Duration::from_millis(80)).await;
    }
    None
}

fn background_state() -> BoolOption {
    match WallPaperRemover::visible() {
        Some(true) => BoolOption::Yes,
        Some(false) => BoolOption::No,
        None => BoolOption::NotSet,
    }
}

pub(super) fn set_background(id: i32, show: bool) -> Status {
    let policy = "allow-remove-wallpaper";
    if crate::ui_interface::is_option_fixed(policy)
        && config::option2bool(policy, &Config::get_option(policy)) == show
    {
        return Status::Denied;
    }
    let previous = WALLPAPER_SESSION_SETTINGS.lock().unwrap().get(&id).copied();
    set_wallpaper_preference(id, show);
    if WallPaperRemover::visible() == Some(show) {
        return Status::Applied;
    }
    // A failed request must not take effect later when another session exits.
    match previous {
        Some(old) => set_wallpaper_preference(id, old),
        None => clear_wallpaper_preference(id),
    }
    if show
        && WALLPAPER_SESSION_SETTINGS
            .lock()
            .unwrap()
            .values()
            .any(|v| !*v)
    {
        Status::Busy
    } else {
        Status::Unavailable
    }
}

impl Connection<'_> {
    async fn change_game_display(
        &mut self,
        dr: DisplayResolution,
        result: &mut GameResult,
    ) -> Status {
        let Some(r) = dr.resolution.as_ref() else {
            return Status::Invalid;
        };
        if !(320..=8192).contains(&r.width) || !(200..=8192).contains(&r.height) {
            return Status::Invalid;
        }
        let display = dr.display;
        let Ok(Some((name, before))) =
            tokio::task::spawn_blocking(move || display_target(display)).await
        else {
            return Status::Unavailable;
        };
        let requested = (r.width, r.height);
        let Some(applied) = set_mode(&name, requested, true).await else {
            return Status::Unavailable;
        };
        if applied != before {
            let original = self
                .game_displays
                .get(&name)
                .filter(|change| change.applied == before)
                .map_or(before, |change| change.original);
            // The global disconnect backup retains the original pre-session size
            // even if the user changed this monitor in the native menu first.
            display_service::set_last_changed_resolution(&name, before, applied);
            if applied == original {
                self.game_displays.remove(&name);
            } else {
                self.game_displays
                    .insert(name, DisplayChange { original, applied });
            }
        }
        result.resolution = Some(Resolution {
            width: applied.0,
            height: applied.1,
            ..Default::default()
        })
        .into();
        if applied == requested {
            Status::Applied
        } else {
            Status::Fallback
        }
    }

    pub(super) async fn restore_game_displays(&mut self) -> Status {
        if self.game_displays.is_empty() {
            return Status::Applied;
        }
        let count = AUTHED_CONNS
            .lock()
            .unwrap()
            .iter()
            .filter(|conn| conn.conn_type == AuthConnType::Remote)
            .count();
        if !can_restore_display_resolution_on_game_mode_exit(count) {
            return Status::Busy;
        }
        let mut status = Status::Applied;
        for (name, change) in std::mem::take(&mut self.game_displays) {
            match current_mode(&name) {
                None => {
                    self.game_displays.insert(name, change);
                    status = Status::Unavailable;
                    continue;
                }
                Some(now) if now != change.applied => {
                    if status == Status::Applied {
                        status = Status::ChangedElsewhere;
                    }
                    continue;
                }
                _ => {}
            }
            if set_mode(&name, change.original, false).await.is_some() {
                display_service::set_last_changed_resolution(
                    &name,
                    change.applied,
                    change.original,
                );
            } else {
                self.game_displays.insert(name, change);
                status = Status::Unavailable;
            }
        }
        status
    }

    pub(super) async fn handle_game_request(&mut self, request: GameRequest) {
        if !self.authorized || !self.is_remote() || request.id == 0 {
            return;
        }
        let id = self.inner.id();
        let mut result = GameResult {
            id: request.id,
            // HDR is preview-only. Do not claim support until a real capture
            // and encoder probe has accepted the requested display.
            hdr_preview: false,
            ..Default::default()
        };
        let mut status = match request.action {
            Some(Action::Query(true)) => Status::Applied,
            Some(Action::GrayscaleDisplay(display)) => {
                let index = usize::try_from(display).ok();
                if display < -1 || index.is_some_and(|idx| !self.watches_display(idx)) {
                    Status::Invalid
                } else if video_service::VIDEO_QOS.lock().unwrap().set_grayscale(id, index) {
                    Status::Applied
                } else {
                    Status::Busy
                }
            }
            Some(Action::Video(video)) => {
                if video_service::VIDEO_QOS
                    .lock()
                    .unwrap()
                    .apply_game_video(id, &video)
                {
                    Status::Applied
                } else {
                    Status::Invalid
                }
            }
            _ if !self.peer_keyboard_enabled() => Status::Denied,
            Some(Action::Resolution(dr)) => self.change_game_display(dr, &mut result).await,
            Some(Action::Restore(true)) => self.restore_game_displays().await,
            Some(Action::ShowBackground(show)) => {
                tokio::task::spawn_blocking(move || set_background(id, show))
                    .await
                    .unwrap_or(Status::Unavailable)
            }
            _ => Status::Invalid,
        };
        {
            let qos = video_service::VIDEO_QOS.lock().unwrap();
            result.grayscale = BoolOption::No.into();
            if let Some((display, encoded)) = qos.grayscale(id) {
                result.grayscale = BoolOption::Yes.into();
                result.grayscale_display = display as i32;
                result.grayscale_encoded = encoded;
            }
            if let Some((fps, locked)) = qos.game_limits(id) {
                result.fps = fps;
                result.lock_fps = locked;
                result.encoder_target = qos.fps();
            } else {
                status = Status::Unavailable;
            }
        }
        result.status = status.into();
        result.background_visible = background_state().into();
        result.can_restore = !self.game_displays.is_empty();
        let mut misc = Misc::new();
        misc.set_game_result(result);
        let mut response = Message::new();
        response.set_misc(misc);
        self.send(response).await;
    }

    fn watches_display(&self, display: usize) -> bool {
        let name = video_service::get_service_name(self.video_source(), display);
        self.server.upgrade().is_some_and(|server| {
            server.read().unwrap().services.get(&name)
                .is_some_and(|service| service.is_subed(self.inner.id()))
        })
    }

    pub(super) async fn handle_hdr_pull(&mut self, pull: HdrPull) {
        if !self.authorized || !self.is_remote() || pull.id == 0 {
            return;
        }
        let display = pull.display as usize;
        let status = if pull.display < 0 || !self.watches_display(display) {
            hdr_frame::Status::Unavailable
        } else {
            let accepted = video_service::VIDEO_QOS.lock().unwrap()
                .request_hdr(self.inner.id(), display, pull.id, pull.refresh_still);
            if let Some(refresh) = accepted {
                if refresh {
                    // Same subscription and refresh path as a manual display refresh.
                    self.refresh_video_display(Some(display));
                }
                return;
            }
            hdr_frame::Status::Busy
        };
        let mut misc = Misc::new();
        misc.set_hdr_frame(HdrFrame {
            id: pull.id,
            display: pull.display,
            status: status.into(),
            ..Default::default()
        });
        let mut reply = Message::new();
        reply.set_misc(misc);
        self.send(reply).await;
    }
}
