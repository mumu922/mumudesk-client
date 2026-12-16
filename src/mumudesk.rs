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
    // Self-hosted clients otherwise default to disabling UDP and IPv6 punching.
    config::DEFAULT_LOCAL_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_LANGUAGE, "zh-cn"),
            (keys::OPTION_ENABLE_TCP_PUNCH, "Y"),
            (keys::OPTION_ENABLE_UDP_PUNCH, "Y"),
            (keys::OPTION_ENABLE_IPV6_PUNCH, "Y"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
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
            (keys::OPTION_ALLOW_DEEP_LINK_SERVER_SETTINGS, "N"),
            (keys::OPTION_HIDE_POWERED_BY_ME, "Y"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
}
