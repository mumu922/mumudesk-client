use super::{
    game_request::Action, game_result::Status, BoolOption, ConnType, DisplayResolution,
    GameRequest, GameResult, GameVideo, ImageQuality, LoginConfigHandler, OptionMessage,
};
use base::message_proto::{supported_decoding::PreferCodec, Chroma, Resolution, SupportedDecoding};
use serde::Deserialize;
use serde_json::json;
use std::time::{Duration, Instant};

const TIMEOUT: Duration = Duration::from_secs(8);

#[derive(Default)]
pub(super) struct GameSession {
    #[cfg(all(windows, feature = "flutter"))]
    pub(super) preview: Option<super::hdr::Preview>,
    #[cfg(all(windows, feature = "flutter"))]
    hdr_supported: bool,
    profile: i32,
    pub(super) locked: bool,
    pending: Option<Pending>,
    last: Option<(u64, String)>,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
enum Edit {
    Query,
    Grayscale { display: i32 },
    Preset {
        value: i32,
    },
    Fps {
        value: i32,
    },
    Quality {
        value: String,
    },
    Custom {
        value: i32,
    },
    Lock {
        enabled: bool,
    },
    Background {
        enabled: bool,
    },
    Resolution {
        display: i32,
        width: i32,
        height: i32,
    },
    Restore,
}

struct Pending {
    id: u64,
    started: Instant,
    edit: Edit,
    video: Option<GameVideo>,
}

impl LoginConfigHandler {
    pub(super) fn realtime_profile(&self) -> bool {
        matches!(self.game.profile, 1 | 4 | 60 | 90 | 120 | 144)
    }

    // Scope the preference to this session. Never rewrite a manual codec or
    // switch a 4:4:4 request to an encoder that only supports 4:2:0.
    pub(super) fn game_decoding(&self, mut decoding: SupportedDecoding) -> SupportedDecoding {
        if self.realtime_profile()
            && decoding.prefer == PreferCodec::Auto.into()
            && decoding.prefer_chroma == Chroma::I420.into()
        {
            let host = &self.supported_encoding;
            decoding.prefer = if host.h264 && decoding.ability_h264 > 0 {
                PreferCodec::H264
            } else if host.h265 && decoding.ability_h265 > 0 {
                PreferCodec::H265
            } else if host.vp8 && decoding.ability_vp8 > 0 {
                PreferCodec::VP8
            } else {
                PreferCodec::Auto
            }
            .into();
        }
        decoding
    }

    // Only video fields belong in a live update. Reusing a login message would
    // also resend permissions and decoder preferences.
    fn game_options(&self, target: i32) -> Option<OptionMessage> {
        let mut options = OptionMessage::default();
        match target {
            60 | 90 | 120 | 144 => {
                // High-FPS game profiles need a 100% quality target on 1440p-class
                // displays. 50% capped the encoder near 3.7 Mbps and made dragging
                // look soft even when the direct link had ample capacity.
                options.custom_image_quality = 100 << 8;
                options.custom_fps = target;
            }
            1 => {
                options.image_quality = ImageQuality::Low.into();
                options.custom_fps = self.saved_game_fps();
            }
            2 => {
                options.image_quality = ImageQuality::Balanced.into();
                options.custom_fps = self.saved_game_fps();
            }
            3 => {
                options.image_quality = ImageQuality::Best.into();
                options.custom_fps = self.saved_game_fps();
            }
            4 => {
                options.image_quality = ImageQuality::Best.into();
                options.custom_fps = 144;
            }
            0 if self.image_quality == "custom" => {
                let quality = self.custom_image_quality.first().copied().unwrap_or(50);
                options.custom_image_quality = quality.clamp(10, 2000) << 8;
                options.custom_fps = self.saved_game_fps();
            }
            0 => {
                options.image_quality = self
                    .get_image_quality_enum(&self.image_quality, false)
                    .unwrap_or(ImageQuality::Balanced)
                    .into();
                options.custom_fps = self.saved_game_fps();
            }
            _ => return None,
        }
        Some(options)
    }

