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
//! - [`decider`] — small heuristics: is it risky, does it look done,
//!   was that speech meant for the agent.
//! - [`timing`] — the six clocks (observation / transport /
//!   inference / dispatch / app / feedback) with median/p95 summary.
//!
//! Hard limits, by design: **std only, no network, and this crate
//! never executes real input.** It plans and judges; executors live
//! elsewhere (Go brain on desktop, Android accessibility on phone,
//! Flutter UI on top). The same rules are mirrored for humans in the
//! Zepa packs under `zepa/` at the repo root.

pub mod action;
pub mod decider;
pub mod gate;
pub mod grammar;
pub mod mode;
pub mod timing;

pub use action::Action;
pub use gate::{classify, GateDecision, Risk, ScreenBounds};
pub use grammar::{parse_request, parse_request_with_last};
pub use mode::Mode;

/// Crate version, as printed by `mm-freefall-core doctor`.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
