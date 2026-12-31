// 24FPS (actually 23.976FPS) is what video professionals ages ago determined to be the
// slowest playback rate that still looks smooth enough to feel real.
// Our eyes can see a slight difference and even though 30FPS actually shows
// more information and is more realistic.
// 60FPS is commonly used in game, teamviewer 12 support this for video editing user.

// how to capture with mouse cursor:
// https://docs.microsoft.com/zh-cn/windows/win32/direct3ddxgi/desktop-dup-api?redirectedfrom=MSDN

// RECORD: The following Project has implemented audio capture, hardware codec and mouse cursor drawn.
// https://github.com/PHZ76/DesktopSharing

// dxgi memory leak issue
// https://stackoverflow.com/questions/47801238/memory-leak-in-creating-direct2d-device
// but per my test, it is more related to AcquireNextFrame,
// https://forums.developer.nvidia.com/t/dxgi-outputduplication-memory-leak-when-using-nv-but-not-amd-drivers/108582

// to-do:
// https://slhck.info/video/2017/03/01/rate-control.html

use super::{display_service::check_display_changed, service::ServiceTmpl, video_qos::VideoQoS, *};
#[cfg(target_os = "linux")]
use crate::common::SimpleCallOnReturn;
#[cfg(target_os = "linux")]
use crate::platform::linux::is_x11;
use crate::privacy_mode::{get_privacy_mode_conn_id, INVALID_PRIVACY_MODE_CONN_ID};
#[cfg(windows)]
use crate::{
    platform::windows::is_process_consent_running,
    privacy_mode::{is_current_privacy_mode_impl, PRIVACY_MODE_IMPL_WIN_MAG},
    ui_interface::is_installed,
};
use hbb_common::{
    anyhow::anyhow,
    config,
    tokio::sync::{
        mpsc::{unbounded_channel, UnboundedReceiver, UnboundedSender},
        Mutex as TokioMutex,
    },
};
#[cfg(feature = "hwcodec")]
use scrap::hwcodec::{HwRamEncoder, HwRamEncoderConfig};
#[cfg(feature = "vram")]
use scrap::vram::{VRamEncoder, VRamEncoderConfig};
#[cfg(not(windows))]
use scrap::Capturer;
use scrap::{
    aom::AomEncoderConfig,
    codec::{Encoder, EncoderCfg},
    record::{Recorder, RecorderContext},
    vpxcodec::{VpxEncoderConfig, VpxVideoCodecId},
    CodecFormat, Display, EncodeInput, TraitCapturer, TraitPixelBuffer,
};
#[cfg(windows)]
use std::io::ErrorKind::ConnectionReset;
#[cfg(windows)]
use std::sync::Once;
use std::{
    collections::HashSet,
    io::ErrorKind::WouldBlock,
    ops::{Deref, DerefMut},
    time::{self, Duration, Instant},
};

pub const OPTION_REFRESH: &'static str = "refresh";

mod static_refresh;

#[cfg(windows)]
const DXGI_RECOVERY_LIMIT: usize = 3;
#[cfg(windows)]
const DXGI_RECOVERY_WINDOW: Duration = Duration::from_secs(10);
#[cfg(windows)]
const DXGI_RECOVERY_FRAME_GRACE: Duration = Duration::from_secs(2);

#[cfg(windows)]
struct DxgiRecoveryState {
    attempts: usize,
    window_started: Option<Instant>,
    restart_pending: bool,
    fallback_pending: bool,
}

#[cfg(windows)]
impl DxgiRecoveryState {
    fn new() -> Self {
        Self {
            attempts: 0,
            window_started: None,
            restart_pending: false,
            fallback_pending: false,
        }
    }

    fn next_attempt(&mut self) -> Option<usize> {
        if self
            .window_started
            .map(|started| started.elapsed() > DXGI_RECOVERY_WINDOW)
            .unwrap_or(true)
        {
            self.attempts = 0;
            self.window_started = Some(Instant::now());
        }
        if self.attempts >= DXGI_RECOVERY_LIMIT {
            self.fallback_pending = true;
            return None;
        }
        self.attempts += 1;
        self.restart_pending = true;
        Some(self.attempts)
    }

    fn take_restart_pending(&mut self) -> bool {
        std::mem::take(&mut self.restart_pending)
    }

    fn take_fallback_pending(&mut self) -> bool {
        std::mem::take(&mut self.fallback_pending)
    }
}

type FrameFetchedNotifierSender = UnboundedSender<(i32, Option<Instant>)>;
type FrameFetchedNotifierReceiver = Arc<TokioMutex<UnboundedReceiver<(i32, Option<Instant>)>>>;

lazy_static::lazy_static! {
    static ref FRAME_FETCHED_NOTIFIERS: Mutex<HashMap<usize, (FrameFetchedNotifierSender, FrameFetchedNotifierReceiver)>> = Mutex::new(HashMap::default());

    // display_idx -> set of conn id.
    // Used to record which connections need to be notified when
    // 1. A new frame is received from a web client.
    //   Because web client does not send the display index in message `VideoReceived`.
    // 2. The client is closing.
    static ref DISPLAY_CONN_IDS: Arc<Mutex<HashMap<usize, HashSet<i32>>>> = Default::default();
    pub static ref VIDEO_QOS: Arc<Mutex<VideoQoS>> = Default::default();
    pub static ref IS_UAC_RUNNING: Arc<Mutex<bool>> = Default::default();
    pub static ref IS_FOREGROUND_WINDOW_ELEVATED: Arc<Mutex<bool>> = Default::default();
    static ref SCREENSHOTS: Mutex<HashMap<(VideoSource, usize), Screenshot>> = Default::default();
}

// Account for raw frames until their background PNG encoding has finished.
#[cfg(windows)]
static SCREENSHOT_PIXELS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(32 * 1024 * 1024);

struct ScreenshotRecipient {
    sid: String,
    tx: Sender,
    #[cfg(windows)]
    conn_id: i32,
    #[cfg(windows)]
    requested: Instant,
}

#[cfg(windows)]
impl ScreenshotRecipient {
    fn live(&self) -> bool {
        !self.tx.is_closed() && self.requested.elapsed() < Duration::from_secs(30)
    }

    fn reject(self) {
        let mut msg = Message::new();
        msg.set_screenshot_response(ScreenshotResponse {
            sid: self.sid,
            msg: "Screenshot unavailable, please retry.".into(),
            ..Default::default()
        });
        let _ = self.tx.send((hbb_common::tokio::time::Instant::now(), Arc::new(msg)));
    }

    fn deliver(self, service: &GenericService, response: &ScreenshotResponse) {
        if !self.live() {
            return;
        }
        if !service.is_subed(self.conn_id) {
            self.reject();
            return;
        }
        let mut msg = Message::new();
        let mut response = response.clone();
        response.sid = self.sid;
        msg.set_screenshot_response(response);
        // send_to looks the connection up under the subscription lock again.
        // Never send pixels through a cached sender after a display switch.
        service.send_to(msg, self.conn_id);
    }
}

struct Screenshot {
    recipients: Vec<ScreenshotRecipient>,
    restore_vram: bool,
}

impl Screenshot {
    fn enqueue(self, key: (VideoSource, usize)) {
        let mut pending = SCREENSHOTS.lock().unwrap();
        #[cfg(windows)]
        {
            pending.retain(|_, task| {
                task.recipients.retain(ScreenshotRecipient::live);
                !task.recipients.is_empty()
            });
            if let Some(task) = pending.get_mut(&key) {
                // A second request can arrive while switching away from VRAM.
                // Both callers should get the same next frame, each with its own ID.
                task.restore_vram |= self.restore_vram;
                for recipient in self.recipients {
                    if task.recipients.len() < 8 {
                        task.recipients.push(recipient);
                    } else {
                        recipient.reject();
                    }
                }
                return;
            }
            if pending.len() >= 32 {
                for recipient in self.recipients {
                    recipient.reject();
                }
                return;
            }
        }
        pending.insert(key, self);
    }
}

#[inline]
pub fn notify_video_frame_fetched(display_idx: usize, conn_id: i32, frame_tm: Option<Instant>) {
    if let Some(notifier) = FRAME_FETCHED_NOTIFIERS.lock().unwrap().get(&display_idx) {
        notifier.0.send((conn_id, frame_tm)).ok();
    }
}

#[inline]
pub fn notify_video_frame_fetched_by_conn_id(conn_id: i32, frame_tm: Option<Instant>) {
    let vec_display_idx: Vec<usize> = {
        let display_conn_ids = DISPLAY_CONN_IDS.lock().unwrap();
        display_conn_ids
            .iter()
            .filter_map(|(display_idx, conn_ids)| {
                if conn_ids.contains(&conn_id) {
                    Some(*display_idx)
                } else {
                    None
                }
            })
            .collect()
    };
    let notifiers = FRAME_FETCHED_NOTIFIERS.lock().unwrap();
    for display_idx in vec_display_idx {
        if let Some(notifier) = notifiers.get(&display_idx) {
            notifier.0.send((conn_id, frame_tm)).ok();
        }
    }
}

struct VideoFrameController {
    display_idx: usize,
    cur: Instant,
    send_conn_ids: HashSet<i32>,
}

impl VideoFrameController {
    fn new(display_idx: usize) -> Self {
        Self {
            display_idx,
            cur: Instant::now(),
            send_conn_ids: HashSet::new(),
        }
    }

    fn reset(&mut self) {
        self.send_conn_ids.clear();
    }

    fn set_send(&mut self, tm: Instant, conn_ids: HashSet<i32>) {
        if !conn_ids.is_empty() {
            self.cur = tm;
            self.send_conn_ids = conn_ids;
            DISPLAY_CONN_IDS
                .lock()
                .unwrap()
                .insert(self.display_idx, self.send_conn_ids.clone());
        }
    }

