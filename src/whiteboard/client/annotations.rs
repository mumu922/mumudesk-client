use super::{register_whiteboard, unregister_whiteboard, CustomEvent, TX_WHITEBOARD};
use crate::whiteboard::ink::{Drawing, MAX_BYTES};
use base::message_proto::{BackNotification, Message, Misc};
use hbb_common::tokio::{self, sync::watch, time::{sleep, Instant}};
use std::{sync::Arc, time::Duration};

#[derive(Default)]
pub(crate) struct Annotations(Option<watch::Sender<(u64, String)>>);

impl Annotations {
    pub(crate) fn update(&mut self, id: i32, revision: u64, value: String,
                         peer: &Option<crate::server::Sender>) {
        if value.len() > MAX_BYTES {
            return;
        }
        if let Some(tx) = &self.0 {
            tx.send_replace((revision, value));
        } else if !value.is_empty() && value != "[]" {
            let (tx, rx) = watch::channel((revision, value));
            self.0 = Some(tx);
            tokio::spawn(display(id, rx, peer.clone()));
        }
    }

    pub(crate) fn close(&self) {
        if let Some(tx) = &self.0 {
            tx.send_replace((0, String::new()));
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
async fn display(id: i32, mut rx: watch::Receiver<(u64, String)>, peer: Option<crate::server::Sender>) {
    let mut layer = None;
    // Keep a fixed cadence. Restarting a sleep after each draw accumulates
    // Windows timer rounding and can halve the refresh rate.
    let mut cadence = tokio::time::interval(Duration::from_micros(16_667));
    cadence.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    'updates: loop {
        if !rx.borrow().1.is_empty() {
            cadence.tick().await;
        }
        let (revision, value) = rx.borrow_and_update().clone();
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
                        let (receipt, mut presented) = watch::channel(false);
                        let event = if revision == 0 {
                            CustomEvent::Ink(drawing)
                        } else {
                            CustomEvent::TrackedInk { drawing, revision, presented: Some(receipt) }
                        };
                        if tx.send((layer.0.clone(), event)).is_err() {
                            hbb_common::throttled_log!(
                                Duration::from_secs(30),
                                warn,
                                "Whiteboard IPC stopped"
                            );
                        } else if revision != 0 {
                            if let Some(peer) = &peer {
                                let result = tokio::select! {
                                    changed = rx.changed() => {
                                        if changed.is_err() {
                                            return;
                                        }
                                        // Drop obsolete receipts, especially on permission loss.
                                        continue 'updates;
                                    },
                                    ready = tokio::time::timeout(Duration::from_secs(4),
                                        presented.changed()) => ready,
                                };
                                if matches!(result, Ok(Ok(()))) && *presented.borrow()
                                    && matches!(rx.has_changed(), Ok(false))
                                {
                                    let mut ack = BackNotification::new();
                                    ack.set_ink_presented(revision);
                                    let mut misc = Misc::new();
                                    misc.set_back_notification(ack);
                                    let mut msg = Message::new();
                                    msg.set_misc(misc);
                                    if peer.send((Instant::now(), Arc::new(msg))).is_err() {
                                        return;
                                    }
                                }
                            }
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
    }
}
