# Mm Freefall — Roadmap

Public summary of what has shipped and what is next. The detailed,
checkbox-level plan is [PLAN.md](PLAN.md); this page is the short
version for users and contributors. No dates are promised — a phase
ships when it is built, tested, and its limits are written down.

Current version: **v1.3.1**. Builds are unsigned; real-machine
verification of the desktop executors is still in progress.

## Principles (they do not change between phases)

- **Dry-run first.** Nothing clicks or sends until you choose an acting
  mode and consent.
- **Safety gate always.** Send/delete/pay/submit confirm; passwords are
  never typed; no model, note, or pack can disable confirmations.
- **Any model, or no model.** Instant commands and the offline Demo
  planner work with no key and no network.
- **English + Burmese, plain words.** Permissions, privacy, and failures
  explained in both languages.
- **Honest status.** Planned work is labelled planned. A listing or a
  plan is not a working feature.

## Shipped

| Version | Phase | What landed |
| --- | --- | --- |
| v0.1.0 | Foundation | Flutter app (Android/Windows/macOS), four modes, instant commands EN+MM with no model, offline Demo planner, OpenAI-compatible planner, safety gate in Dart+Go+Rust, Go brain + desktop executor, Android AccessibilityService executor, Rust core CLI, Zepa rule packs, CI + release assets with `SHA256SUMS` |
| v0.2.0 | Voice + screen | Push-to-talk (Android/macOS native recognizers, Burmese my-MM + English, never auto-runs), one-shot screen attach with consent + thumbnail (sent only when attached *and* send-screen is ON), secure key storage, screenshot command behind confirmation, whisper-local transcribe via the brain |
| v0.3.0 | Smarter + safer | Decision wiring (for-me/done/risky/stale, gate always wins), opt-in Live turn-based voice+screen sessions, MCP server in the Go brain behind the same gate, per-app notes (can never disable confirms), replay + bench timing, companion overlay |
| v0.4.0 | Ecosystem | Community pack registry (SHA-256 index, validators in Go+Rust, custom pack import with risky content rejected), Linux build, iOS Guide/Dry-run-only mode with the limit stated in-app |
| v0.5.0 | Deeper execution | Linux executor + screen via the brain (xdotool/scrot, Wayland limits stated), Android named-target click + typing (password fields refused, labels stay on-device), optional speak-results (TTS, default OFF) |
| v0.6.0 | Screen streaming + privacy | Continuous change-gated frames in Live, private mode + per-app exclusion, vision coordinate rescaling, community files |
| v0.7.0 | Update check + voice hardening | Check-only update check (semver, asset named, downloads nothing), WAV validation before whisper with sample-rate reporting, doctor whisper status |
| v0.8.0 | History, packs, Zepa bridge | Opt-in redacted history ring (memory only, last 20), three new seed packs (6 packs / 163 entries), escalate-only brain-Zepa bridge (opt-in env, built-in gate first, 2s timeout, scrubbed env, doctor status) |
| v0.9.0 | Zepa primary + smaller Android | Pinned zepa 2.14.0 bundled beside the brain in Windows/Linux packages and auto-detected (source bundled/env/off in doctor/health/app card; `MM_FREEFALL_ZEPA=off` disables; macOS honestly no bundled zepa), Android split-per-ABI APKs replace the universal APK, phone 390px mode picker fix |
| v1.0.0 | Diagnostics + consistency audit | Brain `doctor` v1.0 checklist (version/planner/listen/executor/screen/whisper/Zepa/gate/history/update as ready/action_needed/optional/not_available) mirrored in Rust (`diagnostics`) and Zepa (`diagnostics.zp`, 13 packs); platform matrix in Rust/Zepa corrected to match the app (Linux screen/execution via brain, Windows/Linux voice via brain whisper); version/links/limits swept across README EN+MM, docs site, plan and release notes. No new acting power — gate, modes and consent unchanged |
| v1.0.1 | Android voice error-5 root fix | Recognizer intent sends standard extras only (calling-package/language-preference extras dropped — rejected with ERROR_CLIENT (5) by some Xiaomi/Google speech services, EN+MM); after one retry, ERROR_CLIENT/RECOGNIZER_BUSY (or no recognition service) automatically opens the system voice dialog (`ACTION_RECOGNIZE_SPEECH`, same locale) and returns its transcript on the same event channel, with plain EN/MM cancel/no-dialog messages; diagnostics export gains recognizer/dialog component + microphone permission state |
| v1.3.0 | Bundled zepa 2.15.0 on all desktop | Pinned zepa raised 2.14.0 → 2.15.0 and bundled on Windows, Linux **and macOS** (upstream v2.15.0 ships a macOS ARM64 asset; pair under `Contents/Resources/zepa` beside the brain, SHA-256 verified against each release `.sha256` and smoke-tested per OS in the release workflow). Brain discovery covers the brain-in-Resources layout; source bundled/env/off, `MM_FREEFALL_ZEPA=off`, and the escalate-only gate are unchanged — no new acting power. Intel Macs have no bundled pair (ARM64 asset) and run the built-in gate alone unless the env pair is set |
| v1.2.0 | Overlay + schedule policy, routine import | Overlay is opt-in display/control only and needs the OS overlay permission (denied/unknown = no floating window, in-app companion only, never a guessed grant); showing/hiding/timing it out is not consent and never confirms a risky step. A schedule is a reminder only, never a trigger — at its time it may only prompt, a missed/ignored prompt does nothing and never catches up, creating one is not consent; running still needs explicit confirmation now, a fresh mode and the gate on every step (risky steps ask again). Go brain serves the policy read-only (`GET /v1/policy/overlay-schedule`, stores no schedule, draws no overlay) and gains `POST /v1/routines/import`: a version-1 export re-validated/re-gated routine by routine (exported ids/risks/counts/`needs_confirmation` ignored and recomputed), atomic refusal (secret/refused step, duplicate name, over-cap or unknown version stores nothing), importing runs/schedules nothing. Mirrored in Rust (`overlay_schedule`, `overlay-schedule-demo`, `routine` import) and Zepa (`overlay-schedule.zp` + `routines.zp`, 15 packs) |
| v1.1.0 | Routines | Named saved command sequences: in the app, instant/Demo lines kept in OS secure storage with plain-text import/export (never a provider, never a screen sent); the Go brain mirrors the same validation/safety as a local API (`POST/GET/DELETE /v1/routines`, `POST /v1/routines/validate`, `GET /v1/routines/export` JSON/text), explicit-save and brain-memory only (gone on restart), at most 20 routines × 20 steps (name ≤60, step ≤200), full book/duplicate name conflict instead of silent eviction/replacement; every step validated + gate-classified at save time (secret-shaped values and refused steps refuse the whole save, risky steps mark `needs_confirmation`); saving is not consent — no auto-run/schedule, running re-enters the run/execute path with fresh mode + confirmation. Mirrored in Rust (`routine`, `routine-demo`) and Zepa (`routines.zp`, 14 packs) |
| v0.9.1 | Demo live + Android voice fix | Demo preselected on first open (prominent See it work, no-API-key note EN/MM) and Demo live sessions fully offline (instant commands + scripted planner, typed/voice turns, screen preview-only, voice failure falls back to typing); Android SpeechRecognizer destroy/recreate per session, permission + availability checks before start, ERROR_CLIENT (5) retried once, plain EN/MM cause messages; Burmese device locale starts in Burmese |

