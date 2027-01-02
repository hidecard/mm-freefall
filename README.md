# Mm Freefall

**Talk, it clicks.** A voice + screen agent for **macOS, Windows and
Android** that works with any model — or no model at all.

[![CI](https://github.com/hidecard/mm-freefall/actions/workflows/ci.yml/badge.svg)](https://github.com/hidecard/mm-freefall/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/hidecard/mm-freefall)](https://github.com/hidecard/mm-freefall/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

[မြန်မာဘာသာ](README_MM.md) · [Plan](docs/PLAN.md) ·
[Architecture](docs/ARCHITECTURE.md) · [Safety](docs/SAFETY.md) ·
[Privacy](docs/PRIVACY.md) · [Platforms](docs/PLATFORMS.md) ·
[Roadmap](docs/ROADMAP.md)

Mm Freefall is an original implementation inspired by the open-source
[Freefall](https://github.com/walidboulanouar/freefall) project (MIT).
No Freefall code is copied. This version is rebuilt from scratch with
Smith's stack:

| Layer | Tech | What it does |
| --- | --- | --- |
| App | **Flutter** | One app for Android, Windows, macOS — modes, ask/talk, step log, companion preview, English/Burmese UI |
| Brain | **Go** | Local server + CLI — provider gateway, planner, fast decider, desktop executor |
| Core | **Rust** | Safety gate, command protocol, instant grammar (EN+MM), decider, timing log — pure, std-only, tested |
| Packs | **Zepa** (`.zp`) | Editable rule packs: instant commands, safety policy, per-app notes |
| Android | Kotlin AccessibilityService | Click / swipe / back / home / recents, only after you enable it |

## Screenshots

Real app UI rendered from the Flutter app itself (golden capture,
welcome card dismissed; desktop shows the brain-not-running first-open
state). Phone layout uses the Android capability set, desktop the
macOS set. Regenerate with
`flutter test tool/showcase_capture_test.dart --update-goldens`.

| Desktop, light — dry-run demo step log | Desktop, dark — home |
| --- | --- |
| [![Desktop light](docs/assets/showcase-desktop-light.png)](docs/assets/showcase-desktop-light.png) | [![Desktop dark](docs/assets/showcase-desktop-dark.png)](docs/assets/showcase-desktop-dark.png) |

<p>
  <a href="docs/assets/showcase-phone-light.png"><img src="docs/assets/showcase-phone-light.png" width="260" alt="Phone, light, English UI"></a>
  <a href="docs/assets/showcase-phone-dark.png"><img src="docs/assets/showcase-phone-dark.png" width="260" alt="Phone, dark, Burmese UI"></a>
</p>

Phone, light (English) and phone, dark (မြန်မာ UI). Light/dark
follows the system.

## Quickstart

1. **Download** from [Releases](https://github.com/hidecard/mm-freefall/releases):
   Android split-per-ABI APKs (smaller downloads, no universal APK):
   `mm-freefall-android-arm64-v8a.apk` for most phones — try it
   first; `mm-freefall-android-armeabi-v7a.apk` for older 32-bit
   ARM phones; `mm-freefall-android-x86_64.apk` for emulators /
   Chromebooks. Or `mm-freefall-windows.zip` /
   `mm-freefall-macos.zip` / `mm-freefall-linux.tar.gz`.
   Verify against `SHA256SUMS`.
2. **Open the app.** It starts in **Dry-run** — nothing is clicked,
   nothing is sent. Tap **See it work** for an offline demo plan.
3. **Try an instant command** (no model, no key, no network):
   `scroll down`, `အောက်ဆင်း`, `open Calculator`, `press ctrl+t`,
   `type hello`, `again`, `နောက်ပြန်`.
4. **Want it to act?** Pick **Background** or **Drive**, read the
   consent dialog, and grant the one OS permission for your platform
   (see [Platforms](docs/PLATFORMS.md)). Risky steps still ask first.
   Stop is always on screen; Esc stops on desktop.
5. **Want a model?** Settings → pick OpenAI-compatible or Ollama local,
   set base URL + model + key. Or run the Go brain (below).

First-open warnings are expected (unsigned builds):
Android — allow unknown sources; Windows SmartScreen — More info →
Run anyway; macOS — right-click → Open.

## Modes

| Mode | Behaviour |
| --- | --- |
| **Dry-run** (default) | Plans and shows every step. Clicks nothing, sends nothing. |
| **Guide** | Explains and points in the companion preview. Never acts. |
| **Background** | Acts through the executor after consent; risky steps still confirm. |
| **Drive** | Acts step by step in front of you, Stop always available. |

## Features in v1.3.1

- **Bundled zepa 2.15.0 on Windows, Linux and macOS (v1.3.0)** —
  zepa v2.15.0 ships a macOS ARM64 binary, so the macOS package
  now bundles the pinned binary + `policy-decision.zp` under
  `Contents/Resources/zepa` beside the brain, like Windows/Linux
  already did (pin raised 2.14.0 → 2.15.0 everywhere). Every
  bundle is SHA-256 verified against its release `.sha256` file
  in the release workflow before use, and the bundled pair is
  smoke-tested (version + confirm/refuse verdicts) on each OS.
  The brain auto-detects the pair (source `bundled`), explicit
  `MM_FREEFALL_ZEPA_BIN`/`MM_FREEFALL_ZEPA_PACK` still win
  (source `env`), `MM_FREEFALL_ZEPA=off` still disables it, and
  the bridge stays escalate-only — no new acting power. Intel
  Macs have no bundled pair (the upstream macOS asset is ARM64)
  and run the built-in gate alone unless the env pair is set.

## Features in v1.2.0

- **Overlay + schedule policy, routine import (v1.2.0)** — the
  overlay is **opt-in display/control only** and needs the OS
  overlay permission: denied or unknown means no floating window
  (in-app companion only), never a guessed grant. Showing, hiding
  or timing out the overlay is **not consent** and never confirms
  a risky step — no answer is never yes. A **schedule is a
  reminder only, never a trigger**: at its time it may only prompt
  you, a missed or ignored prompt does nothing and never catches
  up, and creating a schedule is not consent. Running still needs
  your explicit confirmation now, a fresh mode, and the safety
  gate on every step, with risky steps asking again. The Go brain
  serves the same policy read-only at
  `GET /v1/policy/overlay-schedule` (it stores no schedule and
  draws no overlay) and gains **`POST /v1/routines/import`**: a
  version-1 export is re-validated and re-gated routine by
  routine — exported ids, risks, counts and `needs_confirmation`
  are ignored and recomputed — and one secret/refused step,
  duplicate name or over-cap import stores **nothing** (atomic).
  Importing runs and schedules nothing. Same decisions in Rust
  (`overlay_schedule`, `overlay-schedule-demo`; `routine`
  import) and Zepa (`zepa/overlay-schedule.zp` +
  `zepa/routines.zp`, 15 packs now).

## Features in v1.1.0

- **Routines (v1.1.0)** — named, saved command sequences you can
  run again with one tap. In the app a routine is instant/Demo
  command lines (never a provider, never a screen sent), kept in
  OS secure storage with plain-text import/export. The Go brain
  mirrors the same validation/safety as a local API
  (`POST/GET/DELETE /v1/routines`, `POST /v1/routines/validate`
  judges without saving, `GET /v1/routines/export?format=json|text`):
  explicit-save only, **brain memory only** (gone when the brain
  stops; at most 20 routines of at most 20 steps, name ≤60 chars,
  step text ≤200 — the app caps — a full book refuses instead of
  evicting one silently, duplicate names conflict). Every step is
  validated and classified by the safety gate at save time:
  secret-shaped values and refused steps refuse the whole save
  (secrets are rejected, never stored or redacted-and-kept), risky
  steps (send/delete/pay/submit, screenshot) mark the routine
  `needs_confirmation`. **Saving is not consent and never
  schedules anything** — running a routine re-enters the normal
  run/execute path with a fresh mode and confirmation, gate first,
  every time. Export is data only and contains typed step text, so
  share it carefully. Same rules in Rust (`routine`,
  `routine-demo`) and Zepa (`zepa/routines.zp`).

- **Android voice error-5 root fix (v1.0.1)** — the recognizer
  intent now sends only the standard extras (language model,
  language, partials, max results); the old calling-package /
  language-preference extras are rejected with ERROR_CLIENT (5)
  by some Xiaomi/Google speech services in English and Burmese
  alike. If error 5 / recognizer-busy still returns after one
  fresh-recognizer retry — or no recognition service exists —
  the **system voice dialog** (`ACTION_RECOGNIZE_SPEECH`) opens
  automatically with the same locale and its transcript fills
  the ask field through the same channel (cancel / no dialog
  app are plain EN/MM messages, never a bare code). Copyable
  diagnostics now include the recognizer component, the system
  dialog component, and the microphone permission state.


- **v1.0 diagnostics + consistency audit (v1.0.0)** — the Go
  brain's `doctor` (and `GET /v1/doctor`) now ends with a
  **v1.0 checklist**: one plain verdict per surface — version,
  planner, listen address, executor, screen capture, whisper,
  Zepa bridge, safety gate, history, update check — as
  `ready` / `action_needed` / `optional` / `not_available`, so
  "what is missing" is a list, not a guess. The same ids and
  statuses are mirrored in Rust (`diagnostics` module,
  `diagnostics-demo`) and Zepa (`zepa/diagnostics.zp`). The audit also fixed stale platform limits: the Rust
  core and Zepa platform matrix now match the app — Linux
  screen/execution via the brain (scrot/xdotool) and
  Windows/Linux voice recorded locally and transcribed by
  whisper through the brain. No new acting power in v1.0: the
  gate, modes and consent rules are unchanged.

- **Demo live + Android voice fix (v0.9.1)** — Demo is preselected
  on first open with a prominent **See it work** button and a plain
  "no API key needed" note (EN/MM). Demo now runs a **live session
  fully offline**: instant commands first, then the scripted Demo
  planner, typed or voice turns, clearly labelled Demo (offline);
  an attached screen is preview-only and never sent. If voice
  fails mid-session the turn falls back to typing instead of
  ending the session. Android voice: the SpeechRecognizer is
  destroyed/recreated per session with a settle delay, microphone
  permission and recognizer availability are checked before start,
  ERROR_CLIENT (5) is retried once, and failures name the cause
  (microphone permission / recognizer busy / no Burmese voice) in
  EN/MM instead of showing just a code. A Burmese device locale
  starts the UI in Burmese.

- **Zepa primary by default + smaller Android (v0.9)** — Windows
  and Linux desktop packages bundle pinned **zepa 2.14.0**
  (SHA-256 verified in the release workflow) plus
  `zepa/policy-decision.zp` beside the Go brain, and the brain
  auto-detects that pair: the escalate-only policy bridge is on
  by default (source `bundled`), explicit
  `MM_FREEFALL_ZEPA_BIN`/`MM_FREEFALL_ZEPA_PACK` paths win
  (source `env`), and `MM_FREEFALL_ZEPA=off` disables it
  (source `off`). `doctor`, `GET /health` and the app's brain
  status card all show the bridge status + source. (At v0.9
  macOS shipped no bundled zepa — zepa 2.14.0 had no macOS
  binary; since v1.3.0 pinned zepa 2.15.0 is bundled on
  Windows/Linux/macOS, see above.) Android now ships **split-per-ABI APKs**
  (`arm64-v8a` / `armeabi-v7a` / `x86_64`) instead of one
  universal APK, so each download is smaller. Same rules in Rust
  (`bundled`, `bundled-demo`) and Zepa (`bundled-zepa.zp`).
  Phone mode picker fixed at 390px: segment icons drop on narrow
  screens so "Background" stays on one line.

- **Instant commands, no model** — scroll, next tab, zoom, press keys,
  click, type, open app, again, a little more/less, back/home/recents,
  in English **and Burmese** (အောက်ဆင်း, အပေါ်တက်, နောက်ပြန်,
  ဖွင့် Chrome, ထပ်လုပ်…). Same grammar in Dart, Go, Rust and Zepa.
- **Offline Demo planner** — a request becomes a visible step plan,
  clearly labelled Demo. No key, no network.
- **Any model** — OpenAI-compatible endpoint (OpenAI, OpenRouter,
  LM Studio, vLLM…) or local **Ollama**. The planner writes one
  command per line; unknown lines are reported, never guessed.
- **Safety gate always** — send / delete / pay / submit pause for your
  confirmation; **password entry is always refused**; out-of-bounds
  clicks are refused. Implemented and tested in Dart, Go and Rust.
- **Desktop executor (Go brain)** — macOS via System Events
  (Accessibility permission), Windows via user32 + SendKeys.
  Localhost only, keys from environment variables only, logs contain
  no request text and no keys.
- **Android executor** — in-app AccessibilityService (tap, swipe,
  scroll, back/home/recents, click by name + type since v0.5.0;
  password fields refused). Named-target finding reads visible
  labels on-device only (`canRetrieveWindowContent=true` since
  v0.5.0); screen content is never sent anywhere by the service.
- **Step log** — every step with timestamp and status:
  planned / confirmed / executed / refused / failed.
- **Burmese + English UI**, light/dark follows system, responsive
  phone and desktop layouts, Material icons (no emoji icons).
- **Voice input (v0.2)** — push-to-talk on Android (SpeechRecognizer)
  and macOS (SFSpeechRecognizer), Burmese my-MM + English, partials
  live, final text fills the field for your review (never auto-runs).
  Windows: typing fallback stated plainly; the Go brain also offers a
  whisper-local transcribe endpoint (loopback only).
- **Screen attach (v0.2)** — one-shot capture with consent + thumbnail
  preview (Android MediaProjection; desktop via Go brain). Sent to a
  vision model only when you attached it AND the send-screen toggle
  is ON (default OFF). Demo/instant never capture or send.
- **Secure key storage (v0.2)** — provider settings + API key in OS
  secure storage, clear-key button, memory fallback with a note.
- **Screenshot command** — `screenshot` / `screenshot ရိုက်ပါ` always
  asks for confirmation first (safety gate, all surfaces).
- **Live mode (v0.3, Demo live v0.9.1)** — opt-in turn-based voice +
  screen session, consent first, frame change-gate, Esc-twice stop,
  touch pause. Demo live is fully offline (no API key).
- **Decision wiring (v0.3)** — heuristic for-me/done/risky/stale
  before each acting step; optional structured model decision;
  the safety gate always wins.
- **Per-app notes (v0.3)** — your notes guide the planner for an app;
  they can never disable confirmations.
- **Replay + bench (v0.3)** — per-step plan/decide/execute timing
  table with copy export.
- **History + more packs + Zepa bridge (v0.8)** — opt-in history in the Go brain (`save_history: true` on plan/execute, or `POST/GET/DELETE /v1/history`): off by default, memory only, secret-shaped values redacted before storage, last 20 entries, policy served with the list. Three new seed packs (`developer-tools`, `study-focus`, `accessibility-basics`; six packs, 163 entries, SHA-256 index). Brain-Zepa bridge (opt-in env in v0.8; bundled by default on Windows/Linux since v0.9, see above): the built-in gate always runs first and a trusted `policy-decision.zp` can only escalate it (confirm/refuse), never weaken it — 2s timeout, scrubbed env, fallback to the built-in gate on any error; `doctor` reports its status. Same history rules in Rust (`history`, `history-demo`) and Zepa (`history-packs.zp`).
- **Update check + voice wav validation (v0.7)** — `mm-freefall-brain update-check` asks GitHub for the latest release, compares versions (semver, prereleases never offered) and names your platform's asset; it **downloads and installs nothing** (verify against `SHA256SUMS` yourself). `/v1/transcribe` validates the WAV header before forwarding and reports sample rate/channels/duration (16 kHz mono 16-bit PCM ideal, 8–48 kHz accepted with warnings); `doctor` says plainly whether whisper is listening, not running, or misconfigured. Same rules in Rust (`update`/`voice`, `update-demo`/`voice-demo`) and Zepa (`update-voice.zp`).
- **Continuous screen + private mode (v0.6)** — change-gated frames in Live, per-app exclusion, coordinate rescaling.
- **Linux execution + Android named target + TTS (v0.5)** — xdotool/scrot via brain, click by name + type on Android (password refused), speak results optional.
- **Linux + iOS guide-only (v0.4)** — iOS guide-only; Linux now executes via brain (v0.5),
  iOS cannot control other apps, so Guide/Dry-run only, stated plainly.
- **Pack registry (v0.4)** — community instant/app-note packs with
  SHA-256 index, validate CLI, custom pack import (risky rejected).
- **MCP server (v0.3)** — `mm-freefall-brain mcp`: other agents plan,
  decide, execute and capture through the same single safety gate.

## Honest limits (v1.3.1)

- Voice: Android + macOS native recognizers (Burmese availability
  depends on the device/OS speech service); Windows/Linux record
  the microphone locally and transcribe with whisper through the
  brain (no partials; brain + whisper must be running), or type.
- Screen attach is one-shot; continuous change-gated frames run
  inside Live sessions (v0.6). Vision coordinates are rescaled
  frame→display when dimensions are known, never guessed.
- Update check is check-only (no auto-download/install, no signed
  auto-update yet); builds are unsigned; macOS/Windows executors are CI-built and
  cross-compiled, real-machine verification is in progress.
- Android named-target finding and typing shipped in v0.5.0;
  real-device verification is still owed.
- App routines persist in OS secure storage; the brain's routine
  book is memory-only and gone when the brain restarts (export it
  first, then `POST /v1/routines/import` re-validates every step
  before storing anything). A schedule is a reminder only — there
  is no trigger/auto-run anywhere — and the overlay needs its OS
  permission; denied/unknown means in-app companion only.
- Bundled zepa 2.15.0 ships on Windows/Linux only (macOS asset pending; macOS
  ARM64 asset pending; Macs get no bundled pair and run the
  built-in gate alone by default, env pair opt-in still works). The bridge's substring matching
  can add false-positive confirmations; it can never weaken the
  built-in gate, and `MM_FREEFALL_ZEPA=off` turns it off.

Full roadmap: [docs/ROADMAP.md](docs/ROADMAP.md) · detailed plan:
[docs/PLAN.md](docs/PLAN.md).

## Go brain

```bash
cd brain/go
go run ./cmd/mm-freefall-brain doctor     # what is missing, in plain words
go run ./cmd/mm-freefall-brain update-check  # latest release? (downloads nothing)
go run ./cmd/mm-freefall-brain demo --text "အောက်ဆင်း"
go run ./cmd/mm-freefall-brain serve      # 127.0.0.1:8765
```

Endpoints: `GET /health`, `GET /v1/doctor`, `POST /v1/plan`
(optional vision image), `POST /v1/decide`, `POST /v1/execute`,
`POST /v1/screen` (consent required), `POST /v1/transcribe`
(whisper-local, loopback only), `GET /v1/bench`, `GET /v1/packs`,
`POST/GET/DELETE /v1/history` (opt-in, redacted, memory only),
`POST/GET/DELETE /v1/routines` + `POST /v1/routines/validate` +
`GET /v1/routines/export` + `POST /v1/routines/import`
(explicit-save, memory only, gated at save/import time, never
auto-run), `GET /v1/policy/overlay-schedule` (read-only policy;
overlay display-only, schedule reminder-only). Keys:
`MM_FREEFALL_API_KEY` / `OPENAI_API_KEY` / `OPENROUTER_API_KEY`
(environment only, never logged or returned). Details:
[brain/go/README.md](brain/go/README.md).

## Rust core

```bash
cd core/rust
cargo test
cargo run -- demo "scroll down"
cargo run -- doctor
cargo run -- update-demo   # semver + asset pick, synthetic (no network)
cargo run -- voice-demo    # WAV validation, synthetic (no recording)
cargo run -- history-demo  # opt-in history ring + redaction, synthetic
cargo run -- bundled-demo  # bundled-Zepa source + split-APK assets, synthetic
cargo run -- diagnostics-demo  # v1.0 doctor checklist, synthetic
cargo run -- routine-demo      # routines validate/save/import/export, synthetic (nothing runs)
cargo run -- overlay-schedule-demo  # overlay + schedule policy, synthetic (nothing runs)
```

The core never clicks anything — it is the shared, tested rules:
protocol, grammar, gate, decider, timing. Details:
[core/rust/README.md](core/rust/README.md).

## Zepa packs

```bash
zepa run zepa/instant-commands.zp
zepa run zepa/safety-policy.zp
zepa run zepa/app-notes.example.zp
zepa run zepa/update-voice.zp
zepa run zepa/history-packs.zp
zepa run zepa/policy-decision.zp   # bridge probe pack (native zepa)
zepa run zepa/bundled-zepa.zp      # bundled source + split-APK rules
zepa run zepa/diagnostics.zp       # v1.0 doctor checklist rules
zepa run zepa/routines.zp          # routine save/run/import/export rules
zepa run zepa/overlay-schedule.zp  # overlay + schedule policy rules
```

Readable, editable `.zp` rule packs mirroring the enforced rules.
Details: [zepa/README.md](zepa/README.md).

## Build from source

Needs Flutter 3.35.7, Go 1.22, Rust stable.

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release --split-per-abi  # Android split APKs
flutter build windows --release    # Windows (on Windows)
flutter build macos --release      # macOS (on macOS)
```

CI builds and tests everything on every push (including the
Android split-APK build); the release workflow publishes Android
split APKs + Windows + macOS + Linux (Windows/Linux with bundled
zepa beside the brain) + brain/core binaries + `SHA256SUMS`
together.

## Privacy in one line

Demo, instant commands and Dry-run send **nothing** anywhere. With a
hosted model, your request text goes to the provider **you** chose,
and the app says so before the first send. Full table:
[docs/PRIVACY.md](docs/PRIVACY.md).

## License

MIT — see [LICENSE](LICENSE). Inspired by
[Freefall](https://github.com/walidboulanouar/freefall) (MIT);
original implementation, no code copied. See [NOTICE.md](NOTICE.md).
