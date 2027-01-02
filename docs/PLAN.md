# Mm Freefall — Plan

Mm Freefall is a voice + screen agent for **macOS, Windows, Android
and Linux** (iOS Guide/Dry-run only):
you talk or type what you want, it plans the steps, shows them, and — only
in the modes you allow — clicks and types for you.

It is an original implementation inspired by the open-source
[Freefall](https://github.com/walidboulanouar/freefall) project (MIT).
No Freefall code is copied; the stack, code and docs here are our own:

| Layer | Tech | Job |
| --- | --- | --- |
| App | **Flutter** (Dart) | One UI for Android, Windows, macOS, Linux (iOS guide-only). Modes, ask/talk, step log, companion preview, settings, consent and confirm dialogs. |
| Brain | **Go** | Local server + CLI. Provider gateway (any OpenAI-compatible model, Ollama, Demo), planner, fast decider, desktop executor (macOS/Windows), `doctor`. |
| Core | **Rust** | Safety gate, one-command-per-line protocol, instant-command grammar (English + Burmese), decider heuristics, timing log. Pure, std-only, heavily tested. Never clicks anything itself. |
| Packs | **Zepa** (`.zp`) | Human-readable, editable rule packs: instant commands, safety policy, per-app notes. The same rules the app/brain/core enforce, in Smith's own language. |
| Android executor | Kotlin `AccessibilityService` | Click/swipe/global actions on Android, only after the user enables the service in Android Settings. |

## Principles

1. **Dry-run first.** The app starts in Dry-run. Nothing is clicked until
   the user explicitly picks Background or Drive and consents.
2. **Safety gate always.** Every action — instant, demo, or model-planned —
   passes the same gate. Send / delete / pay / submit need confirmation.
   Password entry is always refused.
3. **Any model, or no model.** Demo and instant commands work offline with
   no key and no network. A model is optional: OpenAI-compatible endpoint,
   OpenRouter, or a local Ollama.
4. **Plain words.** Permissions, privacy and failures are explained in
   English and Burmese, naming the exact settings page to open.
5. **Honest status.** A feature is only claimed when it is built and
   tested. Planned work is labelled planned, in this file and the README.

## Modes

| Mode | What happens |
| --- | --- |
| **Dry-run** (default) | Plans steps and shows exactly what would happen. Clicks nothing, sends nothing. |
| **Guide** | Explains and points (companion preview). Never acts. |
| **Background** | Acts through the executor while your own pointer stays yours. Consent + confirm rules still apply. |
| **Drive** | Acts visibly, step by step, with a Stop button (Esc on desktop) always available. Consent + confirm rules still apply. |

## Phases

### v0.1.0 — Foundation (this release)

- [x] Flutter app for Android, Windows, macOS: modes, ask field,
      push-to-talk UI, step log, companion preview, settings,
      English/Burmese toggle, light/dark follows system, responsive
      phone + desktop layouts.
- [x] Instant commands with no model and no key (English + Burmese):
      scroll, next tab, zoom, press keys, click, type, open app, again,
      back, home.
- [x] Offline Demo planner: a request becomes a visible step plan.
- [x] Provider settings + OpenAI-compatible planner call
      (one command per line), key kept in memory only in v0.1.0.
- [x] Safety gate in Dart + Rust + Go (same rules, three implementations,
      each tested): risky = confirm, password = refuse, dry-run/guide
      never execute.
- [x] Go brain: `serve` / `doctor` / `demo` / `version`,
      `/health`, `/v1/plan`, `/v1/decide`, `/v1/execute`,
      localhost-only by default, keys from environment only.
- [x] Desktop executor in Go: macOS via System Events (Accessibility
      permission), Windows via user32 + SendKeys.
- [x] Android `AccessibilityService`: click, swipe, back/home/recents
      via method channel, only after the user enables it.
- [x] Rust core CLI: `demo`, `parse`, `doctor`. Timing-log summary
      (six clocks: observation, transport, inference, dispatch, app
      response, feedback).
- [x] Zepa packs: instant commands, safety policy, per-app notes example.
- [x] CI: Flutter analyze/test + Android/Windows/macOS builds,
      Go vet/test/build for three OSes, Rust test.
- [x] Release v0.1.0: Android APK + Windows zip + macOS zip + SHA256SUMS.

Known limits of v0.1.0 (stated plainly, not hidden):

- Voice recognition is not wired yet: the Talk button and channel exist,
  transcription is Phase 2. Typing works fully.
- No continuous screen streaming yet: the planner works from your request
  text (and instant commands). Screen frames are Phase 2.
- API key is memory-only in the app (re-enter after restart); the Go brain
  reads keys from environment variables. Secure storage is Phase 2.
- Builds are unsigned (Android debug-signed, Windows/macOS unsigned):
  expect SmartScreen / Gatekeeper first-open warnings.
- Desktop executor needs the OS permission described in
  [PLATFORMS.md](PLATFORMS.md); without it, Drive reports the missing
  permission instead of pretending.

### Phase 2 — Voice + screen (v0.2.0, shipped)

- [x] Push-to-talk speech-to-text: Android SpeechRecognizer + macOS
  SFSpeechRecognizer (Burmese my-MM + English, partials live, final
  fills the field for review — never auto-runs). Windows: typing
  fallback stated plainly; Go brain whisper-local transcribe endpoint.
- [x] One-shot screen capture with consent + thumbnail preview:
  Android MediaProjection, desktop via Go brain /v1/screen
  (downscale 1280px). Vision planner sends the frame only when the
  user attached it and the send-screen toggle is ON (default OFF).
  Continuous streaming, per-app exclusion and private mode: Phase 3
  (Rust frame change-gate + masking groundwork shipped in v0.2.0).
- Companion overlay that flies to the target before acting. (Phase 3;
  v0.2.0 companion card shows mode, step and screen thumbnail.)
- [x] Secure key storage (OS secure storage via flutter_secure_storage,
  clear-key button, memory fallback with visible note).
- Global talk shortcut + menu-bar/tray. (Phase 3; v0.2.0 Ctrl+Space
  focuses the ask field inside the app.)
- Esc-twice global stop; touching mouse/keyboard pauses. (Phase 3;
  v0.2.0 Esc stops run/voice inside the app, stop phrases EN+MM in core.)

### Phase 3 — Smarter + safer (v0.3.0, shipped)

- [x] Decision wiring (for-me / done / risky / stale): heuristic first,
  optional structured provider decision, gate refusal always wins.
- [x] Live mode: opt-in turn-based voice + screen session, consent
  first, frame change-gate, Esc-twice stop, touch pause. (Realtime
  streaming API: later.)
- [x] MCP server in the Go brain (`mm-freefall-brain mcp`) — other
  agents use the same single safety gate.
- [x] Per-app notes in planner prompts (untrusted, delimited);
  notes never disable confirms.
- [x] Replay + bench: per-step plan/decide/execute timing table,
  copy export, brain /v1/bench ring.
- [x] Companion overlay flies to the target; Esc-twice + input pause
  inside the app. (Global hotkey/tray: later, plugin risk.)
- Signed builds + auto-update: owner-gated (Apple Developer ID,
  Windows code signing, Android release keystore).

### Phase 4 — Ecosystem (v0.4.0, shipped)

- [x] Zepa pack registry: index + 3 seed packs, validate/list/show CLI, /v1/packs, custom instant pack import in app.
- ~~AtuThin lesson/course page~~ — cancelled by Arkar Yan 2026-12-31 (do not post Mm Freefall on AtuThin). Burmese video walkthroughs: later, only if he asks.
- [x] Linux build + iOS guide-only mode (platform limits stated plainly in app).

### Phase 5 — Deeper execution (v0.5.0, shipped)

- [x] Linux executor + screen via brain (xdotool/scrot, Wayland limits stated).
- [x] Android named-target click + typing (password refused, labels on-device only).
- [x] TTS speak results (Android/macOS/Linux, default OFF).
- Global shortcut/tray: skipped, plugin versions old vs pinned Flutter; revisit on Flutter bump.

### Phase 6 — Screen streaming + privacy (v0.6.0, shipped)

- [x] Continuous screen in Live, change-gated, never sent alone.
- [x] Private mode + per-app exclusion (screen blocked, instant/demo work).
- [x] Vision coordinate rescaling frame→display, no guessing.
- [x] Community files: issue/PR templates, CONTRIBUTING EN+MM, SECURITY, roadmap, launch drafts.


### Phase 7 — Update check + voice hardening (v0.7.0)

- [x] Check-only update check (Go `update-check`, GitHub releases API,
  semver compare, asset named per platform; downloads/installs
  nothing, sends no key; prereleases never offered). Rust
  `update` module + `update-demo`, Zepa `update-voice.zp`.
  Signed auto-update stays owner-gated (signing keys).
- [x] WAV validation before whisper: RIFF/fmt/data parse, sample
  rate/channels/bits/duration reported in the `/v1/transcribe`
  response, 16 kHz mono 16-bit PCM ideal, 8–48 kHz accepted with
  warnings, unusable audio refused plainly. Rust `voice` module
  + `voice-demo`. `doctor` whisper status:
  listening / not_running / invalid_url + expected format.

### Phase 8 — History, seed packs, Zepa bridge (v0.8.0)

- [x] Opt-in history ring in the Go brain: `save_history: true`
  on plan/execute or explicit `POST /v1/history`; off by default,
  memory only, redacted before storage, last 20, `GET` serves
  entries + policy (EN/MM), `DELETE` clears. Rust `history`
  module + `history-demo`, Zepa `history-packs.zp` mirror the
  same rules.
- [x] Three new seed packs (`developer-tools` 40, `study-focus`
  30, `accessibility-basics` 30 entries; registry now 6 packs /
  163 entries), SHA-256 index over LF bytes, both validators
  (Go + Rust) pass on every pack.
- [x] Brain-Zepa bridge (design: docs/ZEPA_RUNTIME_TEST.md):
  opt-in `MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK`,
  built-in gate first, escalate-only `max()` combination, 2s
  timeout, scrubbed env (only `FREEFALL_WORDING` probe input;
  no typed/screen text, no secrets), fallback to the built-in
  gate on any error, `doctor` reports bridge status. Trusted
  `zepa/policy-decision.zp` probe pack; word lists pinned to
  `safety-policy.zp` by test. Native zepa 2.14.0 runs all
  11 packs; WASM runs 10/11 (policy-decision needs native env
  access, blocked in WASM untrusted mode — stated, not hidden).
  Honest limits: no macOS zepa binary yet, substring matching
  can add false-positive confirmations, history is memory-only
  by design.

### Phase 9 — Zepa primary by default + smaller Android (v0.9.0)

- [x] Release workflow bundles pinned zepa 2.14.0 (SHA-256
  verified against the release `.sha256`; Linux digest also
  pinned from docs/ZEPA_RUNTIME_TEST.md) as `zepa/zepa[.exe]` +
  `zepa/policy-decision.zp` beside the brain in Windows/Linux
  packages, with a verdict smoke check in the workflow. macOS
  honestly skips: no macOS asset in zepa v2.14.0.
- [x] Brain auto-detects the bundled pair beside its executable
  (zepa-folder or flat layout, plus `../Resources`) when no env
  paths are set; precedence `MM_FREEFALL_ZEPA=off` > explicit
  `MM_FREEFALL_ZEPA_BIN`/`PACK` (half-set = misconfigured, never
  bundle-filled) > bundled > off. Doctor + `/health` + app brain
  card show status and source (bundled/env/off). Fake-file tests.
- [x] Android split-per-ABI APKs replace the universal APK
  (arm64-v8a primary, armeabi-v7a, x86_64); release notes +
  README install guidance; CI builds/verifies all three splits;
  update-check asset order updated in Go/Rust/Zepa.
- [x] Phone 390px mode picker: narrow layout drops segment icons
  + selected check so "Background" stays on one line; widget
  tests at 390px and 320px, showcase goldens regenerated.
- [x] Rust `bundled` module + `bundled-demo`, Zepa
  `bundled-zepa.zp` (12 packs), version 0.9.0 everywhere
  (Flutter 0.9.0+9), docs sweep EN + MM.

### v0.9.1 — Demo live + Android voice fix (shipped)

- [x] Demo preselected on first open; Demo live sessions fully
  offline (instant commands + scripted planner, typed/voice
  turns, screen preview-only, voice failure falls back to
  typing). Android SpeechRecognizer destroy/recreate per
  session, permission + availability checks, ERROR_CLIENT (5)
  retried once, plain EN/MM cause messages; Burmese device
  locale starts in Burmese.

### Phase 10 — Diagnostics + consistency audit (v1.0.0)

- [x] Brain `doctor` v1.0 checklist (`v1_checklist` in
  `GET /v1/doctor`, printed by the CLI, served by the MCP
  doctor tool): version / planner / listen_address / executor /
  screen_capture / whisper / zepa_bridge / safety_gate /
  history / update_check, each `ready` / `action_needed` /
  `optional` / `not_available` with a plain detail. Derived
  from the doctor report only — probes nothing new, runs
  nothing, captures nothing, never carries a key value.
  A non-loopback listen address and a half-set Zepa bridge are
  `action_needed`; no whisper / bridge off / history off /
  manual update check are `optional`, supported setups.
- [x] Rust mirror: `diagnostics` module (pure, EN+MM labels,
  same ids/statuses) + `diagnostics-demo`; `doctor` module list
  and platform line corrected.
- [x] Zepa mirror: `zepa/diagnostics.zp` (13 packs; CI runs
  every `zepa/*.zp` natively, asserts included).
- [x] Platform-matrix audit: Rust `platform.rs` and
  `zepa/platform-tts.zp` were stale since Phase 5 (Linux
  "cannot capture/execute yet", Windows/Linux voice "not
  wired"). Both now match the app matrix: Linux screen via
  brain scrot, execution via xdotool, voice via
  arecord/parecord + brain whisper, speak via
  espeak-ng/spd-say; Windows voice via brain whisper,
  speak-results not wired. EN+MM limit lines copied from the
  Dart matrix.
- [x] Version/links/limits sweep: 1.0.0 in Go, Rust, README
  EN+MM, docs site EN+MM, ROADMAP, PLAN, brain/core/zepa
  READMEs and the release workflow default + notes. Stale
  limits fixed wherever they survived (PLATFORMS Phase-2
  wording, PRIVACY Android content labels, SAFETY Esc-twice,
  README_MM screen limit, launch drafts, release-notes screen
  limit). Historical phase entries keep their shipped version
  numbers — they are history, not current claims.
- Honest limits unchanged by v1.0: builds unsigned (signing
  owner-gated), no signed auto-update, macOS has no bundled
  zepa (no upstream macOS binary), desktop executors and
  Android named-target still owe real-machine verification,
  MCP real-client verification still owed. v1.0 adds no acting
  power; gate, modes and consent are unchanged.

### Phase 11 — Routines (v1.1.0)

- [x] Go brain routine book (`routines.go`): `POST/GET/DELETE
  /v1/routines` (delete one by `?id=` or clear all), `POST
  /v1/routines/validate` (same validation + gate classification,
  saves nothing), `GET /v1/routines/export?format=json|text`
  (versioned export v1, data only). Explicit-save only, memory
  only, at most 20 routines × 20 steps; duplicate names and a
  full book are 409 conflicts, never silent replacement/eviction.
  Name ≤60 chars, description ≤500, step text ≤200 (name/step caps match the app), wait ≤10s per step
  and ≤60s total, coordinates sentinel-or-in-range incl. the drag
  destination. Every step is classified by `Classify` with the
  routine name/description as context; client-supplied risk is
  ignored. Secret-shaped values anywhere and gate-blocked steps
  refuse the whole save (rejected, never redacted-and-kept);
  high-risk steps mark `needs_confirmation`. No routine endpoint
  executes or schedules anything: running a routine is a fresh
  `POST /v1/execute` (mode + `confirmed_risky` decided then, gate
  and Zepa bridge re-judge every step).
- [x] Rust mirror: `routine` module (`validate_routine`,
  `RoutineBook`, text/JSON export, EN+MM policy lines) +
  `routine-demo`; doctor/help list it.
- [x] Zepa mirror: `zepa/routines.zp` (14 packs; save/run/export
  decisions with asserts, EN+MM rules).
- [x] Version/docs sweep: 1.1.0 in Go, Rust, README EN+MM, docs
  site EN+MM, ROADMAP, PLAN, ARCHITECTURE, SAFETY, PRIVACY,
  brain/core/zepa READMEs and the launch/community drafts.
  Historical phase entries keep their shipped version numbers.
- Honest limits: app routines persist in OS secure storage with
  import/export; the brain book is memory only (gone on restart)
  with no import endpoint yet (an importer must re-validate and
  re-gate every step). No schedule/trigger/auto-run anywhere;
  export contains typed step text. Builds remain unsigned;
  real-machine verification still owed as before.

### Phase 12 — Overlay + schedule policy, routine import (v1.2.0)

- [x] Policy mirror (Go/Rust/Zepa): overlay is opt-in
  display/control only and needs the OS overlay permission
  (denied/unknown = no floating window, in-app companion only,
  never a guessed grant); showing/hiding/timing out the overlay
  is not consent and never confirms a risky step (no answer is
  never yes). A schedule is a reminder only, never a trigger:
  at its time it may only prompt, a missed/ignored prompt does
  nothing and never catches up, creating one is not consent.
  Running still needs explicit confirmation now, a fresh mode
  (dry-run/guide never execute) and the gate on every step,
  risky steps asking again. Go: `overlay_schedule.go` +
  read-only `GET /v1/policy/overlay-schedule` (stores no
  schedule, draws no overlay); Rust: `overlay_schedule` module
  + `overlay-schedule-demo`; Zepa: `zepa/overlay-schedule.zp`
  (15 packs; overlay/schedule decisions with asserts, EN+MM).
- [x] Brain routine import: `POST /v1/routines/import` takes a
  version-1 export (256KB cap) and re-validates/re-gates every
  routine through `ValidateRoutine` — exported ids, risks,
  counts and `needs_confirmation` ignored and recomputed.
  Atomic: a secret/refused step (400), duplicate name in-file
  or against the book (409), over-cap (409) or unknown version
  (400) stores nothing; imported routines get fresh
  ids/timestamps. Importing runs and schedules nothing. Rust
  mirror: `RoutineBook::import_routines`; Zepa mirror:
  `import_decision` in `zepa/routines.zp`. Routine policy now
  carries `import_revalidates` + `schedule_auto_run: false`.
- [x] Version/docs sweep: 1.2.0 in Go, Rust, README EN+MM, docs
  site EN+MM, ROADMAP, PLAN, ARCHITECTURE, SAFETY, PRIVACY,
  brain/core/zepa READMEs and the launch/community drafts.
  Historical phase entries keep their shipped version numbers.
- Honest limits: brain routines are still memory only (gone on
  restart; export + import is the carry-over path). A schedule
  never triggers or auto-runs and a missed prompt never catches
  up — by design, not a missing feature. Overlay needs its OS
  permission; denied/unknown is in-app only. Builds remain
  unsigned; real-machine verification still owed as before.

### Phase 13 — Bundled zepa 2.15.0 on Windows/Linux/macOS (v1.3.0)

- [x] Pin raised 2.14.0 → 2.15.0: zepa v2.15.0 ships a macOS
  ARM64 asset (`zepa-2.15.0-macos-arm64.tar.gz`), so the release
  workflow now bundles the pinned binary + `policy-decision.zp`
  on Windows, Linux **and macOS** (macOS pair under
  `Contents/Resources/zepa` beside the brain). Each bundle is
  SHA-256 verified against its release `.sha256` file before
  use and smoke-tested (`--version` + confirm/refuse verdicts);
  CI runs every pack under pinned zepa 2.15.0 (`zepa run` stays
  the gate — the v2.14.0 `zepa check` Burmese panic is not
  assumed fixed).
- [x] Brain discovery: shipped macOS layout (brain itself in
  `Contents/Resources`, pair in `Resources/zepa/`) covered by a
  Go test beside the existing `../Resources` layout. Source
  precedence unchanged: `MM_FREEFALL_ZEPA=off` > env pair >
  bundled > off; bridge stays escalate-only.
- [x] Policy mirrors updated: Go bridge hint, Rust `bundled`
  (`PINNED_ZEPA_VERSION`), Zepa `bundled-zepa.zp` +
  `policy-decision.zp`, app bridge line EN+MM.
- [x] Version/docs sweep: 1.3.0 in pubspec (+15), Go, Rust,
  README EN+MM, docs site EN+MM, ROADMAP, PLAN, PLATFORMS,
  SAFETY, brain/core/zepa READMEs. Historical phase entries
  keep their shipped version numbers (v0.9.0 bundled 2.14.0 on
  Windows/Linux only, stated as history).
- Honest limits: the upstream macOS asset is ARM64 only, so
  Intel Macs get no bundled pair and run the built-in gate
  alone unless the env pair is set. Builds remain unsigned;
  real-machine verification still owed as before.

## Repository layout

```
mm-freefall/
  lib/                  Flutter app (Dart)
  android/ windows/ macos/ linux/ ios/   Flutter platform runners (+ Android service)
  test/                 Dart tests
  brain/go/             Go brain (server, CLI, executor)
  core/rust/            Rust core (gate, grammar, protocol)
  zepa/                 .zp rule packs
  docs/                 PLAN, ARCHITECTURE, SAFETY, PRIVACY, PLATFORMS
  .github/workflows/    CI + release
```

## Release rule

Every release ships Android (split-per-ABI) + Windows + macOS +
Linux assets, brain/core binaries and `SHA256SUMS` together,
built by the release workflow from the tagged source.
If a platform runner is unavailable, the release notes say so in the
same release — never silently missing.
