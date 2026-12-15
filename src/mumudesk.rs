use base::config::keys;
use hbb_common::config;

pub const NAME: &str = "MuMuDesk";
pub const SERVER: &str = "124.220.192.148";
pub const API: &str = "https://desk.521015.xyz";
pub const PUBLIC_KEY: &str = "EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA=";

pub fn init() {
    *config::APP_NAME.write().unwrap() = NAME.to_owned();
    *config::PROD_RENDEZVOUS_SERVER.write().unwrap() = SERVER.to_owned();
    *config::EXE_RENDEZVOUS_SERVER.write().unwrap() = SERVER.to_owned();
    config::OVERWRITE_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER, SERVER),
            (keys::OPTION_RELAY_SERVER, SERVER),
            (keys::OPTION_API_SERVER, API),
            (keys::OPTION_KEY, PUBLIC_KEY),
            (keys::OPTION_ALLOW_AUTO_UPDATE, "N"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
    config::DEFAULT_LOCAL_SETTINGS
        .write()
        .unwrap()
        .insert(keys::OPTION_LANGUAGE.to_owned(), "zh-cn".to_owned());
    config::OVERWRITE_LOCAL_SETTINGS
        .write()
        .unwrap()
        .extend(
            [
                (keys::OPTION_ENABLE_CHECK_UPDATE, "N"),
                (keys::OPTION_DISABLE_GROUP_PANEL, "Y"),
            ]
            .into_iter()
            .map(|(key, value)| (key.to_owned(), value.to_owned())),
        );
    config::BUILTIN_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_HIDE_SERVER_SETTINGS, "Y"),
            (keys::OPTION_HIDE_NETWORK_SETTINGS, "Y"),
            (keys::OPTION_ALLOW_DEEP_LINK_SERVER_SETTINGS, "N"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deployment_uses_only_mumudesk_servers() {
        init();
        assert_eq!(config::Config::get_rendezvous_servers(), vec![SERVER]);
        assert_eq!(config::Config::get_option(keys::OPTION_API_SERVER), API);
        assert_eq!(config::Config::get_option(keys::OPTION_KEY), PUBLIC_KEY);
        assert_eq!(crate::get_app_name(), NAME);
        assert_eq!(crate::get_rs_pk(PUBLIC_KEY).map(|key| key.0.len()), Some(32));
    }
}
