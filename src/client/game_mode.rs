use super::{ImageQuality, LoginConfigHandler, OptionMessage};

impl LoginConfigHandler {
    // Only video fields belong in a live update. Reusing a login message would
    // also resend permissions and decoder preferences.
    fn game_options(&self, target: i32) -> Option<OptionMessage> {
        let mut options = OptionMessage::default();
        match target {
            60 | 90 | 120 | 144 => {
                options.custom_image_quality = 50 << 8;
                options.custom_fps = target;
            }
            1 => {
                options.image_quality = ImageQuality::Low.into();
                options.custom_fps = 30;
            }
            2 => {
                options.image_quality = ImageQuality::Balanced.into();
                options.custom_fps = 30;
            }
            3 => {
                options.image_quality = ImageQuality::Best.into();
                options.custom_fps = 30;
            }
            4 => {
                options.image_quality = ImageQuality::Low.into();
                options.custom_fps = 144;
            }
            0 if self.image_quality == "custom" => {
                let quality = self.custom_image_quality.first().copied().unwrap_or(50);
                options.custom_image_quality = quality.clamp(10, 2000) << 8;
                options.custom_fps = self
                    .options
                    .get("custom-fps")
                    .and_then(|value| value.parse().ok())
                    .filter(|fps| (5..=144).contains(fps))
                    .unwrap_or(30);
            }
            0 => {
                options.image_quality = self
                    .get_image_quality_enum(&self.image_quality, false)
                    .unwrap_or(ImageQuality::Balanced)
                    .into();
                options.custom_fps = self
                    .options
                    .get("custom-fps")
                    .and_then(|value| value.parse().ok())
                    .filter(|fps| (5..=144).contains(fps))
                    .unwrap_or(30);
            }
            _ => return None,
        }
        Some(options)
    }

    fn game_setting(&mut self, key: &str, value: bool) -> Option<OptionMessage> {
        let mut options = OptionMessage::default();
        let field = match key {
            "lock-fps" => &mut options.lock_fps,
            "show-desktop-background" => &mut options.show_desktop_background,
            _ => return None,
        };
        *field = if value {
            super::BoolOption::Yes.into()
        } else {
            super::BoolOption::No.into()
        };
        if key == "lock-fps" {
            options.custom_fps = (*self.custom_fps.lock().unwrap()).unwrap_or(30) as i32;
        }
        #[cfg(all(windows, feature = "flutter"))]
        self.cancel_game_mode();
        self.config
            .options
            .insert(key.to_owned(), if value { "Y" } else { "N" }.to_owned());
        self.config.store(&self.id);
        Some(options)
    }

    #[cfg(all(windows, feature = "flutter"))]
    pub(crate) fn cancel_game_mode(&mut self) {
        self.game_fps = 0;
    }

    #[cfg(all(windows, feature = "flutter"))]
    pub(crate) fn reset_game_mode_on_reconnect(&mut self) {
        if self.game_fps != 0 {
            self.cancel_game_mode();
            *self.custom_fps.lock().unwrap() = None;
        }
    }
}

#[cfg(all(windows, feature = "flutter"))]
impl<T: crate::ui_session_interface::InvokeUiSession> crate::ui_session_interface::Session<T> {
    pub(crate) fn game_mode(&self, request: &str) -> Option<String> {
        use super::{get_version_number, ConnType, Data, Message, Misc};
        use crate::ui_interface::is_option_fixed;

        let sender = self.sender.read().unwrap().clone()?;
        let mut login = self.lc.write().unwrap();
        if login.conn_type != ConnType::DEFAULT_CONN
            || login.peer_info.is_none()
            || login.version < get_version_number("1.2.0")
            || (crate::using_public_server() && login.direct != Some(true))
            || is_option_fixed("image_quality")
            || is_option_fixed("custom-fps")
        {
            return None;
        }
        if request.is_empty() {
            return Some(login.game_fps.to_string());
        }
        let target = request.parse::<i32>().ok()?;
        let options = login.game_options(target)?;
        let max_fps = login
            .features
            .as_ref()
            .map(|features| {
                if features.max_fps == 0 {
                    120
                } else {
                    features.max_fps
                }
            })
            .unwrap_or(120);
        if matches!(target, 4 | 144) && max_fps < 144 {
            return None;
        }
        let restore_resolution = target == 0
            && login.game_fps != 0
            && login
                .features
                .as_ref()
                .is_some_and(|features| features.custom_resolution);
        if restore_resolution {
            let mut misc = Misc::new();
            misc.set_restore_display_resolution(super::RestoreDisplayResolution::new());
            let mut message = Message::new();
            message.set_misc(misc);
            sender.send(Data::Message(message)).ok()?;
        }
        let fps = options.custom_fps;
        let mut misc = Misc::new();
        misc.set_option(options);
        let mut message = Message::new();
        message.set_misc(misc);
        sender.send(Data::Message(message)).ok()?;
        login.game_fps = target;
        *login.custom_fps.lock().unwrap() = Some(fps as usize);
        Some(target.to_string())
    }

    pub(crate) fn game_setting(&self, key: &str, request: &str) -> Option<String> {
        use super::{ConnType, Data, Message, Misc};

        let value = match request {
            "Y" | "true" | "1" => true,
            "N" | "false" | "0" => false,
            _ => return None,
        };
        let sender = self.sender.read().unwrap().clone()?;
        let mut login = self.lc.write().unwrap();
        if login.conn_type != ConnType::DEFAULT_CONN || login.peer_info.is_none() {
            return None;
        }
        let supported = login.features.as_ref().is_some_and(|features| match key {
            "lock-fps" => features.lock_fps,
            "show-desktop-background" => features.show_desktop_background,
            _ => false,
        });
        if !supported {
            return None;
        }
        let options = login.game_setting(key, value)?;
        let mut misc = Misc::new();
        misc.set_option(options);
        let mut message = Message::new();
        message.set_misc(misc);
        sender.send(Data::Message(message)).ok()?;
        Some(if value { "Y" } else { "N" }.to_owned())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
            assert_eq!(active.custom_image_quality, 50 << 8);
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
            (1, ImageQuality::Low, 30),
            (2, ImageQuality::Balanced, 30),
            (3, ImageQuality::Best, 30),
            (4, ImageQuality::Low, 144),
        ];
        for (preset, quality, fps) in presets {
            let options = login.game_options(preset).unwrap();
            assert_eq!(options.image_quality.enum_value(), Ok(quality));
            assert_eq!(options.custom_fps, fps);
            assert_eq!(options.custom_image_quality, 0);
        }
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
