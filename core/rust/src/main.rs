//! mm-freefall-core CLI — a window into the core rules.
//!
//! ```text
//! mm-freefall-core demo "scroll down"     instant plan + gate verdicts
//! mm-freefall-core demo "အောက်ဆင်း"
//! echo "click 640 360" | mm-freefall-core parse
//! mm-freefall-core doctor
//! mm-freefall-core frame-demo         change-gate decisions on synthetic frames
//! mm-freefall-core live-demo          live-session transitions (consent, pause, Esc-twice)
//! mm-freefall-core bench-demo         bench table from synthetic run records
//! mm-freefall-core platform-demo      platform capability matrix + TTS speak policy
//! mm-freefall-core stream-demo        stream session + privacy policy + coordinate rescaling
//! mm-freefall-core update-demo        semver compare + asset pick on a synthetic release (no network)
//! mm-freefall-core voice-demo         WAV validation on synthetic audio (no recording)
//! mm-freefall-core history-demo       opt-in history ring + redaction on synthetic entries
//! mm-freefall-core bundled-demo       bundled-Zepa source precedence + split-APK assets (synthetic)
//! mm-freefall-core diagnostics-demo   v1.0 doctor checklist on synthetic inputs
//! mm-freefall-core routine-demo       routines: validate/save/import/export on synthetic steps (nothing runs)
//! mm-freefall-core overlay-schedule-demo  overlay + schedule policy decisions (nothing runs)
//! mm-freefall-core pack-validate <file>  validate a community pack file
//! ```
//!
//! Nothing here executes input or touches the network. `demo` shows
//! what *would* be planned; performing it is the executor's job
//! (Go brain / Android), after the gate and the mode allow it.

use std::io::BufRead;
use std::process::ExitCode;

use mm_freefall_core::bench::{BenchLog, RunOutcome, RunRecord};
use mm_freefall_core::bundled::{
    android_asset_for_abi, bundled_pair_layouts, bundled_policy_lines, resolve_zepa_source,
    zepa_explicit_off, ANDROID_SPLIT_ASSETS,
};
use mm_freefall_core::coord::{
    downscale_factor, image_to_screen, scaled_size, Size, MAX_SCREEN_WIDTH,
};
use mm_freefall_core::diagnostics::{format_checklist, v1_checklist, DiagnosticsInput};
use mm_freefall_core::frame::{ChangeGate, FrameSignature, MaskRect};
use mm_freefall_core::gate::{classify, ScreenBounds};
use mm_freefall_core::history::{history_policy_lines, HistoryKind, HistoryLog, HISTORY_CAP};
use mm_freefall_core::live::{EscOutcome, LiveSession};
use mm_freefall_core::overlay_schedule::{
    overlay_decision, overlay_schedule_policy_lines, schedule_decision,
};
use mm_freefall_core::platform::Platform;
use mm_freefall_core::routine::{routine_policy_lines, validate_routine, RoutineBook, ROUTINE_CAP};
use mm_freefall_core::stream::{StreamPolicy, StreamSession};
use mm_freefall_core::tts::{evaluate_speak, SpeakSource, MAX_SPEAK_CHARS};
use mm_freefall_core::update::{pick_asset, verdict, ReleaseAsset, SemVer};
use mm_freefall_core::voice::{parse_wav, synthetic_wav};
use mm_freefall_core::{parse_request, Action, Mode, VERSION};

/// Assumed screen for demo/parse verdicts when the real one is unknown.
const DEMO_BOUNDS: ScreenBounds = ScreenBounds {
    width: 1920,
    height: 1080,
};

fn print_help() {
    println!(
        "mm-freefall-core {VERSION} — Mm Freefall core rules (plans and judges; never executes)\n\
         \n\
         USAGE:\n\
         \x20 mm-freefall-core demo \"<request>\"   instant-command plan + safety-gate verdicts\n\
         \x20 mm-freefall-core parse              read action lines from stdin, print gate verdicts\n\
         \x20 mm-freefall-core doctor             version, platform, modules, mode defaults\n\
         \x20 mm-freefall-core frame-demo         change-gate decisions on synthetic frames (no capture)\n\
         \x20 mm-freefall-core live-demo          live-session transitions (consent, pause, Esc-twice)\n\
         \x20 mm-freefall-core bench-demo         bench table from synthetic run records\n\
         \x20 mm-freefall-core platform-demo      platform capability matrix + TTS speak policy\n\
         \x20 mm-freefall-core stream-demo        stream session + privacy policy + coordinate rescaling\n\
         \x20 mm-freefall-core update-demo        semver compare + asset pick, synthetic release (no network)\n\
         \x20 mm-freefall-core voice-demo         WAV validation on synthetic audio (no recording)\n\
         \x20 mm-freefall-core history-demo       opt-in history ring + redaction, synthetic entries\n\
         \x20 mm-freefall-core bundled-demo       bundled-Zepa source precedence + split-APK assets, synthetic\n\
         \x20 mm-freefall-core diagnostics-demo   v1.0 doctor checklist on synthetic inputs\n\
         \x20 mm-freefall-core routine-demo       routines validate/save/import/export, synthetic (nothing runs)\n\
         \x20 mm-freefall-core overlay-schedule-demo  overlay + schedule policy, synthetic (nothing runs)\n\
         \x20 mm-freefall-core pack-validate <file>  validate a community pack file\n\
         \x20 mm-freefall-core --help             this help\n\
         \n\
         EXAMPLES:\n\
         \x20 mm-freefall-core demo \"scroll down\"\n\
         \x20 mm-freefall-core demo \"open Calculator\"\n\
         \x20 printf 'click 640 360\\ntype hello\\n' | mm-freefall-core parse"
    );
}

