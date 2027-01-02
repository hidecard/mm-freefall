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
| `decider` | `is_risky`, `looks_done`, `is_for_me` heuristics (documented, biased to asking) + structured decider: `DecisionVerdict` (`for_me`/`done`/`risky`/`stale`), strict `parse_decision_json`, `heuristic_decide`, `combine_with_gate` (never downgrades a gate refusal) |
| `live` | Live-session state machine: `Idle`/`Listening`/`Planning`/`Acting`/`Paused`/`Stopped`, consent to start, stop from anywhere, user-touch pause, Esc-twice stop, turn/time caps, EN + MM labels/refusals |
| `bench` | Ring log of the last 20 runs (`plan_ms`/`decide_ms`/`execute_ms`/`total_ms` + outcome), median/p95 summary, plain-text `format_table()` |
| `pack` | Community pack parser + validator (Phase 4): instant/app-notes/policy plain-text format, low-risk-only instant actions, packs never disable confirmations/consent, caps + line-numbered errors |
| `notes` | Per-app notes policy: `Note` caps (app ≤64, text ≤500 chars), `match_note`, delimited untrusted `prompt_block` that cannot override safety/confirms |
| `timing` | Six clocks per step (observation/transport/inference/dispatch/app/feedback), median/p95 summary |
| `frame` | Screen-frame change gate: 32×18 luminance signature + FNV hash, changed ratio, threshold/min-interval `ChangeGate`, exclusion-rect masking (pure, never captures) |
| `transcript` | Partial/final `TranscriptBuffer`, wake/stop phrases EN + MM, complete-request + start-planning heuristics |
| `platform` | Platform capability matrix (Phase 5): `Platform` (Android/macOS/Windows/Linux/iOS/other) → voice/screen/execution/guide-only, mode coercion, EN + MM limit lines — mirror of Flutter `platform_capabilities.dart` |
| `tts` | Speak policy (Phase 5): only a short result summary may be spoken aloud (never passwords/secrets/screen text), 240-char cap, locale en-US/my-MM follows the text |
| `stream` | Stream session + privacy policy (Phase 6): consent to start, private mode blocks capture, excluded apps never compared, stricter plan-image blocking, frame counters, signature deleted on stop |
| `coord` | Coordinate rescaling (Phase 6): downscaled screenshot points ↔ real display points, `downscale_factor`, rounding + clamping, `-1,-1` sentinel refused |
| `update` | Update-check rules (Phase 7): semver parse/compare (prerelease ordering, build ignored), `verdict` (prereleases never offered, local-newer never downgraded), release-asset pick by platform (app bundle, brain fallback, never SHA256SUMS/other platform). Pure — downloads nothing |
| `voice` | WAV header parse/validate (Phase 7): RIFF/fmt/data walk, sample rate/channels/bits/duration report, whisper-ideal 16 kHz mono 16-bit PCM, 8–48 kHz accepted with EN+MM warnings, unusable audio refused with reasons |
| `history` | Opt-in history policy + ring (Phase 8): off by default, memory only, secret-shaped values redacted before storage (`redact_history_text`), last 20 entries (`HistoryLog`), text/JSON export, EN + MM policy lines |
| `bundled` | Bundled-Zepa source precedence + Android split-APK assets (Phase 9): off > env pair (half-set misconfigured) > bundled > off, layouts beside the brain, arm64-v8a first |
| `diagnostics` | v1.0 diagnostics checklist (Phase 10): pure mirror of the Go doctor `v1_checklist` — ten rows, `ready`/`action_needed`/`optional`/`not_available`, EN + MM labels, loopback check. Probes nothing |
| `routine` | Routines (Phase 11, import Phase 12): named saved step sequences — explicit-save only, memory only, 20 routines × 20 steps, validated + gate-classified at save time (secrets rejected whole, confirm steps mark `needs_confirmation`), full book refuses instead of evicting, text/JSON export, atomic import that re-validates/re-gates every routine, EN + MM policy lines. Never runs or schedules anything |
| `overlay_schedule` | Overlay + schedule policy (Phase 12): overlay opt-in display/control only (denied/unknown permission = in-app only, visibility/timeout never confirms), schedule reminder-only (never auto-run, never catch-up), running needs fresh confirmation + mode + gate, EN + MM policy lines. Draws/stores/executes nothing |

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
| `screenshot` | Capture the screen to show/send (new in 0.2; additive line, older parsers reject it as unknown). Gate always CONFIRMs |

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
4. `screenshot` → **CONFIRM**, always: capturing the screen to
   show or send can include anything on it.
