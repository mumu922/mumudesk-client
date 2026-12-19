use super::connection::Sender;
use base::message_proto::{BackNotification, GamepadEvent, Message, Misc};
use hbb_common::{log, tokio::time::Instant};
use std::{
    sync::{
        atomic::{AtomicU16, AtomicU64, Ordering},
        mpsc::{self, RecvTimeoutError},
        Arc,
    },
    time::Duration,
};
use vigem_client::{Client, TargetId, XButtons, XGamepad, XTarget};

type Report = (u64, Instant, GamepadEvent);
const RELEASE_TIMEOUT: Duration = Duration::from_secs(4);

/// Keep driver waits off the thread responsible for key-up and mouse events.
/// Invalidation is out of band so a full queue cannot delay a release.
struct Worker {
    queue: mpsc::SyncSender<Report>,
    generation: Arc<AtomicU64>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.generation.fetch_add(1, Ordering::SeqCst);
    }
}

#[derive(Default)]
pub(super) struct Gamepad {
    worker: Option<Worker>,
    rejected: bool,
}

fn controller_state(report: &GamepadEvent) -> XGamepad {
    let axis = |v: i32| v.clamp(i16::MIN.into(), i16::MAX.into()) as i16;
    XGamepad {
        buttons: XButtons(report.buttons as u16 & 0xf3ff),
        left_trigger: report.left_trigger.min(255) as u8,
        right_trigger: report.right_trigger.min(255) as u8,
        thumb_lx: axis(report.thumb_lx),
        thumb_ly: axis(report.thumb_ly),
        thumb_rx: axis(report.thumb_rx),
        thumb_ry: axis(report.thumb_ry),
    }
}

fn attach() -> Result<XTarget, vigem_client::Error> {
    let mut pad = XTarget::new(Client::connect()?, TargetId::XBOX360_WIRED);
    pad.plugin()?;
    pad.wait_ready()?;
    Ok(pad)
}

fn notify(tx: &Sender, activation: u64, ready: bool) {
    let mut ack = BackNotification::new();
    ack.set_gamepad_ready(ready);
    feedback(tx, activation, ack);
}

fn feedback(tx: &Sender, activation: u64, mut ack: BackNotification) {
    ack.device_activation = activation;
    let mut misc = Misc::new();
    misc.set_back_notification(ack);
    let mut msg = Message::new();
    msg.set_misc(misc);
    if tx.send((Instant::now(), Arc::new(msg))).is_err() {
        log::trace!("Gamepad session ended before acknowledgement");
    }
}

// The driver cancels pending notifications on unplug. A new device always gets
// its own mailbox, so late output cannot reach a later activation.
struct Rumble {
    motors: Arc<AtomicU16>,
    sent: u16,
    last: Instant,
}

impl Rumble {
    fn listen(target: &mut XTarget) -> Option<Self> {
        let request = match target.request_notification() {
            Ok(request) => request,
            Err(err) => {
                log::trace!("Virtual gamepad feedback unavailable: {err}");
                return None;
            }
        };
        let motors = Arc::new(AtomicU16::new(0));
        let output = motors.clone();
        request.spawn_thread(move |_, data| {
            output.store(u16::from_be_bytes([data.large_motor, data.small_motor]), Ordering::Relaxed);
        });
        Some(Self { motors, sent: 0, last: Instant::now() })
    }

    fn flush(&mut self, tx: &Sender, activation: u64) {
        let motors = self.motors.load(Ordering::Relaxed);
        if self.last.elapsed() < Duration::from_millis(8)
            || (motors == self.sent && (motors == 0 || self.last.elapsed() < Duration::from_millis(500))) {
            return;
        }
        self.sent = motors;
        self.last = Instant::now();
        let mut ack = BackNotification::new();
        ack.set_gamepad_rumble(motors.into());
        feedback(tx, activation, ack);
    }
}