fn print_verdict(action: &Action, context: &str) {
    let decision = classify(action, context, Some(DEMO_BOUNDS));
    println!(
        "  {}  -> {} ({}) / {}",
        action.to_line(),
        decision.risk.as_str(),
        decision.reason_en,
        decision.reason_mm
    );
}

fn demo(request: &str) -> ExitCode {
    println!("request: {request}");
    match parse_request(request) {
        Some(actions) => {
            println!(
                "instant command matched (no planner needed), mode default: {}",
                Mode::default().as_str()
            );
            for action in &actions {
                print_verdict(action, request);
            }
        }
        None => {
            println!("no instant command matched; a planner would handle this request.");
            println!("demo plan (illustration only, nothing is executed):");
            let plan = [
                Action::Say {
                    text: format!("Working on: {request}"),
                },
                Action::Wait { ms: 500 },
            ];
            for action in &plan {
                print_verdict(action, request);
            }
        }
    }
    ExitCode::SUCCESS
}

fn parse_stdin() -> ExitCode {
    let stdin = std::io::stdin();
    let mut any_error = false;
    let mut saw_line = false;
    for line in stdin.lock().lines() {
        let line = match line {
            Ok(l) => l,
            Err(e) => {
                eprintln!("read error: {e}");
                return ExitCode::FAILURE;
            }
        };
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        saw_line = true;
        match Action::parse_line(trimmed) {
            Ok(action) => {
                print!("OK   ");
                print_verdict(&action, "");
            }
            Err(reason) => {
                any_error = true;
                println!("ERR  {trimmed}  -> {reason}");
            }
        }
    }
    if !saw_line {
        eprintln!(
            "parse: no action lines on stdin (try: echo 'click 640 360' | mm-freefall-core parse)"
        );
        return ExitCode::FAILURE;
    }
    if any_error {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}

fn doctor() -> ExitCode {
    println!("mm-freefall-core {VERSION}");
    println!(
        "platform: {} / {}",
        std::env::consts::OS,
        std::env::consts::ARCH
    );
    println!("dependencies: none (std only), network: none, executes input: never");
    println!(
        "default mode: {} (can_execute: {})",
        Mode::default().as_str(),
        Mode::default().can_execute()
    );
    for mode in [Mode::DryRun, Mode::Guide, Mode::Background, Mode::Drive] {
        println!(
            "  mode {:<10} can_execute={}",
            mode.as_str(),
            mode.can_execute()
        );
    }
    println!(
        "demo bounds for verdicts: {}x{}",
        DEMO_BOUNDS.width, DEMO_BOUNDS.height
    );
    println!("modules: action, grammar, gate, mode, decider, timing, frame, transcript, live, bench, notes, pack, platform, tts, stream, coord, update, voice, history, bundled, diagnostics, routine, overlay_schedule");
    println!(
        "frame change-gate defaults: threshold {:.1}% of cells, minimum interval {}ms, grid {}x{}",
        mm_freefall_core::frame::DEFAULT_THRESHOLD * 100.0,
        mm_freefall_core::frame::DEFAULT_MIN_INTERVAL_MS,
        mm_freefall_core::frame::GRID_WIDTH,
        mm_freefall_core::frame::GRID_HEIGHT
    );
    println!(
        "transcript: speculative planning after {}ms stable (complete) / {}ms (paused); stop phrases EN+MM",
        mm_freefall_core::transcript::MIN_STABLE_MS,
        mm_freefall_core::transcript::LONG_STABLE_MS
    );
    println!("screenshot action: gate verdict CONFIRM (capturing to send is sensitive)");
    println!(
        "live session defaults: consent required to start, max {} turns, max {}min, Esc-twice window {}ms, user touch pauses",
        mm_freefall_core::live::DEFAULT_MAX_TURNS,
        mm_freefall_core::live::DEFAULT_MAX_DURATION_MS / 60_000,
        mm_freefall_core::live::DEFAULT_ESC_TWICE_WINDOW_MS
    );
    println!(
        "structured decider: verdicts for_me/done/risky/stale, strict JSON, never downgrades a gate refusal"
    );
    println!(
        "bench log: last {} runs, median/p95 per phase (plan/decide/execute/total)",
        mm_freefall_core::bench::BENCH_CAP
    );
    println!(
        "per-app notes: app <={} chars, text <={} chars, untrusted prompt block, cannot override safety/confirms",
        mm_freefall_core::notes::MAX_NOTE_APP_CHARS,
        mm_freefall_core::notes::MAX_NOTE_TEXT_CHARS
    );
    println!(
        "community packs: instant/app-notes/policy, low-risk instant actions only, packs can never disable confirmations (pack-validate <file>)"
    );
    let platform = Platform::current();
    println!(
        "platform capabilities (this build): {}",
        platform.capabilities().summary_line()
    );
    if let Some((en, mm)) = platform.capabilities().platform_limit_note() {
        println!("  limit: {en}");
        println!("  {mm}");
    }
    println!(
        "platform matrix: Android/macOS native voice+screen+execution, Windows/Linux voice via brain whisper + screen/execution via brain (Linux needs xdotool/scrot + arecord/parecord), iOS/other guide-only (platform-demo prints the full matrix)"
    );
    println!(
        "tts speak policy: result summary only, never passwords/secrets/screen text, max {} chars, locale en-US/my-MM follows the text",
        MAX_SPEAK_CHARS
    );
    println!(
        "stream session: consent to start, private_mode blocks capture, excluded apps (max {} names of {} chars) never compared, plan image blocked when an exclusion list is set, frames counted, signature deleted on stop (stream-demo)",
        mm_freefall_core::stream::MAX_EXCLUDED_APPS,
        mm_freefall_core::stream::MAX_EXCLUDED_APP_CHARS
    );
    println!(
        "coordinate rescaling: screenshots at most {}px wide, downscale_factor = returned/original width, image points rescale to the real display with rounding + clamping",
        MAX_SCREEN_WIDTH
    );
    println!(
        "update check: semver compare + asset pick by platform, prereleases never offered, check-only — the Go brain asks GitHub, nothing here downloads (update-demo)"
    );
    println!(
        "voice wav: {}-{} Hz mono/stereo accepted, {} Hz mono 16-bit PCM whisper-ideal, sample rate always reported (voice-demo)",
        mm_freefall_core::voice::MIN_SAMPLE_RATE,
        mm_freefall_core::voice::MAX_SAMPLE_RATE,
        mm_freefall_core::voice::WHISPER_SAMPLE_RATE
    );
    println!(
        "history: opt-in only (off by default), memory only, redacted before storage, last {} entries, clearable any time (history-demo)",
        HISTORY_CAP
    );
    println!(
        "bundled zepa: Windows/Linux/macOS packages bundle pinned zepa 2.15.0 beside the brain (macOS Contents/Resources/zepa; on by default, source bundled); MM_FREEFALL_ZEPA=off disables, env pair wins; Android split-per-ABI APKs, arm64-v8a first (bundled-demo)"
    );
    println!(
        "diagnostics: v1.0 checklist (version/planner/listen/executor/screen/whisper/zepa/gate/history/update; ready/action_needed/optional/not_available) mirrors the Go doctor v1_checklist (diagnostics-demo)"
    );
    println!(
        "routines: explicit-save only, memory only, at most {} routines of at most 20 steps, validated + gated at save time (secrets rejected, risky steps needs_confirmation), import re-validates atomically, never auto-run, saving is not consent (routine-demo)",
        ROUTINE_CAP
    );
    println!(
        "overlay + schedule: overlay opt-in display-only (denied/unknown permission = in-app only, timeout never confirms), schedule reminder-only, never auto-run or catch-up; running needs fresh confirmation + mode + gate (overlay-schedule-demo)"
    );
    println!("executor lives outside the core: Go brain (desktop) / Android accessibility (phone)");
    ExitCode::SUCCESS
}

/// Synthetic frames only — no real capture. Shows the change gate
/// skipping an identical frame and a one-cell blink, refusing to
/// send twice inside the minimum interval, sending a real change,
/// and ignoring a change inside a masked (private) region.
fn frame_demo() -> ExitCode {
    const W: u32 = 320;
    const H: u32 = 180;
    let sig = |bytes: &[u8]| FrameSignature::from_gray(bytes, W, H).expect("synthetic frame");
    let base = vec![100u8; (W * H) as usize];

    let mut blink = base.clone();
    for y in 0..10 {
        for x in 0..10 {
            blink[(y * W + x) as usize] = 255;
        }
    }
    let mut changed = base.clone();
    for px in changed.iter_mut().skip((W * H / 2) as usize) {
        *px = 240;
    }

    println!("frame-demo: synthetic {W}x{H} gray frames, no real capture");
    let mut gate = ChangeGate::default();
    for (label, now_ms, frame) in [
        ("first frame", 0, sig(&base)),
        ("identical frame", 2_000, sig(&base)),
        ("one cell blinks", 4_000, sig(&blink)),
        ("bottom half changes", 5_000, sig(&changed)),
        ("changes back, too soon", 5_200, sig(&base)),
        ("same frame, after interval", 6_000, sig(&base)),
    ] {
        let d = gate.decide(now_ms, &frame);
        println!(
            "  t={now_ms:>5}ms {label:<32} -> {:<15} {:>5.1}%  {} / {}",
            d.decision.as_str(),
            d.changed_ratio * 100.0,
            d.reason_en,
            d.reason_mm
        );
    }

    // Masked region: right half excluded; only it changes.
    let mask = [MaskRect::new(W / 2, 0, W / 2, H)];
    let mut private = base.clone();
    for y in 0..H {
        for x in W / 2..W {
            private[(y * W + x) as usize] = 255;
        }
    }
    let mut gate = ChangeGate::default();
    gate.decide(0, &sig(&base).masked(&mask));
    let d = gate.decide(2_000, &sig(&private).masked(&mask));
    println!(
        "  masked right half changes        -> {:<15} {:>5.1}%  {} / {}",
        d.decision.as_str(),
        d.changed_ratio * 100.0,
        d.reason_en,
        d.reason_mm
    );
    ExitCode::SUCCESS
}

/// Scripted live session on synthetic timestamps — no microphone,
/// no screen, no executor. Shows consent refusal, the
/// listen/plan/act loop, user-touch pause + resume, and Esc-twice.
fn live_demo() -> ExitCode {
    println!("live-demo: synthetic timestamps, nothing is heard, seen or executed");
    let mut session = LiveSession::new();
    let show = |session: &LiveSession, what: &str| {
        let state = session.state();
        println!(
            "  {what:<34} -> {:<10} {} / {} (turns {})",
            state.as_str(),
            state.label_en(),
            state.label_mm(),
            session.turns()
        );
    };
    show(&session, "new session");
    match session.start(1_000, false) {
        Ok(_) => println!("  start without consent              -> allowed (BUG)"),
        Err(refusal) => println!(
            "  start without consent              -> REFUSED ({}) / {}",
            refusal.reason_en, refusal.reason_mm
        ),
    }
    session.start(1_000, true).expect("consented start");
    show(&session, "start with consent");
    session.begin_planning(2_000).expect("planning");
    show(&session, "request heard, planning");
    session.begin_acting(2_500).expect("acting");
    show(&session, "approved action, acting");
    session.pause_on_user_touch().expect("touch pause");
    show(&session, "user touches device, paused");
    session.resume(4_000).expect("resume");
    show(&session, "resumed");
    session.finish_turn(4_500).expect("finish turn");
    show(&session, "turn finished");
    match session.esc_pressed(5_000).expect("first esc") {
        EscOutcome::FirstPress => show(&session, "Escape once"),
        EscOutcome::Stopped => show(&session, "Escape once (stopped?)"),
    }
    match session.esc_pressed(5_400).expect("second esc") {
        EscOutcome::Stopped => show(&session, "Escape again within window"),
        EscOutcome::FirstPress => show(&session, "Escape again (still running?)"),
    }
    ExitCode::SUCCESS
}

/// Bench table from synthetic records — no benchmark is run.
fn bench_demo() -> ExitCode {
    println!("bench-demo: synthetic run records, no benchmark was run");
    let mut log = BenchLog::new();
    for (plan, decide, execute, outcome) in [
        (820, 45, 310, RunOutcome::Completed),
        (640, 38, 260, RunOutcome::Completed),
        (1_240, 52, 480, RunOutcome::Completed),
        (590, 41, 230, RunOutcome::Stopped),
        (710, 39, 290, RunOutcome::Completed),
        (2_100, 60, 900, RunOutcome::Failed),
        (660, 44, 275, RunOutcome::Completed),
        (600, 36, 240, RunOutcome::Refused),
    ] {
        log.push(RunRecord::new(plan, decide, execute, outcome));
    }
    println!("{}", log.format_table());
    if let Some(latest) = log.latest() {
        println!(
            "latest run: {} ({} / {}), slowest phase {}",
            latest.outcome.as_str(),
            latest.outcome.label_en(),
            latest.outcome.label_mm(),
            latest.slowest_phase()
        );
    }
    ExitCode::SUCCESS
}

/// Platform capability matrix + TTS speak policy, printed from the
/// same tables the app surfaces follow. Nothing is captured,
/// executed or spoken — the TTS lines are policy verdicts only.
fn platform_demo() -> ExitCode {
    println!("platform-demo: capability matrix + speak policy (nothing is executed or spoken)");
    println!("{}", mm_freefall_core::platform::format_matrix());
    println!(
        "tts speak policy: result summary only, never passwords/secrets/screen text, max {MAX_SPEAK_CHARS} chars, locale en-US/my-MM follows the text"
    );
    for (source, text, prefer_burmese) in [
        (SpeakSource::ResultSummary, "Opened Calculator.", false),
        (SpeakSource::ResultSummary, "ပြီးပါပြီ။", false),
        (SpeakSource::ScreenText, "Welcome back", false),
        (
            SpeakSource::ResultSummary,
            "Your password is hunter2",
            false,
        ),
    ] {
        let d = evaluate_speak(source, text, prefer_burmese);
        println!(
            "  speak {:<15} {:?} -> {} [{}] {} / {}",
            source.as_str(),
            text,
            if d.allowed { "SPEAK" } else { "REFUSE" },
            d.locale.as_str(),
            d.reason_en,
            d.reason_mm
        );
    }
    ExitCode::SUCCESS
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(|s| s.as_str()) {
        None | Some("--help") | Some("-h") | Some("help") => {
            print_help();
            ExitCode::SUCCESS
        }
        Some("--version") | Some("-V") | Some("version") => {
            println!("mm-freefall-core {VERSION}");
            ExitCode::SUCCESS
        }
        Some("demo") => {
            let request = args[1..].join(" ");
            if request.trim().is_empty() {
                eprintln!("demo needs a request, e.g. mm-freefall-core demo \"scroll down\"");
                return ExitCode::FAILURE;
            }
            demo(&request)
        }
        Some("parse") => parse_stdin(),
        Some("doctor") => doctor(),
        Some("frame-demo") => frame_demo(),
        Some("live-demo") => live_demo(),
        Some("bench-demo") => bench_demo(),
        Some("platform-demo") => platform_demo(),
        Some("stream-demo") => stream_demo(),
        Some("update-demo") => update_demo(),
        Some("voice-demo") => voice_demo(),
        Some("history-demo") => history_demo(),
        Some("bundled-demo") => bundled_demo(),
        Some("diagnostics-demo") => diagnostics_demo(),
        Some("routine-demo") => routine_demo(),
        Some("overlay-schedule-demo") => overlay_schedule_demo(),
        Some("pack-validate") => pack_validate(args.get(1).map(|s| s.as_str())),
        Some(other) => {
            eprintln!("unknown command {other:?}\n");
            print_help();
            ExitCode::FAILURE
        }
    }
}

/// Stream session + privacy policy + coordinate rescaling on
/// synthetic frames — nothing is captured, compared frames are
/// signatures only, and no frame is stored.
fn stream_demo() -> ExitCode {
    const W: u32 = 320;
    const H: u32 = 180;
    let sig = |fill: u8| {
        FrameSignature::from_gray(&vec![fill; (W * H) as usize], W, H).expect("synthetic frame")
    };
    println!("stream-demo: synthetic {W}x{H} frames, nothing is captured or stored");
    let policy = StreamPolicy::new(false, &["Banking"]).expect("policy");
    println!(
        "  plan image with exclusion list   -> {} ({}) / {}",
        policy.plan_screen_decision().as_str(),
        policy.plan_screen_decision().reason_en(),
        policy.plan_screen_decision().reason_mm()
    );
    let mut session = StreamSession::with_gate(
        policy,
        ChangeGate::new(mm_freefall_core::frame::DEFAULT_THRESHOLD, 0),
    );
    match session.start(0, false) {
        Ok(()) => println!("  start without consent            -> allowed (BUG)"),
        Err(r) => println!(
            "  start without consent            -> REFUSED ({}) / {}",
            r.reason_en, r.reason_mm
        ),
    }
    session.start(0, true).expect("consented start");
    for (label, now_ms, fill, app) in [
        ("first frame (Mail)", 0, 40, Some("Mail")),
        ("identical frame", 1_000, 40, Some("Mail")),
        (
            "bright frame, Banking in front",
            2_000,
            220,
            Some("Banking"),
        ),
        ("bright frame (Mail)", 3_000, 220, Some("Mail")),
    ] {
        let d = session
            .submit_frame(now_ms, &sig(fill), app)
            .expect("active session");
        println!(
            "  {label:<34} -> {:<22} changed={:<5} {:>5.1}%  received={} changed={} skipped={} blocked={}  {} / {}",
            d.outcome.as_str(),
            d.changed,
            d.changed_ratio * 100.0,
            d.frames_received,
            d.frames_changed,
            d.frames_skipped,
            d.frames_blocked,
            d.reason_en,
            d.reason_mm
        );
    }
    session.set_private_mode(true);
    let d = session
        .submit_frame(4_000, &sig(40), Some("Mail"))
        .expect("active session");
    println!(
        "  private_mode turned on           -> {:<22} changed={:<5} {} / {}",
        d.outcome.as_str(),
        d.changed,
        d.reason_en,
        d.reason_mm
    );
    let final_status = session.stop().expect("running session");
    println!(
        "  stop                             -> active={} received={} (signature and counters deleted)",
        final_status.active, final_status.frames_received
    );
    let original = Size::new(2560, 1440);
    let image = scaled_size(original, MAX_SCREEN_WIDTH);
    println!(
        "  coordinate rescaling: {}x{} capture -> {}x{} image, downscale_factor {:.2}",
        original.width,
        original.height,
        image.width,
        image.height,
        downscale_factor(original.width, image.width).unwrap_or(0.0)
    );
    match image_to_screen(640, 360, image, original) {
        Some((x, y)) => println!("  planner point (640, 360) in image -> display point ({x}, {y})"),
        None => println!("  planner point (640, 360) -> refused (BUG)"),
    }
    ExitCode::SUCCESS
}

/// Validate one community pack file and report plainly. Reads the
/// file (capped), parses it with the core pack validator, and
/// prints the verdict; nothing in the pack is executed.
fn pack_validate(path: Option<&str>) -> ExitCode {
    let Some(path) = path else {
        eprintln!(
            "pack-validate needs a file, e.g. mm-freefall-core pack-validate registry/packs/browser-basics.txt"
        );
        return ExitCode::FAILURE;
    };
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) => {
            eprintln!("pack-validate: cannot read {path}: {e}");
            return ExitCode::FAILURE;
        }
    };
    match mm_freefall_core::pack::parse_pack(&text) {
        Ok(pack) => {
            println!(
                "OK {} {} ({}) by {}: {} entries, all checks passed",
                pack.name,
                pack.version,
                pack.kind.as_str(),
                pack.author,
                pack.entries.len()
            );
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pack-validate: {path}: {e} / {}", e.reason_mm);
            ExitCode::FAILURE
        }
    }
}