5. Send / delete / pay / submit / transfer / purchase … wording
   (English whole-word, plus Burmese: ဖျက်, ငွေလွှဲ, ပေးပို့ …) on a
   click/press/type/drag → **CONFIRM** with the user first.
6. Otherwise **SAFE**. `say`/`wait`/`scroll`/`open` are not blocked
   by context wording alone.

Modes: `dry-run` (default) and `guide` never execute; `background`
and `drive` execute safe steps, stop for CONFIRM, and can never
perform REFUSE — even if the user confirms.

Honest limit: the gate reads wording. An icon-only button with no
label can slip past rule 5, which is why modes + confirmation are
the real control and the gate is a seatbelt, not a proof.

## Instant commands (examples)

`scroll down` · `အောက်ဆင်း` · `next tab` · `zoom in` · `ချဲ့ပါ` ·
`press cmd+t` · `type <text>` · `open <app>` · `<app> ဖွင့်` ·
`take a screenshot` · `screenshot ရိုက်ပါ` ·
`go back` · `နောက်ပြန်` · `go home` · `အိမ်ပြန်` · `again` /
`နောက်တစ်ခါ` and `a little more/less` (need the previous action).
Anything else returns `None` and falls through to a planner.

## CLI

```sh
cargo run -- demo "scroll down"     # instant plan + gate verdicts
cargo run -- demo "အောက်ဆင်း"
printf 'click 640 360\ntype hello\n' | cargo run -- parse
cargo run -- doctor                 # version, platform, modules, mode defaults
cargo run -- frame-demo             # change-gate decisions on synthetic frames (no capture)
cargo run -- live-demo              # live-session transitions (consent, pause, Esc-twice)
cargo run -- bench-demo             # bench table from synthetic run records
cargo run -- platform-demo          # platform capability matrix + TTS speak policy
cargo run -- stream-demo            # stream session + privacy policy + coordinate rescaling
cargo run -- update-demo            # semver compare + asset pick, synthetic release (no network)
cargo run -- voice-demo             # WAV validation on synthetic audio (no recording)
cargo run -- history-demo           # opt-in history ring + redaction, synthetic entries
cargo run -- bundled-demo           # bundled-Zepa source + split-APK assets, synthetic
cargo run -- diagnostics-demo       # v1.0 doctor checklist, synthetic inputs
cargo run -- routine-demo           # routines validate/save/import/export, synthetic (nothing runs)
cargo run -- overlay-schedule-demo  # overlay + schedule policy, synthetic (nothing runs)
cargo run -- pack-validate ../../registry/packs/browser-basics.txt  # validate a community pack
cargo run -- --help
```

`demo`/`parse` judge against assumed 1920×1080 bounds and print
the verdict in English and Burmese. Nothing is executed.

## Frame change gate (Phase 2 screen sharing)

Only changed frames should ever reach a planner. `frame` reduces a
raw RGBA/gray frame to a `FrameSignature` — a 32×18 grid of
average-luminance cells plus an FNV-1a hash — and `ChangeGate`
decides per frame: `SEND`, `SKIP_UNCHANGED` (changed-cell fraction
at or below the threshold, default 2.0% of 576 cells; a cell counts
as changed when its luminance moves by more than 16/255), or
`SKIP_TOO_SOON` (changed, but the last send was under the minimum
interval ago, default 750ms). Skipped frames never replace the
remembered signature, so a too-soon change still sends after the
interval and slow drift accumulates until it crosses the
threshold. Every decision carries a plain reason in English and
Burmese.

Masking: `signature.masked(&[MaskRect])` zeroes every cell fully
inside an excluded rectangle (private app, password manager)
before hashing/comparing, so changes there neither trigger a send
nor leak into the hash. Partly-covered cells keep their coarse
luminance — pad exclusion rectangles outward by a cell. Masking
only affects the signature; whoever sends the real frame must
blank the same rectangles in the pixels. This module never
captures anything.

## Transcript logic (Phase 2 voice)

`transcript` holds one utterance: partials replace each other as
the recogniser revises, `commit_final` stores the final text.
`contains_stop` / `stop_phrase` match stop phrases EN ("stop",
"cancel that", "never mind", "halt" — whole words; bare "cancel"
stays the Escape instant command; "don't stop" is not a stop) and
MM (ရပ်ပါ, ရပ်လိုက်, တော်ပြီ, မလုပ်နဲ့ — substrings).
`strip_wake_phrase` removes the wake phrase and tidies the rest.

