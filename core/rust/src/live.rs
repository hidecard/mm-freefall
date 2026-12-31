//! Live-session state machine (Phase 3).
//!
//! A "live" session is the continuous voice + screen loop: the agent
//! listens, plans, acts, then listens again. This module owns only
//! the state and its guards — it captures nothing, hears nothing and
//! executes nothing. The surface (Flutter / Go brain) feeds it events
//! with caller-supplied millisecond timestamps, so every transition
//! is deterministic and testable without a clock.
//!
//! Guards, by design:
//!
//! - **Consent to start.** `start` refuses unless the caller passes
//!   explicit consent for this session; revoking consent mid-session
//!   stops the session.
//! - **Stop from anywhere.** `stop` works in every state, including
//!   `Paused`, and is idempotent.
//! - **User touch pauses.** When the user touches the device
//!   themselves, the agent must not fight them for control:
//!   `pause_on_user_touch` parks the session until `resume`.
//! - **Esc twice stops.** One Escape may be an ordinary keypress for
//!   the app in front; two within the window is the user saying
//!   "stop the agent".
//! - **Caps.** A session ends itself after a maximum number of turns
//!   or a maximum wall-clock duration, so a forgotten live session
//!   cannot run (and watch the screen) forever.
//!
//! Every refusal carries a plain reason in English and Burmese.

/// Default maximum turns (listen → plan → act cycles) per session.
pub const DEFAULT_MAX_TURNS: u32 = 50;
/// Default maximum session duration: 30 minutes.
pub const DEFAULT_MAX_DURATION_MS: u64 = 30 * 60 * 1_000;
/// Default window in which a second Escape means "stop".
pub const DEFAULT_ESC_TWICE_WINDOW_MS: u64 = 700;

/// Where a live session is in its loop.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LiveState {
    /// No session. The only way out is `start` (with consent).
    Idle,
    /// Waiting for / hearing the user's request.
    Listening,
    /// Deciding what to do (planner, decider, gate).
    Planning,
    /// Performing an approved action through an executor.
    Acting,
    /// Parked (user touch, or explicit pause). Nothing is captured,
    /// planned or acted on until `resume`.
    Paused,
    /// Session ended (stop, Esc-twice, consent revoked, or a cap).
    /// `start` may begin a fresh session; `reset` returns to `Idle`.
    Stopped,
}

impl LiveState {
    /// Stable machine name, e.g. `"listening"`.
    pub fn as_str(&self) -> &'static str {
        match self {
            LiveState::Idle => "idle",
            LiveState::Listening => "listening",
            LiveState::Planning => "planning",
            LiveState::Acting => "acting",
            LiveState::Paused => "paused",
            LiveState::Stopped => "stopped",
        }
    }

    /// Plain English label for the UI.
    pub fn label_en(&self) -> &'static str {
        match self {
            LiveState::Idle => "Not started",
            LiveState::Listening => "Listening",
            LiveState::Planning => "Thinking",
            LiveState::Acting => "Working",
            LiveState::Paused => "Paused",
            LiveState::Stopped => "Stopped",
        }
    }

    /// Plain Burmese label for the UI.
    pub fn label_mm(&self) -> &'static str {
        match self {
            LiveState::Idle => "မစတင်ရသေး",
            LiveState::Listening => "နားထောင်နေသည်",
            LiveState::Planning => "စဉ်းစားနေသည်",
            LiveState::Acting => "လုပ်ဆောင်နေသည်",
            LiveState::Paused => "ခဏရပ်ထားသည်",
            LiveState::Stopped => "ရပ်ထားသည်",
        }
    }

    /// Is a session in progress (including parked in `Paused`)?
    pub fn is_active(&self) -> bool {
        matches!(
            self,
            LiveState::Listening | LiveState::Planning | LiveState::Acting | LiveState::Paused
        )
    }
}

/// Session limits. Zero values are clamped to 1 by
/// [`LiveSession::with_config`]: a cap of zero would make every
/// session stillborn, which is a configuration bug, not a policy.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LiveConfig {
    pub max_turns: u32,
    pub max_duration_ms: u64,
    pub esc_twice_window_ms: u64,
}

