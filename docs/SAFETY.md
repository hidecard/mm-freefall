# Safety

Mm Freefall can click and type on your device. That power is fenced:

## Defaults that protect you

- **Dry-run is the default mode.** First launch plans and shows; it
  clicks nothing and sends nothing.
- **Consent before acting.** Background and Drive ask once, in plain
  words, before they can execute anything.
- **Stop is always there.** A Stop button while running; Esc on
  desktop, Esc-twice stops a Live session, and touching the
  mouse/keyboard pauses. (A global shortcut outside the app is
  still roadmap.)
- **Localhost brain.** The Go brain binds `127.0.0.1` by default and
  never returns or logs API keys or request text.

## The safety gate (every action, every source)

Instant commands, Demo plans and model plans all pass the same gate,
implemented and tested in Dart, Go and Rust:

| Verdict | When | Result |
| --- | --- | --- |
| **Safe** | Ordinary click/type/press/scroll/open | Runs (in acting modes) |
| **Confirm** | Wording or target suggests send, delete, pay, submit, transfer, purchase | Pauses; you approve or cancel that step |
| **Refuse** | Password entry, out-of-bounds coordinates, secret-looking typed text | Never runs; reason shown in English + Burmese |

Rules that never bend:

- **Passwords are never typed by Mm Freefall.** If a step needs one,
  it stops and you type it yourself.
- **Per-app notes never disable confirmations.**
- **A model cannot widen its own permission.** Mode + gate decide,
  not the planner's wording.
- **Unknown command lines are reported, not guessed.**
- **The Zepa bridge can only escalate (v0.8; bundled by default
  on Windows/Linux since v0.9, macOS since v1.3.0 with pinned
  zepa 2.15.0).** A trusted Zepa policy pack —
  bundled beside the brain, or named by
  `MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK` — gives a
  second opinion after the built-in gate. `MM_FREEFALL_ZEPA=off`
  disables it; on Intel Macs (no bundled ARM64 pair) the
  built-in gate runs alone by default:
  it may raise a step to Confirm or Refuse, never lower a verdict.
  It sees one step's wording only (never typed/screen text or
  secrets), in a scrubbed environment with a 2s timeout, and any
  failure falls back to the built-in gate alone.
- **History is opt-in and redacted (v0.8).** Nothing is saved by
  default; opted-in entries are redacted, memory-only, capped at
  20, and clearable at any time.
- **Routines never widen permission (v1.1; import v1.2).** A
  routine is saved only explicitly (20 routines × 20 steps; app
  routines in OS secure storage as instant/Demo lines, brain
  routines in brain memory only) and is validated +
  gate-classified at save time: secret-shaped values and refused
  steps refuse the whole save, risky steps mark it
  `needs_confirmation`. Import re-validates/re-gates every
  routine atomically (exported risks/marks recomputed, never
  trusted). Saving/importing is not consent, nothing auto-runs,
  and running a routine re-enters the execute path with a fresh
  mode and confirmation.
- **Overlay and schedule never consent (v1.2).** The overlay is
  opt-in display/control only and needs the OS overlay
  permission (denied/unknown = no floating window, in-app
  companion only, never a guessed grant); showing, hiding or
  timing it out confirms nothing. A schedule is a reminder only,
  never a trigger: at its time it may only prompt, a
  missed/ignored prompt does nothing and never catches up, and
  creating one is not consent.

## Permissions are yours to grant

Mm Freefall never grants itself OS permissions. macOS
Accessibility + Screen Recording + Microphone, the Android
AccessibilityService, and Linux tools (xdotool/scrot/recorder)
are turned on or installed by you, and can be turned off or
removed at any time. See [PLATFORMS.md](PLATFORMS.md). Run
`mm-freefall-brain doctor` for the v1.0 checklist of what is
ready, what needs your action, and what is optional.

## Reporting a safety issue

Open a GitHub issue with the step log (remove anything private first).
Do not include API keys, passwords or screen contents.
