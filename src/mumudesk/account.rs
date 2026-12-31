//! Share a one-process login across Flutter windows without writing a token
//! to the local configuration, address book or group caches.
use hbb_common::config::LocalConfig;
use serde::Deserialize;
use std::sync::Mutex;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Login {
    token: String,
    user: String,
    remember: bool,
}

impl Login {
    fn valid(&self) -> bool {
        !self.token.is_empty()
            && self.token.trim() == self.token
            && !self.token.chars().any(char::is_control)
            && serde_json::from_str::<serde_json::Value>(&self.user)
                .ok()
                .is_some_and(|v| {
                    v["name"].as_str().is_some_and(|n| !n.trim().is_empty())
                        && v["status"].as_i64() == Some(1)
                })
    }
}

static SESSION: Mutex<Option<Login>> = Mutex::new(None);

pub(crate) fn start(payload: &str) {
    let Ok(login) = serde_json::from_str::<Login>(payload) else {
        return;
    };
    if !login.valid() {
        return;
    }
    let mut current = SESSION.lock().unwrap();
    // An overlapping or late response cannot replace a different account.
    if current.is_some() || !LocalConfig::get_option("access_token").is_empty() {
        return;
    }
    if !login.remember {
        if LocalConfig::get_option_from_file("access_token").is_empty() {
            *current = Some(login);
        }
        return;
    }
    LocalConfig::set_option("user_info".into(), login.user.clone());
    if LocalConfig::get_option_from_file("user_info") == login.user {
        LocalConfig::set_option("access_token".into(), login.token.clone());
        if LocalConfig::get_option_from_file("access_token") == login.token {
            return;
        }
    }
    LocalConfig::set_option("access_token".into(), String::new());
    LocalConfig::set_option("user_info".into(), String::new());
}

pub(crate) fn option(key: &str) -> Option<String> {
    if !matches!(
        key,
        "access_token" | "user_info" | "mumudesk-temporary-login"
    ) {
        return None;
    }
    let current = SESSION.lock().unwrap();
    let login = current.as_ref()?;
    Some(match key {
        "access_token" => login.token.clone(),
        "user_info" => login.user.clone(),
        _ => "Y".to_owned(),
    })
}

// A currentUser refresh must not accidentally turn a temporary login into
// a persistent one. Explicit logout removes both fields together.
pub(crate) fn update(key: &str, value: &str) -> bool {
    if !matches!(key, "access_token" | "user_info") {
        return false;
    }
    let mut current = SESSION.lock().unwrap();
    let Some(login) = current.as_mut() else {
        return false;
    };
    if key == "user_info" {
        login.user = value.to_owned();
        return true;
    }
    if value.is_empty() {
        *current = None;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn incomplete_or_disabled_accounts_cannot_be_used() {
        let mut login = Login {
            token: "example".into(),
            user: "{}".into(),
            remember: false,
        };
        assert!(!login.valid());
        login.user = r#"{"name":"test","status":0}"#.into();
        assert!(!login.valid());
        login.user = r#"{"name":"test","status":1}"#.into();
        assert!(login.valid());
        login.token.clear();
        assert!(!login.valid());
    }
}