    fn saved_game_fps(&self) -> i32 {
        let fps = self
            .options
            .get("custom-fps")
            .and_then(|value| {
                value
                    .parse::<f32>()
                    .ok()
                    .map(|fps| fps.round() as i32)
            })
            .filter(|fps| (5..=144).contains(fps))
            .unwrap_or(60);
        // A pre-MuMuDesk config commonly contains the old implicit 30 FPS
        // value without the manual marker. Treat only that combination as the
        // migration default. Explicitly saved 30 FPS remains untouched.
        if fps == 30 && self.get_option("game-manual-fps") != "Y" {
            60
        } else {
            fps
        }
    }

    pub(super) fn supports_game_feedback(&self) -> bool {
        self.conn_type == ConnType::DEFAULT_CONN
            && self.features.as_ref().is_some_and(|f| f.game_feedback)
    }

    fn game_cap(&self) -> i32 {
        self.features
            .as_ref()
            .map(|f| f.max_fps)
            .filter(|cap| *cap >= 5)
            .unwrap_or(120)
            .min(144) as i32
    }

    #[cfg(all(windows, feature = "flutter"))]
    pub(super) fn negotiated_fps_update(&mut self) -> Option<super::Message> {
        if self.conn_type != ConnType::DEFAULT_CONN
            || self.game_cap() <= 120
            || (crate::using_public_server() && self.direct != Some(true))
            || (self.image_quality != "custom" && self.get_option("game-manual-fps") != "Y")
        {
            return None;
        }
        let fps = self.saved_game_fps().min(self.game_cap());
        (fps > 120).then(|| self.set_custom_fps(fps, false))
    }

    fn game_action(&self, edit: &Edit) -> Option<Action> {
        let mut options = self.game_options(0)?;
        options.custom_fps = options.custom_fps.min(self.game_cap());
        let mut locked = self.game.locked;
        match edit {
            Edit::Query => return Some(Action::Query(true)),
            Edit::Grayscale { display } if *display >= -1 => {
                return Some(Action::GrayscaleDisplay(*display));
            }
            Edit::Background { enabled } => return Some(Action::ShowBackground(*enabled)),
            Edit::Resolution {
                display,
                width,
                height,
            } if *display >= 0 && (320..=8192).contains(width) && (200..=8192).contains(height) => {
                return Some(Action::Resolution(DisplayResolution {
                    display: *display,
                    resolution: Some(Resolution {
                        width: *width,
                        height: *height,
                        ..Default::default()
                    })
                    .into(),
                    ..Default::default()
                }));
            }
            Edit::Restore => return Some(Action::Restore(true)),
            Edit::Lock { enabled } => {
                if self.game.profile != 0 {
                    options = self.game_options(self.game.profile)?;
                }
                locked = *enabled;
            }
            Edit::Preset { value: 0 } => {}
            Edit::Preset { value } if matches!(*value, 1..=4 | 60 | 90 | 120 | 144) => {
                options = self.game_options(*value)?;
            }
            Edit::Fps { value } => options.custom_fps = *value,
            Edit::Quality { value } => {
                options.image_quality = self.get_image_quality_enum(value, false)?.into();
                options.custom_image_quality = 0;
                options.custom_fps = self.saved_game_fps();
            }
            Edit::Custom { value } if (10..=2000).contains(value) => {
                options.image_quality = ImageQuality::NotSet.into();
                options.custom_image_quality = *value << 8;
            }
            _ => return None,
        }
        if !(5..=self.game_cap()).contains(&options.custom_fps) {
            return None;
        }
        Some(Action::Video(GameVideo {
            quality: options.image_quality,
            custom_quality: options.custom_image_quality >> 8,
            fps: options.custom_fps as u32,
            lock_fps: locked,
            ..Default::default()
        }))
    }

    pub(super) fn leave_game_profile(&mut self) -> Option<SupportedDecoding> {
        let restore = self.realtime_profile();
        self.game.profile = 0;
        self.game.pending = None;
        self.game.last = None;
        restore.then(|| self.get_supported_decoding())
    }

    pub(crate) fn reset_game_mode_on_reconnect(&mut self) {
        self.game = GameSession::default();
        *self.custom_fps.lock().unwrap() = None;
    }

