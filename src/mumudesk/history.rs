mod store;

use hbb_common::{config::Config, rendezvous_proto::ConnType, tokio};
use std::{
    future::Future,
    path::PathBuf,
    time::{Duration, Instant},
};
use store::Record;

pub(crate) struct Session {
    since: Instant,
    path: PathBuf,
}

fn directory() -> PathBuf {
    Config::path("connection-history")
}

pub(crate) fn list() -> String {
    match store::read(&directory()).and_then(|items| Ok(serde_json::to_string(&items)?)) {
        Ok(value) => value,
        Err(error) => {
            hbb_common::throttled_log!(
                Duration::from_secs(30),
                warn,
                "Cannot read local session history: {}",
                error
            );
            String::new()
        }
    }
}

pub(crate) fn clear(key: &str) {
    if let Err(error) = store::clear(&directory(), key) {
        hbb_common::throttled_log!(
            Duration::from_secs(30),
            warn,
            "Cannot clear local session history: {}",
            error
        );
    }
}

impl Session {
    pub(crate) fn outgoing(
        interface: &impl crate::client::Interface,
    ) -> impl Future<Output = Option<Self>> {
        let record = {
            let login = interface.get_lch();
            let login = login.read().unwrap();
            let kind = match login.conn_type {
                ConnType::DEFAULT_CONN => "desktop",
                ConnType::FILE_TRANSFER => "file",
                ConnType::TERMINAL => "terminal",
                ConnType::VIEW_CAMERA => "camera",
                ConnType::RDP => "rdp",
                ConnType::PORT_FORWARD => "forward",
            };
            Record::new(login.get_id(), kind, false, login.direct)
        };
        Self::start(record)
    }

    pub(crate) fn incoming(
        client: &crate::ui_cm_interface::Client,
    ) -> impl Future<Output = Option<Self>> {
        let kind = if client.is_file_transfer {
            "file"
        } else if client.is_view_camera {
            "camera"
        } else if client.is_terminal {
            "terminal"
        } else if !client.port_forward.is_empty() {
            "forward"
        } else {
            "desktop"
        };
        Self::start(Record::new(&client.peer_id, kind, true, None))
    }

    async fn start(record: Record) -> Option<Self> {
        let since = Instant::now();
        let saved = tokio::task::spawn_blocking(move || record.save(&directory())).await;
        if let Ok(Ok(path)) = saved {
            Some(Self { since, path })
        } else {
            hbb_common::throttled_log!(
                Duration::from_secs(30),
                warn,
                "Cannot save local session history"
            );
            None
        }
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        let seconds = self.since.elapsed().as_secs();
        let path = self.path.clone();
        if let Ok(runtime) = tokio::runtime::Handle::try_current() {
            runtime.spawn_blocking(move || {
                if let Err(error) = store::finish(&path, seconds) {
                    hbb_common::throttled_log!(
                        Duration::from_secs(30),
                        warn,
                        "Cannot finish local session history: {}",
                        error
                    );
                }
            });
        }
    }
}