    fn try_wait_next(&mut self, fetched_conn_ids: &mut HashSet<i32>) -> bool {
        if self.send_conn_ids.is_empty() {
            return true;
        }
        let receiver = {
            match FRAME_FETCHED_NOTIFIERS
                .lock()
                .unwrap()
                .get(&self.display_idx)
            {
                Some(notifier) => notifier.1.clone(),
                None => {
                    return false;
                }
            }
        };
        let Ok(mut receiver_guard) = receiver.try_lock() else {
            return false;
        };
        let mut received = false;
        while let Ok((id, instant)) = receiver_guard.try_recv() {
            received = true;
                if let Some(tm) = instant {
                    log::trace!("Channel recv latency: {}", tm.elapsed().as_secs_f32());
                }
                fetched_conn_ids.insert(id);
        }
        received
    }
}

/// Keeps capture deadlines independent from the coarse Windows scheduler. The multimedia timer
/// request is process-wide, so each video worker releases its own matching request on shutdown.
struct FramePacer {
    deadline: Instant,
    period: Option<Duration>,
    last_report: Instant,
    waited: Duration,
    frames: u64,
}

fn target_fps_for_refresh(requested: i32, refresh_hz: u32) -> i32 {
    let cap = match refresh_hz {
        0 | 1 => 60,
        hz => hz.min(144) as i32,
    };
    requested.max(1).min(cap)
}

fn target_fps_for_cap(requested: i32, max_fps: i32) -> i32 {
    requested.max(1).min(max_fps.max(1))
}

impl FramePacer {
    fn new() -> Self {
        Self {
            deadline: Instant::now(),
            period: None,
            last_report: Instant::now(),
            waited: Duration::ZERO,
            frames: 0,
        }
    }

    fn wait(&mut self, frame_period: Duration) {
        let now = Instant::now();
        if frame_period.is_zero() {
            return;
        }
        if self.period != Some(frame_period) {
            self.period = Some(frame_period);
            self.deadline = now;
            hbb_common::throttled_log!(
                Duration::from_secs(1),
                info,
                "video frame pacing period changed period_ms={:.3}",
                frame_period.as_secs_f32() * 1000.0
            );
        }
        let wait_started = now;
        loop {
            let remaining = self.deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            if remaining > Duration::from_millis(2) {
                std::thread::sleep(remaining - Duration::from_millis(1));
            } else {
                std::thread::sleep(remaining);
            }
        }
        // Keep the schedule anchored to the previous deadline. If capture or encoding
        // overran one or more slots, skip those expired slots instead of appending a
        // complete period to the end of the work and slowly drifting below target FPS.
        self.deadline = next_frame_deadline(self.deadline, Instant::now(), frame_period);
        self.waited += wait_started.elapsed();
        self.frames += 1;
        if self.last_report.elapsed() >= Duration::from_secs(1) {
            log::info!(
                "video frame pacing active frames={} wait_ms={} period_ms={:.3}",
                self.frames,
                self.waited.as_secs_f32() * 1000.0,
                frame_period.as_secs_f32() * 1000.0
            );
            self.last_report = Instant::now();
            self.waited = Duration::ZERO;
            self.frames = 0;
        }
    }

    fn capture_budget(&self) -> Duration {
        self.deadline.saturating_duration_since(Instant::now())
    }
}

fn next_frame_deadline(deadline: Instant, now: Instant, period: Duration) -> Instant {
    if period.is_zero() || deadline > now {
        return deadline;
    }
    let elapsed = now.duration_since(deadline);
    let slots = elapsed.as_nanos() / period.as_nanos() + 1;
    deadline + period.saturating_mul(slots.min(u32::MAX as u128) as u32)
}

#[cfg(windows)]
struct TimerResolutionGuard {
    active: bool,
}

#[cfg(windows)]
impl TimerResolutionGuard {
    fn new() -> Self {
        #[link(name = "winmm")]
        unsafe extern "system" {
            fn timeBeginPeriod(period: u32) -> u32;
        }
        let result = unsafe { timeBeginPeriod(1) };
        let active = result == 0;
        if !active {
            log::warn!("video frame pacing timeBeginPeriod(1) failed result={result}; using scheduler fallback");
        } else {
            log::info!("video frame pacing timeBeginPeriod(1) result={result}");
        }
        Self { active }
    }
}

#[cfg(windows)]
impl Drop for TimerResolutionGuard {
    fn drop(&mut self) {
        #[link(name = "winmm")]
        unsafe extern "system" {
            fn timeEndPeriod(period: u32) -> u32;
        }
        if self.active {
            let result = unsafe { timeEndPeriod(1) };
            log::info!("video frame pacing timeEndPeriod(1) result={result}");
        }
    }
}

#[derive(Clone, Copy, Debug, Hash, PartialEq, Eq)]
pub enum VideoSource {
    Monitor,
    Camera,
}

impl VideoSource {
    pub fn service_name_prefix(&self) -> &'static str {
        match self {
            VideoSource::Monitor => "monitor",
            VideoSource::Camera => "camera",
        }
    }

    pub fn is_monitor(&self) -> bool {
        matches!(self, VideoSource::Monitor)
    }

    pub fn is_camera(&self) -> bool {
        matches!(self, VideoSource::Camera)
    }
}

#[derive(Clone)]
pub struct VideoService {
    sp: GenericService,
    idx: usize,
    source: VideoSource,
    #[cfg(windows)]
    dxgi_recovery_state: Arc<Mutex<DxgiRecoveryState>>,
}

impl Deref for VideoService {
    type Target = ServiceTmpl<ConnInner>;

    fn deref(&self) -> &Self::Target {
        &self.sp
    }
}

impl DerefMut for VideoService {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.sp
    }
}

pub fn get_service_name(source: VideoSource, idx: usize) -> String {
    format!("{}{}", source.service_name_prefix(), idx)
}

pub fn new(source: VideoSource, idx: usize) -> GenericService {
    let _ = FRAME_FETCHED_NOTIFIERS
        .lock()
        .unwrap()
        .entry(idx)
        .or_insert_with(|| {
            let (tx, rx) = unbounded_channel();
            (tx, Arc::new(TokioMutex::new(rx)))
        });
    let vs = VideoService {
        sp: GenericService::new(get_service_name(source, idx), true),
        idx,
        source,
        #[cfg(windows)]
        dxgi_recovery_state: Arc::new(Mutex::new(DxgiRecoveryState::new())),
    };
    GenericService::run(&vs, run);
    vs.sp
}

// Capturer object is expensive, avoiding to create it frequently.
fn create_capturer(
    privacy_mode_id: i32,
    display: Display,
    _current: usize,
    _portable_service_running: bool,
) -> ResultType<Box<dyn TraitCapturer>> {
    #[cfg(not(windows))]
    let c: Option<Box<dyn TraitCapturer>> = None;
    #[cfg(windows)]
    let mut c: Option<Box<dyn TraitCapturer>> = None;
    if privacy_mode_id > 0 {
        #[cfg(windows)]
        {
            // Windows Mode 1 can cover every local monitor with overlay windows,
            // but the legacy magnifier capture backend is still single-monitor
            // constrained. Keep display-switch gating aligned with that backend
            // limit, not just the overlay coverage.
            if let Some(c1) = crate::privacy_mode::win_mag::create_capturer(
                privacy_mode_id,
                display.origin(),
                display.width(),
                display.height(),
            )? {
                c = Some(Box::new(c1));
            }
        }
    }

    match c {
        Some(c1) => return Ok(c1),
        None => {
            #[cfg(windows)]
            {
                log::debug!("Create capturer dxgi|gdi");
                return crate::portable_service::client::create_capturer(
                    _current,
                    display,
                    _portable_service_running,
                );
            }
            #[cfg(not(windows))]
            {
                log::debug!("Create capturer from scrap");
                return Ok(Box::new(
                    Capturer::new(display).with_context(|| "Failed to create capturer")?,
                ));
            }
        }
    };
}

// This function works on privacy mode. Windows only for now.
pub fn test_create_capturer(
    privacy_mode_id: i32,
    display_idx: usize,
    timeout_millis: u64,
) -> String {
    let test_begin = Instant::now();
    loop {
        let err = match Display::all() {
            Ok(mut displays) => {
                if displays.len() <= display_idx {
                    anyhow!(
                        "Failed to get display {}, the displays' count is {}",
                        display_idx,
                        displays.len()
                    )
                } else {
                    let display = displays.remove(display_idx);
                    match create_capturer(privacy_mode_id, display, display_idx, false) {
                        Ok(_) => return "".to_owned(),
                        Err(e) => e,
                    }
                }
            }
            Err(e) => e.into(),
        };
        if test_begin.elapsed().as_millis() >= timeout_millis as _ {
            return err.to_string();
        }
        std::thread::sleep(Duration::from_millis(300));
    }
}

// Note: This function is extremely expensive, do not call it frequently.
#[cfg(windows)]
fn check_uac_switch(privacy_mode_id: i32, capturer_privacy_mode_id: i32) -> ResultType<()> {
    if capturer_privacy_mode_id != INVALID_PRIVACY_MODE_CONN_ID
        && is_current_privacy_mode_impl(PRIVACY_MODE_IMPL_WIN_MAG)
    {
        if !is_installed() {
            if privacy_mode_id != capturer_privacy_mode_id {
                if !is_process_consent_running()? {
                    bail!("consent.exe is not running");
                }
            }
            if is_process_consent_running()? {
                bail!("consent.exe is running");
            }
        }
    }
    Ok(())
}

pub(super) struct CapturerInfo {
    pub origin: (i32, i32),
    pub width: usize,
    pub height: usize,
    pub ndisplay: usize,
    pub current: usize,
    pub privacy_mode_id: i32,
    pub _capturer_privacy_mode_id: i32,
    #[cfg(windows)]
    pub refresh_hz: u32,
    pub capturer: Box<dyn TraitCapturer>,
}

impl Deref for CapturerInfo {
    type Target = Box<dyn TraitCapturer>;

    fn deref(&self) -> &Self::Target {
        &self.capturer
    }
}

impl DerefMut for CapturerInfo {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.capturer
    }
}