/// Semver compare + asset pick on a synthetic release — no network,
/// nothing downloaded. The Go brain's `update-check` is the live
/// face; this prints the shared decision rules.
fn update_demo() -> ExitCode {
    println!("update-demo: synthetic release, no network, nothing is downloaded");
    let current = SemVer::parse(VERSION).expect("crate version parses");
    let assets: Vec<ReleaseAsset> = [
        "mm-freefall-android-armeabi-v7a.apk",
        "mm-freefall-android-arm64-v8a.apk",
        "mm-freefall-android-x86_64.apk",
        "mm-freefall-windows.zip",
        "mm-freefall-macos.zip",
        "mm-freefall-linux.tar.gz",
        "SHA256SUMS",
    ]
    .iter()
    .map(|name| ReleaseAsset {
        name: name.to_string(),
        url: format!("https://github.com/hidecard/mm-freefall/releases/download/v0.9.0/{name}"),
        size: 0,
    })
    .collect();
    for tag in ["v0.9.0", "v0.10.0", "v0.10.0-rc.1", "v0.8.0"] {
        let latest = SemVer::parse(tag).expect("demo tag");
        let v = verdict(&current, &latest, false);
        println!(
            "  current {} vs latest {:<12} -> {:<24} {} / {}",
            current.to_string_canonical(),
            tag,
            v.as_str(),
            v.reason().0,
            v.reason().1
        );
    }
    for platform in Platform::ALL {
        match pick_asset(platform, &assets) {
            Some(asset) => println!("  asset for {:<8} -> {}", platform.as_str(), asset.name),
            None => println!(
                "  asset for {:<8} -> none offered (no honest asset for this platform)",
                platform.as_str()
            ),
        }
    }
    ExitCode::SUCCESS
}

