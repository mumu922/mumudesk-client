use serde_derive::{Deserialize, Serialize};
use tiny_skia::{FillRule, LineCap, LineJoin, Paint, PathBuilder, PixmapMut, Stroke, Transform};

pub(crate) const MAX_BYTES: usize = 80 * 1024;
const COLORS: [u32; 5] = [0xf44747, 0xffbf00, 0x13bf8c, 0x239bff, 0xffffff];

// Coordinates are physical pixels in the virtual desktop, including negative
// origins. Each message replaces only its author's current drawing.
#[derive(Debug, Serialize, Deserialize, Clone)]
struct Line(u8, u8, Vec<(i32, i32)>);

#[derive(Debug, Serialize, Deserialize, Clone)]
pub struct Drawing(Vec<Line>);

impl Drawing {
    pub(crate) fn decode(raw: &str) -> Option<Self> {
        if raw.len() > MAX_BYTES {
            return None;
        }
        let data = serde_json::from_str::<Self>(raw).ok()?;
        if data.0.len() > 64 {
            return None;
        }
        let mut total = 0;
        for Line(color, width, points) in &data.0 {
            total += points.len();
            if total > 4096
                || points.is_empty()
                || *color as usize >= COLORS.len()
                || !matches!(*width, 3 | 6 | 10)
                || points
                    .iter()
                    .any(|(x, y)| x.unsigned_abs() > 131072 || y.unsigned_abs() > 131072)
            {
                return None;
            }
        }
        Some(data)
    }

    pub(crate) fn paint(&self, surface: &mut PixmapMut, origin: (i32, i32)) {
        for Line(index, width, points) in &self.0 {
            let (Some(color), Some(first)) = (COLORS.get(*index as usize), points.first()) else {
                continue;
            };
            let mut paint = Paint::default();
            // Windows softbuffer stores BGRA pixels.
            paint.set_color_rgba8(*color as u8, (color >> 8) as u8, (color >> 16) as u8, 255);
            let local =
                |(x, y): &(i32, i32)| (*x as f32 - origin.0 as f32, *y as f32 - origin.1 as f32);
            let (x, y) = local(first);
            let mut path = PathBuilder::new();
            if points.len() == 1 {
                path.push_circle(x, y, *width as f32 * 0.5);
                if let Some(path) = path.finish() {
                    surface.fill_path(
                        &path,
                        &paint,
                        FillRule::Winding,
                        Transform::identity(),
                        None,
                    );
                }
            } else {
                path.move_to(x, y);
                for point in &points[1..] {
                    let (x, y) = local(point);
                    path.line_to(x, y);
                }
                let stroke = Stroke {
                    width: *width as f32,
                    line_cap: LineCap::Round,
                    line_join: LineJoin::Round,
                    ..Default::default()
                };
                if let Some(path) = path.finish() {
                    surface.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn line_and_dot_paint_at_physical_offsets_on_left_monitor() {
        let drawing = Drawing::decode("[[0,3,[[-98,3],[-88,3]]],[3,6,[[-94,10]]]]").unwrap();
        let mut surface = tiny_skia::Pixmap::new(16, 16).unwrap();
        drawing.paint(&mut surface.as_mut(), (-100, 0));
        assert_eq!(surface.pixel(6, 3).unwrap().blue(), 0xf4);
        assert_eq!(surface.pixel(6, 10).unwrap().red(), 0xff);
        assert_eq!(surface.pixel(15, 15).unwrap().alpha(), 0);
    }

    #[test]
    fn clear_is_valid_but_malformed_or_excessive_drawings_are_not() {
        assert!(Drawing::decode("[]").is_some());
        for payload in [
            "[[0,3,[]]]",
            "[[5,6,[[1,2]]]]",
            "[[1,255,[[2,2]]]]",
            "[[2,3,[[-2147483648,0]]]]",
            "null",
        ] {
            assert!(Drawing::decode(payload).is_none());
        }
        let overflow = serde_json::to_string(&vec![(0, 3, vec![(1, 2); 4097])]).unwrap();
        assert!(Drawing::decode(&overflow).is_none());
        let overflow = serde_json::to_string(&vec![(0, 3, [(1, 2)]); 65]).unwrap();
        assert!(Drawing::decode(&overflow).is_none());
    }
}