impl Default for LiveConfig {
    fn default() -> LiveConfig {
        LiveConfig {
            max_turns: DEFAULT_MAX_TURNS,
            max_duration_ms: DEFAULT_MAX_DURATION_MS,
            esc_twice_window_ms: DEFAULT_ESC_TWICE_WINDOW_MS,
        }
    }
}

/// Why a transition was refused (or why the session stopped itself).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LiveRefusalKind {
    ConsentRequired,
    InvalidTransition,
    MaxTurnsReached,
    MaxDurationReached,
    ConsentRevoked,
}

/// A refused transition, explained in plain English and Burmese.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveRefusal {
    pub kind: LiveRefusalKind,
    pub reason_en: String,
    pub reason_mm: String,
}

impl LiveRefusal {
    fn new(kind: LiveRefusalKind, en: String, mm: &str) -> LiveRefusal {
        LiveRefusal {
            kind,
            reason_en: en,
            reason_mm: mm.to_string(),
        }
    }

    fn invalid(from: LiveState, what: &str) -> LiveRefusal {
        LiveRefusal::new(
            LiveRefusalKind::InvalidTransition,
            format!("cannot {what} while the live session is {}", from.as_str()),
            "ဒီအခြေအနေမှာ ဒီလိုလုပ်လို့ မရပါ",
        )
    }
}

/// What one Escape press did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EscOutcome {
    /// First press (or a press outside the window): remembered, but
    /// the session keeps running.
    FirstPress,
    /// Second press inside the window: the session has stopped.
    Stopped,
}

/// One live session. Timestamps are caller-supplied milliseconds
/// (any monotonic clock); the core never reads a clock itself.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveSession {
    config: LiveConfig,
    state: LiveState,
    /// State `resume` returns to (the state pause interrupted).
    resume_state: LiveState,
    turns: u32,
    started_at_ms: Option<u64>,
    last_esc_ms: Option<u64>,
    consent: bool,
    stop_reason: Option<LiveRefusal>,
}

impl Default for LiveSession {
    fn default() -> LiveSession {
        LiveSession::new()
    }
}

impl LiveSession {
    pub fn new() -> LiveSession {
        LiveSession::with_config(LiveConfig::default())
    }

    pub fn with_config(mut config: LiveConfig) -> LiveSession {
        config.max_turns = config.max_turns.max(1);
        config.max_duration_ms = config.max_duration_ms.max(1);
        config.esc_twice_window_ms = config.esc_twice_window_ms.max(1);
        LiveSession {
            config,
            state: LiveState::Idle,
            resume_state: LiveState::Listening,
            turns: 0,
            started_at_ms: None,
            last_esc_ms: None,
            consent: false,
            stop_reason: None,
        }
    }

    pub fn state(&self) -> LiveState {
        self.state
    }

    pub fn config(&self) -> LiveConfig {
        self.config
    }

    /// Completed turns (listen → plan → act cycles) this session.
    pub fn turns(&self) -> u32 {
        self.turns
    }

    pub fn consent_granted(&self) -> bool {
        self.consent
    }

    /// Why the session stopped itself (cap / revoked consent), if it
    /// did. A plain user `stop` leaves this `None`.
    pub fn stop_reason(&self) -> Option<&LiveRefusal> {
        self.stop_reason.as_ref()
    }

    /// Elapsed session time at `now_ms` (`None` before `start`).
    /// A backwards timestamp reads as zero elapsed, never negative.
    pub fn elapsed_ms(&self, now_ms: u64) -> Option<u64> {
        self.started_at_ms.map(|start| now_ms.saturating_sub(start))
    }

    /// Begin a session from `Idle` or `Stopped`. Refused without
    /// explicit consent for this session — consent is never assumed
    /// from a previous session.
    pub fn start(&mut self, now_ms: u64, consent: bool) -> Result<LiveState, LiveRefusal> {
        if !matches!(self.state, LiveState::Idle | LiveState::Stopped) {
            return Err(LiveRefusal::invalid(self.state, "start again"));
        }
        if !consent {
            return Err(LiveRefusal::new(
                LiveRefusalKind::ConsentRequired,
                "a live session needs your permission first; nothing is heard or seen until you allow it"
                    .to_string(),
                "live session စတင်ဖို့ ခွင့်ပြုချက် အရင်လိုပါတယ်၊ ခွင့်မပြုရင် ဘာမှ မကြား၊ မမြင်ပါ",
            ));
        }
        self.state = LiveState::Listening;
        self.resume_state = LiveState::Listening;
        self.turns = 0;
        self.started_at_ms = Some(now_ms);
        self.last_esc_ms = None;
        self.consent = true;
        self.stop_reason = None;
        Ok(self.state)
    }

