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

Phase 2 adds eyes and ears, both local and explicit: a one-shot,
consent-gated screenshot (`POST /v1/screen`), vision planning when a
screenshot is attached to `POST /v1/plan`, and transcription through
a whisper server on this same machine only (`POST /v1/transcribe`).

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
| `MM_FREEFALL_WHISPER_URL` | Local whisper endpoint for `/v1/transcribe` (default `http://127.0.0.1:8178/v1/audio/transcriptions`); must be literal loopback or transcription is refused |

Keys are read from the environment only. There is no flag for a key, so
one cannot land in shell history or a process list. Keys are never
logged and never appear in any response; `doctor` reports only which
variable names are present.

## HTTP API

JSON only, binds to localhost by default. Request bodies are capped
at 64 KB, except `/v1/plan` (8 MB, for an attached screenshot) and
`/v1/transcribe` (16 MB, for base64 audio); the decoded media is
capped again (5 MB image, 10 MB audio). Request logs contain method,
path, and status only — never request text, image data, or audio.

### `GET /health`

```json
{"ok": true, "service": "mm-freefall-brain", "version": "0.2.0"}
```

### `GET /v1/doctor`

Configuration, provider, model, whether a key is present (names only),
executor platform, per-OS permission hints, screen-capture
availability with its permission hint, and whether a local whisper
server is listening (dial only — no audio is sent). Doctor never
captures the screen.

### `POST /v1/plan`

```json
{"text": "scroll down", "mode": "dry-run", "provider": "demo", "screen": "optional screen description", "screen_png_base64": "optional screenshot for vision planning"}
```

With `screen_png_base64` (a PNG, normally from `POST /v1/screen`)
and a model provider (`openai-compatible` or `ollama` with a vision
model), the screenshot is attached to the planner request as an
`image_url` data-URI content part, with its pixel size stated so
`CLICK`/`DRAG` coordinates are positions inside that image. The plan
notes say the image was sent to that provider. Instant commands and
the demo planner ignore the image and say so in the notes. Note the
coordinate limit: coordinates are in the (downscaled, max 1280 wide)
image's space, not yet rescaled to the real display.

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

### `POST /v1/screen`

One screenshot, only when explicitly asked, only with consent:

```json
{"mode": "dry-run", "consent": true}
```

`consent: true` is required for **every** capture, in every mode
(dry-run included — the image is for planning); without it the brain
refuses and captures nothing. Returns
`{png_base64, width, height, format: "png", captured_at}`. Captures
wider than 1280 px are downscaled (aspect kept) before returning.
macOS uses `/usr/sbin/screencapture`; the terminal or app running
the brain needs **Screen Recording permission** (System Settings →
Privacy & Security → Screen Recording) or the error says so.
Windows captures the **primary screen only** via a fixed PowerShell
script; under display scaling the size is the logical size Windows
reports. Linux/other platforms return an honest `501` unsupported
error. The PNG passes through a temp file that is deleted
immediately; screenshots are never stored or logged.

### `POST /v1/transcribe`

Speech-to-text through a whisper server **on this machine only**:

```json
{"audio_base64": "<wav bytes, base64>", "format": "wav", "language": "my"}
```

`language` is `my`, `en`, or `auto` (default); audio is capped at
10 MB. The brain forwards the audio as multipart form data to
`MM_FREEFALL_WHISPER_URL` (default
`http://127.0.0.1:8178/v1/audio/transcriptions`) and returns
`{text, language}`. The URL must be literal loopback
(`127.0.0.1`/`::1`/`localhost`, plain http, no credentials) or the
request is refused; redirects are refused, no proxy is used, and no
API key is sent. Audio is never sent to a hosted service. If no
local whisper server is running, the error explains how to start
one, for example whisper.cpp:

```sh
./build/bin/whisper-server -m models/ggml-base.bin --host 127.0.0.1 --port 8178
```

(Use a model with Myanmar support and 16 kHz mono wav for best
results.)

## Safety rules

- **Passwords, PINs, and one-time codes are never typed** — refused in
  every mode, even when confirmed. The person types secrets themselves.
- **Send, delete, pay, and submit steps are high risk** and need
  `confirmed_risky: true` in `background`/`drive` mode.
- **`dry-run` and `guide` never execute anything.** `dry-run` records;
  `guide` shows steps for the person to do themselves.
- Unknown modes, unknown action kinds, oversized bodies, and plans over
  20 actions are rejected.
- **The screen is captured only on an explicit, consented request**
  (`POST /v1/screen` with `"consent": true`, every time). Screenshots
  are downscaled, returned to the localhost client, and never stored
  or logged. A screenshot attached to `/v1/plan` goes only to the
  planner provider the person chose (hosted model, or local Ollama).
- **Audio never leaves this machine.** `/v1/transcribe` forwards only
  to a literal-loopback whisper server, refuses redirects and
  proxies, and sends no API key.
- User text never becomes shell or script syntax: macOS typing goes
  through an escaped AppleScript string, Windows values travel through
  environment variables into one fixed PowerShell script, and app names
  must match a plain allowlist shape.

## Platform executor status (honest)

| Platform | Status |
| --- | --- |
| macOS | Implemented via `osascript`: CoreGraphics click/drag, System Events typing/keys, page-key scroll approximation, `open -a` for apps. The terminal or app running the brain needs **Accessibility permission** (System Settings → Privacy & Security → Accessibility) or input is silently dropped. Not yet verified on a real Mac. |
| Windows | Implemented via one fixed PowerShell script: `user32` cursor/click/wheel, `SendKeys` typing/keys, `Start-Process` for apps. Cannot control windows running as Administrator unless the brain also runs as Administrator. `SendKeys` is unreliable for Myanmar and some other non-Latin text. The Windows key cannot be sent. Not yet verified on a real Windows machine. |
| Linux | No real executor or screen capturer yet. `dry-run`/`guide` work fully; `background`/`drive` and `/v1/screen` return honest unsupported errors. Transcription and vision planning work (they only talk to local/provider endpoints). |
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
OpenAI-compatible client against a fake server, the decider, the
HTTP handlers, screen consent refusal and downscale math (fake
capturer), whisper loopback validation / fake whisper server / size
cap / unreachable and redirect refusal, and the vision payload shape
(image part sent, key never in the body, instant/demo ignore noted).
macOS/Windows capture itself is compile-verified only, not yet
verified on real machines.
