//! Stream session + privacy policy (Phase 6): consent-gated
//! screen streaming rules, excluded apps, and private mode.
//!
//! Phase 2 gave the frame change-gate ([`crate::frame`]); this
//! module is the session around it. A [`StreamSession`] starts
//! only with explicit consent for that session, answers
//! changed/unchanged per submitted frame signature, counts what
//! it saw, and forgets the signature when it stops. It never
//! captures, never stores a frame, and never sends anything: the
//! caller captures, reduces each frame to a
//! [`FrameSignature`](crate::frame::FrameSignature), and only a
//! `changed` verdict is a reason to send that frame onward.
//!
//! Privacy policy ([`StreamPolicy`]), checked *before* a frame is
//! compared, mirroring the Go brain's `/v1/stream/session`:
//!
//! - **Private mode blocks capture outright.** A session cannot
//!   start in private mode, and turning it on mid-session blocks
//!   every further frame (counted as blocked, signature
//!   untouched) until it is turned off or the session stops.
//! - **Excluded apps must never be seen.** A frame whose current
//!   app exactly matches the exclusion list (trimmed,
//!   case-insensitive — "Mail" does not block "Mailbox") is
//!   blocked the same way.
//! - **Planning from an attached image is stricter**
//!   ([`StreamPolicy::plan_screen_decision`]): with private mode
//!   on *or any exclusion list set*, the image must not be used,
//!   because the brain cannot verify an excluded app is absent
//!   from an image. Masking excluded regions out of the pixels is
//!   not implemented anywhere yet; blocking is the honest
//!   behaviour until it is.
//!
//! Every refusal and decision carries a plain reason in English
//! and Burmese, like the rest of the core.

use crate::frame::{ChangeGate, FrameDecision, FrameSignature};

/// Maximum apps on an exclusion list. Mirrors `MaxExcludedApps`
/// in the Go brain and `max_excluded_apps()` in
/// `zepa/stream-privacy.zp`.
pub const MAX_EXCLUDED_APPS: usize = 20;
/// Maximum characters in one excluded app name.
pub const MAX_EXCLUDED_APP_CHARS: usize = 100;

/// The privacy rules a stream session (or a plan request) runs
/// under: private mode plus the excluded-app list.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct StreamPolicy {
    pub private_mode: bool,
    excluded_apps: Vec<String>,
}

impl StreamPolicy {
    /// Build a policy, normalising the exclusion list: names are
    /// trimmed, empties dropped, duplicates removed
    /// case-insensitively (first spelling kept). Over-cap lists
    /// and overlong names are an error, never silently truncated —
    /// a dropped exclusion would be a privacy leak.
    pub fn new(private_mode: bool, excluded_apps: &[&str]) -> Result<StreamPolicy, String> {
        if excluded_apps.len() > MAX_EXCLUDED_APPS {
            return Err(format!(
                "excluded_apps must contain at most {MAX_EXCLUDED_APPS} apps"
            ));
        }
        let mut out: Vec<String> = Vec::new();
        for name in excluded_apps {
            let name = name.trim();
            if name.is_empty() {
                continue;
            }
            if name.chars().count() > MAX_EXCLUDED_APP_CHARS {
                return Err(format!(
                    "each excluded_apps name must be at most {MAX_EXCLUDED_APP_CHARS} characters"
                ));
            }
            if !out.iter().any(|kept| kept.eq_ignore_ascii_case(name)) {
                out.push(name.to_string());
            }
        }
        Ok(StreamPolicy {
            private_mode,
            excluded_apps: out,
        })
    }

    pub fn excluded_apps(&self) -> &[String] {
        &self.excluded_apps
    }

    /// True when `current_app` exactly matches an excluded app
    /// (trimmed, case-insensitive). No substring matching.
    pub fn is_excluded(&self, current_app: &str) -> bool {
        let current_app = current_app.trim();
        !current_app.is_empty()
            && self
                .excluded_apps
                .iter()
                .any(|name| name.eq_ignore_ascii_case(current_app))
    }

    /// May a frame be captured/compared right now, given the
    /// foreground app when known? Private mode first, then the
    /// exclusion list.
    pub fn capture_decision(&self, current_app: Option<&str>) -> CaptureDecision {
        if self.private_mode {
            return CaptureDecision::BlockedPrivateMode;
        }
        if let Some(app) = current_app {
            if self.is_excluded(app) {
                return CaptureDecision::BlockedExcludedApp;
            }
        }
        CaptureDecision::Allowed
    }

