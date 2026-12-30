# Mm Freefall Brain (Go)

The local brain of Mm Freefall. It turns one voice or text request into a
short list of plain actions, checks every step through a safety gate, and —
only when a request explicitly asks for `background` or `drive` mode —
carries the steps out on macOS or Windows.

This is an original implementation written for Mm Freefall. It is
standard-library-only Go: no external dependencies, nothing to download
beyond the Go toolchain itself.

## How a request flows

1. **Instant commands** are matched first, with no model at all:
   `scroll down/up`, `next tab`, `zoom in/out`, `press <keys>`, `click`,
   `type <text>`, `open <app>`, `again`, `back`, `home`, plus everyday
   Burmese phrases such as `အောက်ဆင်း` (scroll down), `အပေါ်တက်`
   (scroll up), `နှိပ်` (click), `ဖွင့် <app>` (open), `ရိုက်ထည့် <text>`
   (type), `နောက်တစ်ခါ` (again).
2. Anything else goes to the **planner**. The planner model writes one
   plain command per line (`CLICK x y`, `TYPE ...`, `PRESS ctrl+t`,
   `SCROLL down`, `DRAG x1 y1 x2 y2`, `OPEN App`, `WAIT ms`, `SAY ...`);
   unknown lines are ignored and noted, never guessed at.
3. The **decider** answers small bounded questions offline
   (`for_me`, `done`, `risky`, `stale`) so the app never waits on a
   model for a yes/no.
4. The **safety gate** judges every action before an executor sees it.
5. The **executor** runs approved steps, or honestly reports that the
   platform has no executor yet.

## Build and run

Requires Go 1.22 or newer.

```sh
cd brain/go
go build -o mm-freefall-brain ./cmd/mm-freefall-brain

# Offline dry-run plan, no model, no network, nothing executed:
./mm-freefall-brain demo --text "scroll down"
./mm-freefall-brain demo --text "search for Myanmar weather"

# Plain-words configuration and permission check:
./mm-freefall-brain doctor

# Run the localhost API (demo planner by default):
./mm-freefall-brain serve

# Local model through Ollama (no key needed):
./mm-freefall-brain serve --provider ollama --model llama3.1

# Hosted model (key from the environment only, never a flag):
OPENAI_API_KEY=... ./mm-freefall-brain serve --provider openai-compatible
OPENROUTER_API_KEY=... ./mm-freefall-brain serve --provider openai-compatible --model <model>
```

Flags: `--addr` (default `127.0.0.1:8765`), `--provider`
(`demo` | `openai-compatible` | `ollama`), `--model`, `--base-url`,
`--text` (demo). Subcommands: `serve` (default), `doctor`, `demo`,
`version`.

Ollama is reached through its OpenAI-compatible endpoint at
`http://127.0.0.1:11434/v1` by default. The same client serves OpenAI
and OpenRouter; only the base URL, model, and key differ. If only
`OPENROUTER_API_KEY` is set, the base URL defaults to OpenRouter.

## Environment variables

| Variable | Purpose |
| --- | --- |
| `MM_FREEFALL_API_KEY` | Planner key (checked first) |
| `OPENAI_API_KEY` | Planner key |
| `OPENROUTER_API_KEY` | Planner key; also selects the OpenRouter base URL |

Keys are read from the environment only. There is no flag for a key, so
one cannot land in shell history or a process list. Keys are never
logged and never appear in any response; `doctor` reports only which
variable names are present.

## HTTP API

JSON only, request bodies capped at 64 KB, binds to localhost by
default. Request logs contain method, path, and status only — never
request text.

### `GET /health`

```json
{"ok": true, "service": "mm-freefall-brain", "version": "0.1.0"}
```

### `GET /v1/doctor`

Configuration, provider, model, whether a key is present (names only),
executor platform, and per-OS permission hints.

### `POST /v1/plan`

```json
{"text": "scroll down", "mode": "dry-run", "provider": "demo", "screen": "optional screen description"}
```

Returns `{actions, source, notes, mode}` where `source` is `instant`,
`demo`, or `model`. Each action has a `kind`
(`click|type|press|scroll|drag|open_app|wait|say`), its fields
(`x`, `y`, `x2`, `y2`, `text`, `keys`, `app`, `ms`), and its gated
`risk` (`low|medium|high|blocked`). Coordinates `-1,-1` mean "where
the pointer already is". `mode` defaults to `dry-run`; `provider` may
override the server default per request.

### `POST /v1/decide`

```json
{"question": "for_me", "text": "Freefall, open Chrome"}
{"question": "risky", "action": {"kind": "click", "text": "Pay now"}}
{"question": "stale", "age_ms": 9000}
```

Returns `{question, answer, confidence, reason}`.

### `POST /v1/execute`

```json
{
  "mode": "drive",
  "confirmed_risky": false,
  "text": "the original request, when known",
  "actions": [{"kind": "scroll", "text": "down"}]
}
```

Returns per-action `results` with `status` one of `executed`,
`dry-run`, `guide`, `needs_confirmation`, `refused`, `skipped`,
`error`, plus the action's `risk` and a plain-words `detail`. The plan
stops at the first refused, unconfirmed, or failed step; the rest are
`skipped`. To run a high-risk step, resend with
`"confirmed_risky": true` after the user agrees.

## Safety rules

- **Passwords, PINs, and one-time codes are never typed** — refused in
  every mode, even when confirmed. The person types secrets themselves.
- **Send, delete, pay, and submit steps are high risk** and need
  `confirmed_risky: true` in `background`/`drive` mode.
- **`dry-run` and `guide` never execute anything.** `dry-run` records;
  `guide` shows steps for the person to do themselves.
- Unknown modes, unknown action kinds, oversized bodies, and plans over
  20 actions are rejected.
- User text never becomes shell or script syntax: macOS typing goes
  through an escaped AppleScript string, Windows values travel through
  environment variables into one fixed PowerShell script, and app names
  must match a plain allowlist shape.

## Platform executor status (honest)

| Platform | Status |
| --- | --- |
| macOS | Implemented via `osascript`: CoreGraphics click/drag, System Events typing/keys, page-key scroll approximation, `open -a` for apps. The terminal or app running the brain needs **Accessibility permission** (System Settings → Privacy & Security → Accessibility) or input is silently dropped. Not yet verified on a real Mac. |
| Windows | Implemented via one fixed PowerShell script: `user32` cursor/click/wheel, `SendKeys` typing/keys, `Start-Process` for apps. Cannot control windows running as Administrator unless the brain also runs as Administrator. `SendKeys` is unreliable for Myanmar and some other non-Latin text. The Windows key cannot be sent. Not yet verified on a real Windows machine. |
| Linux | No real executor yet. `dry-run`/`guide` work fully; `background`/`drive` return an honest unsupported error. |
| Android | The brain does not touch the phone screen. The Mm Freefall app uses its in-app **AccessibilityService** on-device instead. |

## Tests

```sh
go vet ./...
go test ./...
GOOS=windows go build ./...
GOOS=darwin go build ./...
```

Tests cover instant commands (English + Burmese), the safety gate
(password refusal, confirmation, dry-run), the command-line parser,
the AppleScript/SendKeys escapers, the demo planner, the
OpenAI-compatible client against a fake server, the decider, and the
HTTP handlers.