fn get_capturer_monitor(
    current: usize,
    portable_service_running: bool,
) -> ResultType<CapturerInfo> {
    #[cfg(target_os = "linux")]
    {
        if !is_x11() {
            return super::wayland::get_capturer_for_display(current);
        }
    }

    let mut displays = Display::all()?;
    let ndisplay = displays.len();
    if ndisplay <= current {
        bail!(
            "Failed to get display {}, displays len: {}",
            current,
            ndisplay
        );
    }

    let display = displays.remove(current);

    #[cfg(target_os = "linux")]
    if let Display::X11(inner) = &display {
        if let Err(err) = inner.get_shm_status() {
            log::warn!(
                "MIT-SHM extension not working properly on select X11 server: {:?}",
                err
            );
        }
    }

    let (origin, width, height) = (display.origin(), display.width(), display.height());
    let name = display.name();
    log::debug!(
        "#displays={}, current={}, origin: {:?}, width={}, height={}, cpus={}/{}, name:{}",
        ndisplay,
        current,
        &origin,
        width,
        height,
        num_cpus::get_physical(),
        num_cpus::get(),
        &name,
    );

    let privacy_mode_id = get_privacy_mode_conn_id().unwrap_or(INVALID_PRIVACY_MODE_CONN_ID);
    #[cfg(not(windows))]
    let capturer_privacy_mode_id = privacy_mode_id;
    #[cfg(windows)]
    let mut capturer_privacy_mode_id = privacy_mode_id;
    #[cfg(windows)]
    {
        if capturer_privacy_mode_id != INVALID_PRIVACY_MODE_CONN_ID
            && is_current_privacy_mode_impl(PRIVACY_MODE_IMPL_WIN_MAG)
        {
            if !is_installed() {
                if is_process_consent_running()? {
                    capturer_privacy_mode_id = INVALID_PRIVACY_MODE_CONN_ID;
                }
            }
        }
    }
    log::debug!(
        "Try create capturer with capturer privacy mode id {}",
        capturer_privacy_mode_id,
    );

    if privacy_mode_id != INVALID_PRIVACY_MODE_CONN_ID {
        if privacy_mode_id != capturer_privacy_mode_id {
            log::info!("In privacy mode, but show UAC prompt window for now");
        } else {
            log::info!("In privacy mode, the peer side cannot watch the screen");
        }
    }
    let capturer = create_capturer(
        capturer_privacy_mode_id,
        display,
        current,
        portable_service_running,
    )?;
    #[cfg(windows)]
    let refresh_hz = crate::platform::current_refresh_rate(&name);
    Ok(CapturerInfo {
        origin,
        width,
        height,
        ndisplay,
        current,
        privacy_mode_id,
        _capturer_privacy_mode_id: capturer_privacy_mode_id,
        #[cfg(windows)]
        refresh_hz,
        capturer,
    })
}

fn get_capturer_camera(current: usize) -> ResultType<CapturerInfo> {
    let cameras = camera::Cameras::get_sync_cameras();
    let ncamera = cameras.len();
    if ncamera <= current {
        bail!("Failed to get camera {}, cameras len: {}", current, ncamera,);
    }
    let Some(camera) = cameras.get(current) else {
        bail!(
            "Camera of index {} doesn't exist or platform not supported",
            current
        );
    };
    let capturer = camera::Cameras::get_capturer(current)?;
    let (width, height) = (camera.width as usize, camera.height as usize);
    let origin = (camera.x as i32, camera.y as i32);
    let name = &camera.name;
    let privacy_mode_id = get_privacy_mode_conn_id().unwrap_or(INVALID_PRIVACY_MODE_CONN_ID);
    let _capturer_privacy_mode_id = privacy_mode_id;
    log::debug!(
        "#cameras={}, current={}, origin: {:?}, width={}, height={}, cpus={}/{}, name:{}",
        ncamera,
        current,
        &origin,
        width,
        height,
        num_cpus::get_physical(),
        num_cpus::get(),
        name,
    );
    return Ok(CapturerInfo {
        origin,
        width,
        height,
        ndisplay: ncamera,
        current,
        privacy_mode_id,
        _capturer_privacy_mode_id: privacy_mode_id,
        #[cfg(windows)]
        refresh_hz: 0,
        capturer,
    });
}
fn get_capturer(
    source: VideoSource,
    current: usize,
    portable_service_running: bool,
) -> ResultType<CapturerInfo> {
    match source {
        VideoSource::Monitor => get_capturer_monitor(current, portable_service_running),
        VideoSource::Camera => get_capturer_camera(current),
    }
}