    /// May an attached screenshot/description be used for
    /// planning? Stricter than capture: any exclusion list blocks
    /// it, because absence of an excluded app from an image
    /// cannot be verified here.
    pub fn plan_screen_decision(&self) -> CaptureDecision {
        if self.private_mode {
            return CaptureDecision::BlockedPrivateMode;
        }
        if !self.excluded_apps.is_empty() {
            return CaptureDecision::BlockedExcludedApp;
        }
        CaptureDecision::Allowed
    }
}

/// Whether capture/screen use may proceed, and if not, why not.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CaptureDecision {
    Allowed,
    BlockedPrivateMode,
    BlockedExcludedApp,
}

impl CaptureDecision {
    pub fn as_str(&self) -> &'static str {
        match self {
            CaptureDecision::Allowed => "allowed",
            CaptureDecision::BlockedPrivateMode => "blocked_private_mode",
            CaptureDecision::BlockedExcludedApp => "blocked_excluded_app",
        }
    }

    pub fn reason_en(&self) -> &'static str {
        match self {
            CaptureDecision::Allowed => "screen use is allowed",
            CaptureDecision::BlockedPrivateMode => {
                "private_mode is on, so screen capture is blocked"
            }
            CaptureDecision::BlockedExcludedApp => {
                "an excluded app must never be seen, so screen use is blocked"
            }
        }
    }

    pub fn reason_mm(&self) -> &'static str {
        match self {
            CaptureDecision::Allowed => "မျက်နှာပြင် သုံးခွင့် ရှိပါတယ်",
            CaptureDecision::BlockedPrivateMode => "private mode ဖွင့်ထားလို့ မျက်နှာပြင် ရိုက်ယူမှုကို ပိတ်ထားပါတယ်",
            CaptureDecision::BlockedExcludedApp => "ဖယ်ထားတဲ့ app ကို မမြင်ရလို့ မျက်နှာပြင် သုံးမှုကို ပိတ်ထားပါတယ်",
        }
    }
}

/// Why a stream operation was refused, EN + MM.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StreamRefusal {
    pub reason_en: String,
    pub reason_mm: String,
}

fn refusal(en: &str, mm: &str) -> StreamRefusal {
    StreamRefusal {
        reason_en: en.to_string(),
        reason_mm: mm.to_string(),
    }
}

/// What happened to one submitted frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StreamFrameOutcome {
    /// Changed enough, interval passed: worth sending onward.
    Changed,
    /// Barely changed versus the last changed frame: skip.
    Unchanged,
    /// Changed, but too soon after the last changed frame: skip;
    /// the change is not lost (see [`ChangeGate`]).
    TooSoon,
    /// Private mode: not compared at all.
    BlockedPrivateMode,
    /// Excluded app in front: not compared at all.
    BlockedExcludedApp,
}

impl StreamFrameOutcome {
    pub fn as_str(&self) -> &'static str {
        match self {
            StreamFrameOutcome::Changed => "changed",
            StreamFrameOutcome::Unchanged => "unchanged",
            StreamFrameOutcome::TooSoon => "too_soon",
            StreamFrameOutcome::BlockedPrivateMode => "blocked_private_mode",
            StreamFrameOutcome::BlockedExcludedApp => "blocked_excluded_app",
        }
    }
}

/// The verdict for one frame, with the counters after it.
/// Invariant: `frames_received == frames_changed +
/// frames_skipped + frames_blocked`.
#[derive(Debug, Clone, PartialEq)]
pub struct StreamFrameDecision {
    pub changed: bool,
    pub outcome: StreamFrameOutcome,
    /// Changed-cell fraction versus the last changed frame
    /// (1.0 for the first frame, 0.0 when blocked — a blocked
    /// frame is never compared, so no ratio exists).
    pub changed_ratio: f32,
    pub frames_received: u64,
    pub frames_changed: u64,
    pub frames_skipped: u64,
    pub frames_blocked: u64,
    pub reason_en: String,
    pub reason_mm: String,
}

/// A snapshot of a session, for status displays. Holds no frame
/// data — there is none to hold.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StreamStatus {
    pub active: bool,
    pub private_mode: bool,
    pub excluded_apps: Vec<String>,
    pub started_ms: Option<u64>,
    pub last_frame_ms: Option<u64>,
    pub frames_received: u64,
    pub frames_changed: u64,
    pub frames_skipped: u64,
    pub frames_blocked: u64,
}