    // Only local, validated edits can become preferences. Never persist fields
    // copied out of a peer's response.
    fn apply_game_edit(&mut self, edit: &Edit, video: &GameVideo) -> bool {
        *self.custom_fps.lock().unwrap() = Some(video.fps as usize);
        self.game.locked = video.lock_fps;
        self.game.profile = match edit {
            Edit::Preset { value } => *value,
            Edit::Lock { .. } => self.game.profile,
            _ => 0,
        };
        if !matches!(
            edit,
            Edit::Fps { .. } | Edit::Quality { .. } | Edit::Custom { .. }
        ) {
            return true;
        }
        let mut config = self.load_config();
        match edit {
            Edit::Fps { value } => {
                config
                    .options
                    .insert("custom-fps".to_owned(), value.to_string());
                config
                    .options
                    .insert("game-manual-fps".to_owned(), "Y".to_owned());
            }
            Edit::Quality { value } => {
                config.image_quality = value.clone();
            }
            Edit::Custom { value } => {
                config.image_quality = "custom".to_owned();
                config.custom_image_quality = vec![*value];
                config
                    .options
                    .insert("custom-fps".to_owned(), video.fps.to_string());
            }
            _ => return false,
        }
        self.save_config(config);
        let saved = self.load_config();
        saved.image_quality == self.image_quality
            && saved.custom_image_quality == self.custom_image_quality
            && saved.options.get("custom-fps") == self.options.get("custom-fps")
            && saved.options.get("game-manual-fps") == self.options.get("game-manual-fps")
    }

    fn game_snapshot(&self, status: &str, result: Option<&GameResult>) -> String {
        let host = &self.supported_encoding;
        let local = self.get_supported_decoding();
        let background = result.and_then(|r| match r.background_visible.enum_value() {
            Ok(BoolOption::Yes) => Some(true),
            Ok(BoolOption::No) => Some(false),
            _ => None,
        });
        let fps = (*self.custom_fps.lock().unwrap()).unwrap_or(30);
        let resolution = result
            .and_then(|r| r.resolution.as_ref())
            .map(|r| [r.width, r.height]);
        let (reason, fallback) = match status {
            "applied" => ("远端已确认游戏设置", ""),
            "fallback" => ("远端不支持请求的子项，已使用可用能力", "保留可用分辨率和编码"),
            "denied" => ("远端控制权限不足", "仅保留当前画面"),
            "invalid" => ("请求参数超出远端能力", "保持原设置"),
            "changed" => ("远端显示器状态已变化", "保持远端当前设置"),
            "busy" => ("远端已有游戏设置请求处理", "稍后重试"),
            "timeout" => ("远端未在限定时间返回回执", "保持原设置"),
            "not_ready" => ("远端能力尚未完成握手", "等待连接稳定后重试"),
            "save_failed" => ("远端已应用但本机偏好保存失败", "当前会话设置仍有效"),
            "legacy" => ("远端未提供游戏设置回执", "只显示本机请求值"),
            _ => ("远端无法应用该游戏设置", "保持原设置"),
        };
        json!({
            "status": status,
            "side": "remote",
            "feature": "game_mode",
            "code": status,
            "reason": reason,
            "fallback": fallback,
            "profile": self.game.profile,
            "fps": result.map_or(fps as u32, |r| r.fps),
            "locked": result.map_or(self.game.locked, |r| r.lock_fps),
            "target": result.map(|r| r.encoder_target),
            "background": background,
            "resolution": resolution,
            "canRestore": result.is_some_and(|r| r.can_restore),
            "grayscale": result.and_then(|r| match r.grayscale.enum_value() {
                Ok(BoolOption::Yes) => Some(r.grayscale_display),
                Ok(BoolOption::No) => Some(-1),
                _ => None,
            }),
            "grayscaleEncoded": result.is_some_and(|r| r.grayscale_encoded),
            "hdrPreview": result.is_some_and(|r| r.hdr_preview),
            "host444": host.i444.as_ref().map(|caps| json!({
                "VP9": caps.vp9, "AV1": host.av1 && caps.av1,
            })),
            "viewer444": {
                "VP9": local.ability_vp9 > 0 && local.i444.vp9,
                "AV1": local.ability_av1 > 0 && local.i444.av1,
            },
        })
        .to_string()
    }