`is_complete_request` is a documented heuristic (stop phrase,
known instant command, terminal punctuation, Burmese sentence-final
ending, or verb-first English of 4+ words without a dangling
ending). `should_start_planning(partial, stable_ms)` uses it for
start-while-talking: stop phrases act immediately, a
complete-looking partial needs 400ms of stability, any other
partial needs a 1500ms pause. This is speculative planning only —
execution still needs the final transcript, the gate, and the mode.

## Live session, structured decider, bench, notes (Phase 3)

`live::LiveSession` is the continuous voice + screen loop as a pure
state machine on caller-supplied timestamps: `Idle → Listening →
Planning → Acting → Listening …`, with `Paused` (explicit pause or
user touch; `resume` returns to the interrupted state) and
`Stopped` reachable from every state. Starting needs explicit
consent for that session, revoking consent stops at once, two
Escape presses within 700ms stop the session, and caps end it
anyway: 50 turns or 30 minutes by default (`LiveConfig`). Every
refusal explains itself in English and Burmese.

`decider` now also speaks in verdicts. A planner may answer
`{"verdict": "risky", "reason": "…"}` — `parse_decision_json`
accepts exactly that shape (one optional ```` ```json ```` fence is
stripped; extra/missing/duplicate keys, non-string values, unknown
verdicts and trailing content are all rejected). Without a planner,
`heuristic_decide(action, context)` produces the same verdict from
the gate's own risky wording plus done/stale markers EN + MM.
`combine_with_gate` merges a decision with the gate: **a decision
never downgrades a gate refusal** (`for_me` against `REFUSE` becomes
`risky`/`REFUSE`), a gate `CONFIRM` survives any decision, and only
`for_me` at `Safe` risk may proceed without asking.

`bench::BenchLog` keeps the last 20 runs (`RunRecord`: plan /
decide / execute / total ms + `completed`/`failed`/`stopped`/
`refused`), evicting the oldest, and summarises median/p95 per
phase with the same maths as `timing`. `format_table()` renders it
as plain ASCII text.

`notes` holds per-app preferences under caps (app ≤64 chars, text
≤500, ≤100 notes, ≤20 per app). `match_note(request, notes)` finds
the app a request mentions (longest name wins). `prompt_block`
wraps a note in `BEGIN/END UNTRUSTED PER-APP NOTE` delimiters with
every line quoted and the limit stated in the block: notes guide
style only and **cannot override safety rules, gate refusals, or
confirmation requirements**, whatever they say.

## Community packs (Phase 4)

`pack::parse_pack` parses the shared plain-text pack format
(header comments `# name:` / `# version:` / `# kind:` /
`# author:`, then `phrase => action-line` for instant packs,
`app: note text` for app-notes, `key: value` for policy) and
enforces the same rules as the Go brain's validator: instant
packs carry low-risk actions only (send/delete/pay/submit
wording EN + MM, Enter/Delete presses, drags, screenshots, and
secret typing are rejected), no pack may disable confirmations
or consent, and caps/duplicates are checked with line-numbered
errors. `cargo run -- pack-validate <file>` is the CLI face.
Packs themselves live in `../../registry/`; the registry index
and its SHA-256 verification are the Go brain's side.

## Platform matrix + speak policy (Phase 5)

`platform::Platform::capabilities()` is the Rust mirror of the
Flutter app's `lib/engine/platform_capabilities.dart` — same flags
(including `voice_via_brain_whisper` and `tts_wired`), same EN + MM
limit lines, so no surface promises what another fails at: Android
and macOS have native voice + screen + execution (Android captures
on-device, macOS via the Go brain); Windows and Linux record the
microphone locally and transcribe with whisper through the brain
(Windows waveIn; Linux arecord/parecord), capture and execute via
the brain (Linux: scrot/xdotool, missing tools reported plainly),
and Linux speak-results can use espeak-ng/spd-say while Windows
speak-results is not wired; iOS and unknown platforms are
guide-only, with executing modes coerced to Guide (`coerce_mode`).
`doctor` prints this build's row; `platform-demo` prints the whole
matrix. (Phase 10 corrected this matrix, which had been stale
since Phase 5.)

`tts::evaluate_speak(source, text, prefer_burmese)` judges every
candidate utterance before a TTS engine may speak it. Only
`SpeakSource::ResultSummary` is speakable — screen text, the user's
request, raw planner output and step detail stay on screen.
Secret-shaped summaries (password/OTP/API-key wording EN + MM,
16-digit cards, long token-shaped runs) are refused outright and
the refusal carries no text. Allowed summaries are whitespace-
cleaned and capped at 240 characters (`MAX_SPEAK_CHARS`, cut at a
word boundary with an ellipsis); the voice follows the text —
Burmese script → `my-MM`, Latin → `en-US`, neither → UI preference.
This crate has no TTS engine and makes no sound; it is the policy
the app surfaces must pass utterances through.