    /// Withdraw consent. Mid-session this stops the session at once;
    /// outside a session it simply clears the flag.
    pub fn revoke_consent(&mut self) -> LiveState {
        self.consent = false;
        if self.state.is_active() {
            self.stop_reason = Some(LiveRefusal::new(
                LiveRefusalKind::ConsentRevoked,
                "permission was withdrawn, so the live session stopped".to_string(),
                "ခွင့်ပြုချက် ပြန်ရုပ်သိမ်းလိုက်လို့ live session ရပ်သွားပါတယ်",
            ));
            self.state = LiveState::Stopped;
        }
        self.state
    }

    /// Listening → Planning (a request is being decided).
    pub fn begin_planning(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        self.check_caps(now_ms)?;
        if self.state != LiveState::Listening {
            return Err(LiveRefusal::invalid(self.state, "start planning"));
        }
        self.state = LiveState::Planning;
        Ok(self.state)
    }

    /// Planning → Acting (an approved action is being performed).
    pub fn begin_acting(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        self.check_caps(now_ms)?;
        if self.state != LiveState::Planning {
            return Err(LiveRefusal::invalid(self.state, "start acting"));
        }
        self.state = LiveState::Acting;
        Ok(self.state)
    }

    /// Planning → Listening without acting (decider said done / stale
    /// / not for me). Does not count as a turn: nothing was done.
    pub fn abandon_plan(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        self.check_caps(now_ms)?;
        if self.state != LiveState::Planning {
            return Err(LiveRefusal::invalid(self.state, "abandon a plan"));
        }
        self.state = LiveState::Listening;
        Ok(self.state)
    }

    /// Acting → Listening, counting one completed turn. Reaching the
    /// turn cap stops the session instead (the refusal explains why,
    /// and `stop_reason` keeps it for the UI).
    pub fn finish_turn(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        if self.state != LiveState::Acting {
            return Err(LiveRefusal::invalid(self.state, "finish a turn"));
        }
        self.turns = self.turns.saturating_add(1);
        if self.turns >= self.config.max_turns {
            let refusal = LiveRefusal::new(
                LiveRefusalKind::MaxTurnsReached,
                format!(
                    "the live session reached its limit of {} turns and stopped; start a new session to continue",
                    self.config.max_turns
                ),
                "live session က သတ်မှတ်ထားတဲ့ အလှည့်အရေအတွက် ပြည့်သွားလို့ ရပ်သွားပါတယ်၊ ဆက်လုပ်ချင်ရင် အသစ် စတင်ပါ",
            );
            self.state = LiveState::Stopped;
            self.stop_reason = Some(refusal.clone());
            return Err(refusal);
        }
        self.check_caps(now_ms)?;
        self.state = LiveState::Listening;
        Ok(self.state)
    }

    /// Park the session (explicit pause). Remembers where to resume.
    pub fn pause(&mut self) -> Result<LiveState, LiveRefusal> {
        match self.state {
            LiveState::Listening | LiveState::Planning | LiveState::Acting => {
                self.resume_state = self.state;
                self.state = LiveState::Paused;
                Ok(self.state)
            }
            LiveState::Paused => Ok(self.state), // already parked
            other => Err(LiveRefusal::invalid(other, "pause")),
        }
    }

    /// The user touched the device themselves: pause, so the agent
    /// never fights them for control. Same as `pause`, named for the
    /// call site so surfaces cannot forget why they are pausing.
    pub fn pause_on_user_touch(&mut self) -> Result<LiveState, LiveRefusal> {
        self.pause()
    }