fn run(vs: VideoService) -> ResultType<()> {
    let mut _raii = Raii::new(vs.idx, vs.sp.name());
    #[cfg(windows)]
    let _timer_resolution = TimerResolutionGuard::new();
    // Wayland only support one video capturer for now. It is ok to call ensure_inited() here.
    //
    // ensure_inited() is needed because clear() may be called.
    // to-do: wayland ensure_inited should pass current display index.
    // But for now, we do not support multi-screen capture on wayland.
    #[cfg(target_os = "linux")]
    super::wayland::ensure_inited()?;
    #[cfg(target_os = "linux")]
    let _wayland_call_on_ret = {
        // Increment active display count when starting
        let _display_count = super::wayland::increment_active_display_count();

        SimpleCallOnReturn {
            b: true,
            f: Box::new(|| {
                // Decrement active display count and only clear if this was the last display
                let remaining_count = super::wayland::decrement_active_display_count();
                if remaining_count == 0 {
                    super::wayland::clear();
                }
            }),
        }
    };

    #[cfg(windows)]
    let last_portable_service_running = crate::portable_service::client::running();
    #[cfg(not(windows))]
    let last_portable_service_running = false;

    let display_idx = vs.idx;
    #[cfg(windows)]
    let dxgi_recovery_state = vs.dxgi_recovery_state.clone();
    let sp = vs.sp;
    #[cfg(windows)]
    if crate::platform::windows::desktop_changed()
        && !crate::platform::windows::try_change_desktop()
    {
        bail!("active Windows desktop is not available for capture yet");
    }
    let mut c = get_capturer(vs.source, display_idx, last_portable_service_running)?;
    #[cfg(windows)]
    // ACCESS_LOST marks the next successful capturer creation as a recovery. This timestamp is
    // consumed once and temporarily holds off the normal WouldBlock-to-GDI fallback, giving the
    // replacement DXGI capturer time to produce its first frame. Normal startup is unaffected.
    let dxgi_recovery_started = dxgi_recovery_state
        .lock()
        .unwrap()
        .take_restart_pending()
        .then(Instant::now);
    #[cfg(windows)]
    if dxgi_recovery_state.lock().unwrap().take_fallback_pending() {
        c.set_gdi();
        log::info!("dxgi recovery exhausted, fall back to gdi");
    }
    #[cfg(windows)]
    if !scrap::codec::enable_directx_capture() && !c.is_gdi() {
        log::info!("disable dxgi with option, fall back to gdi");
        c.set_gdi();
    }
    let mut video_qos = VIDEO_QOS.lock().unwrap();
    let quality = video_qos.ratio();
    let record_incoming = config::option2bool(
        "allow-auto-record-incoming",
        &Config::get_option("allow-auto-record-incoming"),
    );
    let client_record = video_qos.record();
    #[cfg(windows)]
    let gray_owner = if vs.source.is_monitor() {
        video_qos.grayscale_owner(display_idx)
    } else {
        None
    };
    let requested_fps = video_qos.fps() as i32;
    #[cfg(windows)]
    let target_fps = if vs.source.is_monitor() {
        let target = target_fps_for_refresh(requested_fps, c.refresh_hz);
        log::info!("video display refresh display={display_idx} reported_hz={} requested_fps={requested_fps} target_fps={target}", c.refresh_hz);
        target
    } else {
        requested_fps
    };
    #[cfg(not(windows))]
    let target_fps = requested_fps;
    drop(video_qos);
    // Keep the original luminance plane and discard chroma before encoding.
    // As for screenshots, use RAM input while this display needs CPU pixels.
    #[cfg(all(windows, feature = "vram"))]
    if gray_owner.is_some() {
        VRamEncoder::set_not_use(sp.name(), true);
    }
    let (mut encoder, encoder_cfg, codec_format, use_i444, recorder) = match setup_encoder(
        &c,
        sp.name(),
        quality,
        client_record,
        record_incoming,
        last_portable_service_running,
        vs.source,
        display_idx,
        target_fps,
    ) {
        Ok(result) => result,
        Err(err) => {
            log::error!("Failed to create encoder: {err:?}, fallback to VP9");
            Encoder::set_fallback(&EncoderCfg::VPX(VpxEncoderConfig {
                width: c.width as _,
                height: c.height as _,
                quality,
                codec: VpxVideoCodecId::VP9,
                keyframe_interval: None,
            }));
            setup_encoder(
                &c,
                sp.name(),
                quality,
                client_record,
                record_incoming,
                last_portable_service_running,
                vs.source,
                display_idx,
                target_fps,
            )?
        }
    };
    #[cfg(feature = "vram")]
    c.set_output_texture(encoder.input_texture());
    #[cfg(target_os = "android")]
    if vs.source.is_monitor() {
        if let Err(e) = check_change_scale(encoder.is_hardware()) {
            try_broadcast_display_changed(&sp, display_idx, &c, true).ok();
            bail!(e);
        }
    }
    VIDEO_QOS.lock().unwrap().store_bitrate(encoder.bitrate());
    let mut rate = EncoderRate {
        fps: target_fps,
        ratio: quality,
        cap_kbps: None,
        retry_after: None,
    };
    VIDEO_QOS
        .lock()
        .unwrap()
        .set_support_changing_quality(&sp.name(), encoder.support_changing_quality());
    log::info!("initial quality: {quality:?}");
    let capture_width = c.width;
    let capture_height = c.height;
    log::info!(
        "video encoder ready: source={:?} display={} codec={:?} hardware={} bitrate={} size={}x{}",
        vs.source,
        display_idx,
        codec_format,
        encoder.is_hardware(),
        encoder.bitrate(),
        capture_width,
        capture_height
    );

    if sp.is_option_true(OPTION_REFRESH) {
        sp.set_option_bool(OPTION_REFRESH, false);
    }

    let mut frame_controller = VideoFrameController::new(display_idx);

    let start = time::Instant::now();
    let mut last_check_displays = time::Instant::now();
    #[cfg(windows)]
    let mut try_gdi = 1;
    #[cfg(windows)]
    log::info!("gdi: {}", c.is_gdi());
    #[cfg(windows)]
    start_uac_elevation_check();

    #[cfg(target_os = "linux")]
    let mut would_block_count = 0u32;
    let mut yuv = Vec::new();
    let mut mid_data = Vec::new();
    let mut repeat_encode_counter = 0;
    let repeat_encode_max = 10;
    let mut encode_fail_counter = 0;
    let mut first_frame = true;
    let mut capture_warmed_up = false;
    // Set once the encoder emits its first packet; until then it may legitimately return nothing.
    let mut encoder_warmed_up = false;
    let mut static_refresh = static_refresh::StaticRefresh::new(
        vs.source,
        codec_format,
        &encoder_cfg,
        &sp,
        &recorder,
        display_idx,
        capture_width,
        capture_height,
    );
    let (mut second_instant, mut send_counter) = (Instant::now(), 0);
    #[cfg(windows)]
    let capture_backend = if c.is_gdi() { "gdi" } else { "dxgi" };
    #[cfg(not(windows))]
    let capture_backend = "native";
    log::info!(
        "video capture ready source={:?} display={display_idx} size={}x{} capturer={} codec={codec_format:?} hardware={} target_fps={} subscribers={}",
        vs.source,
        capture_width,
        capture_height,
        capture_backend,
        encoder.is_hardware(),
        target_fps,
        sp.has_subscribes(),
    );
    let mut frame_pacer = FramePacer::new();
    let mut pipeline_samples = 0u64;
    let mut pipeline_ms = 0u64;
    let mut diagnostic_window = Instant::now();
    let mut capture_calls = 0u64;
    let mut capture_ok = 0u64;
    let mut capture_would_block = 0u64;
    let mut encode_ok = 0u64;
    let mut encode_bytes = 0u64;
    let mut send_frames = 0u64;
    let mut send_connections = 0u64;
    let mut capture_ms = 0.0f64;
    let mut fetch_wait_ms = 0.0f64;
    let mut encode_ms = 0.0f64;
    let mut dispatch_ms = 0.0f64;

    while sp.ok() {
        #[cfg(windows)]
        if vs.source.is_monitor()
            && VIDEO_QOS.lock().unwrap().grayscale_owner(display_idx) != gray_owner
        {
            bail!("SWITCH");
        }
        #[cfg(windows)]
        check_uac_switch(c.privacy_mode_id, c._capturer_privacy_mode_id)?;
        let max_fps = super::video_qos::MAX_FPS as i32;
        #[cfg(windows)]
        let max_fps = if vs.source.is_monitor() {
            target_fps_for_refresh(max_fps, c.refresh_hz)
        } else {
            max_fps
        };
        let (target_fps, spf) = check_qos(
            &VIDEO_QOS,
            &mut encoder,
            &mut rate,
            client_record,
            &mut send_counter,
            &mut second_instant,
            &sp.name(),
            max_fps,
        )?;
        // On macOS, a refresh here would destroy a hardware encoder that has been fed a frame but
        // not yet produced its first packet, restarting the warm-up forever. Defer until it has;
        // one that never does is still switched away from by max_fail_times in handle_one_frame.
        if sp.is_option_true(OPTION_REFRESH)
            && refresh_allowed(first_frame, encoder_warmed_up, encoder.latency_free())
        {
            if vs.source.is_monitor() {
                let _ = try_broadcast_display_changed(&sp, display_idx, &c, true);
            }
            log::info!("switch to refresh");
            bail!("SWITCH");
        }
        if codec_format != Encoder::negotiated_codec() {
            log::info!(
                "switch due to codec changed, {:?} -> {:?}",
                codec_format,
                Encoder::negotiated_codec()
            );
            bail!("SWITCH");
        }
        #[cfg(windows)]
        if last_portable_service_running != crate::portable_service::client::running() {
            log::info!("switch due to portable service running changed");
            bail!("SWITCH");
        }
        if Encoder::use_i444(&encoder_cfg) != use_i444 {
            log::info!("switch due to i444 changed");
            bail!("SWITCH");
        }
        #[cfg(all(windows, feature = "vram"))]
        if c.is_gdi() && encoder.input_texture() {
            log::info!("changed to gdi when using vram");
            VRamEncoder::set_fallback_gdi(sp.name(), true);
            bail!("SWITCH");
        }
        if vs.source.is_monitor() {
            check_privacy_mode_changed(&sp, display_idx, &c)?;
        }
        #[cfg(windows)]
        {
            if crate::platform::windows::desktop_changed()
                && !crate::portable_service::client::running()
            {
                // UAC switches to a separate input desktop. Rebind this worker before
                // recreating DXGI so the next service iteration captures the secure desktop
                // instead of keeping a stale duplication object that produces a frozen frame.
                if crate::platform::windows::try_change_desktop() {
                    log::info!("video capture rebound to the active Windows desktop");
                }
                bail!("Desktop changed");
            }
        }
        // Pace before capture so the capture call receives only the time left in
        // this frame slot. Work done by capture/convert/encode/send therefore
        // consumes the slot instead of being followed by another full-period
        // sleep.
        frame_pacer.wait(spf);
        let now = time::Instant::now();
        if vs.source.is_monitor() && last_check_displays.elapsed().as_millis() > 1000 {
            last_check_displays = now;
            // This check may be redundant, but it is better to be safe.
            // The previous check in `sp.is_option_true(OPTION_REFRESH)` block may be enough.
            try_broadcast_display_changed(&sp, display_idx, &c, false)?;
            #[cfg(windows)]
            if let Some(mode) = display_service::get_display_info(display_idx) {
                if c.refresh_hz != mode.refresh_hz {
                    c.refresh_hz = mode.refresh_hz;
                    log::info!("video display mode change display={display_idx} reported_hz={}", c.refresh_hz);
                }
            }
        }

        frame_controller.reset();

        let time = now - start;
        let ms = (time.as_secs() * 1000 + time.subsec_millis() as u64) as i64;
        #[cfg(windows)]
        let hdr_requests = if vs.source.is_monitor() {
            VIDEO_QOS.lock().unwrap().take_hdr(display_idx)
        } else {
            Vec::new()
        };
        #[cfg(windows)]
        let hdr_viewer = match hdr_requests.as_slice() {
            [(viewer, _)] if gray_owner.is_none() => Some(*viewer),
            _ => None,
        };
        #[cfg(windows)]
        if !hdr_requests.is_empty() && gray_owner.is_none() {
            if let Some(slot) = c.hdr_snapshot() {
                slot.frame = None;
                slot.subscriber = hdr_viewer;
                slot.requested = true;
            }
        }
        let pipeline_started = Instant::now();
        capture_calls += 1;
        let captured = c.frame(frame_pacer.capture_budget());
        capture_ms += pipeline_started.elapsed().as_secs_f64() * 1000.0;
        let res = match captured {
            Ok(frame) => {
                repeat_encode_counter = 0;
                if frame.valid() {
                    capture_ok += 1;
                    if !capture_warmed_up {
                        capture_warmed_up = true;
                        log::info!(
                            "video capture first frame: source={:?} display={} size={}x{}",
                            vs.source,
                            display_idx,
                            capture_width,
                            capture_height
                        );
                    }
                    let screenshot_key = (vs.source, display_idx);
                    let screenshot = SCREENSHOTS.lock().unwrap().remove(&screenshot_key);
                    if let Some(mut screenshot) = screenshot {
                        let restore_vram = screenshot.restore_vram;
                        #[cfg(windows)]
                        let reservation = match &frame {
                            scrap::Frame::PixelBuffer(f) => reserve_screenshot(f.width(), f.height()),
                            scrap::Frame::Texture(_) => None,
                        };
                        let (msg, w, h, data) = match &frame {
                            #[cfg(windows)]
                            scrap::Frame::PixelBuffer(_) if reservation.is_none() => {
                                ("Screenshot too large or busy".into(), 0, 0, Vec::new())
                            }
                            scrap::Frame::PixelBuffer(f) => match get_rgba_from_pixelbuf(f) {
                                Ok(rgba) => ("".to_owned(), f.width(), f.height(), rgba),
                                Err(e) => {
                                    let serr = e.to_string();
                                    log::error!(
                                        "Failed to convert the pix format into rgba, {}",
                                        &serr
                                    );
                                    (format!("Convert pixfmt: {}", serr), 0, 0, vec![])
                                }
                            },
                            scrap::Frame::Texture(_) => {
                                if restore_vram {
                                    // Already set one time, just ignore to break infinite loop.
                                    // Though it's unreachable, this branch is kept to avoid infinite loop.
                                    (
                                        "Please change codec and try again.".to_owned(),
                                        0,
                                        0,
                                        vec![],
                                    )
                                } else {
                                    #[cfg(all(windows, feature = "vram"))]
                                    VRamEncoder::set_not_use(sp.name(), true);
                                    screenshot.restore_vram = true;
                                    screenshot.enqueue(screenshot_key);
                                    _raii.try_vram = false;
                                    bail!("SWITCH");
                                }
                            }
                        };
                        #[cfg(windows)]
                        let service = sp.clone();
                        std::thread::spawn(move || {
                            #[cfg(windows)]
                            let _pixels = reservation;
                            handle_screenshot(
                                screenshot,
                                msg,
                                w,
                                h,
                                data,
                                #[cfg(windows)]
                                service,
                            );
                        });
                        if restore_vram {
                            bail!("SWITCH");
                        }
                    }

                    #[cfg(windows)]
                    let frame = if gray_owner.is_some() {
                        let scrap::Frame::PixelBuffer(pixels) = &frame else {
                            bail!("Grayscale needs a pixel buffer");
                        };
                        let format = encoder.yuvfmt();
                        let uv = format.u;
                        scrap::convert_to_yuv(pixels, format, &mut yuv, &mut mid_data)?;
                        if !neutralize_chroma(&mut yuv, uv) {
                            bail!("Missing chroma plane");
                        }
                        EncodeInput::YUV(&yuv)
                    } else {
                        frame.to(encoder.yuvfmt(), &mut yuv, &mut mid_data)?
                    };
                    #[cfg(not(windows))]
                    let frame = frame.to(encoder.yuvfmt(), &mut yuv, &mut mid_data)?;
                    static_refresh.on_frame(&frame);
                    let result = handle_one_frame(
                        display_idx,
                        &sp,
                        frame,
                        ms,
                        &mut encoder,
                        recorder.clone(),
                        &mut encode_fail_counter,
                        &mut first_frame,
                        &mut encoder_warmed_up,
                        capture_width,
                        capture_height,
                    )?;
                    encode_ok += u64::from(result.encoded_bytes > 0);
                    encode_bytes += result.encoded_bytes as u64;
                    send_frames += u64::from(!result.send_conn_ids.is_empty());
                    send_connections += result.send_conn_ids.len() as u64;
                    encode_ms += result.encode_ms;
                    dispatch_ms += result.dispatch_ms;
                    static_refresh.on_frame_encoded(&result);
                    #[cfg(windows)]
                    if let Some(id) = gray_owner.filter(|id| result.send_conn_ids.contains(id)) {
                        VIDEO_QOS.lock().unwrap().confirm_grayscale(id, display_idx);
                    }
                    frame_controller.set_send(now, result.send_conn_ids);
                    send_counter += 1;
                }
                #[cfg(windows)]
                {
                    #[cfg(feature = "vram")]
                    if try_gdi == 1 && !c.is_gdi() {
                        VRamEncoder::set_fallback_gdi(sp.name(), false);
                    }
                    try_gdi = 0;
                }
                Ok(())
            }
            Err(err) => Err(err),
        };
        pipeline_samples += 1;
        pipeline_ms += pipeline_started.elapsed().as_millis() as u64;

        #[cfg(windows)]
        if !hdr_requests.is_empty() {
            let mut snapshot = None;
            let mut unchanged = false;
            if let Some(slot) = c.hdr_snapshot() {
                slot.requested = false;
                unchanged = gray_owner.is_none()
                    && res.as_ref().is_err_and(|e| e.kind() == WouldBlock);
                if gray_owner.is_none() && (res.is_ok() || unchanged) {
                    snapshot = slot.frame.take();
                }
            }
            if unchanged && snapshot.is_none() {
                snapshot = hdr_viewer.and_then(|viewer| c.take_idle_hdr(viewer));
            }
            send_hdr(&sp, display_idx, hdr_requests, snapshot, unchanged);
        }
        match res {
            Err(ref e) if e.kind() == WouldBlock => {
                capture_would_block += 1;
                #[cfg(windows)]
                if dxgi_recovery_started
                    .map(|started| started.elapsed() >= DXGI_RECOVERY_FRAME_GRACE)
                    .unwrap_or(true)
                {
                    if try_gdi > 0 && !c.is_gdi() {
                        if try_gdi > 3 {
                            c.set_gdi();
                            try_gdi = 0;
                            log::info!("No image, fall back to gdi");
                        }
                        try_gdi += 1;
                    }
                }
                #[cfg(target_os = "linux")]
                {
                    would_block_count += 1;
                    if !is_x11() {
                        if would_block_count >= 100 {
                            // to-do: Unknown reason for WouldBlock 100 times (seconds = 100 * 1 / fps)
                            // https://github.com/rustdesk/rustdesk/blob/63e6b2f8ab51743e77a151e2b7ff18816f5fa2fb/libs/scrap/src/common/wayland.rs#L81
                            //
                            // Do not reset the capturer for now, as it will cause the prompt to show every few minutes.
                            // https://github.com/rustdesk/rustdesk/issues/4276
                            //
                            // super::wayland::clear();
                            // bail!("Wayland capturer none 100 times, try restart capture");
                        }
                    }
                }
                if !encoder.latency_free() && yuv.len() > 0 {
                    // yun.len() > 0 means the frame is not texture.
                    if repeat_encode_counter < repeat_encode_max {
                        repeat_encode_counter += 1;
                        let send_conn_ids = handle_one_frame(
                            display_idx,
                            &sp,
                            EncodeInput::YUV(&yuv),
                            ms,
                            &mut encoder,
                            recorder.clone(),
                            &mut encode_fail_counter,
                            &mut first_frame,
                            &mut encoder_warmed_up,
                            capture_width,
                            capture_height,
                        )?
                        .send_conn_ids;
                        static_refresh.on_encoded(!send_conn_ids.is_empty());
                        #[cfg(windows)]
                        if let Some(id) = gray_owner.filter(|id| send_conn_ids.contains(id)) {
                            VIDEO_QOS.lock().unwrap().confirm_grayscale(id, display_idx);
                        }
                        // Flushing a delayed encoder is not new motion.
                        frame_controller.set_send(now, send_conn_ids);
                    }
                }
                static_refresh.try_encode(
                    &yuv,
                    spf,
                    rate.ratio,
                    now,
                    ms,
                    &mut encoder,
                    &mut frame_controller,
                )?;
            }
            Err(err) => {
                #[cfg(windows)]
                // The display-change check can restart capture before error handling below.
                let recovery_attempt = if !c.is_gdi() && err.kind() == ConnectionReset {
                    dxgi_recovery_state.lock().unwrap().next_attempt()
                } else {
                    None
                };
                // This check may be redundant, but it is better to be safe.
                // The previous check in `sp.is_option_true(OPTION_REFRESH)` block may be enough.
                if vs.source.is_monitor() {
                    try_broadcast_display_changed(&sp, display_idx, &c, true)?;
                }

                #[cfg(windows)]
                if !c.is_gdi() {
                    if err.kind() == ConnectionReset {
                        if let Some(attempt) = recovery_attempt {
                            log::debug!(
                                "dxgi access lost, restart capture: attempt {attempt}, error: {err:?}"
                            );
                            bail!("SWITCH");
                        }
                        log::warn!(
                            "dxgi access lost after {DXGI_RECOVERY_LIMIT} restarts in {} seconds, fall back to gdi: {err:?}",
                            DXGI_RECOVERY_WINDOW.as_secs()
                        );
                        dxgi_recovery_state.lock().unwrap().take_fallback_pending();
                    }
                    c.set_gdi();
                    log::info!("dxgi error, fall back to gdi: {:?}", err);
                    continue;
                }
                return Err(err.into());
            }
            _ => {
                #[cfg(target_os = "linux")]
                {
                    would_block_count = 0;
                }
            }
        }

        let mut fetched_conn_ids = HashSet::new();
        let timeout_millis = 3_000u64;
        let wait_begin = Instant::now();
        while wait_begin.elapsed().as_millis() < timeout_millis as _ {
            if vs.source.is_monitor() {
                check_privacy_mode_changed(&sp, display_idx, &c)?;
            }
            frame_controller.try_wait_next(&mut fetched_conn_ids);
            // break if all connections have received current frame
            if fetched_conn_ids.len() >= frame_controller.send_conn_ids.len() {
                break;
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        fetch_wait_ms += wait_begin.elapsed().as_secs_f64() * 1000.0;
        DISPLAY_CONN_IDS.lock().unwrap().remove(&display_idx);

        if pipeline_samples >= 60 {
            hbb_common::throttled_log!(
                Duration::from_secs(1),
                info,
                "video pipeline timing samples={} avg_capture_encode_send_ms={} target_fps={} configured_kbps={}",
                pipeline_samples,
                pipeline_ms / pipeline_samples,
                target_fps,
                encoder.bitrate()
            );
            pipeline_samples = 0;
            pipeline_ms = 0;
        }
        if diagnostic_window.elapsed() >= Duration::from_secs(1) {
            let elapsed = diagnostic_window.elapsed().as_secs_f64().max(0.001);
            #[cfg(windows)]
            let capture_backend = if c.is_gdi() { "gdi" } else { "dxgi" };
            let rate_mode = match &encoder_cfg {
                #[cfg(feature = "vram")]
                EncoderCfg::VRAM(_) => "ffmpeg_context",
                #[cfg(feature = "hwcodec")]
                EncoderCfg::HWRAM(_) => "bitrate_budget_only",
                _ => "timestamps",
            };
            log::info!(
                "video pipeline stages display={display_idx} scope=fresh_capture target_fps={target_fps} rate_mode={rate_mode} configured_kbps={} capture_calls={} capture_ok={} capture_would_block={} capture_invalid={} encode_no_output={} dropped_before_dispatch={} encode_ok={} encode_bytes={} send_frames={} send_connections={} capture_rate_fps={:.1} encode_rate_fps={:.1} dispatch_rate_fps={:.1} encoded_kbps={:.1} capture_ms_avg={:.3} encode_ms_avg={:.3} dispatch_ms_avg={:.3} fetch_wait_ms_avg={:.3} codec={:?} backend={}",
                encoder.bitrate(),
                capture_calls,
                capture_ok,
                capture_would_block,
                capture_calls.saturating_sub(capture_ok + capture_would_block),
                capture_ok.saturating_sub(encode_ok),
                encode_ok.saturating_sub(send_frames),
                encode_ok,
                encode_bytes,
                send_frames,
                send_connections,
                capture_ok as f64 / elapsed,
                encode_ok as f64 / elapsed,
                send_frames as f64 / elapsed,
                encode_bytes as f64 * 8.0 / elapsed / 1000.0,
                capture_ms / capture_calls as f64,
                if encode_ok > 0 { encode_ms / encode_ok as f64 } else { 0.0 },
                if send_frames > 0 { dispatch_ms / send_frames as f64 } else { 0.0 },
                fetch_wait_ms / capture_calls as f64,
                codec_format,
                capture_backend,
            );
            diagnostic_window = Instant::now();
            capture_calls = 0;
            capture_ok = 0;
            capture_would_block = 0;
            encode_ok = 0;
            encode_bytes = 0;
            send_frames = 0;
            send_connections = 0;
            capture_ms = 0.0;
            fetch_wait_ms = 0.0;
            encode_ms = 0.0;
            dispatch_ms = 0.0;
        }
    }

    Ok(())
}

struct Raii {
    display_idx: usize,
    name: String,
    try_vram: bool,
}

impl Raii {
    fn new(display_idx: usize, name: String) -> Self {
        log::info!("new video service: {}", name);
        VIDEO_QOS.lock().unwrap().new_display(name.clone());
        Raii {
            display_idx,
            name,
            try_vram: true,
        }
    }
}

impl Drop for Raii {
    fn drop(&mut self) {
        log::info!("stop video service: {}", self.name);
        #[cfg(feature = "vram")]
        if self.try_vram {
            VRamEncoder::set_not_use(self.name.clone(), false);
        }
        #[cfg(feature = "vram")]
        Encoder::update(scrap::codec::EncodingUpdate::Check);
        VIDEO_QOS.lock().unwrap().remove_display(&self.name);
        DISPLAY_CONN_IDS.lock().unwrap().remove(&self.display_idx);
    }
}

fn setup_encoder(
    c: &CapturerInfo,
    name: String,
    quality: f32,
    client_record: bool,
    record_incoming: bool,
    last_portable_service_running: bool,
    source: VideoSource,
    display_idx: usize,
    target_fps: i32,
) -> ResultType<(
    Encoder,
    EncoderCfg,
    CodecFormat,
    bool,
    Arc<Mutex<Option<Recorder>>>,
)> {
    let encoder_cfg = get_encoder_config(
        &c,
        name.to_string(),
        quality,
        client_record || record_incoming,
        last_portable_service_running,
        source,
        target_fps,
    );
    Encoder::set_fallback(&encoder_cfg);
    let codec_format = Encoder::negotiated_codec();
    let recorder = get_recorder(record_incoming, display_idx, source == VideoSource::Camera);
    let use_i444 = Encoder::use_i444(&encoder_cfg);
    let encoder = Encoder::new(encoder_cfg.clone(), use_i444)?;
    Ok((encoder, encoder_cfg, codec_format, use_i444, recorder))
}

fn get_encoder_config(
    c: &CapturerInfo,
    _name: String,
    quality: f32,
    record: bool,
    _portable_service: bool,
    _source: VideoSource,
    target_fps: i32,
) -> EncoderCfg {
    #[cfg(all(windows, feature = "vram"))]
    if _portable_service || c.is_gdi() || _source == VideoSource::Camera {
        log::info!("gdi:{}, portable:{}", c.is_gdi(), _portable_service);
        VRamEncoder::set_not_use(_name, true);
    }
    #[cfg(feature = "vram")]
    Encoder::update(scrap::codec::EncodingUpdate::Check);
    // https://www.wowza.com/community/t/the-correct-keyframe-interval-in-obs-studio/95162
    let keyframe_interval = if record { Some(240) } else { None };
    let negotiated_codec = Encoder::negotiated_codec();
    match negotiated_codec {
        CodecFormat::H264 | CodecFormat::H265 => {
            #[cfg(feature = "vram")]
            if let Some(feature) = VRamEncoder::try_get(&c.device(), negotiated_codec) {
                return EncoderCfg::VRAM(VRamEncoderConfig {
                    device: c.device(),
                    width: c.width,
                    height: c.height,
                    quality,
                    fps: target_fps,
                    feature,
                    keyframe_interval,
                });
            }
            #[cfg(feature = "hwcodec")]
            if let Some(hw) = HwRamEncoder::try_get(negotiated_codec) {
                return EncoderCfg::HWRAM(HwRamEncoderConfig {
                    name: hw.name,
                    mc_name: hw.mc_name,
                    width: c.width,
                    height: c.height,
                    quality,
                    fps: target_fps,
                    keyframe_interval,
                });
            }
            EncoderCfg::VPX(VpxEncoderConfig {
                width: c.width as _,
                height: c.height as _,
                quality,
                codec: VpxVideoCodecId::VP9,
                keyframe_interval,
            })
        }
        format @ (CodecFormat::VP8 | CodecFormat::VP9) => EncoderCfg::VPX(VpxEncoderConfig {
            width: c.width as _,
            height: c.height as _,
            quality,
            codec: if format == CodecFormat::VP8 {
                VpxVideoCodecId::VP8
            } else {
                VpxVideoCodecId::VP9
            },
            keyframe_interval,
        }),
        CodecFormat::AV1 => EncoderCfg::AOM(AomEncoderConfig {
            width: c.width as _,
            height: c.height as _,
            quality,
            keyframe_interval,
        }),
        _ => EncoderCfg::VPX(VpxEncoderConfig {
            width: c.width as _,
            height: c.height as _,
            quality,
            codec: VpxVideoCodecId::VP9,
            keyframe_interval,
        }),
    }
}

fn get_recorder(
    record_incoming: bool,
    display_idx: usize,
    camera: bool,
) -> Arc<Mutex<Option<Recorder>>> {
    #[cfg(windows)]
    let root = crate::platform::is_root();
    #[cfg(not(windows))]
    let root = false;
    let recorder = if record_incoming {
        use crate::hbbs_http::record_upload;

        let tx = if record_upload::is_enable() {
            let (tx, rx) = std::sync::mpsc::channel();
            record_upload::run(rx);
            Some(tx)
        } else {
            None
        };
        Recorder::new(RecorderContext {
            server: true,
            id: Config::get_id(),
            dir: crate::ui_interface::video_save_directory(root),
            display_idx,
            camera,
            tx,
        })
        .map_or(Default::default(), |r| Arc::new(Mutex::new(Some(r))))
    } else {
        Default::default()
    };

    recorder
}

#[cfg(target_os = "android")]
fn check_change_scale(hardware: bool) -> ResultType<()> {
    use base::config::keys::OPTION_ENABLE_ANDROID_SOFTWARE_ENCODING_HALF_SCALE as SCALE_SOFT;

    // isStart flag is set at the end of startCapture() in Android, wait it to be set.
    let n = 60; // 3s
    for i in 0..n {
        if scrap::is_start() == Some(true) {
            log::info!("start flag is set");
            break;
        }
        log::info!("wait for start, {i}");
        std::thread::sleep(Duration::from_millis(50));
        if i == n - 1 {
            log::error!("wait for start timeout");
        }
    }
    let screen_size = scrap::screen_size();
    let scale_soft = hbb_common::config::option2bool(SCALE_SOFT, &Config::get_option(SCALE_SOFT));
    let half_scale = !hardware && scale_soft;
    log::info!("hardware: {hardware}, scale_soft: {scale_soft}, screen_size: {screen_size:?}",);
    scrap::android::call_main_service_set_by_name(
        "half_scale",
        Some(half_scale.to_string().as_str()),
        None,
    )
    .ok();
    let old_scale = screen_size.2;
    let new_scale = scrap::screen_size().2;
    log::info!("old_scale: {old_scale}, new_scale: {new_scale}");
    if old_scale != new_scale {
        log::info!("switch due to scale changed, {old_scale} -> {new_scale}");
        // switch is not a must, but it is better to do so.
        bail!("SWITCH");
    }
    Ok(())
}

fn check_privacy_mode_changed(
    sp: &GenericService,
    display_idx: usize,
    ci: &CapturerInfo,
) -> ResultType<()> {
    let privacy_mode_id_2 = get_privacy_mode_conn_id().unwrap_or(INVALID_PRIVACY_MODE_CONN_ID);
    if ci.privacy_mode_id != privacy_mode_id_2 {
        if privacy_mode_id_2 != INVALID_PRIVACY_MODE_CONN_ID {
            let msg_out = crate::common::make_privacy_mode_msg(
                back_notification::PrivacyModeState::PrvOnByOther,
                "".to_owned(),
            );
            sp.send_to_others(msg_out, privacy_mode_id_2);
        }
        log::info!("switch due to privacy mode changed");
        try_broadcast_display_changed(&sp, display_idx, ci, true).ok();
        bail!("SWITCH");
    }
    Ok(())
}

#[inline]
fn refresh_allowed(unfed: bool, warmed_up: bool, latency_free: bool) -> bool {
    // Only VideoToolbox has been seen to need this; other platforms keep refreshing as before.
    !cfg!(target_os = "macos") || unfed || warmed_up || latency_free
}

#[cfg(windows)]
fn send_hdr(
    sp: &GenericService,
    display: usize,
    requests: Vec<(i32, u64)>,
    snapshot: Option<(u32, u32, Vec<u8>)>,
    unchanged: bool,
) {
    use base::message_proto::hdr_frame::Status;
    let mut frame = HdrFrame {
        display: display as i32,
        status: if unchanged { Status::Unchanged } else { Status::Unavailable }.into(),
        ..Default::default()
    };
    if let Some((width, height, pixels)) = snapshot {
        if let Ok(data) = zstd::bulk::compress(&pixels, 1) {
            frame.width = width;
            frame.height = height;
            frame.scrgb = data.into();
            frame.status = Status::Frame.into();
        }
    }
    for (conn, id) in requests {
        frame.id = id;
        let mut misc = Misc::new();
        misc.set_hdr_frame(frame.clone());
        let mut reply = Message::new();
        reply.set_misc(misc);
        sp.send_to(reply, conn);
    }
}

#[cfg(any(windows, test))]
fn neutralize_chroma(yuv: &mut [u8], first_chroma: usize) -> bool {
    if first_chroma == 0 || first_chroma >= yuv.len() {
        return false;
    }
    yuv[first_chroma..].fill(128);
    true
}

#[inline]
fn handle_one_frame(
    display: usize,
    sp: &GenericService,
    frame: EncodeInput,
    ms: i64,
    encoder: &mut Encoder,
    recorder: Arc<Mutex<Option<Recorder>>>,
    encode_fail_counter: &mut usize,
    first_frame: &mut bool,
    encoder_warmed_up: &mut bool,
    width: usize,
    height: usize,
) -> ResultType<static_refresh::FrameEncodeResult> {
    sp.snapshot(|sps| {
        // so that new sub and old sub share the same encoder after switch
        if sps.has_subscribes() {
            log::info!("switch due to new subscriber");
            bail!("SWITCH");
        }
        Ok(())
    })?;

    let mut send_conn_ids: HashSet<i32> = Default::default();
    let mut vpx_no_output = false;
    let mut encode_ms = 0.0;
    let mut dispatch_ms = 0.0;
    let first = *first_frame;
    let encode_started = Instant::now();
    let mut encoded_bytes = 0usize;
    match encoder.encode_to_message(frame, ms) {
        Ok(mut vf) => {
            *encode_fail_counter = 0;
            *encoder_warmed_up = true;
            // Keep the first-frame state through hardware warm-up packets that
            // produce no output. Recovery must still know that no real frame
            // has reached the subscriber yet.
            *first_frame = false;
            encoded_bytes = encoded_payload_bytes(&vf, CodecFormat::from(&vf));
            encode_ms = encode_started.elapsed().as_secs_f64() * 1000.0;
            vf.display = display as _;
            if first {
                log::info!(
                    "video encoder first packet display={display} codec={:?} hardware={} subscribers={}",
                    CodecFormat::from(&vf),
                    encoder.is_hardware(),
                    sp.has_subscribes(),
                );
            }
            let mut msg = Message::new();
            msg.set_video_frame(vf);
            recorder
                .lock()
                .unwrap()
                .as_mut()
                .map(|r| r.write_message(&msg, width, height));
            let dispatch_started = Instant::now();
            send_conn_ids = sp.send_video_frame(msg);
            dispatch_ms = dispatch_started.elapsed().as_secs_f64() * 1000.0;
            log::trace!(
                "video pipeline stage=encode_send encode_ms={:.3} dispatch_ms={:.3} encoded_bytes={} connections={}",
                encode_ms,
                dispatch_ms,
                encoded_bytes,
                send_conn_ids.len()
            );
            if first {
                log::info!(
                    "video first packet dispatched display={display} connections={}",
                    send_conn_ids.len()
                );
            }
        }
        Err(e) => {
            vpx_no_output = e.is::<scrap::VpxNoOutput>();
            *encode_fail_counter += 1;
            // Encoding errors are not frequent except on Android
            if !cfg!(target_os = "android") {
                log::error!("encode fail: {e:?}, times: {}", *encode_fail_counter,);
            }
            let max_fail_times = if cfg!(target_os = "android") && encoder.is_hardware() {
                9
            } else {
                3
            };
            let repeat = !encoder.latency_free();
            // repeat encoders can reach max_fail_times on the first frame
            if (first && !repeat) || *encode_fail_counter >= max_fail_times {
                *encode_fail_counter = 0;
                if encoder.is_hardware() {
                    encoder.disable();
                    log::error!("switch due to encoding fails, first frame: {first}, error: {e:?}");
                    bail!("SWITCH");
                }
            }
            match e.to_string().as_str() {
                scrap::codec::ENCODE_NEED_SWITCH => {
                    encoder.disable();
                    log::error!("switch due to encoder need switch");
                    bail!("SWITCH");
                }
                _ => {}
            }
        }
    }
    Ok(static_refresh::FrameEncodeResult {
        send_conn_ids,
        vpx_no_output,
        encoded_bytes,
        encode_ms,
        dispatch_ms,
    })
}

pub(super) fn encoded_payload_bytes(vf: &VideoFrame, format: CodecFormat) -> usize {
    let frames = match format {
        CodecFormat::H264 => &vf.h264s().frames,
        CodecFormat::H265 => &vf.h265s().frames,
        CodecFormat::VP8 => &vf.vp8s().frames,
        CodecFormat::VP9 => &vf.vp9s().frames,
        CodecFormat::AV1 => &vf.av1s().frames,
        CodecFormat::Unknown => return 0,
    };
    frames.iter().map(|frame| frame.data.len()).sum()
}

#[inline]
pub fn refresh() {
    #[cfg(target_os = "android")]
    Display::refresh_size();
}

#[cfg(windows)]
fn start_uac_elevation_check() {
    static START: Once = Once::new();
    START.call_once(|| {
        if !crate::platform::is_installed() && !crate::platform::is_root() {
            std::thread::spawn(|| loop {
                std::thread::sleep(std::time::Duration::from_secs(1));
                if let Ok(uac) = is_process_consent_running() {
                    *IS_UAC_RUNNING.lock().unwrap() = uac;
                }
                if !crate::platform::is_elevated(None).unwrap_or(false) {
                    if let Ok(elevated) = crate::platform::is_foreground_window_elevated() {
                        *IS_FOREGROUND_WINDOW_ELEVATED.lock().unwrap() = elevated;
                    }
                }
            });
        }
    });
}

#[inline]
fn try_broadcast_display_changed(
    sp: &GenericService,
    display_idx: usize,
    cap: &CapturerInfo,
    refresh: bool,
) -> ResultType<()> {
    if refresh {
        // Get display information immediately.
        crate::display_service::check_displays_changed().ok();
    }
    if let Some(display) = check_display_changed(
        cap.ndisplay,
        cap.current,
        (cap.origin.0, cap.origin.1, cap.width, cap.height),
    ) {
        log::info!("Display {} changed", display);
        if let Some(msg_out) =
            make_display_changed_msg(display_idx, Some(display), VideoSource::Monitor)
        {
            let msg_out = Arc::new(msg_out);
            sp.send_shared(msg_out.clone());
            // switch display may occur before the first video frame, add snapshot to send to new subscribers
            sp.snapshot(move |sps| {
                sps.send_shared(msg_out.clone());
                Ok(())
            })?;
            bail!("SWITCH");
        }
    }
    Ok(())
}

pub fn make_display_changed_msg(
    display_idx: usize,
    opt_display: Option<DisplayInfo>,
    source: VideoSource,
) -> Option<Message> {
    let display = match opt_display {
        Some(d) => d,
        None => match source {
            VideoSource::Monitor => display_service::get_display_info(display_idx)?,
            VideoSource::Camera => camera::Cameras::get_sync_cameras()
                .get(display_idx)?
                .clone(),
        },
    };
    let mut misc = Misc::new();
    misc.set_switch_display(SwitchDisplay {
        display: display_idx as _,
        x: display.x,
        y: display.y,
        width: display.width,
        height: display.height,
        refresh_hz: display.refresh_hz,
        cursor_embedded: match source {
            VideoSource::Monitor => display_service::capture_cursor_embedded(),
            VideoSource::Camera => false,
        },
        #[cfg(not(target_os = "android"))]
        resolutions: Some(SupportedResolutions {
            resolutions: match source {
                VideoSource::Monitor => {
                    if display.name.is_empty() {
                        vec![]
                    } else {
                        crate::platform::resolutions(&display.name)
                    }
                }
                VideoSource::Camera => camera::Cameras::get_camera_resolution(display_idx)
                    .ok()
                    .into_iter()
                    .collect(),
            },
            ..SupportedResolutions::default()
        })
        .into(),
        original_resolution: display.original_resolution,
        ..Default::default()
    });
    let mut msg_out = Message::new();
    msg_out.set_misc(misc);
    Some(msg_out)
}

struct EncoderRate {
    fps: i32,
    ratio: f32,
    cap_kbps: Option<u32>,
    retry_after: Option<Instant>,
}

fn check_qos(
    qos: &Mutex<VideoQoS>,
    encoder: &mut Encoder,
    rate: &mut EncoderRate,
    client_record: bool,
    send_counter: &mut usize,
    second_instant: &mut Instant,
    name: &str,
    max_fps: i32,
) -> ResultType<(i32, Duration)> {
    let (requested_fps, requested_ratio, cap_kbps, record, in_vbr_state, latest_quality) = {
        let mut video_qos = qos.lock().unwrap();
        (
            video_qos.fps() as i32,
            video_qos.ratio(),
            video_qos.relay_cap_kbps(),
            video_qos.record(),
            video_qos.in_vbr_state(),
            video_qos.latest_quality(),
        )
    };
    let fps = target_fps_for_cap(requested_fps, max_fps);
    let spf = Duration::from_secs_f32(1.0 / fps as f32);
    let changed = rate.ratio != requested_ratio
        || (encoder.is_hardware() && (rate.fps != fps || rate.cap_kbps != cap_kbps));
    // Pacing follows QoS immediately, even if a backend rejects a rate update.
    if rate.retry_after.map_or(changed, |retry| Instant::now() >= retry) {
        if encoder.support_changing_quality() {
            match encoder.set_video_rate(requested_ratio, fps, cap_kbps) {
                Ok(()) => {
                    rate.ratio = requested_ratio;
                    rate.fps = fps;
                    rate.cap_kbps = cap_kbps;
                    rate.retry_after = None;
                    qos.lock().unwrap().store_bitrate(encoder.bitrate());
                    hbb_common::throttled_log!(
                        Duration::from_secs(1),
                        info,
                        "video encoder rate service={name} target_fps={fps} requested_ratio={requested_ratio:.3} cap_kbps={cap_kbps:?} configured_kbps={} api_result=ok driver_confirmed=false",
                        encoder.bitrate()
                    );
                }
                Err(err) => {
                    rate.retry_after = Some(Instant::now() + Duration::from_secs(1));
                    hbb_common::throttled_log!(
                        Duration::from_secs(1),
                        warn,
                        "video encoder rate service={name} target_fps={fps} requested_ratio={requested_ratio:.3} api_result=error action=pace_only reason={err:#}"
                    );
                }
            }
        } else if rate.ratio != requested_ratio {
            // Now only vaapi doesn't support changing quality
            if !in_vbr_state && !latest_quality.is_custom() {
                log::info!("switch to change quality");
                bail!("SWITCH");
            }
        }
    }
    if client_record != record {
        log::info!("switch due to record changed");
        bail!("SWITCH");
    }
    if second_instant.elapsed() > Duration::from_secs(1) {
        *second_instant = Instant::now();
        let mut video_qos = qos.lock().unwrap();
        video_qos.update_display_data(name, *send_counter);
        *send_counter = 0;
    }
    Ok((fps, spf))
}

pub fn set_take_screenshot(
    source: VideoSource,
    display_idx: usize,
    sid: String,
    tx: Sender,
    #[cfg(windows)] conn_id: i32,
) {
    Screenshot {
        recipients: vec![ScreenshotRecipient {
            sid,
            tx,
            #[cfg(windows)]
            conn_id,
            #[cfg(windows)]
            requested: Instant::now(),
        }],
        restore_vram: false,
    }
    .enqueue((source, display_idx));
}

#[cfg(windows)]
fn reserve_screenshot(w: usize, h: usize) -> Option<tokio::sync::SemaphorePermit<'static>> {
    if w == 0 || h == 0 || w > 32_768 || h > 32_768 {
        return None;
    }
    // Bound the number of workers even for very small camera frames.
    let pixels = (w * h).max(1024 * 1024);
    SCREENSHOT_PIXELS.try_acquire_many(pixels as u32).ok()
}

// A capture row may have extra padding after the visible pixels.
fn get_rgba_from_pixelbuf<'a>(pixbuf: &scrap::PixelBuffer<'a>) -> ResultType<Vec<u8>> {
    let w = pixbuf.width();
    let h = pixbuf.height();
    let stride = pixbuf.stride();
    let Some(s) = stride.get(0) else {
        bail!("Invalid pixel buf stride.")
    };

    #[cfg(windows)]
    if w == 0
        || h == 0
        || *s < w * 4
        || *s > i32::MAX as usize
        || s.saturating_mul(h - 1).saturating_add(w * 4) > pixbuf.data().len()
        || !matches!(pixbuf.pixfmt(), scrap::Pixfmt::BGRA | scrap::Pixfmt::RGBA)
    {
        bail!("Invalid screenshot buffer");
    }
    if *s == w * 4 {
        let mut rgba = vec![];
        scrap::convert(pixbuf, scrap::Pixfmt::RGBA, &mut rgba)?;
        Ok(rgba)
    } else {
        let bgra = pixbuf.data();
        let mut bit_flipped = Vec::with_capacity(w * h * 4);
        for y in 0..h {
            #[cfg(windows)]
            if pixbuf.pixfmt() == scrap::Pixfmt::RGBA {
                bit_flipped.extend_from_slice(&bgra[s * y..s * y + w * 4]);
                continue;
            }
            for x in 0..w {
                let i = s * y + 4 * x;
                bit_flipped.extend_from_slice(&[bgra[i + 2], bgra[i + 1], bgra[i], bgra[i + 3]]);
            }
        }
        Ok(bit_flipped)
    }
}

