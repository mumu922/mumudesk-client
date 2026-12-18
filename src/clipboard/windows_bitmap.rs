use arboard::{ClipboardData, ImageData};
use clipboard_win::{formats::CF_DIBV5, raw, Clipboard};
use hbb_common::{anyhow::anyhow, ResultType};
use std::num::NonZeroU32;

const HEADER: usize = 124;
const PIXELS: usize = HEADER + 12;
const MASKS: [u8; 12] = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0];

// Windows can synthesize a V5 header from a legacy BI_BITFIELDS DIB and
// retain the original three masks after it. arboard treats them as pixels.
fn repeated_masks(header: &[u8], width: usize, height: usize, size: usize) -> bool {
    let Some(bytes) = width.checked_mul(height).and_then(|n| n.checked_mul(4)) else {
        return false;
    };
    let field = |i| u32::from_le_bytes([header[i], header[i + 1], header[i + 2], header[i + 3]]);
    header.len() >= PIXELS
        && bytes.checked_add(PIXELS) == Some(size)
        && field(0) == HEADER as u32
        && field(4) as usize == width
        && field(8) as usize == height
        && field(12) == ((32 << 16) | 1)
        && field(16) == 3
        && field(20) as usize == bytes
        && field(32) == 0
        && header[40..52] == MASKS
        && field(52) == 0
        && field(112) == 0
        && field(116) == 0
        && header[HEADER..PIXELS] == MASKS
}

fn restore_pixels(rgba: &mut [u8], width: usize, dib: &[u8]) {
    // The accepted format is bottom-up BGRX, without an alpha mask.
    for (dest, src) in rgba
        .chunks_exact_mut(width * 4)
        .zip(dib[PIXELS..].chunks_exact(width * 4).rev())
    {
        for (out, px) in dest.chunks_exact_mut(4).zip(src.chunks_exact(4)) {
            out.copy_from_slice(&[px[2], px[1], px[0], 255]);
        }
    }
}

pub(super) fn correct_windows_bitmap(
    mut data: Vec<ClipboardData>,
    sequence: Option<NonZeroU32>,
) -> ResultType<Vec<ClipboardData>> {
    let Some(ClipboardData::Image(ImageData::Rgba(image))) = data
        .iter_mut()
        .find(|v| matches!(v, ClipboardData::Image(ImageData::Rgba(_))))
    else {
        return Ok(data);
    };
    if sequence.is_none() || image.width == 0 || image.height == 0 {
        return Ok(data);
    }
    let _clipboard = Clipboard::new_attempts(3).map_err(|e| anyhow!("Bitmap unavailable: {e}"))?;
    if raw::seq_num() != sequence {
        return Ok(Vec::new());
    }
    let Some(size) = raw::size(CF_DIBV5).map(|n| n.get()) else {
        return Ok(data);
    };
    if image.bytes.len().checked_add(PIXELS) != Some(size) {
        return Ok(data);
    }
    let mut header = [0u8; PIXELS];
    if raw::get(CF_DIBV5, &mut header).map_err(|e| anyhow!("Bitmap header unavailable: {e}"))?
        == PIXELS
        && repeated_masks(&header, image.width, image.height, size)
    {
        let mut dib = vec![0; size];
        if raw::get(CF_DIBV5, &mut dib).map_err(|e| anyhow!("Bitmap unavailable: {e}"))? != size {
            return Err(anyhow!("Incomplete clipboard bitmap"));
        }
        restore_pixels(image.bytes.to_mut(), image.width, &dib);
    }
    Ok(data)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bitfields_from_windows_preserve_the_top_left_and_last_pixel() {
        let mut dib = vec![0u8; PIXELS + 16];
        for (offset, value) in [
            (0, 124u32),
            (4, 2),
            (8, 2),
            (12, 0x200001),
            (16, 3),
            (20, 16),
        ] {
            dib[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
        }
        dib[40..52].copy_from_slice(&MASKS);
        dib[HEADER..PIXELS].copy_from_slice(&MASKS);
        dib[PIXELS..].copy_from_slice(&[9, 8, 7, 0, 12, 11, 10, 0, 3, 2, 1, 0, 6, 5, 4, 0]);
        assert!(repeated_masks(&dib, 2, 2, dib.len()));
        let mut rgba = [0u8; 16];
        restore_pixels(&mut rgba, 2, &dib);
        assert_eq!(
            rgba,
            [1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255]
        );
        assert!(!repeated_masks(&dib, 2, 2, HEADER + 16));
    }
}