/// WAV validation on synthetic silence — nothing is recorded or
/// sent. Shows the whisper-ideal shape, an accepted-with-warnings
/// shape, and a refusal.
fn voice_demo() -> ExitCode {
    println!("voice-demo: synthetic wav bytes, nothing is recorded or sent");
    for (label, audio) in [
        (
            "16 kHz mono 16-bit, 1s",
            synthetic_wav(16_000, 1, 16, 16_000),
        ),
        (
            "44.1 kHz stereo 16-bit, 1s",
            synthetic_wav(44_100, 2, 16, 44_100),
        ),
        ("4 kHz mono (too low)", synthetic_wav(4_000, 1, 16, 4_000)),
        (
            "not a wav at all",
            b"hello, this is not audio......".to_vec(),
        ),
    ] {
        match parse_wav(&audio) {
            Ok(info) => {
                println!("  {label:<28} -> ACCEPT {}", info.summary_line());
                for (en, mm) in info.warnings() {
                    println!("      warning: {en} / {mm}");
                }
            }
            Err(e) => println!("  {label:<28} -> REFUSE {} / {}", e.reason_en, e.reason_mm),
        }
    }
    ExitCode::SUCCESS
}

/// Opt-in history ring on synthetic entries — nothing real is
/// recorded. Shows the default (empty, because nobody opted in),
/// redaction before storage, and both exports.
fn history_demo() -> ExitCode {
    println!("history-demo: synthetic entries, nothing real is recorded or stored");
    for (en, mm) in history_policy_lines() {
        println!("  policy: {en}");
        println!("          {mm}");
    }
    let mut log = HistoryLog::new();
    println!(
        "  before opt-in: {} entries (default saves nothing)",
        log.len()
    );
    for (kind, text, source, mode, actions, outcome) in [
        (
            HistoryKind::Plan,
            "scroll down",
            "instant",
            "dry-run",
            1,
            "ok",
        ),
        (
            HistoryKind::Plan,
            "type password hunter2",
            "instant",
            "dry-run",
            1,
            "ok",
        ),
        (
            HistoryKind::Execute,
            "execute: scroll, say",
            "execute",
            "dry-run",
            2,
            "dry-run",
        ),
    ] {
        match log.push(kind, text, source, mode, actions, outcome) {
            Ok(entry) => println!(
                "  opted in [{}] {:?} -> stored {:?} (redactions {})",
                kind.as_str(),
                text,
                entry.text,
                entry.redactions
            ),
            Err(e) => println!("  refused: {e}"),
        }
    }
    println!("{}", log.export_text());
    println!("json export: {}", log.export_json());
    println!("cleared {} entries; history is empty again", log.clear());
    ExitCode::SUCCESS
}

