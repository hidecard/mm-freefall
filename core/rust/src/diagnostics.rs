//! v1.0 diagnostics checklist (Phase 10) — the pure Rust mirror of
//! the Go brain's `doctor` checklist (`v1_checklist`) and
//! `zepa/diagnostics.zp`.
//!
//! One plain verdict per surface a first-time user must get right:
//! version, planner, listen address, executor, screen capture,
//! whisper, the Zepa bridge, the safety gate, history and update
//! check. Statuses are the same words everywhere: `ready`,
//! `action_needed`, `optional`, `not_available`.
//!
//! This module probes nothing: callers report what doctor found,
//! it derives the checklist. It never runs a binary, dials a port,
//! captures the screen, or carries a key value, request text, or
//! screen content.

/// One checklist verdict. The `as_str` words are shared with the
/// Go brain and the Zepa pack; do not rename one side alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CheckStatus {
    Ready,
    ActionNeeded,
    Optional,
    NotAvailable,
}

impl CheckStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            CheckStatus::Ready => "ready",
            CheckStatus::ActionNeeded => "action_needed",
            CheckStatus::Optional => "optional",
            CheckStatus::NotAvailable => "not_available",
        }
    }
}

/// What doctor found, as plain inputs. Strings are the same words
/// the Go brain reports (`demo`, `listening`, `ready`, …).
#[derive(Debug, Clone, Copy)]
pub struct DiagnosticsInput<'a> {
    pub version: &'a str,
    /// `demo` | `ollama` | `openai-compatible`.
    pub provider: &'a str,
    pub model: &'a str,
    pub key_present: bool,
    /// Listen address, e.g. `127.0.0.1:8765`.
    pub addr: &'a str,
    /// `darwin` | `windows` | `linux` | anything else.
    pub executor_platform: &'a str,
    /// Linux only: xdotool found on PATH.
    pub linux_executor_tool_present: bool,
    pub screen_capture_available: bool,
    /// `listening` | `not_running` | `invalid_url`.
    pub whisper_status: &'a str,
    /// `ready` | `misconfigured` | `disabled`.
    pub zepa_bridge_status: &'a str,
    /// `bundled` | `env` | `off`.
    pub zepa_bridge_source: &'a str,
}

/// One checklist row: stable id, EN + MM label, status, detail.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DoctorCheck {
    pub id: &'static str,
    pub label_en: &'static str,
    pub label_mm: &'static str,
    pub status: CheckStatus,
    pub detail: String,
}

fn check(
    id: &'static str,
    label_en: &'static str,
    label_mm: &'static str,
    status: CheckStatus,
    detail: String,
) -> DoctorCheck {
    DoctorCheck {
        id,
        label_en,
        label_mm,
        status,
        detail,
    }
}

/// Whether a listen address binds loopback only. An empty host
/// (`:8765`) binds every interface, so it is not loopback.
pub fn addr_is_loopback(addr: &str) -> bool {
    let addr = addr.trim();
    let host = if let Some(rest) = addr.strip_prefix('[') {
        rest.split(']').next().unwrap_or("")
    } else {
        addr.rsplit_once(':').map(|(h, _)| h).unwrap_or(addr)
    };
    let host = host.trim().trim_matches(['[', ']']).to_ascii_lowercase();
    if matches!(host.as_str(), "127.0.0.1" | "::1" | "localhost") {
        return true;
    }
    // 127.0.0.0/8 is loopback too.
    if let Some(rest) = host.strip_prefix("127.") {
        return rest.split('.').count() == 3
            && rest
                .split('.')
                .all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit()));
    }
    false
}

