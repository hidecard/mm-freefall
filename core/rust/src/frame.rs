//! Screen-frame change gate: decide whether a new frame is worth
//! sending to a planner at all.
//!
//! Streaming every captured frame to a model is slow, expensive and
//! a privacy leak. This module is the pure, std-only groundwork for
//! Phase 2 screen sharing: a frame is reduced to a small
//! [`FrameSignature`] (a 32×18 grid of average-luminance cells plus
//! an FNV-1a hash), and a [`ChangeGate`] compares each new signature
//! with the last one actually sent. Unchanged screens, a blinking
//! cursor, or a clock ticking over are skipped; a real change is
//! sent, but never more often than a minimum interval.
//!
//! Privacy groundwork: [`FrameSignature::masked`] zeroes every cell
//! that lies fully inside an excluded rectangle (a password manager
//! window, a private app, a notification area) *before* hashing or
//! comparing, so changes inside excluded regions neither trigger a
//! send nor leak into the hash. Note the "fully inside" rule: a cell
//! only partly covered by a rectangle keeps its (very coarse)
//! luminance, so callers should pad exclusion rectangles outward by
//! at least one cell. Masking here only affects the signature —
//! whoever captures and sends the real frame must still blank the
//! same rectangles in the pixels themselves.
//!
//! This module never captures anything. Callers hand it raw bytes
//! they already have; it returns a decision with a plain reason in
//! English and Burmese.

/// Signature grid width, in cells.
pub const GRID_WIDTH: usize = 32;
/// Signature grid height, in cells.
pub const GRID_HEIGHT: usize = 18;
/// Total cells in a signature (32×18 = 576).
pub const GRID_CELLS: usize = GRID_WIDTH * GRID_HEIGHT;
/// A cell counts as changed when its average luminance moves by
/// more than this (0–255 scale). Small enough to catch a dialog
/// opening, large enough to ignore anti-aliasing shimmer.
pub const CELL_CHANGE_DELTA: u8 = 16;
/// Default changed-cell fraction above which a frame is sent:
/// 2% of 576 cells is about 12 cells — more than a cursor blink or
/// a seconds clock, less than a window opening.
pub const DEFAULT_THRESHOLD: f32 = 0.02;
/// Default minimum gap between sent frames, in milliseconds.
pub const DEFAULT_MIN_INTERVAL_MS: u64 = 750;

/// A rectangle in frame pixels, for masking excluded regions.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MaskRect {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

impl MaskRect {
    pub fn new(x: u32, y: u32, width: u32, height: u32) -> MaskRect {
        MaskRect {
            x,
            y,
            width,
            height,
        }
    }
}

/// A frame reduced to a 32×18 luminance grid plus its hash.
///
/// Two signatures are only comparable when they came from frames of
/// the same size; [`changed_ratio`] reports 1.0 (everything changed)
/// for different sizes, which forces a send — the safe direction.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FrameSignature {
    width: u32,
    height: u32,
    cells: [u8; GRID_CELLS],
    hash: u64,
}

impl FrameSignature {
    /// Signature from raw 8-bit grayscale bytes, row-major,
    /// `width * height` bytes exactly.
    pub fn from_gray(bytes: &[u8], width: u32, height: u32) -> Result<FrameSignature, String> {
        check_len(bytes.len(), width, height, 1, "gray")?;
        Ok(Self::build(width, height, |x, y| {
            bytes[(y * width + x) as usize]
        }))
    }

    /// Signature from raw RGBA bytes, row-major, 4 bytes per pixel.
    /// Alpha is ignored; luminance is ITU-R BT.601
    /// (`0.299R + 0.587G + 0.114B`, integer arithmetic).
    pub fn from_rgba(bytes: &[u8], width: u32, height: u32) -> Result<FrameSignature, String> {
        check_len(bytes.len(), width, height, 4, "RGBA")?;
        Ok(Self::build(width, height, |x, y| {
            let i = ((y * width + x) * 4) as usize;
            let (r, g, b) = (bytes[i] as u32, bytes[i + 1] as u32, bytes[i + 2] as u32);
            ((299 * r + 587 * g + 114 * b) / 1000) as u8
        }))
    }