    pub(super) fn finish_game_request(&mut self, result: GameResult) -> bool {
        if !self
            .game
            .pending
            .as_ref()
            .is_some_and(|p| p.id == result.id)
        {
            return false;
        }
        let Some(pending) = self.game.pending.take() else {
            return false;
        };
        if pending.started.elapsed() > TIMEOUT {
            self.game.profile = 0;
            self.game.last = Some((pending.id, self.game_snapshot("timeout", None)));
            return false;
        }
        let mut status = match result.status.enum_value() {
            Ok(Status::Applied) => "applied",
            Ok(Status::Fallback) => "fallback",
            Ok(Status::Denied) => "denied",
            Ok(Status::Invalid) => "invalid",
            Ok(Status::ChangedElsewhere) => "changed",
            Ok(Status::Busy) => "busy",
            _ => "unavailable",
        };
        let mut video_changed = false;
        if status == "applied" {
            #[cfg(all(windows, feature = "flutter"))]
            {
                self.game.hdr_supported = result.hdr_preview && self.supports_game_feedback();
            }
            if let Edit::Grayscale { display } = &pending.edit {
                let confirmed = match result.grayscale.enum_value() {
                    Ok(BoolOption::Yes) => result.grayscale_display == *display && *display >= 0,
                    Ok(BoolOption::No) => *display == -1,
                    _ => false,
                };
                if !confirmed {
                    status = "mismatch";
                }
            } else if let Some(video) = &pending.video {
                if result.fps != video.fps || result.lock_fps != video.lock_fps {
                    status = "mismatch";
                } else {
                    video_changed = true;
                    if !self.apply_game_edit(&pending.edit, video) {
                        status = "save_failed";
                    }
                }
            } else if matches!(pending.edit, Edit::Query)
                && (5..=self.game_cap() as u32).contains(&result.fps)
            {
                if self
                    .game_options(self.game.profile)
                    .is_some_and(|o| o.custom_fps != result.fps as i32)
                {
                    self.game.profile = 0;
                }
                self.game.locked = result.lock_fps;
                *self.custom_fps.lock().unwrap() = Some(result.fps as usize);
            }
        }
        self.game.last = Some((pending.id, self.game_snapshot(status, Some(&result))));
        video_changed
    }

