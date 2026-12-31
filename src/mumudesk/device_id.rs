//! Windows custom-ID requests are separate from the shared HTTP job status.
use hbb_common::tokio;
use std::sync::Mutex;

// Only publish a positive acknowledgement after the service returns the requested ID.
static CHANGE: Mutex<Option<Change>> = Mutex::new(None);

struct Change {
    requested: String,
    result: Option<&'static str>,
}

impl Change {
    fn status(&self, requested: &str) -> &'static str {
        if self.requested != requested {
            return if self.result.is_some() {
                "id_unconfirmed"
            } else {
                "id_busy"
            };
        }
        self.result.unwrap_or(" ")
    }
}

pub(crate) fn status(id: &str) -> &'static str {
    CHANGE
        .lock()
        .unwrap()
        .as_ref()
        .map_or("id_unconfirmed", |c| c.status(id))
}

fn finish(result: &'static str) {
    if let Some(change) = CHANGE.lock().unwrap().as_mut() {
        change.result = Some(result);
    }
}

pub(crate) fn start(id: String) {
    {
        let mut pending = CHANGE.lock().unwrap();
        if pending.as_ref().is_some_and(|job| job.result.is_none()) {
            return;
        }
        *pending = Some(Change {
            requested: id.clone(),
            result: None,
        });
    }
    if std::thread::Builder::new()
        .name("change-device-id".into())
        .spawn(move || {
            let result = std::panic::catch_unwind(|| run(id)).unwrap_or("id_unconfirmed");
            finish(result);
        })
        .is_err()
    {
        finish("id_start_failed");
    }
}

#[tokio::main(flavor = "current_thread")]
async fn run(id: String) -> &'static str {
    tokio::time::timeout(std::time::Duration::from_secs(75), apply(id))
        .await
        .unwrap_or("id_unconfirmed")
}

async fn apply(id: String) -> &'static str {
    if !id.is_ascii() || !hbb_common::is_valid_custom_id(&id) {
        return "Invalid format";
    }
    let Ok(Some(old)) = crate::ipc::get_config_async("id", 1_000).await else {
        return "id_service_unavailable";
    };
    if old.is_empty() {
        return "id_service_unavailable";
    }
    if old == id {
        return "id_unchanged";
    }
    let result = crate::ui_interface::change_id_shared_(id.clone(), old).await;
    if !result.is_empty() {
        return result;
    }
    // The IPC send completes before the daemon processes its queue.
    for attempt in 0..5 {
        if attempt != 0 {
            tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        }
        if let Ok(Some(actual)) = crate::ipc::get_config_async("id", 1_000).await {
            if actual == id {
                return "id_saved";
            }
        }
    }
    "id_not_saved"
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn success_never_applies_to_another_request() {
        let mut change = Change {
            requested: "Desk01".to_owned(),
            result: None,
        };
        assert_eq!(change.status("Desk01"), " ");
        assert_eq!(change.status("Desk02"), "id_busy");
        change.result = Some("id_not_saved");
        assert_eq!(change.status("Desk01"), "id_not_saved");
        change.result = Some("id_saved");
        assert_eq!(change.status("Desk01"), "id_saved");
        assert_eq!(change.status("Desk02"), "id_unconfirmed");
    }
}
