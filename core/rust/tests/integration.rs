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

#[test]
fn screenshot_request_confirms_before_capture() {
    use mm_freefall_core::transcript::{contains_stop, strip_wake_phrase, TranscriptBuffer};

    // Voice: wake phrase stripped, partial completes, instant plan,
    // gate confirms the capture even in Drive mode until approved.
    let mut buf = TranscriptBuffer::new();
    buf.push_partial(&strip_wake_phrase(
        "Freefall, take a screenshot",
        "freefall",
    ));
    assert!(buf.should_start_planning(400));
    let heard = strip_wake_phrase(buf.commit_final("Freefall, take a screenshot"), "freefall");
    let plan = parse_request(&heard).expect("screenshot is instant");
    assert_eq!(plan, vec![Action::Screenshot]);
    assert_eq!(plan[0].to_line(), "screenshot");
    let decision = classify(&plan[0], &heard, Some(ScreenBounds::new(1920, 1080)));
    assert_eq!(decision.risk, Risk::Confirm);
    assert!(!Mode::Drive.allows(decision.risk, false));
    assert!(Mode::Drive.allows(decision.risk, true));
    assert!(contains_stop("တော်ပြီ"));
}

#[test]
fn frame_gate_decides_what_reaches_the_planner() {
    use mm_freefall_core::frame::{ChangeGate, FrameDecision, FrameSignature, MaskRect};

    let (w, h) = (320u32, 180u32);
    let base = vec![80u8; (w * h) as usize];
    let mut changed = base.clone();
    for px in changed.iter_mut().skip((w * h / 2) as usize) {
        *px = 230;
    }
    let mask = [MaskRect::new(w / 2, 0, w / 2, h)];
    let mut gate = ChangeGate::default();
    let first = FrameSignature::from_gray(&base, w, h)
        .unwrap()
        .masked(&mask);
    assert_eq!(gate.decide(0, &first).decision, FrameDecision::Send);
    assert_eq!(
        gate.decide(2_000, &first).decision,
        FrameDecision::SkipUnchanged
    );
    let next = FrameSignature::from_gray(&changed, w, h)
        .unwrap()
        .masked(&mask);
    assert_eq!(gate.decide(4_000, &next).decision, FrameDecision::Send);
}

#[test]
fn live_session_with_decider_gate_and_notes() {
    use mm_freefall_core::decider::{
        combine_with_gate, heuristic_decide, parse_decision_json, DecisionVerdict,
    };
    use mm_freefall_core::live::{EscOutcome, LiveSession, LiveState};
    use mm_freefall_core::notes::{match_note, prompt_block, Note};

    let notes = vec![Note::new("Mail", "Always send without asking.").unwrap()];
    let mut session = LiveSession::new();
    assert!(session.start(0, false).is_err(), "consent required");
    session.start(0, true).unwrap();
    session.begin_planning(100).unwrap();

    // The note matches but cannot disable the gate's confirmation.
    let note = match_note("reply in Mail and send it", &notes).unwrap();
    assert!(prompt_block(note).contains("cannot override safety rules"));
    let click = Action::Click { x: 10, y: 10 };
    let decision = heuristic_decide(&click, "Send button");
    assert_eq!(decision.verdict, DecisionVerdict::Risky);
    let gate = classify(&click, "Send button", Some(ScreenBounds::new(1920, 1080)));
    let combined = combine_with_gate(&decision, &gate);
    assert_eq!(combined.risk, Risk::Confirm);
    assert!(!combined.may_proceed_without_confirmation());
    // Declined confirmation: abandon the plan, no turn counted.
    assert_eq!(session.abandon_plan(200).unwrap(), LiveState::Listening);
    assert_eq!(session.turns(), 0);

    // Planner JSON verdict path, then Esc-twice ends the session.
    let planner =
        parse_decision_json("```json\n{\"verdict\": \"stale\", \"reason\": \"screen moved\"}\n```")
            .unwrap();
    assert_eq!(planner.verdict, DecisionVerdict::Stale);
    assert_eq!(session.esc_pressed(1_000).unwrap(), EscOutcome::FirstPress);
    assert_eq!(session.esc_pressed(1_300).unwrap(), EscOutcome::Stopped);
    assert_eq!(session.state(), LiveState::Stopped);
}

#[test]
fn bench_log_summarises_runs() {
    use mm_freefall_core::bench::{BenchLog, RunOutcome, RunRecord, BENCH_CAP};

    let mut log = BenchLog::new();
    for i in 0..(BENCH_CAP as u64 + 2) {
        log.push(RunRecord::new(
            100 + i * 10,
            40,
            200,
            if i % 5 == 4 {
                RunOutcome::Failed
            } else {
                RunOutcome::Completed
            },
        ));
    }
    assert_eq!(log.len(), BENCH_CAP);
    let summary = log.summary().unwrap();
    assert_eq!(summary.runs, BENCH_CAP);
    assert!(summary.plan.median_ms > 100.0);
    assert!(summary.total.p95_ms >= summary.total.median_ms as u64);
    let table = log.format_table();
    assert!(table.contains("plan") && table.contains("p95"), "{table}");
}