    fn build(width: u32, height: u32, luminance: impl Fn(u32, u32) -> u8) -> FrameSignature {
        let mut cells = [0u8; GRID_CELLS];
        for cy in 0..GRID_HEIGHT {
            // Pixel rows covered by this cell row; a frame smaller
            // than the grid still samples at least one row/column.
            let y0 = cy as u32 * height / GRID_HEIGHT as u32;
            let y1 = ((cy as u32 + 1) * height / GRID_HEIGHT as u32)
                .max(y0 + 1)
                .min(height);
            for cx in 0..GRID_WIDTH {
                let x0 = cx as u32 * width / GRID_WIDTH as u32;
                let x1 = ((cx as u32 + 1) * width / GRID_WIDTH as u32)
                    .max(x0 + 1)
                    .min(width);
                let mut sum: u64 = 0;
                let mut count: u64 = 0;
                for y in y0..y1 {
                    for x in x0..x1 {
                        sum += luminance(x, y) as u64;
                        count += 1;
                    }
                }
                cells[cy * GRID_WIDTH + cx] = (sum / count.max(1)) as u8;
            }
        }
        FrameSignature {
            width,
            height,
            hash: fnv1a(&cells),
            cells,
        }
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    /// The 32×18 average-luminance cells, row-major.
    pub fn cells(&self) -> &[u8; GRID_CELLS] {
        &self.cells
    }

    /// FNV-1a 64-bit hash of the cells. Equal hashes almost always
    /// mean identical signatures; use [`changed_ratio`] for the
    /// decision, the hash is for cheap equality/logging.
    pub fn hash(&self) -> u64 {
        self.hash
    }

    /// A copy with every cell fully inside one of `rects` zeroed
    /// (and the hash recomputed). See the module docs: pad rects
    /// outward, partly-covered cells are kept.
    pub fn masked(&self, rects: &[MaskRect]) -> FrameSignature {
        let mut out = self.clone();
        out.apply_mask(rects);
        out
    }

    /// Zero, in place, every cell fully inside one of `rects`.
    pub fn apply_mask(&mut self, rects: &[MaskRect]) {
        if rects.is_empty() {
            return;
        }
        for cy in 0..GRID_HEIGHT {
            let y0 = cy as u32 * self.height / GRID_HEIGHT as u32;
            let y1 = (cy as u32 + 1) * self.height / GRID_HEIGHT as u32;
            for cx in 0..GRID_WIDTH {
                let x0 = cx as u32 * self.width / GRID_WIDTH as u32;
                let x1 = (cx as u32 + 1) * self.width / GRID_WIDTH as u32;
                let excluded = rects.iter().any(|r| {
                    x0 >= r.x
                        && y0 >= r.y
                        && x1 <= r.x.saturating_add(r.width)
                        && y1 <= r.y.saturating_add(r.height)
                });
                if excluded {
                    self.cells[cy * GRID_WIDTH + cx] = 0;
                }
            }
        }
        self.hash = fnv1a(&self.cells);
    }

    /// Fraction of cells changed versus `other`; see
    /// [`changed_ratio`].
    pub fn changed_ratio(&self, other: &FrameSignature) -> f32 {
        changed_ratio(self, other)
    }
}

fn check_len(
    len: usize,
    width: u32,
    height: u32,
    bytes_per_pixel: usize,
    kind: &str,
) -> Result<(), String> {
    if width == 0 || height == 0 {
        return Err(format!("frame size must not be zero, got {width}x{height}"));
    }
    let expected = width as usize * height as usize * bytes_per_pixel;
    if len != expected {
        return Err(format!(
            "{kind} frame {width}x{height} needs {expected} bytes, got {len}"
        ));
    }
    Ok(())
}

fn fnv1a(cells: &[u8; GRID_CELLS]) -> u64 {
    // FNV-1a 64-bit: std-only, no dependency, stable across runs.
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for &cell in cells.iter() {
        hash ^= cell as u64;
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// Fraction (0.0–1.0) of grid cells whose average luminance moved
/// by more than [`CELL_CHANGE_DELTA`] between two signatures.
/// Different frame sizes report 1.0: a resized screen is a new
/// screen, so send it.
pub fn changed_ratio(a: &FrameSignature, b: &FrameSignature) -> f32 {
    if a.width != b.width || a.height != b.height {
        return 1.0;
    }
    if a.hash == b.hash && a.cells == b.cells {
        return 0.0;
    }
    let changed = a
        .cells
        .iter()
        .zip(b.cells.iter())
        .filter(|(x, y)| x.abs_diff(**y) > CELL_CHANGE_DELTA)
        .count();
    changed as f32 / GRID_CELLS as f32
}

/// Should `next` be sent, ignoring timing? True when the changed
/// fraction is strictly above `threshold` (clamped to 0.0–1.0), so
/// an identical frame never sends even at threshold 0.
pub fn should_send(prev: &FrameSignature, next: &FrameSignature, threshold: f32) -> bool {
    changed_ratio(prev, next) > threshold.clamp(0.0, 1.0)
}

/// What the change gate decided for one frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FrameDecision {
    /// Changed enough, and the minimum interval has passed: send.
    Send,
    /// Not changed enough versus the last sent frame: skip.
    SkipUnchanged,
    /// Changed, but the last send was too recent: skip for now.
    /// The gate keeps comparing against the last *sent* frame, so
    /// the change is not lost — the next frame after the interval
    /// still sends.
    SkipTooSoon,
}

impl FrameDecision {
    pub fn as_str(&self) -> &'static str {
        match self {
            FrameDecision::Send => "SEND",
            FrameDecision::SkipUnchanged => "SKIP_UNCHANGED",
            FrameDecision::SkipTooSoon => "SKIP_TOO_SOON",
        }
    }
}

/// A change-gate verdict with the measured ratio and a plain reason
/// in English and Burmese, for UI/logs.
#[derive(Debug, Clone, PartialEq)]
pub struct ChangeDecision {
    pub decision: FrameDecision,
    /// Changed-cell fraction versus the last sent frame
    /// (1.0 for the first frame).
    pub changed_ratio: f32,
    pub reason_en: String,
    pub reason_mm: String,
}

/// Stateful gate: threshold + minimum interval + last sent frame.
///
/// Skipped frames never replace the remembered signature, so slow
/// drift accumulates against the last sent frame until it crosses
/// the threshold instead of being forgotten one small step at a
/// time. Timestamps are caller-supplied milliseconds (any clock,
/// as long as it only moves forward; a backwards step counts as
/// "no time passed").
#[derive(Debug, Clone)]
pub struct ChangeGate {
    pub threshold: f32,
    pub min_interval_ms: u64,
    pub last_sent_ms: Option<u64>,
    pub last_signature: Option<FrameSignature>,
}

impl Default for ChangeGate {
    fn default() -> ChangeGate {
        ChangeGate::new(DEFAULT_THRESHOLD, DEFAULT_MIN_INTERVAL_MS)
    }
}

impl ChangeGate {
    pub fn new(threshold: f32, min_interval_ms: u64) -> ChangeGate {
        ChangeGate {
            threshold: threshold.clamp(0.0, 1.0),
            min_interval_ms,
            last_sent_ms: None,
            last_signature: None,
        }
    }