/// One consent-gated stream session around a [`ChangeGate`].
///
/// Timestamps are caller-supplied milliseconds, as in
/// [`crate::frame`] and [`crate::live`]. The only frame-derived
/// state kept is the change-gate's last-changed signature (a
/// coarse 32×18 luminance grid); [`StreamSession::stop`] deletes
/// it and the counters.
#[derive(Debug, Clone)]
pub struct StreamSession {
    policy: StreamPolicy,
    gate: ChangeGate,
    active: bool,
    started_ms: Option<u64>,
    last_frame_ms: Option<u64>,
    frames_received: u64,
    frames_changed: u64,
    frames_skipped: u64,
    frames_blocked: u64,
}

impl StreamSession {
    pub fn new(policy: StreamPolicy) -> StreamSession {
        StreamSession::with_gate(policy, ChangeGate::default())
    }

    pub fn with_gate(policy: StreamPolicy, gate: ChangeGate) -> StreamSession {
        StreamSession {
            policy,
            gate,
            active: false,
            started_ms: None,
            last_frame_ms: None,
            frames_received: 0,
            frames_changed: 0,
            frames_skipped: 0,
            frames_blocked: 0,
        }
    }

    pub fn policy(&self) -> &StreamPolicy {
        &self.policy
    }

    pub fn is_active(&self) -> bool {
        self.active
    }

    /// Turn private mode on/off. Turning it on mid-session blocks
    /// every further frame until it is turned off; it does not
    /// silently stop the session or clear the counters, so the
    /// user sees exactly what was blocked.
    pub fn set_private_mode(&mut self, private_mode: bool) {
        self.policy.private_mode = private_mode;
    }

    /// Start the session. Needs explicit consent for this
    /// session, refuses in private mode, and refuses to start
    /// twice. Counters and the gate reset, so the first frame
    /// always counts as changed.
    pub fn start(&mut self, now_ms: u64, consent: bool) -> Result<(), StreamRefusal> {
        if self.policy.private_mode {
            return Err(refusal(
                "stream session refused: private_mode is on, so screen capture is blocked",
                "private mode ဖွင့်ထားလို့ stream session ကို မစတင်ပါ",
            ));
        }
        if !consent {
            return Err(refusal(
                "stream session refused: consent is required for this screen stream",
                "မျက်နှာပြင် stream အတွက် သဘောတူညီမှု လိုအပ်ပါတယ်",
            ));
        }
        if self.active {
            return Err(refusal(
                "a stream session is already active; stop it before starting another",
                "stream session တစ်ခု လည်နေပြီးသားပါ၊ အရင် ရပ်ပါ",
            ));
        }
        self.active = true;
        self.started_ms = Some(now_ms);
        self.last_frame_ms = None;
        self.frames_received = 0;
        self.frames_changed = 0;
        self.frames_skipped = 0;
        self.frames_blocked = 0;
        self.gate.reset();
        Ok(())
    }

    /// Stop the session and delete its signature and counters.
    /// Returns the final status (with `active: false`) when a
    /// session was running, `None` when there was nothing to stop.
    pub fn stop(&mut self) -> Option<StreamStatus> {
        if !self.active {
            return None;
        }
        let mut final_status = self.status();
        final_status.active = false;
        self.active = false;
        self.started_ms = None;
        self.last_frame_ms = None;
        self.frames_received = 0;
        self.frames_changed = 0;
        self.frames_skipped = 0;
        self.frames_blocked = 0;
        self.gate.reset();
        Some(final_status)
    }

    pub fn status(&self) -> StreamStatus {
        StreamStatus {
            active: self.active,
            private_mode: self.policy.private_mode,
            excluded_apps: self.policy.excluded_apps().to_vec(),
            started_ms: self.started_ms,
            last_frame_ms: self.last_frame_ms,
            frames_received: self.frames_received,
            frames_changed: self.frames_changed,
            frames_skipped: self.frames_skipped,
            frames_blocked: self.frames_blocked,
        }
    }

