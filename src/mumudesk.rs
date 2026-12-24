use base::config::keys;
use hbb_common::{anyhow::bail, config, ResultType};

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
    // Self-hosted clients otherwise default to disabling UDP and IPv6 punching.
    config::DEFAULT_LOCAL_SETTINGS.write().unwrap().extend(
        [
            (keys::OPTION_LANGUAGE, "zh-cn"),
            // MuMuDesk starts with full session permissions. A user's explicit
            // view/custom setting still wins because defaults are only applied
            // when the local option has no value.
            (keys::OPTION_ACCESS_MODE, "full"),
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
