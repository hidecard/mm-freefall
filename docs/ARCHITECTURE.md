# Architecture

```
            ┌────────────────────────────────────────────┐
  Talk /    │  Flutter app (Android · Windows · macOS · Linux · iOS guide) │
  type  ───▶│  modes · ask · step log · companion        │
            │  instant commands · demo planner · gate    │
            └───────┬───────────────────────┬────────────┘
                    │ plan (optional)       │ execute (Drive/Background)
                    ▼                       ▼
            ┌────────────────────────────────────────────┐
            │  Go brain (127.0.0.1:8765, local only)     │
            │  provider gateway · planner · decider      │
            │  safety gate · desktop executor            │
            └───────┬────────────────────────────────────┘
                    │ macOS: System Events (Accessibility)
                    │ Windows: user32 + SendKeys
                    ▼
                 Your computer

  Android execution stays in-app: Kotlin AccessibilityService
  (click / swipe / back / home / recents), user-enabled in Settings.

  Rust core = the shared rules, pure and tested:
  protocol · grammar (EN+MM) · safety gate · decider · timing ·
  history policy · v1.0 diagnostics checklist · routine rules
  (Phase 11) · overlay/schedule policy (Phase 12). Zepa packs = the
  same rules as editable .zp
  files; the brain-Zepa bridge (pinned zepa 2.15.0 bundled
  beside the brain by default in Windows/Linux/macOS packages
  since v1.3.0 — macOS under Contents/Resources/zepa — explicit
  env pair wins, MM_FREEFALL_ZEPA=off disables) runs one
  trusted policy pack as an escalate-only
  second opinion after the built-in gate, never instead of it.
```

## The one-command-per-line protocol

The planner (demo or model) writes one command per line. Each line is
parsed, gated, then shown or executed. Unknown lines are reported, never
guessed.

```
open Calculator
click 640 360
type hello world
press cmd+t
press enter
scroll down
scroll up 3
drag 100 200 400 200
wait 500
say Done — Calculator is open.
```

The Rust core (`core/rust`) is the reference implementation of this
protocol; Dart and Go mirror it and are tested against the same cases.

## Request flow

1. **Instant first.** If the request matches the instant grammar
   ("scroll down", "အောက်ဆင်း", "press cmd+t", "open Safari", "again"),
   it becomes actions immediately — no model, no key, no network.
2. **Demo or model.** Otherwise the Demo planner (offline) or the chosen
   provider plans steps. The Go brain exposes the same flow at
   `POST /v1/plan`; the app can also call an OpenAI-compatible endpoint
   directly.
3. **Gate every action.** Risky actions (send/delete/pay/submit) pause
   for confirmation. Password entry is refused. Out-of-bounds clicks
   are refused.
4. **Mode decides execution.** Dry-run/Guide: show only.
   Background/Drive: execute via Go brain (desktop) or the Android
   AccessibilityService, step by step, Stop always available.
5. **Routines re-enter at the gate.** A routine (Phase 11) is a
   named command sequence saved explicitly — in the app as
   instant/Demo lines in OS secure storage, in the brain as a
   memory-only book (`/v1/routines`) — validated + gate-classified
   at save time, secrets rejected, risky steps marked
   `needs_confirmation`. Import (Phase 12,
   `POST /v1/routines/import`) re-validates/re-gates every routine
   atomically; exported risks/marks are recomputed, never trusted.
   Saving/importing is not consent. The overlay (Phase 12) is
   opt-in display/control only (denied/unknown OS permission =
   in-app companion only; visibility/timeout never confirms) and
   a schedule is a reminder only, never a trigger or auto-run —
   at its time it may only prompt, and a missed prompt never
   catches up. Running one is a fresh run/execute request, so
   steps 3–4 decide again every run. The brain serves this policy
   read-only at `GET /v1/policy/overlay-schedule`.
6. **Log everything locally.** Each step records planned / confirmed /
   executed / refused / failed with a timestamp. The Rust timing log
   splits a run into observation, transport, inference, dispatch,
   app-response and feedback clocks.

## Provider gateway (Go)

- `demo` — offline scripted planner, no key, no network.
- `openai-compatible` — any `/chat/completions` endpoint
  (OpenAI, OpenRouter, LM Studio, vLLM, …). Base URL + model configurable.
- `ollama` — local Ollama via its OpenAI-compatible endpoint
  (`http://127.0.0.1:11434/v1` by default).

Keys come from environment variables only
(`MM_FREEFALL_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY`),
are never logged, never returned by any endpoint, and never written
to disk by the brain. The server binds `127.0.0.1` by default.

## Why four languages?

- **Flutter** — one polished UI for Android, Windows, macOS and
  Linux, plus an iOS Guide/Dry-run-only build.
- **Go** — a single static binary brain: server, CLI and OS executor
  with only the standard library.
- **Rust** — the safety-critical rules as a pure, std-only, test-heavy
  core that cannot click anything by itself.
- **Zepa** — the rules a human edits (instant commands, safety policy,
  app notes) in Smith's own language, readable without a compiler.
