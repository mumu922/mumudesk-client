//! Report the accepting process and the Windows service independently.
//! No credential material or arbitrary configuration is exported to the UI.
use base::config::keys;
use hbb_common::{config::Config, serde_json::{self, json}};
use windows_service::{
    service::{ServiceAccess, ServiceStartType, ServiceState},
    service_manager::{ServiceManager, ServiceManagerAccess},
};

pub(crate) const STATUS: &str = "mumudesk-host-status";

pub(crate) fn server_status() -> String {
    let mut options = serde_json::Map::new();
    for key in [
        keys::OPTION_ACCESS_MODE,
        keys::OPTION_APPROVE_MODE,
        keys::OPTION_VERIFICATION_METHOD,
        keys::OPTION_TEMPORARY_PASSWORD_LENGTH,
        keys::OPTION_ENABLE_KEYBOARD,
        keys::OPTION_ENABLE_CLIPBOARD,
        keys::OPTION_ENABLE_FILE_TRANSFER,
        keys::OPTION_ENABLE_CAMERA,
        keys::OPTION_ENABLE_TERMINAL,
        keys::OPTION_ENABLE_TUNNEL,
        keys::OPTION_ENABLE_AUDIO,
        keys::OPTION_ENABLE_REMOTE_RESTART,
        keys::OPTION_ENABLE_RECORD_SESSION,
        keys::OPTION_ENABLE_BLOCK_INPUT,
        keys::OPTION_ENABLE_PRIVACY_MODE,
        keys::OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION,
        keys::OPTION_ENABLE_REMOTE_PRINTER,
        keys::OPTION_ALLOW_ONLY_CONN_WINDOW_OPEN,
        "allow-numeric-one-time-password",
        "stop-service",
    ] {
        options.insert(key.to_owned(), Config::get_option(key).into());
    }

    let password = if Config::has_local_permanent_password() {
        "local"
    } else if Config::is_using_preset_password() {
        "preset"
    } else {
        "unset"
    };
    json!({
        "options": options,
        "password": password,
        "devicePolicy": super::device_policy::current(),
        "twoFactor": crate::auth_2fa::get_2fa(None).is_some(),
        "needsDeployment": crate::rendezvous_mediator::NEEDS_DEPLOY.load(std::sync::atomic::Ordering::SeqCst),
        "printerAdapter": crate::server::printer_service::adapter_initialized(),
        "idle": crate::updater::has_no_active_conns(),
    }).to_string()
}

fn gamepad_driver(manager: &ServiceManager) -> &'static str {
    match manager.open_service("ViGEmBus", ServiceAccess::QUERY_STATUS) {
        Ok(driver) => match driver.query_status().map(|s| s.current_state) {
            Ok(ServiceState::Running) => "running",
            Ok(ServiceState::Stopped) => "stopped",
            Ok(ServiceState::StartPending | ServiceState::StopPending) => "pending",
            _ => "unknown",
        },
        Err(windows_service::Error::Winapi(err)) if err.raw_os_error() == Some(1060) => "missing",
        Err(_) => "unknown",
    }
}

fn windows_service() -> (&'static str, &'static str, &'static str) {
    let Ok(manager) = ServiceManager::local_computer(None::<&str>, ServiceManagerAccess::CONNECT) else {
        return ("unknown", "unknown", "unknown");
    };
    let gamepad = gamepad_driver(&manager);
    let name = crate::get_app_name();
    let state = match manager.open_service(&name, ServiceAccess::QUERY_STATUS) {
        Ok(service) => match service.query_status().map(|status| status.current_state) {
            Ok(ServiceState::Running) => "running",
            Ok(ServiceState::Stopped) => "stopped",
            Ok(ServiceState::StartPending) => "starting",
            Ok(ServiceState::StopPending) => "stopping",
            Ok(ServiceState::Paused) => "paused",
            _ => "unknown",
        },
        Err(windows_service::Error::Winapi(err)) if err.raw_os_error() == Some(1060) => {
            return ("missing", "missing", gamepad);
        }
        Err(_) => "unknown",
    };
    // The caller may have permission to read status but not service configuration.
    let startup = match manager.open_service(&name, ServiceAccess::QUERY_CONFIG)
        .and_then(|service| service.query_config()) {
        Ok(config) => match config.start_type {
            ServiceStartType::AutoStart => "auto",
            ServiceStartType::OnDemand => "manual",
            ServiceStartType::Disabled => "disabled",
        },
        Err(_) => "unknown",
    };
    (state, startup, gamepad)
}

pub(crate) fn read() -> String {
    let (service, startup, gamepad) = windows_service();
    let server = crate::ipc::get_config(STATUS)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok());
    json!({
        "service": service,
        "startup": startup,
        "gamepadDriver": gamepad,
        "server": server,
    }).to_string()
}
