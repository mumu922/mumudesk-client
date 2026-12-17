//! A peer connection may be shared by several Flutter windows. Each window owns
//! its result, while each display request carries a fresh opaque reply ID.
use super::ScreenshotAction;
use base::message_proto::{DisplayInfo, ScreenshotResponse};
use bytes::Bytes;
use image::{
    codecs::png::{PngDecoder, PngEncoder},
    io::Limits,
    DynamicImage, GenericImage, ImageDecoder, ImageEncoder, RgbaImage,
};
use std::{
    collections::HashMap,
    io::Cursor,
    sync::Mutex,
    time::{Duration, Instant},
};
use uuid::Uuid;

// Flutter's display argument is unsigned. Never send this selector to a peer.
pub(crate) const ALL_DISPLAYS: usize = i32::MAX as usize;
const MAX_DISPLAYS: usize = 16;
const MAX_EDGE: u32 = 32_768;
const MAX_PIXELS: u64 = 32 * 1024 * 1024;
const MAX_BYTES: usize = 128 * 1024 * 1024;
const INVALID: &str = "截图数据无效，请重新截屏";
const TOO_LARGE: &str = "截图尺寸或数据量过大，请切换到单个屏幕";
const CHANGED: &str = "屏幕布局已变化，请确认画面后重新截屏";
const MISSING: &str = "截图已失效，请重新截屏";

#[derive(Clone)]
struct Part {
    token: String,
    // Coordinates relative to the top-left of the combined image.
    rect: Option<(u32, u32, u32, u32)>,
    png: Option<Bytes>,
}

#[derive(Clone)]
struct Capture {
    started: Instant,
    size: Option<(u32, u32)>,
    parts: Vec<Part>,
}

fn check_size(w: u32, h: u32) -> Result<(), &'static str> {
    if w == 0 || h == 0 {
        return Err(INVALID);
    }
    if w > MAX_EDGE || h > MAX_EDGE || u64::from(w) * u64::from(h) > MAX_PIXELS {
        return Err(TOO_LARGE);
    }
    Ok(())
}

impl Capture {
    fn new(displays: Option<&[DisplayInfo]>) -> Result<Self, &'static str> {
        let mut capture = Self {
            started: Instant::now(),
            size: None,
            parts: Vec::new(),
        };
        let part = |rect| Part {
            token: Uuid::new_v4().to_string(),
            rect,
            png: None,
        };
        let Some(displays) = displays else {
            capture.parts.push(part(None));
            return Ok(capture);
        };
        if displays.is_empty() || displays.len() > MAX_DISPLAYS {
            return Err(CHANGED);
        }
        let left = displays.iter().map(|d| d.x).min().ok_or(CHANGED)?;
        let top = displays.iter().map(|d| d.y).min().ok_or(CHANGED)?;
        let (mut width, mut height) = (0, 0);
        for d in displays {
            if d.width <= 0 || d.height <= 0 {
                return Err(CHANGED);
            }
            let x = d.x.checked_sub(left).ok_or(TOO_LARGE)? as u32;
            let y = d.y.checked_sub(top).ok_or(TOO_LARGE)? as u32;
            let (w, h) = (d.width as u32, d.height as u32);
            width = width.max(x + w);
            height = height.max(y + h);
            check_size(width, height)?;
            capture.parts.push(part(Some((x, y, w, h))));
        }
        capture.size = Some((width, height));
        Ok(capture)
    }

    fn complete(&self) -> bool {
        self.parts.iter().all(|part| part.png.is_some())
    }

    // Decode on the background FFI worker, never on the session I/O loop or
    // with the shared map locked. Only one input image is expanded at a time.
    fn image(&self) -> Result<RgbaImage, &'static str> {
        let mut canvas = self
            .size
            .map(|(w, h)| RgbaImage::from_pixel(w, h, image::Rgba([0, 0, 0, 255])));
        for part in &self.parts {
            let png = part.png.as_ref().ok_or(MISSING)?;
            let mut limits = Limits::default();
            limits.max_image_width = Some(MAX_EDGE);
            limits.max_image_height = Some(MAX_EDGE);
            limits.max_alloc = Some(MAX_BYTES as u64);
            let decoder =
                PngDecoder::with_limits(Cursor::new(png.as_ref()), limits).map_err(|_| INVALID)?;
            let (w, h) = decoder.dimensions();
            check_size(w, h)?;
            if decoder.total_bytes() > MAX_BYTES as u64 {
                return Err(TOO_LARGE);
            }
            if let Some((_, _, expected_w, expected_h)) = part.rect {
                if (w, h) != (expected_w, expected_h) {
                    return Err(CHANGED);
                }
            }
            let image = DynamicImage::from_decoder(decoder)
                .map_err(|_| INVALID)?
                .into_rgba8();
            if let (Some(target), Some((x, y, _, _))) = (&mut canvas, part.rect) {
                target.copy_from(&image, x, y).map_err(|_| CHANGED)?;
            } else {
                return Ok(image);
            }
        }
        canvas.ok_or(MISSING)
    }
}

