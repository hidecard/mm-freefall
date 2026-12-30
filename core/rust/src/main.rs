//! mm-freefall-core CLI — a window into the core rules.
//!
//! ```text
//! mm-freefall-core demo "scroll down"     instant plan + gate verdicts
//! mm-freefall-core demo "အောက်ဆင်း"
//! echo "click 640 360" | mm-freefall-core parse
//! mm-freefall-core doctor
//! ```
//!
//! Nothing here executes input or touches the network. `demo` shows
//! what *would* be planned; performing it is the executor's job
//! (Go brain / Android), after the gate and the mode allow it.

use std::io::BufRead;
use std::process::ExitCode;

use mm_freefall_core::gate::{classify, ScreenBounds};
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
         \x20 mm-freefall-core doctor             version, platform, mode defaults\n\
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
    println!("executor lives outside the core: Go brain (desktop) / Android accessibility (phone)");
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
        Some(other) => {
            eprintln!("unknown command {other:?}\n");
            print_help();
            ExitCode::FAILURE
        }
    }
}