    /// Judge one frame. Privacy is checked before the signature
    /// is compared; a blocked frame is counted and otherwise
    /// untouched, so it can neither trigger a send nor poison the
    /// remembered signature.
    pub fn submit_frame(
        &mut self,
        now_ms: u64,
        frame: &FrameSignature,
        current_app: Option<&str>,
    ) -> Result<StreamFrameDecision, StreamRefusal> {
        if !self.active {
            return Err(refusal(
                "no stream session is active; start one with consent before sending frames",
                "stream session မလည်သေးပါ၊ သဘောတူညီမှုနဲ့ အရင် စတင်ပါ",
            ));
        }
        self.frames_received += 1;
        self.last_frame_ms = Some(now_ms);

        let blocked = match self.policy.capture_decision(current_app) {
            CaptureDecision::Allowed => None,
            CaptureDecision::BlockedPrivateMode => Some((
                StreamFrameOutcome::BlockedPrivateMode,
                "frame blocked: private_mode is on, so the frame was not compared",
                "private mode ဖွင့်ထားလို့ frame ကို မနှိုင်းယှဉ်ပါ",
            )),
            CaptureDecision::BlockedExcludedApp => Some((
                StreamFrameOutcome::BlockedExcludedApp,
                "frame blocked: the current app is on the exclusion list, so the frame was not compared",
                "လက်ရှိ app က ဖယ်ထားတဲ့စာရင်းထဲ ပါလို့ frame ကို မနှိုင်းယှဉ်ပါ",
            )),
        };
        if let Some((outcome, en, mm)) = blocked {
            self.frames_blocked += 1;
            return Ok(self.decision(false, outcome, 0.0, en, mm));
        }

        let gate_decision = self.gate.decide(now_ms, frame);
        let (changed, outcome) = match gate_decision.decision {
            FrameDecision::Send => (true, StreamFrameOutcome::Changed),
            FrameDecision::SkipUnchanged => (false, StreamFrameOutcome::Unchanged),
            FrameDecision::SkipTooSoon => (false, StreamFrameOutcome::TooSoon),
        };
        if changed {
            self.frames_changed += 1;
        } else {
            self.frames_skipped += 1;
        }
        Ok(self.decision(
            changed,
            outcome,
            gate_decision.changed_ratio,
            &gate_decision.reason_en,
            &gate_decision.reason_mm,
        ))
    }