fn run(rx: mpsc::Receiver<Report>, generation: Arc<AtomicU64>, tx: Sender) {
    let mut target: Option<XTarget> = None;
    let mut rumble: Option<Rumble> = None;
    let mut current = 0;
    let mut activation = 0;
    let mut failed = false;
    let mut last = Instant::now();
    loop {
        let wait = if rumble.is_some() { 8 } else { 200 };
        let next = rx.recv_timeout(Duration::from_millis(wait));
        let active = generation.load(Ordering::SeqCst);
        if active != current {
            target = None;
            rumble = None;
            current = active;
            failed = false;
            activation = 0;
        }
        if let Some(output) = &mut rumble {
            output.flush(&tx, activation);
        }
        let (epoch, sent, report) = match next {
            Ok(packet) => packet,
            Err(RecvTimeoutError::Disconnected) => break,
            Err(RecvTimeoutError::Timeout) => {
                // Older clients only send changes. New clients renew held
                // reports, so a stalled session cannot keep a button pressed.
                if activation != 0 && target.is_some() && last.elapsed() > RELEASE_TIMEOUT {
                    target = None;
                    rumble = None;
                    failed = true;
                    notify(&tx, activation, false);
                }
                continue;
            }
        };
        if epoch != active || failed || !report.active {
            continue;
        }
        if activation != report.activation {
            target = None;
            rumble = None;
            activation = report.activation;
        }
        let starting = target.is_none();
        if starting {
            target = attach().ok();
        }
        if generation.load(Ordering::SeqCst) != current {
            target = None;
            continue;
        }
        let expired = activation != 0 && sent.elapsed() > RELEASE_TIMEOUT;
        if expired || !target.as_mut().is_some_and(|pad| pad.update(&controller_state(&report)).is_ok()) {
            target = None;
            rumble = None;
            failed = true;
            notify(&tx, activation, false);
        } else {
            last = Instant::now();
            if starting {
                notify(&tx, activation, true);
                if activation != 0 && crate::mumudesk::is_windows_client() {
                    rumble = target.as_mut().and_then(Rumble::listen);
                }
            }
        }
    }
}

impl Worker {
    fn start(tx: Sender) -> std::io::Result<Self> {
        let (queue, rx) = mpsc::sync_channel(64);
        let generation = Arc::new(AtomicU64::new(0));
        let shared = generation.clone();
        std::thread::Builder::new().name("virtual-gamepad".into())
            .spawn(move || run(rx, shared, tx))?;
        Ok(Self { queue, generation })
    }
}

impl Gamepad {
    pub(super) fn handle(&mut self, report: &GamepadEvent, tx: &Sender) {
        if !report.active {
            self.rejected = false;
            if let Some(worker) = &self.worker {
                let epoch = worker.generation.fetch_add(1, Ordering::SeqCst) + 1;
                // Wake immediately when idle. A busy worker checks the epoch first.
                let _ = worker.queue.try_send((epoch, Instant::now(), report.clone()));
            }
            return;
        }
        if self.rejected {
            return;
        }
        if self.worker.is_none() {
            match Worker::start(tx.clone()) {
                Ok(worker) => self.worker = Some(worker),
                Err(e) => {
                    log::warn!("Could not start virtual controller: {e}");
                    self.rejected = true;
                    notify(tx, report.activation, false);
                    return;
                }
            }
        }
        if let Some(worker) = &self.worker {
            let epoch = worker.generation.load(Ordering::SeqCst);
            if worker.queue.try_send((epoch, Instant::now(), report.clone())).is_err() {
                worker.generation.fetch_add(1, Ordering::SeqCst);
                self.rejected = true;
                notify(tx, report.activation, false);
            }
        }
    }
}

#[test]
fn mumudesk_gamepad_clamps_reports_and_reserved_buttons() {
    let state = controller_state(&GamepadEvent {
        buttons: u32::MAX, left_trigger: 512, right_trigger: 123,
        thumb_lx: i32::MIN, thumb_ry: i32::MAX, ..Default::default()
    });
    assert_eq!(state.buttons.raw, 0xf3ff);
    assert_eq!((state.left_trigger, state.right_trigger), (255, 123));
    assert_eq!((state.thumb_lx, state.thumb_ry), (i16::MIN, i16::MAX));
}
