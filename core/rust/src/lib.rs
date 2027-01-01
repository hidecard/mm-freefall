//! Mm Freefall core — the shared, testable rules of the agent.
//!
//! Smith's own voice + screen agent, built from scratch. This crate
//! is the part every surface must agree on:
//!
//! - [`action`] — the one-command-per-line protocol (`click 640 360`,
//!   `type hello`, `scroll down`, …) with a tolerant parser.
//! - [`grammar`] — instant commands in English and Burmese that
//!   never need a planner model ("scroll down", "အောက်ဆင်း").
//! - [`gate`] — the safety gate every action passes before any
//!   executor may perform it (passwords refused, send/delete/pay
//!   confirmed, off-screen coordinates refused).
//! - [`mode`] — DryRun / Guide / Background / Drive.
//! - [`decider`] — small heuristics (is it risky, does it look done,
//!   was that speech meant for the agent) plus the structured
//!   decider: `for_me`/`done`/`risky`/`stale` verdicts, strict JSON
//!   parsing of planner decisions, and the rule that a decision
//!   never downgrades a gate refusal.
//! - [`timing`] — the six clocks (observation / transport /
//!   inference / dispatch / app / feedback) with median/p95 summary.
//! - [`frame`] — screen-frame change gate (Phase 2): downsampled
//!   luminance signature, changed ratio, threshold + minimum
//!   interval, exclusion-rectangle masking. Pure; never captures.
//! - [`live`] — live-session state machine (Phase 3): consent to
//!   start, stop from anywhere, user-touch pause, Esc-twice stop,
//!   turn/time caps, EN + MM labels and refusal reasons.
//! - [`bench`] — ring log of the last 20 runs (plan/decide/execute
//!   timings + outcome) with median/p95 summary and a text table.
//! - [`notes`] — per-app notes policy: caps, request matching, and
//!   the delimited untrusted prompt block that can never override
//!   safety rules or confirmations.
//! - [`pack`] — community pack parser + validator (Phase 4):
//!   instant / app-notes / policy packs in the shared plain-text
//!   format; instant packs carry low-risk actions only, and no
//!   pack may disable confirmations or consent.
//! - [`platform`] — platform capability matrix (Phase 5): voice /
//!   screen / execution / guide-only per platform, mirroring the
//!   Flutter app's `platform_capabilities.dart`, with EN + MM
//!   limit lines.
//! - [`tts`] — speak policy (Phase 5): only a short result summary
//!   may be spoken aloud, never passwords/secrets/screen text;
//!   locale follows the text (en-US / my-MM), length capped.
//! - [`stream`] — stream session + privacy policy (Phase 6):
//!   consent to start, private mode blocks capture, excluded
//!   apps are never compared, stricter plan-image blocking,
//!   frame counters, signature deleted on stop.
//! - [`coord`] — coordinate rescaling (Phase 6): downscaled
//!   screenshot points ↔ real display points, downscale factor,
//!   rounding + clamping, `-1,-1` sentinel refused.
//! - [`update`] — update-check rules (Phase 7): semver
//!   parse/compare, update verdict (prereleases never offered),
//!   release-asset pick by platform. Pure; downloads nothing.
//! - [`voice`] — WAV header parse/validate (Phase 7): sample
//!   rate / channels / bits report, whisper-ideal 16 kHz mono
//!   16-bit PCM, warnings or plain EN + MM refusals.
//! - [`history`] — opt-in history policy + ring (Phase 8): off by
//!   default, memory only, secret-shaped values redacted before
//!   storage, last 20 entries, text/JSON export.
//! - [`diagnostics`] — v1.0 diagnostics checklist (Phase 10):
//!   the pure mirror of the Go doctor's `v1_checklist` (ready /
//!   action_needed / optional / not_available per surface).
//! - [`routine`] — routines (Phase 11, import Phase 12): named
//!   saved step sequences, explicit-save only, memory only,
//!   validated + gated at save time (secrets rejected, risky
//!   steps marked needs_confirmation), capped book that refuses
//!   instead of evicting, text/JSON export, atomic import that
//!   re-validates/re-gates every routine. Saving is not consent;
//!   nothing here runs or schedules a routine.
//! - [`overlay_schedule`] — overlay + schedule policy (Phase 12):
//!   overlay is opt-in display/control only (denied/unknown
//!   permission = in-app only, visibility/timeout never confirms),
//!   a schedule is a reminder only and never auto-runs or catches
//!   up; running needs fresh confirmation + mode + gate.
//! - [`bundled`] — bundled-Zepa source precedence (Phase 9):
//!   explicit off > env pair > bundled beside the brain > off,
//!   plus Android split-per-ABI asset names. Pure; runs nothing.
//! - [`transcript`] — partial/final transcript buffer, wake/stop
//!   phrases EN + MM, and the start-planning-while-talking
//!   heuristic (speculative only; execution needs the final text).
//!
//! Hard limits, by design: **std only, no network, and this crate
//! never executes real input.** It plans and judges; executors live
//! elsewhere (Go brain on desktop, Android accessibility on phone,
//! Flutter UI on top). The same rules are mirrored for humans in the
//! Zepa packs under `zepa/` at the repo root.

pub mod action;
pub mod bench;
pub mod bundled;
pub mod coord;
pub mod decider;
pub mod diagnostics;
pub mod frame;
pub mod gate;
pub mod grammar;
pub mod history;
pub mod live;
pub mod mode;
pub mod notes;
pub mod overlay_schedule;
pub mod pack;
pub mod platform;
pub mod routine;
pub mod stream;
pub mod timing;
pub mod transcript;
pub mod tts;
pub mod update;
pub mod voice;

pub use action::Action;
pub use gate::{classify, GateDecision, Risk, ScreenBounds};
pub use grammar::{parse_request, parse_request_with_last};
pub use mode::Mode;

/// Crate version, as printed by `mm-freefall-core doctor`.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