/// Bundled-Zepa source precedence + Android split-APK assets on
/// synthetic inputs — nothing is run, found or downloaded. The Go
/// brain does the real filesystem discovery beside its executable.
fn bundled_demo() -> ExitCode {
    println!("bundled-demo: synthetic inputs, nothing is run or downloaded");
    for (en, mm) in bundled_policy_lines() {
        println!("  policy: {en}");
        println!("          {mm}");
    }
    for (label, off, bin, pack, bundled) in [
        ("desktop package, nothing set", false, false, false, true),
        ("MM_FREEFALL_ZEPA=off", true, false, false, true),
        ("env pair set", false, true, true, true),
        ("half env pair", false, true, false, true),
        ("macOS / nothing bundled", false, false, false, false),
    ] {
        let (source, status) = resolve_zepa_source(off, bin, pack, bundled);
        println!(
            "  {label:<32} -> source {:<8} status {:<14} {}",
            source.as_str(),
            status.as_str(),
            source.reason().0
        );
    }
    println!(
        "  MM_FREEFALL_ZEPA=off means off: {}",
        zepa_explicit_off("off")
    );
    for (bin, pack) in bundled_pair_layouts(false) {
        println!("  layout beside brain: {bin} + {pack}");
    }
    for abi in ["arm64-v8a", "armeabi-v7a", "x86_64", "x86"] {
        match android_asset_for_abi(abi) {
            Some(asset) => println!("  android {abi:<12} -> {asset}"),
            None => println!("  android {abi:<12} -> no asset shipped for this ABI"),
        }
    }
    println!(
        "  split assets, best first: {}",
        ANDROID_SPLIT_ASSETS.join(", ")
    );
    ExitCode::SUCCESS
}

