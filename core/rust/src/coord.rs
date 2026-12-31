//! Coordinate rescaling between a downscaled screenshot and the
//! real display (Phase 6).
//!
//! The Go brain returns screenshots at most [`MAX_SCREEN_WIDTH`]
//! pixels wide and now reports `width`/`height`,
//! `original_width`/`original_height` and `downscale_factor`
//! (= returned width / original width, so 0.5 for 2560 → 1280).
//! A planner therefore names points inside the *returned* image,
//! while an executor must click the *real* display. This module is
//! the pure arithmetic every surface must agree on for that
//! conversion — and its inverse, for showing a real point inside a
//! thumbnail. No capture, no execution, no floats stored anywhere:
//! points are rounded to the nearest pixel and clamped into the
//! target bounds, so a planner point on the image edge can never
//! become an off-screen click.
//!
//! Honest limits: this assumes the image is the whole display,
//! uniformly scaled with aspect kept (what the brain's downscale
//! does). It does not model multi-monitor offsets, display
//! scaling factors, or letterboxing — a caller with those must
//! apply its own offset before/after rescaling. The `-1, -1`
//! "current pointer" sentinel is not a point: [`rescale_point`]
//! returns `None` for negative coordinates so callers handle the
//! sentinel explicitly instead of scaling it into a real click.

/// Widest screenshot the brain returns; wider captures are
/// downscaled, keeping aspect. Mirrors `MaxScreenWidth` in the Go
/// brain and `max_screen_width()` in `zepa/stream-privacy.zp`.
pub const MAX_SCREEN_WIDTH: u32 = 1280;

/// A pixel size: an image, a display, or a thumbnail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Size {
    pub width: u32,
    pub height: u32,
}

impl Size {
    pub fn new(width: u32, height: u32) -> Size {
        Size { width, height }
    }

    /// True when either dimension is zero — such a size cannot be
    /// scaled to or from.
    pub fn is_empty(&self) -> bool {
        self.width == 0 || self.height == 0
    }
}

/// The size `original` becomes when downscaled to at most
/// `max_width` wide, keeping aspect, height rounded to the
/// nearest pixel (at least 1). Already-narrow sizes are returned
/// unchanged; an empty size or `max_width` of 0 returns the
/// original. Mirrors `scaledSize` in the Go brain exactly.
pub fn scaled_size(original: Size, max_width: u32) -> Size {
    if original.is_empty() || max_width == 0 || original.width <= max_width {
        return original;
    }
    let height = ((original.height as u64 * max_width as u64 + (original.width / 2) as u64)
        / original.width as u64)
        .max(1);
    Size::new(max_width, height as u32)
}

/// `returned_width / original_width`: 0.5 for 2560 → 1280, 1.0
/// when unchanged. `None` when either width is 0 or the returned
/// image is wider than the original (that is not a downscale, and
/// reporting a factor above 1 would invite wrong rescaling).
/// Divide an image point by this factor to get the display point;
/// [`image_to_screen`] does that with rounding and clamping.
pub fn downscale_factor(original_width: u32, returned_width: u32) -> Option<f64> {
    if original_width == 0 || returned_width == 0 || returned_width > original_width {
        return None;
    }
    Some(returned_width as f64 / original_width as f64)
}

/// Rescale one axis: `value` in a `from`-wide space becomes the
/// nearest pixel in a `to`-wide space, clamped to `0..to`.
/// `None` for a negative value or an empty space.
fn rescale_axis(value: i32, from: u32, to: u32) -> Option<i32> {
    if value < 0 || from == 0 || to == 0 {
        return None;
    }
    let scaled = (value as i64 * to as i64 + (from / 2) as i64) / from as i64;
    Some(scaled.clamp(0, to as i64 - 1) as i32)
}

/// Rescale a point from one pixel space to another (for example
/// returned-image → real display), rounding to the nearest pixel
/// and clamping into the target bounds. `None` when either size
/// is empty or a coordinate is negative (the `-1, -1` current-
/// pointer sentinel must be handled by the caller, never scaled).
pub fn rescale_point(x: i32, y: i32, from: Size, to: Size) -> Option<(i32, i32)> {
    if from.is_empty() || to.is_empty() {
        return None;
    }
    Some((
        rescale_axis(x, from.width, to.width)?,
        rescale_axis(y, from.height, to.height)?,
    ))
}