    /// Paused → the state pause interrupted. Caps still apply: a
    /// session that sat paused past its duration cap stops instead
    /// of resuming.
    pub fn resume(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        if self.state != LiveState::Paused {
            return Err(LiveRefusal::invalid(self.state, "resume"));
        }
        self.check_caps(now_ms)?;
        self.state = self.resume_state;
        Ok(self.state)
    }

    /// Stop from any state. Idempotent; also the stop-phrase path.
    pub fn stop(&mut self) -> LiveState {
        self.state = LiveState::Stopped;
        self.last_esc_ms = None;
        self.state
    }

    /// Stopped → Idle, clearing counters for a clean slate.
    pub fn reset(&mut self) -> Result<LiveState, LiveRefusal> {
        if self.state != LiveState::Stopped {
            return Err(LiveRefusal::invalid(self.state, "reset"));
        }
        self.state = LiveState::Idle;
        self.turns = 0;
        self.started_at_ms = None;
        self.last_esc_ms = None;
        self.consent = false;
        self.stop_reason = None;
        Ok(self.state)
    }

    /// One Escape press at `now_ms`. A second press within the
    /// configured window stops the session (from any active state,
    /// including `Paused`); a press outside the window simply
    /// becomes the new first press. Outside a session it is a
    /// refusal, so a stray Escape cannot stop what is not running —
    /// and cannot be banked toward a later session either.
    pub fn esc_pressed(&mut self, now_ms: u64) -> Result<EscOutcome, LiveRefusal> {
        if !self.state.is_active() {
            return Err(LiveRefusal::invalid(self.state, "stop with Escape"));
        }
        if let Some(last) = self.last_esc_ms {
            if now_ms.saturating_sub(last) <= self.config.esc_twice_window_ms {
                self.stop();
                return Ok(EscOutcome::Stopped);
            }
        }
        self.last_esc_ms = Some(now_ms);
        Ok(EscOutcome::FirstPress)
    }

    /// Periodic cap check for surfaces with a timer: stops the
    /// session (with a refusal explaining why) when the duration cap
    /// has passed, otherwise returns the current state.
    pub fn tick(&mut self, now_ms: u64) -> Result<LiveState, LiveRefusal> {
        self.check_caps(now_ms)?;
        Ok(self.state)
    }

