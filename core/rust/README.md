# mm-freefall-core (Rust)

The shared rules of Mm Freefall — Smith's own voice + screen agent,
written from scratch. This crate is the part every surface must
agree on: what an action looks like, which requests are instant,
what is refused or needs confirmation, and how step timing is
summarised.

**What it does:** parse/plan/judge. **What it never does:** execute
real input, open apps, or touch the network. It is std-only with
zero dependencies. Executors live outside the core — the Go brain
on desktop, Android accessibility on phone — and may only perform
an action after the gate approves it and the mode allows it.

## Modules

| Module | Contents |
| --- | --- |
| `action` | `Action` enum + one-command-per-line protocol (`to_line` / `parse_line`) |
| `grammar` | Instant commands, English + Burmese (`parse_request`, `parse_request_with_last`) |
| `gate` | Safety gate: `classify(action, context, bounds) -> GateDecision` (EN + MM reasons) |
| `mode` | `DryRun` / `Guide` / `Background` / `Drive`, `can_execute()`, `allows(risk, confirmed)` |
| `decider` | `is_risky`, `looks_done`, `is_for_me` heuristics (documented, biased to asking) |
| `timing` | Six clocks per step (observation/transport/inference/dispatch/app/feedback), median/p95 summary |

## Action protocol

One action per line. Coordinates are screen pixels, origin top-left.
`click -1 -1` means "at the current pointer". Scroll amounts are
wheel notches (positive `dy` = down). Key chords use `cmd`;
executors map it to Ctrl on Windows/Linux/Android.

| Line | Meaning |
| --- | --- |
| `click 640 360` | Click at x, y |
| `type hello world` | Type text (case preserved) |
| `press cmd+t` | Key chord |
| `scroll down` / `scroll 0 2` | Scroll (named step, or dx dy notches) |
| `drag 100 200 400 200` | Drag from point to point |
| `open Calculator` | Open an app by name |
| `wait 500` | Wait milliseconds (`wait 2s` also parses) |
| `say Done` | Speak/show text |

The parser is tolerant (verb case, extra spaces, `click 640,360`,
quoted text) and rejects unknown/malformed lines with a reason —
it never guesses.

## Safety gate rules (first match wins)

1. Click/drag outside the screen bounds → **REFUSE**.
2. Typing into a password/PIN field, submitting a password, or
   speaking a secret aloud → **REFUSE**, always, in every mode.
   The user types secrets themselves.
3. Secret-shaped typed text (`password is …`, `otp is …`, API key,
   16-digit card number) → **REFUSE**; merely mentioning a password
   → **CONFIRM**.
4. Send / delete / pay / submit / transfer / purchase … wording
   (English whole-word, plus Burmese: ဖျက်, ငွေလွှဲ, ပေးပို့ …) on a
   click/press/type/drag → **CONFIRM** with the user first.
5. Otherwise **SAFE**. `say`/`wait`/`scroll`/`open` are not blocked
   by context wording alone.

Modes: `dry-run` (default) and `guide` never execute; `background`
and `drive` execute safe steps, stop for CONFIRM, and can never
perform REFUSE — even if the user confirms.

Honest limit: the gate reads wording. An icon-only button with no
label can slip past rule 4, which is why modes + confirmation are
the real control and the gate is a seatbelt, not a proof.

## Instant commands (examples)

`scroll down` · `အောက်ဆင်း` · `next tab` · `zoom in` · `ချဲ့ပါ` ·
`press cmd+t` · `type <text>` · `open <app>` · `<app> ဖွင့်` ·
`go back` · `နောက်ပြန်` · `go home` · `အိမ်ပြန်` · `again` /
`နောက်တစ်ခါ` and `a little more/less` (need the previous action).
Anything else returns `None` and falls through to a planner.

## CLI

```sh
cargo run -- demo "scroll down"     # instant plan + gate verdicts
cargo run -- demo "အောက်ဆင်း"
printf 'click 640 360\ntype hello\n' | cargo run -- parse
cargo run -- doctor                 # version, platform, mode defaults
cargo run -- --help
```

`demo`/`parse` judge against assumed 1920×1080 bounds and print
the verdict in English and Burmese. Nothing is executed.

## Build & test

```sh
export PATH=$HOME/.cargo/bin:$PATH   # if cargo is not on PATH
cargo test
cargo clippy --all-targets
cargo fmt --check
```

The same rules are mirrored for humans in the Zepa packs under
`../../zepa/`; keep word lists and phrases in sync across Rust,
Go, Flutter and Zepa when they change.