/// Derive the v1.0 checklist from what doctor found. Pure.
pub fn v1_checklist(input: DiagnosticsInput<'_>) -> Vec<DoctorCheck> {
    let mut checks = vec![check(
        "version",
        "Brain version",
        "Brain version",
        CheckStatus::Ready,
        format!(
            "mm-freefall-brain {} (compare with the app; update-check is manual and downloads nothing)",
            input.version
        ),
    )];
    checks.push(match input.provider {
        "demo" => check(
            "planner",
            "Planner",
            "Planner",
            CheckStatus::Ready,
            "demo planner is offline; instant commands and Demo live need no key and no network"
                .to_string(),
        ),
        "ollama" => check(
            "planner",
            "Planner",
            "Planner",
            CheckStatus::Ready,
            format!(
                "ollama local model {}; no API key needed (Ollama itself must be running)",
                input.model
            ),
        ),
        "openai-compatible" if input.key_present => check(
            "planner",
            "Planner",
            "Planner",
            CheckStatus::Ready,
            format!(
                "openai-compatible model {}; API key present in the environment (value never shown)",
                input.model
            ),
        ),
        "openai-compatible" => check(
            "planner",
            "Planner",
            "Planner",
            CheckStatus::ActionNeeded,
            "openai-compatible selected but no API key found; set MM_FREEFALL_API_KEY, OPENAI_API_KEY, or OPENROUTER_API_KEY, or use demo/ollama"
                .to_string(),
        ),
        _ => check(
            "planner",
            "Planner",
            "Planner",
            CheckStatus::ActionNeeded,
            "unknown provider; use demo, ollama, or openai-compatible".to_string(),
        ),
    });
    checks.push(if addr_is_loopback(input.addr) {
        check(
            "listen_address",
            "Listen address",
            "နားထောင်တဲ့ လိပ်စာ",
            CheckStatus::Ready,
            format!(
                "{} is loopback only; other devices cannot reach the brain",
                input.addr
            ),
        )
    } else {
        check(
            "listen_address",
            "Listen address",
            "နားထောင်တဲ့ လိပ်စာ",
            CheckStatus::ActionNeeded,
            format!(
                "{} is not loopback; anyone who can reach it can ask the brain to act — bind 127.0.0.1 unless you mean to expose it",
                input.addr
            ),
        )
    });
    checks.push(match input.executor_platform {
        "linux" if !input.linux_executor_tool_present => check(
            "executor",
            "Desktop executor",
            "Desktop executor",
            CheckStatus::ActionNeeded,
            "linux executor needs xdotool on PATH (for example: sudo apt install xdotool); Dry-run and Guide work without it"
                .to_string(),
        ),
        "darwin" | "windows" | "linux" => check(
            "executor",
            "Desktop executor",
            "Desktop executor",
            CheckStatus::Ready,
            format!(
                "{} executor is built in; Background/Drive still need your consent and the OS permission in the hints",
                input.executor_platform
            ),
        ),
        other => check(
            "executor",
            "Desktop executor",
            "Desktop executor",
            CheckStatus::NotAvailable,
            format!(
                "no desktop executor on {other}; Dry-run and Guide work, and Android acts through its own AccessibilityService"
            ),
        ),
    });
    checks.push(if input.screen_capture_available {
        check(
            "screen_capture",
            "Screen capture",
            "မျက်နှာပြင် ဖမ်းတာ",
            CheckStatus::Ready,
            "POST /v1/screen can capture with per-request consent; nothing is captured by doctor"
                .to_string(),
        )
    } else {
        check(
            "screen_capture",
            "Screen capture",
            "မျက်နှာပြင် ဖမ်းတာ",
            CheckStatus::NotAvailable,
            "screen capture is not available here; typing, instant commands and planning still work"
                .to_string(),
        )
    });
    checks.push(match input.whisper_status {
        "listening" => check(
            "whisper",
            "Whisper voice (optional)",
            "Whisper အသံ (မဖြစ်မနေ မဟုတ်)",
            CheckStatus::Ready,
            "a local whisper endpoint is listening (dial only; audio stays on this machine)"
                .to_string(),
        ),
        "invalid_url" => check(
            "whisper",
            "Whisper voice (optional)",
            "Whisper အသံ (မဖြစ်မနေ မဟုတ်)",
            CheckStatus::ActionNeeded,
            "whisper URL is not loopback; fix MM_FREEFALL_WHISPER_URL — audio is never sent elsewhere as a fallback"
                .to_string(),
        ),
        _ => check(
            "whisper",
            "Whisper voice (optional)",
            "Whisper အသံ (မဖြစ်မနေ မဟုတ်)",
            CheckStatus::Optional,
            "no local whisper listening; typing and native voice still work, start whisper only if you want brain transcription"
                .to_string(),
        ),
    });
    checks.push(match input.zepa_bridge_status {
        "ready" => check(
            "zepa_bridge",
            "Zepa policy bridge",
            "Zepa policy bridge",
            CheckStatus::Ready,
            format!(
                "escalate-only bridge ready (source {}); it can only make a step stricter, MM_FREEFALL_ZEPA=off disables it",
                input.zepa_bridge_source
            ),
        ),
        "misconfigured" => check(
            "zepa_bridge",
            "Zepa policy bridge",
            "Zepa policy bridge",
            CheckStatus::ActionNeeded,
            "bridge paths are half-set or missing; set both MM_FREEFALL_ZEPA_BIN and MM_FREEFALL_ZEPA_PACK, or MM_FREEFALL_ZEPA=off — the built-in gate runs alone meanwhile"
                .to_string(),
        ),
        _ => check(
            "zepa_bridge",
            "Zepa policy bridge",
            "Zepa policy bridge",
            CheckStatus::Optional,
            format!(
                "bridge off (source {}); the built-in safety gate runs alone, which is a supported setup",
                input.zepa_bridge_source
            ),
        ),
    });
    checks.push(check(
        "safety_gate",
        "Safety gate",
        "Safety gate",
        CheckStatus::Ready,
        "dry-run is the default; send/delete/pay/submit confirm first and passwords are never typed, in every mode"
            .to_string(),
    ));
    checks.push(check(
        "history",
        "History",
        "မှတ်တမ်း",
        CheckStatus::Optional,
        "off by default; opt-in entries are redacted, memory only, last 20, clearable any time"
            .to_string(),
    ));
    checks.push(check(
        "update_check",
        "Update check",
        "Update စစ်ဆေးမှု",
        CheckStatus::Optional,
        "manual and check-only (update-check); nothing is downloaded or installed, verify downloads against SHA256SUMS"
            .to_string(),
    ));
    checks
}

