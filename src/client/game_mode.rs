use super::{ImageQuality, LoginConfigHandler, OptionMessage};

impl LoginConfigHandler {
    // Only video fields belong in a live update. Reusing a login message would
    // also resend permissions and decoder preferences.
    fn game_options(&self, target: i32) -> Option<OptionMessage> {
        let mut options = OptionMessage::default();
        match target {
            60 | 90 | 120 => {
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
                options.custom_fps = 120;
            }
            0 if self.image_quality == "custom" => {
                let quality = self.custom_image_quality.first().copied().unwrap_or(50);
                options.custom_image_quality = quality.clamp(10, 2000) << 8;
                options.custom_fps = self
                    .options
                    .get("custom-fps")
                    .and_then(|value| value.parse().ok())
                    .filter(|fps| (5..=120).contains(fps))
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
                    .filter(|fps| (5..=120).contains(fps))
                    .unwrap_or(30);
            }
            _ => return None,
        }
        Some(options)
    }

    #[cfg(test)]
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
        for fps in [60, 90, 120] {
            let active = login.game_options(fps).unwrap();
            assert_eq!(active.custom_fps, fps);
            assert_eq!(active.custom_image_quality, 50 << 8);
        }
        let restored = login.game_options(0).unwrap();
        assert_eq!(restored.custom_image_quality, 82 << 8);
        assert_eq!(restored.custom_fps, 48);
        assert!(login.game_options(121).is_none());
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

    #[test]
    fn game_presets_apply_supported_quality_and_fps_pairs() {
        let login = LoginConfigHandler::default();
        let presets = [
            (1, ImageQuality::Low, 30),
            (2, ImageQuality::Balanced, 30),
            (3, ImageQuality::Best, 30),
            (4, ImageQuality::Low, 120),
        ];
        for (preset, quality, fps) in presets {
            let options = login.game_options(preset).unwrap();
            assert_eq!(options.image_quality.enum_value(), Ok(quality));
            assert_eq!(options.custom_fps, fps);
            assert_eq!(options.custom_image_quality, 0);
        }
    }
}