    /// Forget the last sent frame; the next frame always sends.
    /// Call when screen sharing (re)starts or consent changes.
    pub fn reset(&mut self) {
        self.last_sent_ms = None;
        self.last_signature = None;
    }

    /// Decide for one frame at `now_ms`. On `Send` the gate
    /// remembers this frame and time; on either skip it remembers
    /// nothing new.
    pub fn decide(&mut self, now_ms: u64, frame: &FrameSignature) -> ChangeDecision {
        let Some(prev) = &self.last_signature else {
            self.remember(now_ms, frame);
            return ChangeDecision {
                decision: FrameDecision::Send,
                changed_ratio: 1.0,
                reason_en: "first frame of this screen share".to_string(),
                reason_mm: "မျက်နှာပြင် မျှဝေမှုရဲ့ ပထမဆုံး frame ပါ".to_string(),
            };
        };

        let ratio = changed_ratio(prev, frame);
        if ratio <= self.threshold {
            return ChangeDecision {
                decision: FrameDecision::SkipUnchanged,
                changed_ratio: ratio,
                reason_en: format!(
                    "screen barely changed ({:.1}% of cells, threshold {:.1}%)",
                    ratio * 100.0,
                    self.threshold * 100.0
                ),
                reason_mm: "မျက်နှာပြင် သိပ်မပြောင်းလဲသေးပါ".to_string(),
            };
        }

        let elapsed = self
            .last_sent_ms
            .map(|last| now_ms.saturating_sub(last))
            .unwrap_or(u64::MAX);
        if elapsed < self.min_interval_ms {
            return ChangeDecision {
                decision: FrameDecision::SkipTooSoon,
                changed_ratio: ratio,
                reason_en: format!(
                    "screen changed ({:.1}% of cells) but last frame was sent {}ms ago (minimum {}ms)",
                    ratio * 100.0,
                    elapsed,
                    self.min_interval_ms
                ),
                reason_mm: "မျက်နှာပြင် ပြောင်းသွားပေမဲ့ နောက်ဆုံး ပို့ထားတာ မကြာသေးပါ"
                    .to_string(),
            };
        }

        self.remember(now_ms, frame);
        ChangeDecision {
            decision: FrameDecision::Send,
            changed_ratio: ratio,
            reason_en: format!("screen changed ({:.1}% of cells)", ratio * 100.0),
            reason_mm: "မျက်နှာပြင် ပြောင်းလဲသွားပါပြီ".to_string(),
        }
    }

