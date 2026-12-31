//! Bench log (Phase 3): the last few runs, summarised.
//!
//! Where [`crate::timing`] breaks one step into six clocks, this
//! module keeps whole *runs*: how long planning, deciding and
//! executing took, and how the run ended. The log is a ring capped
//! at [`BENCH_CAP`] records — a benchmark history that grows
//! forever would become its own performance problem, and old runs
//! say little about the current build anyway.
//!
//! Pure arithmetic over caller-supplied numbers; nothing here runs
//! a benchmark, reads a clock, or touches the network.

use std::collections::VecDeque;

use crate::timing::StageSummary;

/// Maximum records kept; pushing past it evicts the oldest run.
pub const BENCH_CAP: usize = 20;

/// How a run ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RunOutcome {
    Completed,
    Failed,
    /// Stopped by the user (stop phrase, Esc-twice, touch-pause
    /// that never resumed, …).
    Stopped,
    /// The safety gate refused, or confirmation was declined.
    Refused,
}

impl RunOutcome {
    pub fn as_str(&self) -> &'static str {
        match self {
            RunOutcome::Completed => "completed",
            RunOutcome::Failed => "failed",
            RunOutcome::Stopped => "stopped",
            RunOutcome::Refused => "refused",
        }
    }

    pub fn label_en(&self) -> &'static str {
        match self {
            RunOutcome::Completed => "Completed",
            RunOutcome::Failed => "Failed",
            RunOutcome::Stopped => "Stopped",
            RunOutcome::Refused => "Refused",
        }
    }

    pub fn label_mm(&self) -> &'static str {
        match self {
            RunOutcome::Completed => "ပြီးဆုံးသည်",
            RunOutcome::Failed => "မအောင်မြင်ပါ",
            RunOutcome::Stopped => "ရပ်လိုက်သည်",
            RunOutcome::Refused => "ငြင်းပယ်သည်",
        }
    }
}

/// One run's phase timings, in milliseconds. `total_ms` is stored
/// (not just derived) because a real run's wall clock includes gaps
/// between phases; [`RunRecord::new`] fills it with the phase sum
/// when the caller has nothing better.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RunRecord {
    pub plan_ms: u64,
    pub decide_ms: u64,
    pub execute_ms: u64,
    pub total_ms: u64,
    pub outcome: RunOutcome,
}

impl RunRecord {
    /// Record with `total_ms` = plan + decide + execute (saturating).
    pub fn new(plan_ms: u64, decide_ms: u64, execute_ms: u64, outcome: RunOutcome) -> RunRecord {
        RunRecord {
            plan_ms,
            decide_ms,
            execute_ms,
            total_ms: plan_ms.saturating_add(decide_ms).saturating_add(execute_ms),
            outcome,
        }
    }

    /// Sum of the three phases (may differ from `total_ms` when the
    /// caller recorded a real wall clock with gaps).
    pub fn phases_sum_ms(&self) -> u64 {
        self.plan_ms
            .saturating_add(self.decide_ms)
            .saturating_add(self.execute_ms)
    }

    /// Name of the slowest phase in this run.
    pub fn slowest_phase(&self) -> &'static str {
        let phases = [
            ("plan", self.plan_ms),
            ("decide", self.decide_ms),
            ("execute", self.execute_ms),
        ];
        phases
            .iter()
            .max_by_key(|(_, ms)| *ms)
            .map(|(name, _)| *name)
            .unwrap_or("plan")
    }
}

/// Median/p95 (and min/max/mean) per phase over the kept runs,
/// reusing [`StageSummary`] so bench and timing agree on the maths.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BenchSummary {
    pub runs: usize,
    pub plan: StageSummary,
    pub decide: StageSummary,
    pub execute: StageSummary,
    pub total: StageSummary,
    pub completed: usize,
    pub failed: usize,
    pub stopped: usize,
    pub refused: usize,
}

/// Ring log of the most recent [`BENCH_CAP`] runs, oldest first.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct BenchLog {
    records: VecDeque<RunRecord>,
}

impl BenchLog {
    pub fn new() -> BenchLog {
        BenchLog {
            records: VecDeque::new(),
        }
    }

    /// Append a run, evicting the oldest when the cap is reached.
    pub fn push(&mut self, record: RunRecord) {
        if self.records.len() >= BENCH_CAP {
            self.records.pop_front();
        }
        self.records.push_back(record);
    }

    pub fn len(&self) -> usize {
        self.records.len()
    }

    pub fn is_empty(&self) -> bool {
        self.records.is_empty()
    }

    pub fn clear(&mut self) {
        self.records.clear();
    }

    /// Kept runs, oldest first.
    pub fn records(&self) -> impl Iterator<Item = &RunRecord> {
        self.records.iter()
    }

    /// Most recent run, if any.
    pub fn latest(&self) -> Option<&RunRecord> {
        self.records.back()
    }

    /// Per-phase summary; `None` for an empty log (no invented zeroes).
    pub fn summary(&self) -> Option<BenchSummary> {
        if self.records.is_empty() {
            return None;
        }
        let pick = |f: &dyn Fn(&RunRecord) -> u64| -> StageSummary {
            let values: Vec<u64> = self.records.iter().map(f).collect();
            StageSummary::of(&values)
        };
        let count =
            |outcome: RunOutcome| self.records.iter().filter(|r| r.outcome == outcome).count();
        Some(BenchSummary {
            runs: self.records.len(),
            plan: pick(&|r| r.plan_ms),
            decide: pick(&|r| r.decide_ms),
            execute: pick(&|r| r.execute_ms),
            total: pick(&|r| r.total_ms),
            completed: count(RunOutcome::Completed),
            failed: count(RunOutcome::Failed),
            stopped: count(RunOutcome::Stopped),
            refused: count(RunOutcome::Refused),
        })
    }

