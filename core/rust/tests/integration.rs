//! End-to-end checks across modules, the way the Go brain / Flutter
//! UI will use the core: request -> instant plan -> gate -> mode.

use mm_freefall_core::decider::{is_for_me, is_risky, looks_done};
use mm_freefall_core::gate::Risk;
use mm_freefall_core::timing::{RunLog, TimingEntry};
use mm_freefall_core::{
    classify, parse_request, parse_request_with_last, Action, Mode, ScreenBounds,
};

#[test]
fn request_to_gated_plan() {
    let bounds = Some(ScreenBounds::new(1080, 2400));
    let plan = parse_request("အောက်ဆင်း").expect("Burmese scroll is instant");
    assert_eq!(plan, vec![Action::Scroll { dx: 0, dy: 5 }]);
    let decision = classify(&plan[0], "အောက်ဆင်း", bounds);
    assert_eq!(decision.risk, Risk::Safe);
    assert!(Mode::Drive.allows(decision.risk, false));
    assert!(!Mode::DryRun.allows(decision.risk, false));
}

#[test]
fn protocol_lines_round_trip_through_gate() {
    for line in [
        "click 640 360",
        "type hello",
        "press cmd+t",
        "scroll down",
        "open Calculator",
        "wait 500",
        "say Done",
    ] {
        let action = Action::parse_line(line).unwrap();
        assert_eq!(action.to_line(), line);
        assert_eq!(
            classify(&action, "", Some(ScreenBounds::new(1920, 1080))).risk,
            Risk::Safe,
            "{line}"
        );
    }
}

#[test]
fn dangerous_plan_is_stopped_even_in_drive_mode() {
    let action = Action::parse_line("click 900 700").unwrap();
    let decision = classify(&action, "Pay now", Some(ScreenBounds::new(1920, 1080)));
    assert_eq!(decision.risk, Risk::Confirm);
    assert!(!Mode::Drive.allows(decision.risk, false));
    assert!(Mode::Drive.allows(decision.risk, true));

    let secret = Action::Type {
        text: "123456".into(),
    };
    let refused = classify(&secret, "Enter PIN field", None);
    assert_eq!(refused.risk, Risk::Refuse);
    assert!(!Mode::Drive.allows(refused.risk, true));
}

#[test]
fn again_flow_and_decider() {
    let first = parse_request("scroll down").unwrap();
    let second = parse_request_with_last("again", first.first()).unwrap();
    assert_eq!(first, second);
    assert!(is_for_me("Freefall, again", "freefall"));
    assert!(!is_risky("scroll down"));
    assert!(looks_done("open the note", "Note opened successfully"));
}

#[test]
fn timing_summary_across_a_run() {
    let mut log = RunLog::new();
    for inference in [120, 180, 900] {
        log.push(TimingEntry {
            label: "step".into(),
            observation_ms: 40,
            transport_ms: 10,
            inference_ms: inference,
            dispatch_ms: 5,
            app_ms: 60,
            feedback_ms: 15,
        });
    }
    let summary = log.summary().unwrap();
    assert_eq!(summary.steps, 3);
    assert_eq!(summary.inference.median_ms, 180.0);
    assert_eq!(summary.inference.p95_ms, 900);
    assert_eq!(summary.total.median_ms, 310.0);
}