    fn check_caps(&mut self, now_ms: u64) -> Result<(), LiveRefusal> {
        if !self.state.is_active() {
            return Ok(());
        }
        if let Some(elapsed) = self.elapsed_ms(now_ms) {
            if elapsed >= self.config.max_duration_ms {
                let refusal = LiveRefusal::new(
                    LiveRefusalKind::MaxDurationReached,
                    "the live session reached its time limit and stopped; start a new session to continue"
                        .to_string(),
                    "live session က သတ်မှတ်ထားတဲ့ အချိန် ပြည့်သွားလို့ ရပ်သွားပါတယ်၊ ဆက်လုပ်ချင်ရင် အသစ် စတင်ပါ",
                );
                self.state = LiveState::Stopped;
                self.stop_reason = Some(refusal.clone());
                return Err(refusal);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn started() -> LiveSession {
        let mut s = LiveSession::new();
        assert_eq!(s.start(1_000, true).unwrap(), LiveState::Listening);
        s
    }

    #[test]
    fn start_requires_consent_and_idle_or_stopped() {
        let mut s = LiveSession::new();
        let err = s.start(0, false).unwrap_err();
        assert_eq!(err.kind, LiveRefusalKind::ConsentRequired);
        assert!(!err.reason_en.is_empty() && !err.reason_mm.is_empty());
        assert_eq!(s.state(), LiveState::Idle);
        assert_eq!(s.start(0, true).unwrap(), LiveState::Listening);
        // Already running: a second start is refused, consent or not.
        assert_eq!(
            s.start(10, true).unwrap_err().kind,
            LiveRefusalKind::InvalidTransition
        );
        // After stop, a fresh start needs fresh consent.
        s.stop();
        assert_eq!(
            s.start(20, false).unwrap_err().kind,
            LiveRefusalKind::ConsentRequired
        );
        assert_eq!(s.start(20, true).unwrap(), LiveState::Listening);
        assert_eq!(s.turns(), 0);
    }

    #[test]
    fn happy_path_loop_and_turn_counter() {
        let mut s = started();
        for turn in 1..=3 {
            assert_eq!(s.begin_planning(2_000).unwrap(), LiveState::Planning);
            assert_eq!(s.begin_acting(2_100).unwrap(), LiveState::Acting);
            assert_eq!(s.finish_turn(2_200).unwrap(), LiveState::Listening);
            assert_eq!(s.turns(), turn);
        }
        // Planning can be abandoned without counting a turn.
        s.begin_planning(3_000).unwrap();
        assert_eq!(s.abandon_plan(3_100).unwrap(), LiveState::Listening);
        assert_eq!(s.turns(), 3);
    }

    #[test]
    fn invalid_transitions_refused_with_reasons() {
        let mut s = LiveSession::new();
        for err in [
            s.begin_planning(0).unwrap_err(),
            s.begin_acting(0).unwrap_err(),
            s.finish_turn(0).unwrap_err(),
            s.pause().unwrap_err(),
            s.resume(0).unwrap_err(),
            s.reset().unwrap_err(),
        ] {
            assert_eq!(err.kind, LiveRefusalKind::InvalidTransition);
            assert!(!err.reason_en.is_empty() && !err.reason_mm.is_empty());
        }
        let mut s = started();
        // Cannot act before planning, or finish before acting.
        assert!(s.begin_acting(1_100).is_err());
        assert!(s.finish_turn(1_100).is_err());
        assert!(s.resume(1_100).is_err());
        s.begin_planning(1_200).unwrap();
        assert!(s.begin_planning(1_300).is_err());
        assert!(s.finish_turn(1_300).is_err());
    }

    #[test]
    fn stop_from_any_state_is_idempotent() {
        for reach in 0..5 {
            let mut s = LiveSession::new();
            match reach {
                0 => {} // Idle
                1 => {
                    s.start(0, true).unwrap();
                }
                2 => {
                    s.start(0, true).unwrap();
                    s.begin_planning(1).unwrap();
                }
                3 => {
                    s.start(0, true).unwrap();
                    s.begin_planning(1).unwrap();
                    s.begin_acting(2).unwrap();
                }
                _ => {
                    s.start(0, true).unwrap();
                    s.pause().unwrap();
                }
            }
            assert_eq!(s.stop(), LiveState::Stopped, "reach {reach}");
            assert_eq!(s.stop(), LiveState::Stopped, "reach {reach} again");
            assert_eq!(s.reset().unwrap(), LiveState::Idle);
        }
    }

    #[test]
    fn user_touch_pauses_and_resume_returns_to_same_state() {
        let mut s = started();
        s.begin_planning(1_100).unwrap();
        s.begin_acting(1_200).unwrap();
        assert_eq!(s.pause_on_user_touch().unwrap(), LiveState::Paused);
        // While paused, the loop cannot advance.
        assert!(s.begin_planning(1_300).is_err());
        assert!(s.finish_turn(1_300).is_err());
        // Pausing again is a no-op, not an error.
        assert_eq!(s.pause().unwrap(), LiveState::Paused);
        assert_eq!(s.resume(1_400).unwrap(), LiveState::Acting);
        assert_eq!(s.finish_turn(1_500).unwrap(), LiveState::Listening);
        assert_eq!(s.turns(), 1);
    }

    #[test]
    fn esc_twice_window() {
        let mut s = started();
        assert_eq!(s.esc_pressed(2_000).unwrap(), EscOutcome::FirstPress);
        assert_eq!(s.state(), LiveState::Listening);
        // Second press inside the 700ms window stops.
        assert_eq!(s.esc_pressed(2_700).unwrap(), EscOutcome::Stopped);
        assert_eq!(s.state(), LiveState::Stopped);

        // Outside the window: the late press is a new first press.
        let mut s = started();
        assert_eq!(s.esc_pressed(2_000).unwrap(), EscOutcome::FirstPress);
        assert_eq!(s.esc_pressed(2_701).unwrap(), EscOutcome::FirstPress);
        assert_eq!(s.state(), LiveState::Listening);
        assert_eq!(s.esc_pressed(3_000).unwrap(), EscOutcome::Stopped);

        // Works while paused; refused outside a session (no banking).
        let mut s = started();
        s.pause().unwrap();
        assert_eq!(s.esc_pressed(5_000).unwrap(), EscOutcome::FirstPress);
        assert_eq!(s.esc_pressed(5_100).unwrap(), EscOutcome::Stopped);
        assert!(s.esc_pressed(5_200).is_err());
        let mut idle = LiveSession::new();
        assert!(idle.esc_pressed(0).is_err());
    }

    #[test]
    fn turn_cap_stops_session() {
        let mut s = LiveSession::with_config(LiveConfig {
            max_turns: 2,
            ..LiveConfig::default()
        });
        s.start(0, true).unwrap();
        for now in [100, 200] {
            s.begin_planning(now).unwrap();
            s.begin_acting(now).unwrap();
            let result = s.finish_turn(now);
            if now == 100 {
                assert_eq!(result.unwrap(), LiveState::Listening);
            } else {
                let err = result.unwrap_err();
                assert_eq!(err.kind, LiveRefusalKind::MaxTurnsReached);
                assert!(!err.reason_mm.is_empty());
            }
        }
        assert_eq!(s.state(), LiveState::Stopped);
        assert_eq!(s.turns(), 2);
        assert_eq!(
            s.stop_reason().unwrap().kind,
            LiveRefusalKind::MaxTurnsReached
        );
    }

    #[test]
    fn duration_cap_stops_on_tick_transition_and_resume() {
        let config = LiveConfig {
            max_duration_ms: 10_000,
            ..LiveConfig::default()
        };
        let mut s = LiveSession::with_config(config);
        s.start(1_000, true).unwrap();
        assert_eq!(s.tick(10_999).unwrap(), LiveState::Listening);
        let err = s.tick(11_000).unwrap_err();
        assert_eq!(err.kind, LiveRefusalKind::MaxDurationReached);
        assert_eq!(s.state(), LiveState::Stopped);
        // Once stopped, tick is quiet again.
        assert_eq!(s.tick(99_000).unwrap(), LiveState::Stopped);

        // A transition after the cap stops instead of proceeding.
        let mut s = LiveSession::with_config(config);
        s.start(0, true).unwrap();
        assert_eq!(
            s.begin_planning(10_000).unwrap_err().kind,
            LiveRefusalKind::MaxDurationReached
        );
        assert_eq!(s.state(), LiveState::Stopped);

        // Paused past the cap: resume stops instead of resuming.
        let mut s = LiveSession::with_config(config);
        s.start(0, true).unwrap();
        s.pause_on_user_touch().unwrap();
        assert_eq!(
            s.resume(10_000).unwrap_err().kind,
            LiveRefusalKind::MaxDurationReached
        );
        assert_eq!(s.state(), LiveState::Stopped);
    }

    #[test]
    fn revoke_consent_stops_and_labels_are_bilingual() {
        let mut s = started();
        assert!(s.consent_granted());
        assert_eq!(s.revoke_consent(), LiveState::Stopped);
        assert!(!s.consent_granted());
        assert_eq!(
            s.stop_reason().unwrap().kind,
            LiveRefusalKind::ConsentRevoked
        );
        for state in [
            LiveState::Idle,
            LiveState::Listening,
            LiveState::Planning,
            LiveState::Acting,
            LiveState::Paused,
            LiveState::Stopped,
        ] {
            assert!(!state.as_str().is_empty());
            assert!(!state.label_en().is_empty());
            assert!(!state.label_mm().is_empty());
        }
        assert!(LiveState::Paused.is_active());
        assert!(!LiveState::Idle.is_active());
        assert!(!LiveState::Stopped.is_active());
    }

    #[test]
    fn zero_config_values_are_clamped() {
        let s = LiveSession::with_config(LiveConfig {
            max_turns: 0,
            max_duration_ms: 0,
            esc_twice_window_ms: 0,
        });
        assert_eq!(s.config().max_turns, 1);
        assert_eq!(s.config().max_duration_ms, 1);
        assert_eq!(s.config().esc_twice_window_ms, 1);
    }
}