/// A point a planner named inside the returned (downscaled) image
/// becomes the point to click on the real display.
pub fn image_to_screen(x: i32, y: i32, image: Size, original: Size) -> Option<(i32, i32)> {
    rescale_point(x, y, image, original)
}

/// A real display point becomes its position inside the returned
/// image (for drawing a marker on the screenshot the user sees).
pub fn screen_to_image(x: i32, y: i32, original: Size, image: Size) -> Option<(i32, i32)> {
    rescale_point(x, y, original, image)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scaled_size_matches_go_brain() {
        // Same cases as TestDownscalePNGMath in the Go brain.
        for (w, h, want_w, want_h) in [
            (2560, 1440, 1280, 720),
            (1920, 1080, 1280, 720),
            (2000, 3000, 1280, 1920),
            (1280, 800, 1280, 800),
            (800, 600, 800, 600),
            (4000, 10, 1280, 3),
        ] {
            assert_eq!(
                scaled_size(Size::new(w, h), MAX_SCREEN_WIDTH),
                Size::new(want_w, want_h),
                "{w}x{h}"
            );
        }
        assert_eq!(
            scaled_size(Size::new(0, 0), MAX_SCREEN_WIDTH),
            Size::new(0, 0)
        );
        assert_eq!(
            scaled_size(Size::new(2560, 1440), 0),
            Size::new(2560, 1440),
            "max_width 0 means no downscale, not a zero image"
        );
    }

    #[test]
    fn downscale_factor_values() {
        assert_eq!(downscale_factor(2560, 1280), Some(0.5));
        assert_eq!(downscale_factor(1280, 1280), Some(1.0));
        assert_eq!(downscale_factor(800, 800), Some(1.0));
        assert_eq!(downscale_factor(0, 1280), None);
        assert_eq!(downscale_factor(2560, 0), None);
        assert_eq!(
            downscale_factor(1280, 2560),
            None,
            "upscale is not a downscale"
        );
    }

    #[test]
    fn image_point_rescales_to_display() {
        let image = Size::new(1280, 720);
        let display = Size::new(2560, 1440);
        assert_eq!(image_to_screen(640, 360, image, display), Some((1280, 720)));
        assert_eq!(image_to_screen(0, 0, image, display), Some((0, 0)));
        // Last image pixel stays on the display, never past it.
        assert_eq!(
            image_to_screen(1279, 719, image, display),
            Some((2558, 1438))
        );
        // A point past the image edge clamps into the display.
        assert_eq!(
            image_to_screen(5000, 5000, image, display),
            Some((2559, 1439))
        );
        // Unchanged size is the identity.
        assert_eq!(image_to_screen(100, 50, display, display), Some((100, 50)));
    }

    #[test]
    fn screen_point_rescales_back_and_round_trips() {
        let image = Size::new(1280, 720);
        let display = Size::new(2560, 1440);
        assert_eq!(screen_to_image(1280, 720, display, image), Some((640, 360)));
        for (x, y) in [(0, 0), (100, 50), (640, 360), (1279, 719)] {
            let (sx, sy) = image_to_screen(x, y, image, display).unwrap();
            let (bx, by) = screen_to_image(sx, sy, display, image).unwrap();
            assert!(
                (bx - x).abs() <= 1 && (by - y).abs() <= 1,
                "round trip {x},{y} -> {sx},{sy} -> {bx},{by}"
            );
        }
    }

    #[test]
    fn sentinel_and_empty_sizes_are_refused() {
        let image = Size::new(1280, 720);
        let display = Size::new(2560, 1440);
        assert_eq!(image_to_screen(-1, -1, image, display), None);
        assert_eq!(image_to_screen(-1, 10, image, display), None);
        assert_eq!(rescale_point(10, 10, Size::new(0, 720), display), None);
        assert_eq!(rescale_point(10, 10, image, Size::new(2560, 0)), None);
    }

    #[test]
    fn portrait_and_odd_sizes_round_to_nearest() {
        // 1080x2400 phone screenshot downscaled to 1280 wide is
        // unchanged (already narrow); a 1440x3120 capture becomes
        // 1280x2773, and its centre maps back near the centre.
        let original = Size::new(1440, 3120);
        let image = scaled_size(original, MAX_SCREEN_WIDTH);
        assert_eq!(image, Size::new(1280, 2773));
        let (x, y) = image_to_screen(640, 1386, image, original).unwrap();
        assert!((x - 720).abs() <= 1 && (y - 1560).abs() <= 2, "{x},{y}");
    }
}