    fn poll_game_request(&mut self, id: u64) -> Option<String> {
        if let Some((last, result)) = &self.game.last {
            if *last == id {
                return Some(result.clone());
            }
        }
        let pending = self.game.pending.as_ref().filter(|p| p.id == id)?;
        if pending.started.elapsed() > TIMEOUT {
            self.game.profile = 0;
            self.game.pending = None;
            return Some(self.game_snapshot("timeout", None));
        }
        Some(json!({"status": "pending", "id": id}).to_string())
    }
}

#[cfg(all(windows, feature = "flutter"))]
impl<T: crate::ui_session_interface::InvokeUiSession> crate::ui_session_interface::Session<T> {
    pub(crate) fn game_command(&self, key: &str, param: &str) -> Option<String> {
        use super::{Data, Message, Misc};
        use crate::ui_interface::is_option_fixed;
        use std::sync::atomic::{AtomicU64, Ordering};

        static NEXT_REQUEST: AtomicU64 = AtomicU64::new(1);
        let sender = self.sender.read().unwrap().clone()?;
        let keyboard = *self.server_keyboard_enabled.read().unwrap();
        let mut login = self.lc.write().unwrap();
        if sender.is_closed() {
            return None;
        }
        if login.conn_type != ConnType::DEFAULT_CONN {
            return Some(json!({
                "status": "not_ready",
                "side": "remote",
                "feature": "game_mode",
                "code": "wrong_connection_type",
                "reason": "当前连接类型不支持游戏模式",
                "fallback": "保持当前画面"
            }).to_string());
        }
        if login.peer_info.is_none() {
            return Some(json!({
                "status": "not_ready",
                "side": "remote",
                "feature": "game_mode",
                "code": "peer_capability_pending",
                "reason": "远端能力尚未完成握手，请连接稳定后重试",
                "fallback": "等待能力回执"
            }).to_string());
        }
        match key {
            "mumudesk-game-hdr" => {
                if param == "stop" {
                    login.game.preview = None;
                } else if !param.is_empty() {
                    if !login.game.hdr_supported {
                        return Some("unsupported".into());
                    }
                    let display = param.parse::<i32>().ok()?;
                    if display < 0 {
                        return None;
                    }
                    if login.game.preview.as_ref().is_some_and(|p|
                        matches!(p.status(), "live" | "hidden" | "waiting" | "opening"))
                    {
                        return Some("busy".into());
                    }
                    login.game.preview = super::hdr::Preview::start(display, sender);
                    if login.game.preview.is_none() {
                        return Some("local".into());
                    }
                }
                return Some(login.game.preview.as_ref().map_or("off", |p| p.status()).into());
            }
            "mumudesk-game-fps" if param.is_empty() => return Some(login.game.profile.to_string()),
            "mumudesk-game-result" => return login.poll_game_request(param.parse().ok()?),
            "mumudesk-game-request" => {}
            _ => return None,
        }
        let edit: Edit = serde_json::from_str(param).ok()?;
        if login
            .game
            .pending
            .as_ref()
            .is_some_and(|p| p.started.elapsed() <= TIMEOUT)
        {
            return Some(login.game_snapshot("pending_other", None));
        }
        login.game.pending = None;
        let Some(action) = login.game_action(&edit) else {
            return Some(login.game_snapshot("invalid", None));
        };
        if matches!(action, Action::Video(_))
            && ((crate::using_public_server() && login.direct != Some(true))
                || is_option_fixed("image_quality")
                || is_option_fixed("custom-fps"))
        {
            return Some(login.game_snapshot("policy", None));
        }
        if matches!(
            action,
            Action::ShowBackground(_) | Action::Resolution(_) | Action::Restore(_)
        ) && (!keyboard || login.get_toggle_option("view-only"))
        {
            return Some(login.game_snapshot("denied", None));
        }
        let supported = match &edit {
            Edit::Lock { .. } => login.features.as_ref().is_some_and(|f| f.lock_fps),
            Edit::Background { .. } => login
                .features
                .as_ref()
                .is_some_and(|f| f.show_desktop_background),
            Edit::Resolution { .. } | Edit::Restore => {
                login.features.as_ref().is_some_and(|f| f.custom_resolution)
            }
            _ => true,
        };
        if !supported {
            return Some(login.game_snapshot("unsupported", None));
        }
        let mut misc = Misc::new();
        let mut message = Message::new();
        if !login.supports_game_feedback() {
            // Legacy peers can consume standard video options only. A successful
            // enqueue is intentionally not presented as an acknowledgement.
            match &action {
                Action::Query(true) => {}
                Action::Video(video) if !matches!(edit, Edit::Lock { .. }) => {
                    misc.set_option(OptionMessage {
                        image_quality: video.quality,
                        custom_image_quality: video.custom_quality << 8,
                        custom_fps: video.fps as i32,
                        ..Default::default()
                    });
                    message.set_misc(misc);
                    sender.send(Data::Message(message)).ok()?;
                    if !login.apply_game_edit(&edit, video) {
                        return Some(login.game_snapshot("legacy_save_failed", None));
                    }
                }
                _ => return Some(login.game_snapshot("unsupported", None)),
            }
            return Some(login.game_snapshot("legacy", None));
        }
        let id = NEXT_REQUEST.fetch_add(1, Ordering::Relaxed);
        let video = match &action {
            Action::Video(video) => Some(video.clone()),
            _ => None,
        };
        misc.set_game_request(GameRequest {
            id,
            action: Some(action),
            ..Default::default()
        });
        message.set_misc(misc);
        sender.send(Data::Message(message)).ok()?;
        login.game.last = None;
        login.game.pending = Some(Pending {
            id,
            started: Instant::now(),
            edit,
            video,
        });
        login.poll_game_request(id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn game_snapshot_distinguishes_unreported_and_unavailable_chroma() {
        let mut login = LoginConfigHandler::default();
        let read = |login: &LoginConfigHandler| -> serde_json::Value {
            serde_json::from_str(&login.game_snapshot("legacy", None)).unwrap()
        };
        assert!(read(&login)["host444"].is_null());
        login.supported_encoding.i444 = Some(base::message_proto::CodecAbility {
            vp9: true, av1: true, ..Default::default()
        }).into();
        login.mark_unsupported.push(scrap::CodecFormat::VP9);
        let snapshot = read(&login);
        assert_eq!(snapshot["host444"]["VP9"], true);
        assert_eq!(snapshot["host444"]["AV1"], false);
        assert_eq!(snapshot["viewer444"]["VP9"], false);
    }

    #[test]
    fn realtime_preset_uses_a_common_codec_and_restores_auto() {
        let mut login = LoginConfigHandler::default();
        login.game.profile = 60;
        login.supported_encoding.h264 = true;
        login.supported_encoding.h265 = true;
        login.supported_encoding.vp8 = true;
        let mut decoder = SupportedDecoding {
            ability_h264: 1,
            ability_h265: 1,
            ability_vp8: 1,
            ..Default::default()
        };
        let selected = |host: &LoginConfigHandler, caps: &SupportedDecoding| {
            host.game_decoding(caps.clone()).prefer.enum_value().unwrap()
        };
        assert_eq!(selected(&login, &decoder), PreferCodec::H264);
        decoder.ability_h264 = 0;
        assert_eq!(selected(&login, &decoder), PreferCodec::H265);
        login.supported_encoding.h265 = false;
        assert_eq!(selected(&login, &decoder), PreferCodec::VP8);
        login.game.profile = 0;
        assert_eq!(login.game_decoding(decoder.clone()), decoder);
    }

    #[test]
    fn smooth_preset_preserves_manual_codec_and_full_chroma() {
        let mut login = LoginConfigHandler::default();
        login.game.profile = 1;
        login.supported_encoding.h264 = true;
        let mut decoder = SupportedDecoding {
            ability_h264: 1,
            prefer: PreferCodec::AV1.into(),
            ..Default::default()
        };
        assert_eq!(login.game_decoding(decoder.clone()), decoder);
        decoder.prefer = PreferCodec::Auto.into();
        decoder.prefer_chroma = Chroma::I444.into();
        assert_eq!(login.game_decoding(decoder.clone()), decoder);
    }

    #[test]
    fn game_caps_restore_saved_quality_without_changing_peer_preferences() {
        let mut login = LoginConfigHandler::default();
        login.config.image_quality = "custom".to_owned();
        login.config.custom_image_quality = vec![82];
        login
            .config
            .options
            .insert("custom-fps".to_owned(), "48".to_owned());
        for fps in [60, 90, 120, 144] {
            let active = login.game_options(fps).unwrap();
            assert_eq!(active.custom_fps, fps);
            assert_eq!(active.custom_image_quality, 100 << 8);
        }
        let restored = login.game_options(0).unwrap();
        assert_eq!(restored.custom_image_quality, 82 << 8);
        assert_eq!(restored.custom_fps, 48);
        assert!(login.game_options(145).is_none());
    }

    #[test]
    fn game_exit_restores_standard_mode_and_native_fps() {
        let mut login = LoginConfigHandler::default();
        login.config.image_quality = "best".to_owned();
        login
            .config
            .options
            .insert("custom-fps".to_owned(), "48".to_owned());
        let restored = login.game_options(0).unwrap();
        assert_eq!(restored.image_quality.enum_value(), Ok(ImageQuality::Best));
        assert_eq!(restored.custom_image_quality, 0);
        assert_eq!(restored.custom_fps, 48);
        assert_eq!(login.game_options(0).unwrap().custom_fps, 48);
    }

    #[cfg(all(windows, feature = "flutter"))]
    #[test]
    fn saved_fps_is_sent_with_standard_quality_on_reconnect() {
        let mut login = LoginConfigHandler::default();
        login.config.image_quality = "best".to_owned();
        login.direct = Some(true);
        login
            .config
            .options
            .insert("custom-fps".to_owned(), "48".to_owned());
        let options = login.get_option_message(false).unwrap();
        assert_eq!(options.custom_fps, 48);
    }

    #[test]
    fn game_presets_apply_supported_quality_and_fps_pairs() {
        let login = LoginConfigHandler::default();
        let presets = [
            (1, ImageQuality::Low, 60),
            (2, ImageQuality::Balanced, 60),
            (3, ImageQuality::Best, 60),
            (4, ImageQuality::Best, 144),
        ];
        for (preset, quality, fps) in presets {
            let options = login.game_options(preset).unwrap();
            assert_eq!(options.image_quality.enum_value(), Ok(quality));
            assert_eq!(options.custom_fps, fps);
            assert_eq!(options.custom_image_quality, 0);
        }
    }

    #[test]
    fn legacy_float_fps_is_migrated_without_clearing_the_preference() {
        let mut login = LoginConfigHandler::default();
        login.config.image_quality = "best".to_owned();
        login
            .config
            .options
            .insert("custom-fps".to_owned(), "144.0".to_owned());
        assert_eq!(login.game_options(0).unwrap().custom_fps, 144);
    }

    #[test]
    fn only_matching_confirmations_change_the_active_preset() {
        let mut login = LoginConfigHandler::default();
        let edit = Edit::Preset { value: 90 };
        let Some(Action::Video(video)) = login.game_action(&edit) else {
            panic!()
        };
        login.game.pending = Some(Pending {
            id: 17,
            started: Instant::now(),
            edit,
            video: Some(video),
        });
        let mut reply = GameResult {
            id: 16,
            fps: 90,
            status: Status::Applied.into(),
            ..Default::default()
        };
        assert!(!login.finish_game_request(reply.clone()));
        assert!(login.poll_game_request(17).unwrap().contains("pending"));
        reply.id = 17;
        assert!(login.finish_game_request(reply.clone()));
        assert!(login
            .poll_game_request(17)
            .unwrap()
            .contains(r#""profile":90"#));
        login.reset_game_mode_on_reconnect();
        assert!(!login.finish_game_request(reply));
        assert!(login.poll_game_request(17).is_none());
    }

    #[test]
    fn unsupported_fps_and_rejected_edits_do_not_activate_a_profile() {
        let mut login = LoginConfigHandler::default();
        assert!(login.game_action(&Edit::Preset { value: 4 }).is_none());
        let edit = Edit::Preset { value: 1 };
        let Some(Action::Video(video)) = login.game_action(&edit) else {
            panic!()
        };
        login.game.pending = Some(Pending {
            id: 6,
            started: Instant::now(),
            edit,
            video: Some(video),
        });
        assert!(!login.finish_game_request(GameResult {
            id: 6,
            status: Status::Denied.into(),
            ..Default::default()
        }));
        let result = login.poll_game_request(6).unwrap();
        assert!(result.contains("denied"));
        assert!(result.contains(r#""profile":0"#));
    }

    #[test]
    fn new_game_options_round_trip_as_optional_protocol_fields() {
        use hbb_common::protobuf::Message as _;

        let options = OptionMessage {
            lock_fps: super::super::BoolOption::Yes.into(),
            show_desktop_background: super::super::BoolOption::No.into(),
            ..Default::default()
        };
        let decoded = OptionMessage::parse_from_bytes(&options.write_to_bytes().unwrap()).unwrap();
        assert_eq!(
            decoded.lock_fps.enum_value(),
            Ok(super::super::BoolOption::Yes)
        );
        assert_eq!(
            decoded.show_desktop_background.enum_value(),
            Ok(super::super::BoolOption::No)
        );
    }

    #[test]
    fn restore_resolution_request_round_trips() {
        use hbb_common::protobuf::Message as _;

        let mut misc = super::super::Misc::new();
        misc.set_restore_display_resolution(super::super::RestoreDisplayResolution::new());
        let decoded =
            super::super::Misc::parse_from_bytes(&misc.write_to_bytes().unwrap()).unwrap();
        assert!(matches!(
            decoded.union,
            Some(super::super::misc::Union::RestoreDisplayResolution(_))
        ));
    }
}