## Next

In rough priority order; order can change when real-device testing
finds something more important.

1. **Real-device verification.** macOS/Windows executors, voice
   recognition, and Android named-target/typing behaviour proven on
   real machines and phones, with failures fixed or limits documented.
   This comes before new surface area.
2. **Signed builds + auto-update.** Owner-gated: Apple Developer ID,
   Windows code signing, and an Android release keystore are needed.
   Until then, first-open OS warnings are expected and downloads are
   verified against `SHA256SUMS`.
3. **Pixel masking for excluded regions.** Private mode and
   per-app exclusion shipped in v0.6.0 (capture is blocked, never
   compared); blanking excluded rectangles inside a sent frame
   is the remaining piece.
4. **Global talk shortcut + menu-bar/tray presence.** Deferred while
   plugin versions lag the pinned Flutter; revisit on a Flutter bump.
   Esc-twice stop and touch-pause already work inside the app.
5. **Native voice partials on Windows/Linux.** Today both record
   locally and transcribe with whisper through the brain (final
   text only). A native recognizer with live partials is wanted;
   Burmese availability will still depend on the OS speech service.
6. **Richer screen understanding.** Screen is one-shot attach plus
   change-gated frames inside turn-based Live sessions today, not
   realtime streaming. Vision coordinates are rescaled
   frame→display when dimensions are known. Realtime streaming is
   a later step, only with the same consent and gate rules.
7. **More community packs.** Six packs seed the registry (browser,
   media, office, developer-tools, study-focus, accessibility-basics). New packs are welcome through the pack submission
   template — data only, low-risk instant actions, EN+MM descriptions.

## Not planned

- Typing passwords or handling secrets for the user — refused by design,
  permanently.
- Any mode, pack, or setting that disables confirmations or consent.
- Controlling other apps on iOS — the platform does not allow it;
  Guide/Dry-run only, stated plainly.
- Accounts, analytics, or tracking. Demo, instant commands, and Dry-run
  send nothing anywhere; with a hosted model, only what you chose to
  send goes to the provider you chose (see [PRIVACY.md](PRIVACY.md)).

## How to influence this

Open a feature request with the real task you tried, submit a pack, or
test a release on your device and report the step log. Bug reports from
real machines move the roadmap more than feature wishes do.