/// v1.0 diagnostics checklist on synthetic doctor inputs — nothing
/// is probed, run, dialled or captured. The Go brain's `doctor`
/// derives the same rows from the real machine.
fn diagnostics_demo() -> ExitCode {
    println!("diagnostics-demo: synthetic inputs, nothing is probed or run");
    for (label, input) in [
        (
            "desktop package, demo planner",
            DiagnosticsInput {
                version: VERSION,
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
            },
        ),
        (
            "hosted planner, exposed bind, half-set bridge",
            DiagnosticsInput {
                version: VERSION,
                provider: "openai-compatible",
                model: "gpt-4o-mini",
                key_present: false,
                addr: "0.0.0.0:8765",
                executor_platform: "linux",
                linux_executor_tool_present: false,
                screen_capture_available: false,
                whisper_status: "invalid_url",
                zepa_bridge_status: "misconfigured",
                zepa_bridge_source: "env",
            },
        ),
    ] {
        println!("{label}:");
        println!("{}", format_checklist(&v1_checklist(input)));
    }
    ExitCode::SUCCESS
}

/// Routines on synthetic steps — nothing is executed, scheduled or
/// stored anywhere real. Shows validate-without-saving, an explicit
/// save, a risky routine marked needs_confirmation, a secret
/// routine refused whole, and both exports.
fn routine_demo() -> ExitCode {
    println!("routine-demo: synthetic steps, nothing runs or is scheduled");
    for (en, mm) in routine_policy_lines() {
        println!("  policy: {en}");
        println!("          {mm}");
    }
    let morning = [
        Action::OpenApp {
            name: "Notes".into(),
        },
        Action::Wait { ms: 500 },
        Action::Scroll { dx: 0, dy: 5 },
        Action::Type {
            text: "hello".into(),
        },
    ];
    match validate_routine("Morning setup", "Open notes and scroll", &morning) {
        Ok(r) => println!(
            "  validate \"Morning setup\" -> {} steps, highest {}, needs_confirmation {} (saved nothing)",
            r.step_count(),
            r.highest_risk().as_str(),
            r.needs_confirmation
        ),
        Err(e) => println!("  validate refused: {e}"),
    }
    let mut book = RoutineBook::new();
    println!("  before explicit save: {} routines", book.len());
    match book.add("Morning setup", "Open notes and scroll", &morning) {
        Ok(r) => println!(
            "  saved #{} \"{}\" ({} steps)",
            r.id,
            r.name,
            r.step_count()
        ),
        Err(e) => println!("  save refused: {e}"),
    }
    match book.add("Send report", "", &[Action::Click { x: 10, y: 10 }]) {
        Ok(r) => println!(
            "  saved #{} \"{}\" needs_confirmation={} (fresh confirmation still asked on every run)",
            r.id, r.name, r.needs_confirmation
        ),
        Err(e) => println!("  save refused: {e}"),
    }
    match book.add(
        "Login",
        "",
        &[Action::Type {
            text: "password hunter2".into(),
        }],
    ) {
        Ok(r) => println!("  saved #{} \"{}\" (BUG: secret stored)", r.id, r.name),
        Err(e) => println!("  secret routine refused whole: {e}"),
    }
    println!("{}", book.export_text());
    println!("json export: {}", book.export_json());
    // Import re-validates atomically: a secret anywhere stores
    // nothing; a clean import recomputes risk/confirmation.
    let before = book.len();
    match book.import_routines(&[
        (
            "Imported notes".into(),
            "".into(),
            vec![Action::OpenApp {
                name: "Notes".into(),
            }],
        ),
        (
            "Imported secret".into(),
            "".into(),
            vec![Action::Type {
                text: "password hunter2".into(),
            }],
        ),
    ]) {
        Ok(n) => println!("  imported {n} routines (BUG: secret imported)"),
        Err(e) => {
            println!("  import with a secret refused whole: {e} (book still {before} routines)")
        }
    }
    match book.import_routines(&[(
        "Imported capture".into(),
        "".into(),
        vec![Action::Screenshot],
    )]) {
        Ok(n) => println!(
            "  imported {n} routine(s); risk recomputed, needs_confirmation asked fresh on run"
        ),
        Err(e) => println!("  import refused: {e}"),
    }
    println!("cleared {} routines; book is empty again", book.clear());
    ExitCode::SUCCESS
}