    fn decision(
        &self,
        changed: bool,
        outcome: StreamFrameOutcome,
        changed_ratio: f32,
        reason_en: &str,
        reason_mm: &str,
    ) -> StreamFrameDecision {
        StreamFrameDecision {
            changed,
            outcome,
            changed_ratio,
            frames_received: self.frames_received,
            frames_changed: self.frames_changed,
            frames_skipped: self.frames_skipped,
            frames_blocked: self.frames_blocked,
            reason_en: reason_en.to_string(),
            reason_mm: reason_mm.to_string(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const W: u32 = 320;
    const H: u32 = 180;

    fn sig(fill: u8) -> FrameSignature {
        FrameSignature::from_gray(&vec![fill; (W * H) as usize], W, H).unwrap()
    }

    fn policy() -> StreamPolicy {
        StreamPolicy::new(false, &["Banking"]).unwrap()
    }

    #[test]
    fn policy_normalises_and_caps_exclusions() {
        let p = StreamPolicy::new(false, &[" Banking ", "", "banking", "Mail"]).unwrap();
        assert_eq!(p.excluded_apps(), ["Banking", "Mail"]);
        assert!(p.is_excluded(" BANKING "));
        assert!(!p.is_excluded("Banking App"), "no substring matching");
        assert!(!p.is_excluded(""));
        let many: Vec<&str> = vec!["app"; MAX_EXCLUDED_APPS + 1];
        assert!(StreamPolicy::new(false, &many).is_err());
        let long = "a".repeat(MAX_EXCLUDED_APP_CHARS + 1);
        assert!(StreamPolicy::new(false, &[&long]).is_err());
    }

    #[test]
    fn capture_and_plan_decisions_differ_on_exclusions() {
        let p = policy();
        assert_eq!(p.capture_decision(Some("Mail")), CaptureDecision::Allowed);
        assert_eq!(p.capture_decision(None), CaptureDecision::Allowed);
        assert_eq!(
            p.capture_decision(Some("banking")),
            CaptureDecision::BlockedExcludedApp
        );
        // Planning is stricter: any list blocks image use.
        assert_eq!(
            p.plan_screen_decision(),
            CaptureDecision::BlockedExcludedApp
        );
        let private = StreamPolicy::new(true, &[]).unwrap();
        assert_eq!(
            private.capture_decision(None),
            CaptureDecision::BlockedPrivateMode
        );
        assert_eq!(
            private.plan_screen_decision(),
            CaptureDecision::BlockedPrivateMode
        );
        let open = StreamPolicy::default();
        assert_eq!(open.plan_screen_decision(), CaptureDecision::Allowed);
        for d in [
            CaptureDecision::Allowed,
            CaptureDecision::BlockedPrivateMode,
            CaptureDecision::BlockedExcludedApp,
        ] {
            assert!(
                !d.as_str().is_empty() && !d.reason_en().is_empty() && !d.reason_mm().is_empty()
            );
        }
    }

    #[test]
    fn start_needs_consent_and_refuses_private_and_double() {
        let mut s = StreamSession::new(policy());
        let err = s.start(0, false).unwrap_err();
        assert!(err.reason_en.contains("consent") && !err.reason_mm.is_empty());
        assert!(!s.is_active());
        s.start(0, true).unwrap();
        assert!(s.start(1, true).is_err(), "double start refused");
        s.stop().unwrap();

        let mut private = StreamSession::new(StreamPolicy::new(true, &[]).unwrap());
        let err = private.start(0, true).unwrap_err();
        assert!(err.reason_en.contains("private_mode"));
        assert!(!private.is_active());
    }

    #[test]
    fn frames_change_skip_and_count() {
        let mut s = StreamSession::with_gate(
            policy(),
            ChangeGate::new(crate::frame::DEFAULT_THRESHOLD, 0),
        );
        assert!(s.submit_frame(0, &sig(40), None).is_err(), "not started");
        s.start(0, true).unwrap();
        let d = s.submit_frame(0, &sig(40), None).unwrap();
        assert!(d.changed && d.outcome == StreamFrameOutcome::Changed);
        let d = s.submit_frame(1_000, &sig(40), None).unwrap();
        assert!(!d.changed && d.outcome == StreamFrameOutcome::Unchanged);
        assert_eq!(d.changed_ratio, 0.0);
        let d = s.submit_frame(2_000, &sig(220), None).unwrap();
        assert!(d.changed && d.changed_ratio == 1.0);
        assert_eq!(
            (
                d.frames_received,
                d.frames_changed,
                d.frames_skipped,
                d.frames_blocked
            ),
            (3, 2, 1, 0)
        );
        assert!(!d.reason_en.is_empty() && !d.reason_mm.is_empty());
    }

    #[test]
    fn too_soon_frame_is_skipped_not_lost() {
        let mut s = StreamSession::new(policy()); // default 750ms interval
        s.start(0, true).unwrap();
        assert!(s.submit_frame(0, &sig(40), None).unwrap().changed);
        let d = s.submit_frame(200, &sig(220), None).unwrap();
        assert!(!d.changed && d.outcome == StreamFrameOutcome::TooSoon);
        let d = s.submit_frame(1_000, &sig(220), None).unwrap();
        assert!(d.changed, "same frame sends after the interval");
    }

    #[test]
    fn excluded_and_private_frames_block_without_poisoning() {
        let mut s = StreamSession::with_gate(
            policy(),
            ChangeGate::new(crate::frame::DEFAULT_THRESHOLD, 0),
        );
        s.start(0, true).unwrap();
        assert!(s.submit_frame(0, &sig(40), Some("Mail")).unwrap().changed);
        let d = s.submit_frame(1_000, &sig(220), Some("Banking")).unwrap();
        assert!(!d.changed && d.outcome == StreamFrameOutcome::BlockedExcludedApp);
        assert_eq!(d.changed_ratio, 0.0, "blocked frames are not compared");
        s.set_private_mode(true);
        let d = s.submit_frame(2_000, &sig(220), Some("Mail")).unwrap();
        assert!(!d.changed && d.outcome == StreamFrameOutcome::BlockedPrivateMode);
        s.set_private_mode(false);
        // Neither blocked frame updated the signature, so the
        // bright frame still counts as changed now.
        let d = s.submit_frame(3_000, &sig(220), Some("Mail")).unwrap();
        assert!(d.changed);
        assert_eq!(
            (
                d.frames_received,
                d.frames_changed,
                d.frames_skipped,
                d.frames_blocked
            ),
            (4, 2, 0, 2)
        );
    }

    #[test]
    fn stop_deletes_signature_and_counters() {
        let mut s = StreamSession::with_gate(
            policy(),
            ChangeGate::new(crate::frame::DEFAULT_THRESHOLD, 0),
        );
        assert!(s.stop().is_none(), "nothing to stop");
        s.start(100, true).unwrap();
        s.submit_frame(100, &sig(90), None).unwrap();
        let final_status = s.stop().unwrap();
        assert!(!final_status.active);
        assert_eq!(final_status.frames_received, 1);
        let status = s.status();
        assert!(!status.active && status.frames_received == 0 && status.started_ms.is_none());
        // A new session treats the same frame as its first.
        s.start(200, true).unwrap();
        let d = s.submit_frame(200, &sig(90), None).unwrap();
        assert!(d.changed && d.frames_received == 1);
    }
}
