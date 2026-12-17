//! A pull-driven, read-only HDR preview. The original SDR desktop and input
//! route are independent of this window and survive any HDR failure.
use super::Data;
use base::message_proto::{hdr_frame::Status, HdrFrame, HdrPull, Message, Misc};
use hbb_common::tokio::sync::mpsc::UnboundedSender;
use std::{
    ffi::c_void,
    sync::{
        atomic::{AtomicU64, Ordering},
        mpsc::{sync_channel, Receiver, RecvTimeoutError, SyncSender},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};

extern "C" {
    fn mumudesk_hdr_create() -> *mut c_void;
    fn mumudesk_hdr_destroy(handle: *mut c_void);
    fn mumudesk_hdr_pump(handle: *mut c_void) -> i32;
    fn mumudesk_hdr_present(handle: *mut c_void, bytes: *const u8, len: usize, w: u32, h: u32) -> i32;
}

struct Window(*mut c_void);

impl Drop for Window {
    fn drop(&mut self) {
        unsafe { mumudesk_hdr_destroy(self.0) }
    }
}

pub(super) struct Preview {
    display: i32,
    tx: SyncSender<HdrFrame>,
    status: Arc<Mutex<&'static str>>,
}

impl Preview {
    pub(super) fn start(display: i32, sender: UnboundedSender<Data>) -> Option<Self> {
        let (tx, rx) = sync_channel(1);
        let status = Arc::new(Mutex::new("opening"));
        let report = status.clone();
        std::thread::Builder::new()
            .name("hdr-preview".into())
            .spawn(move || {
                let result = run(display, sender, rx, &report);
                *report.lock().unwrap() = result;
            })
            .ok()?;
        Some(Self { display, tx, status })
    }

    pub(super) fn status(&self) -> &'static str {
        *self.status.lock().unwrap()
    }

    pub(super) fn deliver(&self, frame: HdrFrame) {
        if frame.display == self.display && frame.scrgb.len() <= 8 * 1024 * 1024 {
            // The cap of one prevents a slow display from stalling the session.
            let _ = self.tx.try_send(frame);
        }
    }
}

fn decode(frame: &HdrFrame) -> Option<Vec<u8>> {
    if !(1..=1280).contains(&frame.width) || !(1..=720).contains(&frame.height) {
        return None;
    }
    let size = frame.width as usize * frame.height as usize * 8;
    let mut decoder = zstd::bulk::Decompressor::new().ok()?;
    decoder.window_log_max(23).ok()?;
    let bytes = decoder.decompress(&frame.scrgb, size).ok()?;
    (bytes.len() == size).then_some(bytes)
}

fn run(
    display: i32,
    sender: UnboundedSender<Data>,
    rx: Receiver<HdrFrame>,
    status: &Mutex<&'static str>,
) -> &'static str {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    let native = unsafe { mumudesk_hdr_create() };
    if native.is_null() {
        return "local";
    }
    let window = Window(native);
    let mut next = Instant::now();
    let mut opening = next;
    let mut pending = None;
    let mut presented = false;
    let mut refresh_still = false;
    let mut refreshed: Option<Instant> = None;
    let mut retries = 0;
    let mut hidden = false;
    let mut paused = None;
    let mut last: Option<(u32, u32, Vec<u8>)> = None;
    *status.lock().unwrap() = "waiting";
    loop {
        if sender.is_closed() {
            return "off";
        }
        let minimized = match unsafe { mumudesk_hdr_pump(window.0) } {
            0 => return "off",
            1 => false,
            2 => true,
            _ => return "local",
        };
        if minimized {
            paused.get_or_insert_with(Instant::now);
            hidden = true;
            *status.lock().unwrap() = "hidden";
        } else if paused.take().is_some_and(|t| t.elapsed() >= Duration::from_secs(1)) {
            // The host can discard its copy during a pause. An unchanged
            // desktop on resume no longer proves our pre-pause frame is current.
            opening = Instant::now();
            presented = false;
            pending = None;
            last = None;
            refresh_still = true;
            *status.lock().unwrap() = "waiting";
        }
        if !minimized && !presented && opening.elapsed() > Duration::from_secs(12) {
            return "timeout";
        }
        if pending.is_none() && !minimized && Instant::now() >= next {
            let id = NEXT.fetch_add(1, Ordering::Relaxed);
            let mut misc = Misc::new();
            misc.set_hdr_pull(HdrPull { id, display, refresh_still, ..Default::default() });
            let mut msg = Message::new();
            msg.set_misc(misc);
            if sender.send(Data::Message(msg)).is_err() {
                return "off";
            }
            pending = Some((id, Instant::now()));
        }
        if pending.is_some_and(|(_, sent)| sent.elapsed() >= Duration::from_secs(6)) {
            return "timeout";
        }
        let frame = match rx.recv_timeout(Duration::from_millis(16)) {
            Ok(frame) => frame,
            Err(RecvTimeoutError::Timeout) => continue,
            Err(RecvTimeoutError::Disconnected) => return "off",
        };
        let Some((id, sent)) = pending else { continue };
        if frame.id != id {
            continue;
        }
        pending = None;
        next = (sent + Duration::from_millis(100)).max(Instant::now() + Duration::from_millis(10));
        if frame.status.enum_value() == Ok(Status::Busy) {
            retries += 1;
            if retries > 3 {
                return "busy";
            }
            next = Instant::now() + Duration::from_millis(200);
            continue;
        }
        retries = 0;
        if refresh_still {
            refreshed = Some(Instant::now());
        }
        refresh_still = false;
        match frame.status.enum_value() {
            Ok(Status::Frame) => {
                let Some(pixels) = decode(&frame) else { return "invalid" };
                last = Some((frame.width, frame.height, pixels));
            }
            Ok(Status::Unchanged) if last.is_none() => {
                // DXGI may have already delivered the static desktop to SDR.
                // A recent preview can still be inside the host's cooldown.
                // Allow one more request before the opening timeout.
                refresh_still = refreshed.map_or(true, |t| t.elapsed() >= Duration::from_secs(6));
                *status.lock().unwrap() = "waiting";
                continue;
            }
            Ok(Status::Unchanged) if hidden => {}
            Ok(Status::Unchanged) => continue,
            _ => return "remote",
        }
        if minimized {
            continue;
        }
        // Show the latest confirmed frame again when restoring a static view.
        let Some((width, height, pixels)) = &last else { continue };
        match unsafe {
            mumudesk_hdr_present(window.0, pixels.as_ptr(), pixels.len(), *width, *height)
        } {
            1 => {
                presented = true;
                hidden = false;
                *status.lock().unwrap() = "live";
            }
            2 => {
                hidden = true;
                *status.lock().unwrap() = "hidden";
            }
            _ => return "local",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hdr_rejects_truncated_and_oversize_frames_and_keeps_highlights() {
        let pixels = [0, 0x40, 0, 0x3c, 0, 0x38, 0, 0x3c]; // 2.0, 1.0, 0.5, 1.0
        let mut frame = HdrFrame {
            width: 1, height: 1,
            scrgb: zstd::bulk::compress(&pixels, 1).unwrap().into(),
            ..Default::default()
        };
        assert_eq!(decode(&frame).unwrap(), pixels);
        frame.width = 2;
        assert!(decode(&frame).is_none());
        frame.width = 1281;
        assert!(decode(&frame).is_none());
    }
}