## Stream session, privacy policy, coordinates (Phase 6)

`stream::StreamSession` wraps the frame change-gate in a
consent-gated session: `start(now_ms, consent)` refuses without
consent, in private mode, or when already active;
`submit_frame(now_ms, signature, current_app)` answers
changed/unchanged/too-soon from the gate, counts
received/changed/skipped/blocked (always received = changed +
skipped + blocked), and checks privacy *before* comparing — a
frame in private mode or with an excluded app in front is blocked
without touching the remembered signature. `stop()` returns the
final status and deletes the signature and counters, so a new
session's first frame always counts as changed. The session holds
only the gate's coarse 32×18 signature; it never captures, stores
a frame, or sends anything. `stream::StreamPolicy` normalises the
exclusion list (trim, de-duplicate case-insensitively, at most 20
names of 100 chars, over-cap is an error — never silently
truncated), matches current apps exactly (no substring), and
answers two questions: `capture_decision(current_app)` for
capture/frames, and the stricter `plan_screen_decision()` — with
private mode on *or any exclusion list set*, an attached plan
image must not be used, because absence of an excluded app from
an image cannot be verified and pixel masking does not exist yet.
This mirrors the Go brain's `/v1/stream/session`, `private_mode`
and `excluded_apps` handling; `stream-demo` prints the whole flow
on synthetic frames.

`coord` is the shared arithmetic for downscaled screenshots:
`scaled_size` (at most `MAX_SCREEN_WIDTH` = 1280 wide, aspect
kept, same rounding as the Go brain), `downscale_factor`
(returned ÷ original width, `None` for unknown sizes or an
upscale), and `image_to_screen` / `screen_to_image` point
rescaling with nearest-pixel rounding and clamping into the
target bounds. Negative coordinates — the `-1,-1` current-pointer
sentinel — return `None` so callers handle the sentinel instead
of scaling it into a click. Limits: the image is assumed to be
the whole display, uniformly scaled; multi-monitor offsets,
display scaling factors and letterboxing are the caller's to
apply.

## Update check + voice wav (Phase 7)

`update::SemVer::parse` / `compare` implement semver ordering
(core numbers, release > prerelease, numeric identifiers numeric,
build metadata ignored; garbage tags are errors, never guessed).
`update::verdict(current, latest, prerelease_flag)` answers
`update_available` / `up_to_date` / `local_newer` /
`prerelease_not_offered` with EN + MM reasons — a prerelease is
never offered and a newer local build is never downgraded.
`update::pick_asset(platform, assets)` names the app bundle for
the platform (Android split-per-ABI since v0.9.0:
`mm-freefall-android-arm64-v8a.apk`, then `-armeabi-v7a`,
`-x86_64`, then the pre-0.9 universal name for old releases;
`-windows.zip`, `-macos.zip`, `-linux.tar.gz`), then the brain
binary as fallback;
never `SHA256SUMS` (that verifies the download), never another
platform's file, and nothing for iOS/other. This crate has no
network: the Go brain's `update-check` is the live face, and even
it downloads nothing. `update-demo` prints the rules on a
synthetic release.

`voice::parse_wav` walks the RIFF chunks (`fmt ` before `data`,
unknown chunks skipped with pad bytes) and validates the shape:
PCM/IEEE-float, mono/stereo, 8–48 kHz, 8/16/24/32-bit, consistent
byte rate/block align, whole frames, no truncation. Accepted
audio reports sample rate, channels, bits and duration;
`whisper_ideal()` is 16 kHz mono 16-bit PCM, anything else sane
carries EN + MM `warnings()` (the rate is always named), and
unusable audio is refused with the offending numbers in the
reason. Same rules as the Go brain's `/v1/transcribe` validation
and `zepa/update-voice.zp`; `voice-demo` shows ideal /
accepted-with-warnings / refused on synthetic silence. Nothing
is recorded or sent.

## History policy + ring (Phase 8)

`history::redact_history_text` collapses whitespace, replaces
secret-shaped values (password/PIN/OTP assignments, bearer and
`sk-` tokens, e-mail addresses, card-length digit runs, long
token runs) with `[redacted]` and caps the result at 500
characters, counting redactions. `HistoryLog` is a memory-only
ring of the last 20 opted-in entries (`plan`/`execute`/`manual`)
with `export_text()` / `export_json()` (same field names the Go
brain serves from `GET /v1/history`) and `clear()`. There is no
auto-record path: `push` is only for a caller whose user opted
in (`HISTORY_DEFAULT_SAVED` is false), mirroring the brain's
`save_history` flag and `zepa/history-packs.zp`. `history-demo`
shows the empty default, redaction and both exports on synthetic
entries; nothing real is recorded.

