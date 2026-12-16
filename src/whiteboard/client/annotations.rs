use super::{register_whiteboard, unregister_whiteboard, CustomEvent, TX_WHITEBOARD};
use crate::whiteboard::ink::{Drawing, MAX_BYTES};
use hbb_common::tokio::{self, sync::watch, time::sleep};
use std::time::Duration;

#[derive(Default)]
pub(crate) struct Annotations(Option<watch::Sender<String>>);

impl Annotations {
    pub(crate) fn update(&mut self, id: i32, value: String) {
        if value.len() > MAX_BYTES {
            return;
        }
        if let Some(tx) = &self.0 {
            tx.send_replace(value);
        } else if !value.is_empty() && value != "[]" {
            let (tx, rx) = watch::channel(value);
            self.0 = Some(tx);
            tokio::spawn(display(id, rx));
        }
    }

    pub(crate) fn close(&self) {
        if let Some(tx) = &self.0 {
            tx.send_replace(String::new());
        }
    }
}

struct Layer(String);

impl Drop for Layer {
    fn drop(&mut self) {
        let key = std::mem::take(&mut self.0);
        // The legacy whiteboard process may still hold its startup lock.
        std::thread::spawn(move || unregister_whiteboard(key));
    }
}

// Keep one pending snapshot per connection. IPC startup and a slow display
// must never block the connection's keyboard, video or permission messages.
async fn display(id: i32, mut rx: watch::Receiver<String>) {
    let mut layer = None;
    loop {
        let value = rx.borrow_and_update().clone();
        if value.is_empty() {
            layer = None;
        } else if let Some(drawing) = Drawing::decode(&value) {
            if !crate::platform::is_prelogin() {
                let layer = layer.get_or_insert_with(|| {
                    let key = format!("{}-ink-{}", id, uuid::Uuid::new_v4().simple());
                    register_whiteboard(key.clone());
                    Layer(key)
                });
                // Retry a first stroke until the overlay IPC process is ready.
                for _ in 0..120 {
                    if !matches!(rx.has_changed(), Ok(false)) {
                        break;
                    }
                    let sender = TX_WHITEBOARD.try_read().ok().and_then(|tx| tx.clone());
                    if let Some(tx) = sender {
                        if tx
                            .send((layer.0.clone(), CustomEvent::Ink(drawing)))
                            .is_err()
                        {
                            hbb_common::throttled_log!(
                                Duration::from_secs(30),
                                warn,
                                "Whiteboard IPC stopped"
                            );
                        }
                        break;
                    }
                    sleep(Duration::from_millis(100)).await;
                }
            }
        }
        if rx.changed().await.is_err() {
            break;
        }
        sleep(Duration::from_millis(80)).await;
    }
}