/// Overlay + schedule policy on synthetic facts — nothing is
/// drawn, stored, scheduled or executed.
fn overlay_schedule_demo() -> ExitCode {
    println!("overlay-schedule-demo: synthetic facts, nothing runs or is scheduled");
    for (en, mm) in overlay_schedule_policy_lines() {
        println!("  policy: {en}");
        println!("          {mm}");
    }
    println!(
        "  overlay not opted in -> {}",
        overlay_decision(false, "granted")
    );
    println!("  overlay granted -> {}", overlay_decision(true, "granted"));
    println!("  overlay denied -> {}", overlay_decision(true, "denied"));
    println!("  overlay unknown -> {}", overlay_decision(true, "unknown"));
    println!(
        "  schedule due, no fresh confirmation -> {}",
        schedule_decision(true, false, Mode::Drive, false, true)
    );
    println!(
        "  schedule due, confirmed, dry-run -> {}",
        schedule_decision(true, true, Mode::DryRun, false, false)
    );
    println!(
        "  schedule due, confirmed, risky unconfirmed -> {}",
        schedule_decision(true, true, Mode::Drive, true, false)
    );
    println!(
        "  schedule due, confirmed, risky confirmed -> {}",
        schedule_decision(true, true, Mode::Drive, true, true)
    );
    ExitCode::SUCCESS
}