## Bundled Zepa + split APKs (Phase 9)

`bundled::resolve_zepa_source(explicit_off, env_bin, env_pack,
bundled_found)` mirrors the Go brain's precedence exactly:
`MM_FREEFALL_ZEPA=off` > explicit env pair (half-set =
misconfigured, never bundle-filled) > bundled pair beside the
brain (source `bundled`, the Windows/Linux/macOS desktop
default since v1.3.0, pinned zepa 2.15.0 —
`bundled::PINNED_ZEPA_VERSION`; macOS pair in
`Contents/Resources/zepa`) > off. `bundled::bundled_pair_layouts` lists the searched
layouts (`zepa/zepa` + `zepa/policy-decision.zp` first, flat,
then `../Resources`); `android_asset_for_abi` names the
split-per-ABI APKs (arm64-v8a first, unknown ABI = none).
`bundled-demo` prints the rules on synthetic inputs; this crate
still runs nothing and downloads nothing. Same rules in
`zepa/bundled-zepa.zp`.

## Build & test

```sh
export PATH=$HOME/.cargo/bin:$PATH   # if cargo is not on PATH
cargo test
cargo clippy --all-targets
cargo fmt --check
```

## Overlay + schedule policy (Phase 12, v1.2.0)

`overlay_schedule::overlay_decision(opted_in, permission)` and
`schedule_decision(due, confirmed_now, mode, needs_confirmation,
confirmed_risky)` are the pure verdicts every surface shares.
The overlay is opt-in display/control only and needs the OS
overlay permission — denied or unknown means no floating window
(in-app companion only), never a guessed grant — and showing,
hiding or timing it out confirms nothing
(`OVERLAY_TIMEOUT_CONFIRMS` is false). A schedule is a reminder
only, never a trigger (`SCHEDULE_AUTO_RUN` and
`SCHEDULE_MISSED_CATCH_UP` are false): at its time it may only
prompt, a missed/ignored prompt does nothing, and creating one
is not consent. Running still needs explicit confirmation now, a
fresh mode (dry-run/guide never execute) and the gate on every
step, risky steps asking again. `RoutineBook::import_routines`
mirrors the brain import: every routine re-validated/re-gated,
exported risks/marks recomputed, atomic refusal. Mirrors the Go
brain (`GET /v1/policy/overlay-schedule`,
`POST /v1/routines/import`) and `zepa/overlay-schedule.zp` +
`zepa/routines.zp`. `overlay-schedule-demo` prints the verdicts
on synthetic facts.

## Routines (Phase 11, v1.1.0)

`routine::validate_routine(name, description, actions)` judges a
named step sequence without saving it; `RoutineBook::add` stores
it in memory only (at most 20 routines × 20 steps; duplicate names
and a full book are refusals, never silent replacement/eviction).
Caps: name ≤60 chars, description ≤500, step text ≤200, wait ≤10s per
step and ≤60s total, coordinates the exact `-1,-1` sentinel or in
range. Every step is classified by `gate::classify` with the
routine name/description as context: a refused step or any
secret-shaped value (history redactor shapes) refuses the whole
save — secrets are rejected, never redacted-and-kept — while
confirm steps (send/delete/pay/submit, screenshot) mark the
routine `needs_confirmation`. `export_text()` / `export_json()`
(version 1) are explicit and data-only; typed step text is
included, so share carefully. Saving is not consent: this module
never runs or schedules a routine (`ROUTINE_AUTO_RUN` is false),
and running one re-enters the executor path with a fresh mode and
confirmation. Mirrors the Go brain `/v1/routines` endpoints and
`zepa/routines.zp`. `routine-demo` shows validate/save/import/
refuse/export on synthetic steps.

## Diagnostics checklist (Phase 10, v1.0.0)

`diagnostics::v1_checklist(input)` mirrors the Go brain doctor's
`v1_checklist` row for row: version, planner, listen_address,
executor, screen_capture, whisper, zepa_bridge, safety_gate,
history, update_check — each `ready`, `action_needed`, `optional`
or `not_available` with EN + MM labels. Callers report what doctor
found; this module probes, runs, dials and captures nothing, and
carries no key value. `diagnostics-demo` prints a ready desktop
package and an action-needed misconfiguration on synthetic
inputs. Same rules in `../../zepa/diagnostics.zp`.

The same rules are mirrored for humans in the Zepa packs under
`../../zepa/`; keep word lists and phrases in sync across Rust,
Go, Flutter and Zepa when they change.
