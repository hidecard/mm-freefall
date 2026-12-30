//! The six clocks. Every agent step is timed in six stages so a slow
//! step can be blamed on the right thing instead of "the AI is slow":
//!
//! 1. **observation** — capturing/reading the screen
//! 2. **transport** — moving that observation to the planner
//! 3. **inference** — the planner deciding the next action
//! 4. **dispatch** — delivering the action to the executor
//! 5. **app** — the target app reacting
//! 6. **feedback** — confirming the result (next observation / UI)
//!
//! All functions here are pure: entries in, summary out. Whoever runs
//! the loop (Go brain, Flutter) records the numbers; this module only
//! does the arithmetic, identically everywhere.

/// One timed step, all values in milliseconds.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TimingEntry {
    pub label: String,
    pub observation_ms: u64,
    pub transport_ms: u64,
    pub inference_ms: u64,
    pub dispatch_ms: u64,
    pub app_ms: u64,
    pub feedback_ms: u64,
}

impl TimingEntry {
    pub fn total_ms(&self) -> u64 {
        self.observation_ms
            + self.transport_ms
            + self.inference_ms
            + self.dispatch_ms
            + self.app_ms
            + self.feedback_ms
    }

    /// Name of the slowest stage in this step.
    pub fn slowest_stage(&self) -> &'static str {
        let stages = [
            ("observation", self.observation_ms),
            ("transport", self.transport_ms),
            ("inference", self.inference_ms),
            ("dispatch", self.dispatch_ms),
            ("app", self.app_ms),
            ("feedback", self.feedback_ms),
        ];
        stages
            .iter()
            .max_by_key(|(_, ms)| *ms)
            .map(|(n, _)| *n)
            .unwrap_or("observation")
    }
}

/// A run's timing entries, in step order.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RunLog {
    pub entries: Vec<TimingEntry>,
}

impl RunLog {
    pub fn new() -> RunLog {
        RunLog {
            entries: Vec::new(),
        }
    }

    pub fn push(&mut self, entry: TimingEntry) {
        self.entries.push(entry);
    }

    /// Median/p95/min/max/mean per stage and for the total.
    /// `None` for an empty log — no invented zeroes.
    pub fn summary(&self) -> Option<RunSummary> {
        if self.entries.is_empty() {
            return None;
        }
        let pick = |f: &dyn Fn(&TimingEntry) -> u64| -> StageSummary {
            let values: Vec<u64> = self.entries.iter().map(f).collect();
            StageSummary::of(&values)
        };
        Some(RunSummary {
            steps: self.entries.len(),
            observation: pick(&|e| e.observation_ms),
            transport: pick(&|e| e.transport_ms),
            inference: pick(&|e| e.inference_ms),
            dispatch: pick(&|e| e.dispatch_ms),
            app: pick(&|e| e.app_ms),
            feedback: pick(&|e| e.feedback_ms),
            total: pick(&|e| e.total_ms()),
        })
    }
}

/// Statistics for one stage across a run.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StageSummary {
    pub count: usize,
    pub min_ms: u64,
    pub max_ms: u64,
    pub mean_ms: f64,
    pub median_ms: f64,
    pub p95_ms: u64,
}

impl StageSummary {
    pub fn of(values: &[u64]) -> StageSummary {
        StageSummary {
            count: values.len(),
            min_ms: values.iter().min().copied().unwrap_or(0),
            max_ms: values.iter().max().copied().unwrap_or(0),
            mean_ms: if values.is_empty() {
                0.0
            } else {
                values.iter().sum::<u64>() as f64 / values.len() as f64
            },
            median_ms: median(values).unwrap_or(0.0),
            p95_ms: percentile95(values).unwrap_or(0),
        }
    }
}

/// Per-stage summary of a whole run.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RunSummary {
    pub steps: usize,
    pub observation: StageSummary,
    pub transport: StageSummary,
    pub inference: StageSummary,
    pub dispatch: StageSummary,
    pub app: StageSummary,
    pub feedback: StageSummary,
    pub total: StageSummary,
}

/// Median of a set of millisecond values (`None` when empty).
pub fn median(values: &[u64]) -> Option<f64> {
    if values.is_empty() {
        return None;
    }
    let mut sorted = values.to_vec();
    sorted.sort_unstable();
    let mid = sorted.len() / 2;
    if sorted.len() % 2 == 1 {
        Some(sorted[mid] as f64)
    } else {
        Some((sorted[mid - 1] as f64 + sorted[mid] as f64) / 2.0)
    }
}

/// 95th percentile by the nearest-rank method (`None` when empty):
/// the value at rank ceil(0.95 * n) in ascending order.
pub fn percentile95(values: &[u64]) -> Option<u64> {
    if values.is_empty() {
        return None;
    }
    let mut sorted = values.to_vec();
    sorted.sort_unstable();
    let rank = (0.95 * sorted.len() as f64).ceil() as usize;
    Some(sorted[rank.saturating_sub(1).min(sorted.len() - 1)])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(label: &str, inference: u64) -> TimingEntry {
        TimingEntry {
            label: label.to_string(),
            observation_ms: 10,
            transport_ms: 5,
            inference_ms: inference,
            dispatch_ms: 2,
            app_ms: 20,
            feedback_ms: 3,
        }
    }

    #[test]
    fn median_and_p95() {
        assert_eq!(median(&[]), None);
        assert_eq!(median(&[30, 10, 20]), Some(20.0));
        assert_eq!(median(&[10, 20, 30, 40]), Some(25.0));
        assert_eq!(percentile95(&[]), None);
        let hundred: Vec<u64> = (1..=100).collect();
        assert_eq!(percentile95(&hundred), Some(95));
        assert_eq!(percentile95(&[7]), Some(7));
    }

    #[test]
    fn run_summary_per_stage() {
        let mut log = RunLog::new();
        assert!(log.summary().is_none());
        for (i, inf) in [100, 200, 300].iter().enumerate() {
            log.push(entry(&format!("step {i}"), *inf));
        }
        let s = log.summary().unwrap();
        assert_eq!(s.steps, 3);
        assert_eq!(s.inference.median_ms, 200.0);
        assert_eq!(s.inference.p95_ms, 300);
        assert_eq!(s.observation.median_ms, 10.0);
        assert_eq!(s.total.min_ms, 140);
        assert_eq!(s.total.max_ms, 340);
    }

    #[test]
    fn slowest_stage_named() {
        assert_eq!(entry("x", 500).slowest_stage(), "inference");
        assert_eq!(entry("x", 1).slowest_stage(), "app");
        assert_eq!(entry("x", 60).total_ms(), 100);
    }
}