    /// Plain-text table for a terminal, log file or chat message.
    /// ASCII only, so it survives any font; the Burmese labels live
    /// on [`RunOutcome`] for the UI.
    pub fn format_table(&self) -> String {
        let Some(summary) = self.summary() else {
            return "bench: no runs recorded".to_string();
        };
        let mut out = String::new();
        out.push_str(&format!(
            "bench: last {} run(s) (completed {}, failed {}, stopped {}, refused {})\n",
            summary.runs, summary.completed, summary.failed, summary.stopped, summary.refused
        ));
        out.push_str(&format!(
            "{:<9} {:>9} {:>9} {:>9} {:>9} {:>9}\n",
            "phase", "median", "p95", "min", "max", "mean"
        ));
        for (name, stage) in [
            ("plan", summary.plan),
            ("decide", summary.decide),
            ("execute", summary.execute),
            ("total", summary.total),
        ] {
            out.push_str(&format!(
                "{:<9} {:>8.0}ms {:>8}ms {:>8}ms {:>8}ms {:>8.0}ms\n",
                name, stage.median_ms, stage.p95_ms, stage.min_ms, stage.max_ms, stage.mean_ms
            ));
        }
        // No trailing newline: callers print it their own way.
        out.trim_end_matches('\n').to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(plan: u64) -> RunRecord {
        RunRecord::new(plan, 10, 20, RunOutcome::Completed)
    }

    #[test]
    fn ring_evicts_oldest_at_cap() {
        let mut log = BenchLog::new();
        assert!(log.is_empty());
        assert!(log.summary().is_none());
        for plan in 0..(BENCH_CAP as u64 + 5) {
            log.push(record(plan));
        }
        assert_eq!(log.len(), BENCH_CAP);
        // Runs 0..5 were evicted; the oldest kept is plan=5.
        assert_eq!(log.records().next().unwrap().plan_ms, 5);
        assert_eq!(log.latest().unwrap().plan_ms, BENCH_CAP as u64 + 4);
        log.clear();
        assert!(log.is_empty());
        assert!(log.latest().is_none());
    }

    #[test]
    fn summary_median_and_p95_per_phase() {
        let mut log = BenchLog::new();
        for (plan, outcome) in [
            (100, RunOutcome::Completed),
            (200, RunOutcome::Completed),
            (300, RunOutcome::Failed),
            (400, RunOutcome::Refused),
        ] {
            log.push(RunRecord::new(plan, 50, 25, outcome));
        }
        let s = log.summary().unwrap();
        assert_eq!(s.runs, 4);
        assert_eq!(s.plan.median_ms, 250.0);
        assert_eq!(s.plan.p95_ms, 400);
        assert_eq!(s.plan.min_ms, 100);
        assert_eq!(s.plan.max_ms, 400);
        assert_eq!(s.decide.median_ms, 50.0);
        assert_eq!(s.execute.p95_ms, 25);
        // Totals are plan+75 each: 175, 275, 375, 475.
        assert_eq!(s.total.median_ms, 325.0);
        assert_eq!(s.total.p95_ms, 475);
        assert_eq!(s.completed, 2);
        assert_eq!(s.failed, 1);
        assert_eq!(s.stopped, 0);
        assert_eq!(s.refused, 1);
    }

    #[test]
    fn record_total_and_slowest_phase() {
        let r = RunRecord::new(900, 40, 60, RunOutcome::Stopped);
        assert_eq!(r.total_ms, 1_000);
        assert_eq!(r.phases_sum_ms(), 1_000);
        assert_eq!(r.slowest_phase(), "plan");
        // A caller-recorded wall clock may exceed the phase sum.
        let wall = RunRecord {
            total_ms: 1_500,
            ..r
        };
        assert_eq!(wall.phases_sum_ms(), 1_000);
        assert_eq!(wall.total_ms, 1_500);
    }

    #[test]
    fn format_table_plain_text() {
        let empty = BenchLog::new();
        assert_eq!(empty.format_table(), "bench: no runs recorded");

        let mut log = BenchLog::new();
        log.push(RunRecord::new(100, 10, 20, RunOutcome::Completed));
        log.push(RunRecord::new(300, 30, 40, RunOutcome::Failed));
        let table = log.format_table();
        assert!(table.contains("last 2 run(s)"), "{table}");
        assert!(table.contains("completed 1, failed 1"), "{table}");
        for phase in ["plan", "decide", "execute", "total"] {
            assert!(table.contains(phase), "{table}");
        }
        assert!(table.contains("median") && table.contains("p95"), "{table}");
        // Plan median of 100/300 is 200ms; total p95 is 370ms.
        assert!(table.contains("200ms"), "{table}");
        assert!(table.contains("370ms"), "{table}");
        assert!(!table.ends_with('\n'));
    }

    #[test]
    fn outcome_labels_bilingual() {
        for outcome in [
            RunOutcome::Completed,
            RunOutcome::Failed,
            RunOutcome::Stopped,
            RunOutcome::Refused,
        ] {
            assert!(!outcome.as_str().is_empty());
            assert!(!outcome.label_en().is_empty());
            assert!(!outcome.label_mm().is_empty());
        }
    }
}
