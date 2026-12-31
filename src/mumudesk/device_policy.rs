//! Device policy is advisory here. Only hbbs can enforce it.
use hbb_common::{anyhow::ensure, config::Config, tokio, ResultType};
use serde::Deserialize;
use std::{
    sync::Mutex,
    time::{Duration, Instant},
};

#[derive(Deserialize)]
struct Reply {
    device_id: String,
    uuid: String,
    status: String,
    #[serde(default)]
    hbbs_enforced: bool,
    server_time: i64,
}

struct Policy {
    id: String,
    state: &'static str,
    checked: Instant,
}

static LAST: Mutex<Option<Policy>> = Mutex::new(None);
static CHECKED: Mutex<Option<(String, Instant)>> = Mutex::new(None);

async fn read(id: &str) -> ResultType<Policy> {
    let uuid = crate::encode64(hbb_common::get_uuid());
    let mut response = crate::hbbs_http::create_mumudesk_account_client()?
        .post(format!("{}/api/devices/status", super::API))
        .timeout(Duration::from_secs(4))
        .json(&serde_json::json!({ "id": id, "uuid": uuid }))
        .send()
        .await?;
    ensure!(response.status() == 200, "policy unavailable");
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        ensure!(bytes.len() + chunk.len() <= 4096, "policy too large");
        bytes.extend_from_slice(&chunk);
    }
    let reply: Reply = serde_json::from_slice(&bytes)?;
    ensure!(
        reply.device_id == id
            && reply.uuid == uuid
            && reply.server_time.abs_diff(hbb_common::get_time() / 1000) <= 120,
        "device status not confirmed"
    );
    let state = match (reply.status.as_str(), reply.hbbs_enforced) {
        ("frozen", false) => "frozen-pending",
        ("banned", false) => "banned-pending",
        ("frozen", true) => "frozen",
        ("banned", true) => "banned",
        ("normal" | "active", _) => "active",
        _ => "unconfirmed",
    };
    Ok(Policy {
        id: reply.device_id,
        state,
        checked: Instant::now(),
    })
}

// Called by the local server's existing status IPC. Do not delay that reply on HTTPS.
pub(super) fn current() -> Option<String> {
    let id = Config::get_id_or(String::new());
    if id.is_empty() || id.chars().any(char::is_control) {
        return None;
    }
    let mut checked = CHECKED.lock().unwrap();
    if checked.as_ref().map_or(true, |(last, t)| {
        *last != id || t.elapsed() >= Duration::from_secs(30)
    }) {
        *checked = Some((id.clone(), Instant::now()));
        let target = id.clone();
        tokio::spawn(async move {
            match read(&target).await {
                Ok(result) if Config::get_id_or(String::new()) == target => {
                    *LAST.lock().unwrap() = Some(result);
                }
                Ok(_) => {}
                Err(_) => hbb_common::log::trace!("Device policy not confirmed"),
            }
        });
    }
    drop(checked);
    LAST.lock()
        .unwrap()
        .as_ref()
        .filter(|p| p.id == id)
        .and_then(|p| {
            if p.checked.elapsed() < Duration::from_secs(90) {
                Some(p.state.into())
            } else {
                // Keep the last known restriction for a little while, then
                // expose a neutral stale state.  An active device must not
                // silently look confirmed forever when the status service is
                // unreachable.
                Some("unknown".into())
            }
        })
}
