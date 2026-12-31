use base::config::keys;
use hbb_common::{
    anyhow::bail,
    config::{self, Config},
    ResultType,
};

#[cfg(any(all(windows, feature = "flutter"), test))]
pub(crate) mod account;
#[cfg(any(all(windows, feature = "flutter"), all(test, target_os = "linux", feature = "flutter")))]
pub(crate) mod device_id;
#[cfg(any(all(windows, feature = "flutter"), test))]
pub(crate) mod history;
#[cfg(all(windows, feature = "flutter"))]
pub(crate) mod host;
#[cfg(all(windows, feature = "flutter"))]
mod device_policy;
pub(crate) mod relay;
pub(crate) mod feedback;
#[cfg(all(windows, feature = "flutter"))]
pub(crate) mod update;
#[cfg(all(windows, feature = "flutter"))]
pub(crate) mod web_agent;

pub const NAME: &str = "MuMuDesk";
pub const SERVER: &str = "124.220.192.148";
pub const PRIMARY_RELAY: &str = SERVER;
pub const API: &str = "https://desk.521015.xyz";
pub const PUBLIC_KEY: &str = "EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA=";

pub(crate) fn is_windows_client() -> bool {
    cfg!(all(windows, feature = "flutter"))
        && config::APP_NAME.read().unwrap().as_str() == NAME
}

const SHORT_ID_MIN: u32 = 100_000;
const SHORT_ID_MAX: u32 = 1_000_000;

fn new_short_id() -> String {
    use hbb_common::rand::Rng;

    hbb_common::rand::thread_rng()
        .gen_range(SHORT_ID_MIN..SHORT_ID_MAX)
        .to_string()
}

pub(crate) fn update_id() {
    let old_id = Config::get_id();
    let new_id = new_short_id();
    Config::set_id(&new_id);
    hbb_common::log::info!("MuMuDesk ID updated from {} to {}", old_id, new_id);
}

pub(crate) fn ensure_initial_id() {
    if !is_windows_client() {
        return;
    }

    let config_file = Config::file();
    if config_file.is_file() {
        return;
    }

    let id = Config::get_id();
    if id.len() != 6 || !id.as_bytes().iter().all(u8::is_ascii_digit) {
        let new_id = new_short_id();
        Config::set_id(&new_id);
        hbb_common::log::info!("MuMuDesk initial ID changed from {} to {}", id, new_id);
    }
}

#[cfg(test)]
mod tests {
    use super::{new_short_id, SHORT_ID_MAX, SHORT_ID_MIN};

    #[test]
    fn generated_ids_are_six_digits() {
        for _ in 0..32 {
            let id = new_short_id();
            assert_eq!(id.len(), 6);
            assert!(id.as_bytes().iter().all(u8::is_ascii_digit));
            assert!((SHORT_ID_MIN..SHORT_ID_MAX).contains(&id.parse::<u32>().unwrap()));
        }
    }
}

pub(crate) fn server_setting(key: &str) -> bool {
    matches!(key, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER | keys::OPTION_RELAY_SERVER
        | keys::OPTION_API_SERVER | keys::OPTION_KEY | "rendezvous-servers"
        | "rendezvous-server" | "id-server" | "relay" | "host" | "api"
        | "ice-servers" | "relay-directory" | "directory-keys")
}

pub(crate) fn check_peer_id(id: &str) -> ResultType<()> {
    if is_windows_client()
        && (id.contains(['@', '?'])
            || id.contains("%40")
            || id.contains("%3F")
            || id.contains("%3f"))
    {
        bail!("Invalid ID");
    }
    Ok(())
}

pub(crate) fn relay_server(offered: String) -> String {
    if is_windows_client() {
        crate::mumudesk::relay::selected_endpoint().unwrap_or_else(|| PRIMARY_RELAY.to_owned())
    } else {
        offered
    }
}

pub fn init() {
    *config::APP_NAME.write().unwrap() = NAME.to_owned();
    *config::PROD_RENDEZVOUS_SERVER.write().unwrap() = SERVER.to_owned();
    *config::EXE_RENDEZVOUS_SERVER.write().unwrap() = SERVER.to_owned();
    config::OVERWRITE_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER, SERVER),
            (keys::OPTION_RELAY_SERVER, PRIMARY_RELAY),
            (keys::OPTION_API_SERVER, API),
            (keys::OPTION_KEY, PUBLIC_KEY),
            (keys::OPTION_ALLOW_AUTO_UPDATE, "N"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
    config::DEFAULT_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_ACCESS_MODE, "full"),
            (keys::OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION, "Y"),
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
            // WebRTC remains opt-in. The effective value is still resolved by
            // get_webrtc_enabled/option2bool and is surfaced in connection logs.
            (keys::OPTION_ENABLE_WEBRTC, "N"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_owned(), value.to_owned())),
    );
    config::OVERWRITE_LOCAL_SETTINGS.write().unwrap().insert(
        keys::OPTION_ENABLE_CHECK_UPDATE.to_owned(),
        "N".to_owned(),
    );
    if is_windows_client() {
        hbb_common::log::info!(
            "MuMuDesk transport defaults tcp_punch=Y udp_punch=Y ipv6_punch=Y webrtc={}",
            crate::common::get_webrtc_enabled()
        );
        // PeerConfig and the settings UI must resolve the same default. Explicit
        // per-device and user choices still take precedence.
        config::DEFAULT_DISPLAY_SETTINGS.write().unwrap()
            .entry(keys::OPTION_VIEW_STYLE.to_owned()).or_insert_with(|| "adaptive".into());
        // The console serves personal address books, not the upstream enterprise directory.
        config::OVERWRITE_LOCAL_SETTINGS.write().unwrap().insert(
            keys::OPTION_DISABLE_GROUP_PANEL.to_owned(),
            "Y".to_owned(),
        );
    }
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