/// The checklist ids in order — the contract every surface shares.
pub const CHECKLIST_IDS: [&str; 10] = [
    "version",
    "planner",
    "listen_address",
    "executor",
    "screen_capture",
    "whisper",
    "zepa_bridge",
    "safety_gate",
    "history",
    "update_check",
];

/// Plain-text checklist, one `[status] Label — detail` line each,
/// the same shape the Go doctor prints.
pub fn format_checklist(checks: &[DoctorCheck]) -> String {
    checks
        .iter()
        .map(|c| format!(" [{}] {} — {}", c.status.as_str(), c.label_en, c.detail))
        .collect::<Vec<_>>()
        .join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn demo_input() -> DiagnosticsInput<'static> {
        DiagnosticsInput {
            version: "1.0.0",
            provider: "demo",
            model: "",
            key_present: false,
            addr: "127.0.0.1:8765",
            executor_platform: "linux",
            linux_executor_tool_present: true,
            screen_capture_available: true,
            whisper_status: "not_running",
            zepa_bridge_status: "ready",
            zepa_bridge_source: "bundled",
        }
    }

    fn status(checks: &[DoctorCheck], id: &str) -> CheckStatus {
        checks.iter().find(|c| c.id == id).expect(id).status
    }

    #[test]
    fn ids_and_demo_defaults() {
        let checks = v1_checklist(demo_input());
        let ids: Vec<&str> = checks.iter().map(|c| c.id).collect();
        assert_eq!(ids, CHECKLIST_IDS);
        assert_eq!(status(&checks, "planner"), CheckStatus::Ready);
        assert_eq!(status(&checks, "listen_address"), CheckStatus::Ready);
        assert_eq!(status(&checks, "whisper"), CheckStatus::Optional);
        assert_eq!(status(&checks, "history"), CheckStatus::Optional);
        assert_eq!(status(&checks, "safety_gate"), CheckStatus::Ready);
        for c in &checks {
            assert!(!c.label_mm.is_empty() && !c.detail.is_empty(), "{c:?}");
        }
    }

    #[test]
    fn action_needed_cases() {
        let mut input = demo_input();
        input.provider = "openai-compatible";
        input.addr = "0.0.0.0:8765";
        input.linux_executor_tool_present = false;
        input.whisper_status = "invalid_url";
        input.zepa_bridge_status = "misconfigured";
        input.zepa_bridge_source = "env";
        let checks = v1_checklist(input);
        for id in [
            "planner",
            "listen_address",
            "executor",
            "whisper",
            "zepa_bridge",
        ] {
            assert_eq!(status(&checks, id), CheckStatus::ActionNeeded, "{id}");
        }
        // A present key flips only the planner row.
        input.key_present = true;
        assert_eq!(status(&v1_checklist(input), "planner"), CheckStatus::Ready);
    }

    #[test]
    fn unavailable_and_loopback() {
        let mut input = demo_input();
        input.executor_platform = "ios";
        input.screen_capture_available = false;
        input.zepa_bridge_status = "disabled";
        input.zepa_bridge_source = "off";
        let checks = v1_checklist(input);
        assert_eq!(status(&checks, "executor"), CheckStatus::NotAvailable);
        assert_eq!(status(&checks, "screen_capture"), CheckStatus::NotAvailable);
        assert_eq!(status(&checks, "zepa_bridge"), CheckStatus::Optional);
        for (addr, want) in [
            ("127.0.0.1:8765", true),
            ("127.0.0.2:8765", true),
            ("[::1]:8765", true),
            ("localhost:8765", true),
            ("0.0.0.0:8765", false),
            (":8765", false),
            ("192.168.1.5:8765", false),
        ] {
            assert_eq!(addr_is_loopback(addr), want, "{addr}");
        }
        assert!(format_checklist(&checks).contains("[not_available] Desktop executor"));
    }
}