#[derive(Default)]
pub(crate) struct Screenshots(Mutex<HashMap<Uuid, Capture>>);

impl Screenshots {
    pub(crate) fn begin(
        &self,
        window: Uuid,
        display: usize,
        displays: Option<&[DisplayInfo]>,
    ) -> Result<Vec<(i32, String)>, &'static str> {
        let merged = display == ALL_DISPLAYS;
        if merged != displays.is_some() || display > ALL_DISPLAYS {
            return Err(CHANGED);
        }
        let capture = Capture::new(displays)?;
        let requests = capture
            .parts
            .iter()
            .enumerate()
            .map(|(n, part)| {
                let index = if merged { n } else { display };
                (index as i32, part.token.clone())
            })
            .collect();
        self.0.lock().unwrap().insert(window, capture);
        Ok(requests)
    }

    pub(crate) fn receive(&self, response: ScreenshotResponse) -> Option<(String, String)> {
        let mut jobs = self.0.lock().unwrap();
        let (&window, job) = jobs.iter_mut().find(|(_, job)| {
            job.parts
                .iter()
                .any(|part| part.token == response.sid && part.png.is_none())
        })?;
        let total = job
            .parts
            .iter()
            .filter_map(|p| p.png.as_ref())
            .map(Bytes::len)
            .sum::<usize>();
        let error = if job.started.elapsed() >= Duration::from_secs(30) {
            "远端截屏超时，请重试"
        } else if !response.msg.is_empty() {
            "远端未能完成截屏，请重试"
        } else if response.data.is_empty() {
            INVALID
        } else if response.data.len() > MAX_BYTES.saturating_sub(total) {
            TOO_LARGE
        } else {
            let part = job.parts.iter_mut().find(|p| p.token == response.sid)?;
            part.png = Some(response.data);
            return job.complete().then(|| (window.to_string(), String::new()));
        };
        jobs.remove(&window);
        Some((window.to_string(), error.to_owned()))
    }

    pub(crate) fn clear(&self) {
        self.0.lock().unwrap().clear();
    }

    pub(crate) fn discard(&self, window: Uuid) {
        self.0.lock().unwrap().remove(&window);
    }

    pub(crate) fn handle(&self, window: Uuid, action: String) -> Result<(), &'static str> {
        let action = ScreenshotAction::from(action.as_str());
        if matches!(action, ScreenshotAction::Discard) {
            self.discard(window);
            return Ok(());
        }
        let capture = self
            .0
            .lock()
            .unwrap()
            .get(&window)
            .filter(|capture| capture.complete())
            .cloned()
            .ok_or(MISSING)?;
        let image = capture.image()?;
        // Decoding or encoding can outlive this connection or picker.
        let ensure_current = || {
            self.0
                .lock()
                .unwrap()
                .get(&window)
                .filter(|job| job.parts[0].token == capture.parts[0].token)
                .map(|_| ())
                .ok_or(MISSING)
        };
        match action {
            ScreenshotAction::SaveAs(path) => {
                let mut encoded = Vec::new();
                PngEncoder::new(&mut encoded)
                    .write_image(
                        image.as_raw(),
                        image.width(),
                        image.height(),
                        image::ColorType::Rgba8,
                    )
                    .map_err(|_| INVALID)?;
                ensure_current()?;
                std::fs::write(path, encoded).map_err(|_| "保存失败，请检查磁盘空间和写入权限")?;
            }
            ScreenshotAction::CopyToClipboard => {
                ensure_current()?;
                #[cfg(windows)]
                crate::clipboard::copy_screenshot(image)
                    .map_err(|_| "无法写入剪贴板，请关闭占用剪贴板的程序后重试")?;
                #[cfg(not(windows))]
                return Err("需要 Windows 剪贴板");
            }
            ScreenshotAction::Discard => {}
        }
        let mut jobs = self.0.lock().unwrap();
        if jobs
            .get(&window)
            .is_some_and(|job| job.parts[0].token == capture.parts[0].token)
        {
            jobs.remove(&window);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reply(token: &str, rgba: [u8; 4]) -> ScreenshotResponse {
        let mut png = Vec::new();
        PngEncoder::new(&mut png)
            .write_image(&rgba, 1, 1, image::ColorType::Rgba8)
            .unwrap();
        ScreenshotResponse {
            sid: token.to_owned(),
            data: png.into(),
            ..Default::default()
        }
    }

    fn save(store: &Screenshots, window: Uuid) -> RgbaImage {
        let file = std::env::temp_dir().join(format!("shot-{}.png", Uuid::new_v4()));
        store
            .handle(window, format!("0:{}", file.display()))
            .unwrap();
        let image = image::open(&file).unwrap().into_rgba8();
        std::fs::remove_file(file).unwrap();
        image
    }

    #[test]
    fn mumudesk_screenshot_isolated_by_window_and_request() {
        let store = Screenshots::default();
        let (a, b) = (Uuid::new_v4(), Uuid::new_v4());
        let start = |id| store.begin(id, 0, None).unwrap().remove(0).1;
        let expired = start(a);
        store.discard(a);
        let (first, second) = (start(a), start(b));
        assert!(store.receive(reply(&expired, [1; 4])).is_none());
        assert_eq!(
            store.receive(reply(&second, [2; 4])).unwrap().0,
            b.to_string()
        );
        assert_eq!(
            store.receive(reply(&first, [3; 4])).unwrap().0,
            a.to_string()
        );
        assert!(store.receive(reply(&second, [4; 4])).is_none());
        assert!(store.handle(b, "0:.".into()).is_err());
        assert_eq!(save(&store, b).get_pixel(0, 0).0, [2; 4]);
        assert_eq!(save(&store, a).get_pixel(0, 0).0, [3; 4]);
        assert_eq!(store.handle(a, "0:.".into()), Err(MISSING));
    }

    #[test]
    fn mumudesk_screenshot_joins_negative_origins_only_when_complete() {
        let screens = [
            DisplayInfo {
                x: -1,
                width: 1,
                height: 1,
                ..Default::default()
            },
            DisplayInfo {
                y: -1,
                width: 1,
                height: 1,
                ..Default::default()
            },
        ];
        let store = Screenshots::default();
        let id = Uuid::new_v4();
        let requests = store.begin(id, ALL_DISPLAYS, Some(&screens)).unwrap();
        assert_eq!((requests[0].0, requests[1].0), (0, 1));
        assert!(store.receive(reply(&requests[1].1, [8; 4])).is_none());
        assert_eq!(store.handle(id, "0:.".into()), Err(MISSING));
        assert_eq!(
            store.receive(reply(&requests[0].1, [7; 4])),
            Some((id.to_string(), String::new()))
        );
        let output = save(&store, id);
        assert_eq!(output.dimensions(), (2, 2));
        assert_eq!(output.get_pixel(0, 0).0, [0, 0, 0, 255]);
        assert_eq!(output.get_pixel(0, 1).0, [7; 4]);
        assert_eq!(output.get_pixel(1, 0).0, [8; 4]);
    }

    #[test]
    fn mumudesk_screenshot_rejects_overflow_incomplete_and_stale_frames() {
        let store = Screenshots::default();
        let id = Uuid::new_v4();
        let mut screens = [
            DisplayInfo {
                x: i32::MIN,
                width: 1,
                height: 1,
                ..Default::default()
            },
            DisplayInfo {
                x: 1,
                width: 1,
                height: 1,
                ..Default::default()
            },
        ];
        assert_eq!(
            store.begin(id, ALL_DISPLAYS, Some(&screens)),
            Err(TOO_LARGE)
        );
        screens[0].x = 0;
        let requests = store.begin(id, ALL_DISPLAYS, Some(&screens)).unwrap();
        let mut failure = reply(&requests[0].1, [5; 4]);
        failure.msg = "not available".into();
        assert!(!store.receive(failure).unwrap().1.is_empty());
        assert!(store.receive(reply(&requests[1].1, [8; 4])).is_none());
        assert_eq!(store.handle(id, "0:.".into()), Err(MISSING));
        let single = store.begin(id, 0, None).unwrap();
        store.clear();
        assert!(store.receive(reply(&single[0].1, [9; 4])).is_none());
    }
}