    fn remember(&mut self, now_ms: u64, frame: &FrameSignature) {
        self.last_sent_ms = Some(now_ms);
        self.last_signature = Some(frame.clone());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const W: u32 = 320;
    const H: u32 = 180;

    fn gray(fill: u8) -> Vec<u8> {
        vec![fill; (W * H) as usize]
    }

    fn sig(bytes: &[u8]) -> FrameSignature {
        FrameSignature::from_gray(bytes, W, H).unwrap()
    }

    #[test]
    fn identical_frames_skip() {
        let a = sig(&gray(120));
        let b = sig(&gray(120));
        assert_eq!(a.hash(), b.hash());
        assert_eq!(changed_ratio(&a, &b), 0.0);
        assert!(!should_send(&a, &b, DEFAULT_THRESHOLD));
        assert!(!should_send(&a, &b, 0.0), "identical never sends");

        let mut gate = ChangeGate::default();
        assert_eq!(gate.decide(0, &a).decision, FrameDecision::Send);
        let d = gate.decide(10_000, &b);
        assert_eq!(d.decision, FrameDecision::SkipUnchanged);
        assert!(!d.reason_en.is_empty() && !d.reason_mm.is_empty());
    }

    #[test]
    fn small_change_below_threshold_skips() {
        // One cell (10x10 px here) flips: 1/576 ≈ 0.17% < 2%.
        let mut bytes = gray(120);
        for y in 0..10 {
            for x in 0..10 {
                bytes[(y * W + x) as usize] = 255;
            }
        }
        let a = sig(&gray(120));
        let b = sig(&bytes);
        let ratio = changed_ratio(&a, &b);
        assert!(ratio > 0.0 && ratio < DEFAULT_THRESHOLD, "ratio {ratio}");
        assert!(!should_send(&a, &b, DEFAULT_THRESHOLD));

        let mut gate = ChangeGate::default();
        gate.decide(0, &a);
        assert_eq!(
            gate.decide(10_000, &b).decision,
            FrameDecision::SkipUnchanged
        );
    }

    #[test]
    fn big_change_sends() {
        let mut bytes = gray(120);
        for px in bytes.iter_mut().skip((W * H / 2) as usize) {
            *px = 240; // bottom half brightens
        }
        let a = sig(&gray(120));
        let b = sig(&bytes);
        assert!(changed_ratio(&a, &b) > 0.4);
        assert!(should_send(&a, &b, DEFAULT_THRESHOLD));

        let mut gate = ChangeGate::default();
        gate.decide(0, &a);
        let d = gate.decide(10_000, &b);
        assert_eq!(d.decision, FrameDecision::Send);
        assert_eq!(gate.last_sent_ms, Some(10_000));
    }

    #[test]
    fn too_soon_skips_then_sends_after_interval() {
        let a = sig(&gray(40));
        let b = sig(&gray(220));
        let mut gate = ChangeGate::new(DEFAULT_THRESHOLD, 750);
        assert_eq!(gate.decide(1_000, &a).decision, FrameDecision::Send);
        let soon = gate.decide(1_200, &b);
        assert_eq!(soon.decision, FrameDecision::SkipTooSoon);
        assert!(!soon.reason_mm.is_empty());
        // The skipped change is not forgotten: after the interval
        // the same frame sends, compared with the last sent one.
        assert_eq!(gate.decide(1_800, &b).decision, FrameDecision::Send);
        // Backwards clock counts as no time passed.
        assert_eq!(gate.decide(500, &a).decision, FrameDecision::SkipTooSoon);
    }

    #[test]
    fn masked_region_change_is_ignored() {
        // Right half is an excluded (private) region.
        let mask = [MaskRect::new(W / 2, 0, W / 2, H)];
        let a = sig(&gray(100)).masked(&mask);
        let mut bytes = gray(100);
        for y in 0..H {
            for x in W / 2..W {
                bytes[(y * W + x) as usize] = 255;
            }
        }
        let b = sig(&bytes).masked(&mask);
        assert_eq!(changed_ratio(&a, &b), 0.0);
        assert_eq!(a.hash(), b.hash());

        let mut gate = ChangeGate::default();
        gate.decide(0, &a);
        assert_eq!(
            gate.decide(10_000, &b).decision,
            FrameDecision::SkipUnchanged
        );

        // A change outside the mask still sends.
        let mut bytes = gray(100);
        for px in bytes.iter_mut().take((W * H / 2) as usize) {
            *px = 250;
        }
        let c = sig(&bytes).masked(&mask);
        assert_eq!(gate.decide(20_000, &c).decision, FrameDecision::Send);
    }

    #[test]
    fn rgba_and_gray_agree_and_bad_input_errors() {
        // Pure green: luminance 587*255/1000 = 149.
        let rgba: Vec<u8> = (0..W * H).flat_map(|_| [0u8, 255, 0, 255]).collect();
        let from_rgba = FrameSignature::from_rgba(&rgba, W, H).unwrap();
        let from_gray = sig(&gray(149));
        assert_eq!(changed_ratio(&from_rgba, &from_gray), 0.0);

        assert!(FrameSignature::from_gray(&[0u8; 10], W, H).is_err());
        assert!(FrameSignature::from_rgba(&gray(0), W, H).is_err());
        assert!(FrameSignature::from_gray(&[], 0, H).is_err());

        // Different size = new screen = everything changed.
        let small = FrameSignature::from_gray(&vec![100u8; 64 * 36], 64, 36).unwrap();
        assert_eq!(changed_ratio(&from_gray, &small), 1.0);
    }

    #[test]
    fn reset_makes_next_frame_send() {
        let a = sig(&gray(90));
        let mut gate = ChangeGate::default();
        gate.decide(0, &a);
        gate.reset();
        assert_eq!(gate.decide(10, &a).decision, FrameDecision::Send);
    }
}