fn handle_screenshot(
    screenshot: Screenshot,
    msg: String,
    w: usize,
    h: usize,
    data: Vec<u8>,
    #[cfg(windows)] service: GenericService,
) {
    let mut response = ScreenshotResponse::new();
    if msg.is_empty() {
        if data.is_empty() {
            response.msg = "Failed to take screenshot, please try again later.".to_owned();
        } else {
            fn encode_png(width: usize, height: usize, rgba: Vec<u8>) -> ResultType<Vec<u8>> {
                let mut png = Vec::new();
                let mut encoder =
                    repng::Options::smallest(width as _, height as _).build(&mut png)?;
                encoder.write(&rgba)?;
                encoder.finish()?;
                Ok(png)
            }
            match encode_png(w as _, h as _, data) {
                Ok(png) => {
                    response.data = png.into();
                }
                Err(e) => {
                    response.msg = format!("Error encoding png: {}", e);
                }
            }
        }
    } else {
        response.msg = msg;
    }
    for recipient in screenshot.recipients {
        #[cfg(windows)]
        recipient.deliver(&service, &response);
        #[cfg(not(windows))]
        {
            let mut msg_out = Message::new();
            response.sid = recipient.sid;
            msg_out.set_screenshot_response(response.clone());
            let item = (hbb_common::tokio::time::Instant::now(), Arc::new(msg_out));
            if let Err(e) = recipient.tx.send(item) {
                log::error!("Failed to send screenshot, {}", e);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{
        neutralize_chroma, next_frame_deadline, refresh_allowed, target_fps_for_cap,
        target_fps_for_refresh,
    };
    use base::message_proto::{EncodedVideoFrame, EncodedVideoFrames, VideoFrame};
    use scrap::CodecFormat;
    use std::time::Duration;

    #[test]
    fn target_fps_is_capped_by_actual_refresh_modes() {
        for (requested, refresh, expected) in [
            (144, 0, 60),
            (144, 1, 60),
            (144, 60, 60),
            (240, 165, 144),
            (144, 90, 90),
            (144, 120, 120),
            (144, 144, 144),
            (120, 165, 120),
        ] {
            assert_eq!(target_fps_for_refresh(requested, refresh), expected);
        }
        assert_eq!(target_fps_for_cap(144, 60), 60);
        assert_eq!(target_fps_for_cap(60, 144), 60);
    }

    #[cfg(windows)]
    #[test]
    fn mumudesk_screenshot_delivers_only_to_live_display_subscribers() {
        use super::*;
        let screen = GenericService::new("screen".into(), false);
        let (tx1, mut first) = unbounded_channel();
        let (tx2, mut second) = unbounded_channel();
        screen.on_subscribe(ConnInner::new(1, Some(tx1.clone()), None));
        screen.on_subscribe(ConnInner::new(2, Some(tx2.clone()), None));
        let request = |conn_id, tx| ScreenshotRecipient {
            sid: format!("shot-{conn_id}"),
            tx,
            conn_id,
            requested: Instant::now(),
        };
        let current = request(1, tx1.clone());
        let revoked = request(2, tx2);
        let mut expired = request(1, tx1);
        expired.requested -= Duration::from_secs(31);
        let frame = ScreenshotResponse {
            data: vec![4, 7].into(),
            ..Default::default()
        };
        screen.on_unsubscribe(2);
        expired.deliver(&screen, &frame);
        revoked.deliver(&screen, &frame);
        current.deliver(&screen, &frame);
        let accepted = first.try_recv().unwrap().1;
        let rejected = second.try_recv().unwrap().1;
        assert_eq!(accepted.screenshot_response().sid, "shot-1");
        assert_eq!(accepted.screenshot_response().data, frame.data);
        assert!(first.try_recv().is_err());
        assert_eq!(rejected.screenshot_response().sid, "shot-2");
        assert!(rejected.screenshot_response().data.is_empty());
        assert!(!rejected.screenshot_response().msg.is_empty());
        assert!(second.try_recv().is_err());
    }

    #[test]
    fn game_grayscale_preserves_luma_and_neutralizes_padded_chroma() {
        let mut planes = [16, 92, 212, 235, 0, 0, 22, 60, 117, 240];
        assert!(!neutralize_chroma(&mut planes, 0));
        assert!(!neutralize_chroma(&mut planes, 10));
        assert!(neutralize_chroma(&mut planes, 6));
        assert_eq!(planes, [16, 92, 212, 235, 0, 0, 128, 128, 128, 128]);
    }

    #[test]
    fn refresh_waits_for_hw_encoder_warmup() {
        // Deferred on macOS only; everywhere else a refresh is always allowed.
        assert_eq!(
            refresh_allowed(false, false, false),
            !cfg!(target_os = "macos")
        );
        assert!(refresh_allowed(false, true, false));
        assert!(refresh_allowed(false, false, true));
        // Nothing fed yet: no warm-up to lose, and a refresh can restart a stalled capturer.
        assert!(refresh_allowed(true, false, false));
    }

    #[test]
    fn frame_pacer_fps_changes_preserve_a_live_vp9_stream() {
        use super::*;
        let qos = Mutex::new(VideoQoS::default());
        let quality = qos.lock().unwrap().ratio();
        let mut encoder = Encoder::new(
            EncoderCfg::VPX(VpxEncoderConfig {
                width: 256,
                height: 128,
                quality,
                codec: VpxVideoCodecId::VP9,
                keyframe_interval: None,
            }),
            false,
        ).unwrap();
        let mut rate = EncoderRate { fps: 30, ratio: quality, cap_kbps: None, retry_after: None };
        let yuv = vec![128; 256 * 128 * 3 / 2];
        let mut now = Instant::now();
        let mut sent = 0;
        qos.lock().unwrap().on_connection_open(1);
        for (ms, fps) in [(0, 15), (67, 5), (267, 12)] {
            qos.lock().unwrap().user_custom_fps(1, fps);
            qos.lock().unwrap().user_lock_fps(1, true);
            let (target, period) = check_qos(
                &qos, &mut encoder, &mut rate, false, &mut sent, &mut now, "test", 144,
            ).unwrap();
            assert_eq!(target, fps as i32);
            assert_eq!(period, Duration::from_secs_f32(1.0 / fps as f32));
            let frame = encoder.encode_to_message(EncodeInput::YUV(&yuv), ms).unwrap();
            assert_eq!(frame.vp9s().frames[0].pts, ms);
            assert_eq!(frame.vp9s().frames[0].key, ms == 0);
        }
    }

    #[test]
    fn frame_pacer_does_not_double_count_processing_time() {
        let origin = std::time::Instant::now();
        for fps in [30u64, 60, 90, 120, 144] {
            let period = Duration::from_secs_f64(1.0 / fps as f64);
            for work_ms in [0u64, 2, 4, 8, 12, 20] {
                let now = origin + Duration::from_millis(work_ms);
                let next = next_frame_deadline(origin, now, period);
                assert!(next > now || work_ms >= period.as_millis() as u64);
                if work_ms < period.as_millis() as u64 {
                    assert_eq!(next.duration_since(origin), period);
                }
            }
        }
    }

    #[test]
    fn frame_pacer_skips_expired_slots_and_reanchors_on_fps_change() {
        let origin = std::time::Instant::now();
        let p60 = Duration::from_millis(16);
        let p120 = Duration::from_millis(8);
        let delayed = origin + Duration::from_millis(40);
        let next = next_frame_deadline(origin, delayed, p60);
        assert_eq!(next.duration_since(origin), Duration::from_millis(48));
        let changed = next_frame_deadline(delayed, delayed, p120);
        assert_eq!(changed.duration_since(delayed), p120);
    }

    #[test]
    fn encoded_payload_bytes_counts_wire_payload_without_padding() {
        let mut frame = VideoFrame::new();
        frame.set_h265s(EncodedVideoFrames {
            frames: vec![
                EncodedVideoFrame { data: vec![1, 2, 3].into(), ..Default::default() },
                EncodedVideoFrame { data: vec![4, 5].into(), ..Default::default() },
            ]
            .into(),
            ..Default::default()
        });
        assert_eq!(super::encoded_payload_bytes(&frame, CodecFormat::H265), 5);
    }
}
