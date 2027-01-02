# Mm Freefall Brain (Go)

The local brain of Mm Freefall. It turns one voice or text request into a
short list of plain actions, checks every step through a safety gate, and —
only when a request explicitly asks for `background` or `drive` mode —
carries the steps out on macOS, Windows, or Linux.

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

Phase 13 (1.3.0) bundles **pinned zepa 2.15.0 on Windows,
Linux and macOS** (upstream v2.15.0 ships a macOS ARM64 asset;
macOS pair under `Contents/Resources/zepa` beside the brain,
SHA-256 verified against each release `.sha256` in the release
workflow). Discovery, source precedence and the escalate-only
gate are unchanged; Intel Macs have no bundled pair.

Phase 12 (1.2.0) adds the **overlay + schedule policy** and
**routine import**. The overlay is opt-in display/control only
and needs the OS overlay permission (denied/unknown = in-app
companion only, never a guessed grant); showing, hiding or
timing it out is not consent and never confirms a risky step. A
schedule is a reminder only, never a trigger: at its time it may
only prompt, a missed/ignored prompt does nothing and never
catches up, and creating one is not consent. The brain serves
this read-only at `GET /v1/policy/overlay-schedule` — it stores
no schedule and draws no overlay. `POST /v1/routines/import`
takes a version-1 export and re-validates/re-gates every routine
(exported ids/risks/counts/`needs_confirmation` ignored and
recomputed); one secret/refused step, duplicate name or over-cap
import stores nothing (atomic), and importing runs/schedules
nothing. Same decisions in Rust (`overlay_schedule`, `routine`
import) and Zepa (`overlay-schedule.zp`, `routines.zp`).

Phase 11 (1.1.0) adds **routines**: named saved step sequences
(`POST/GET/DELETE /v1/routines`, `POST /v1/routines/validate`,
`GET /v1/routines/export?format=json|text`). Explicit-save only,
memory only (gone on restart), at most 20 routines × 20 steps;
duplicate names and a full book are `409` conflicts, never silent
replacement/eviction. Every step is validated and gate-classified
at save time (name/description as context, client risk ignored):
secret-shaped values and gate-blocked steps refuse the whole save
(rejected, never redacted-and-kept), high-risk steps mark
`needs_confirmation`. Saving is not consent and no routine
endpoint executes or schedules anything — running one is a fresh
`POST /v1/execute` with mode + `confirmed_risky` decided then.
Export is versioned data only and contains typed step text.
Same rules in Rust (`routine`) and `zepa/routines.zp`.

Phase 10 (1.0.0) adds the **doctor v1.0 checklist**: `doctor`,
`GET /v1/doctor` and the MCP doctor tool end with `v1_checklist` —
version / planner / listen_address / executor / screen_capture /
whisper / zepa_bridge / safety_gate / history / update_check, each
`ready` / `action_needed` / `optional` / `not_available` with a
plain detail. It is derived from the doctor report only: no new
probing, nothing run, nothing captured, no key value ever. A
non-loopback listen address, a hosted planner with no key, a
half-set Zepa bridge, an invalid whisper URL and a missing Linux
xdotool are `action_needed`; no whisper, bridge off, history off
and manual update check are `optional` supported setups. Same ids
and statuses in Rust (`diagnostics`) and `zepa/diagnostics.zp`.
No new acting power in 1.0.0.

Phase 9 (0.9.0) makes **Zepa primary by default in desktop
packages**: Windows/Linux releases bundle pinned zepa (2.14.0
at 0.9.0; 2.15.0 on Windows/Linux/macOS since 1.3.0)
(SHA-256 verified in the release workflow) as `zepa/zepa[.exe]` +
`zepa/policy-decision.zp` beside the brain, and the brain
auto-detects that pair (also flat beside the brain, or under
`../Resources`) — source `bundled`. Explicit
`MM_FREEFALL_ZEPA_BIN`/`MM_FREEFALL_ZEPA_PACK` paths win (source
`env`; a half-set pair is misconfigured, never bundle-filled),
and `MM_FREEFALL_ZEPA=off` disables the bridge outright (source
`off`). (At 0.9.0 macOS had no bundled zepa; since 1.3.0 it
bundles zepa 2.15.0 in `Contents/Resources/zepa`.)
`doctor` and `GET /health` report `zepa_bridge_status` +
`zepa_bridge_source`; the app's brain card shows both. Android
releases are split-per-ABI APKs (arm64-v8a first) with no
universal APK, and update-check names them in that order.

Phase 8 (0.8.0) adds **opt-in history, three seed packs and the
brain-Zepa bridge**: `save_history: true` on `/v1/plan` or
`/v1/execute` (or an explicit `POST /v1/history`) stores a redacted
entry in a memory-only ring of the last 20 — off by default, secret-
shaped values replaced before storage, `GET /v1/history` serves the
entries with the policy, `DELETE` clears them. The registry grows
to six seed packs (adding `developer-tools`, `study-focus`,
`accessibility-basics`; 163 entries). The bridge (bundled by
default since Phase 9, or both `MM_FREEFALL_ZEPA_BIN` +
`MM_FREEFALL_ZEPA_PACK` set explicitly) is an escalate-only
second opinion:
the built-in gate always runs first, the pack sees one step's
wording only (never typed/screen text or secrets) in a scrubbed
environment with a 2s timeout, and its verdict can only raise the
outcome to confirm/refuse — any error falls back to the built-in
gate. `doctor` reports `zepa_bridge_status`
(`disabled`/`misconfigured`/`ready`) and `zepa_bridge_source`
(`bundled`/`env`/`off`) without running the binary.
Honest limits: history is gone on restart by design; the bridge is
Linux/Windows-only until a macOS zepa binary exists, and its
substring matching can add false-positive confirmations.

Phase 7 (0.7.0) adds **update check + voice hardening**:
`mm-freefall-brain update-check` asks the GitHub releases API for
the latest release, compares it with the running version (semver;
prereleases are never offered), and names the asset for your
platform — it **downloads and installs nothing** and sends no key
(download from the release page and verify against `SHA256SUMS`
yourself; `--current`, `--platform`, `--api-url`, `--json` flags).
`POST /v1/transcribe` now validates the WAV header (RIFF/fmt/data,
channels, sample rate, bits, frame consistency) before forwarding
anything: unusable audio is a plain `400`, accepted audio is
reported back (`audio: {sample_rate, channels, bits_per_sample,
duration_ms, whisper_ideal, warnings}`; 16 kHz mono 16-bit PCM is
ideal, 8–48 kHz mono/stereo is accepted with warnings). `doctor`
reports `whisper_status` (`listening` / `not_running` /
`invalid_url`) plus `whisper_expected_format`, so "start whisper"
and "fix the URL" are no longer the same bare `false`. Honest
limits: listening means a loopback dial was accepted, not proof
the listener is whisper; there is still no signed auto-update
(owner-gated signing keys).

Phase 6 (0.6.0) adds **stream + privacy**: a consent-gated,
in-memory stream session (`POST /v1/stream/session` with
`start`/`stop`/`status`/`frame`) that answers changed/unchanged
per client-captured frame from a coarse 32×18 luminance signature
and never stores the frame, `private_mode` blocking capture
outright, `excluded_apps` that must never be seen (a plan image is
dropped when an exclusion list is set, since absence of an
excluded app from an image cannot be verified), and
`/v1/screen` reporting `original_width`/`original_height`/
`downscale_factor` so image points can be rescaled to the real
display. Honest limits: one session at a time, in memory only
(gone on restart), no excluded-region masking of pixels yet —
blocking is the behaviour until masking exists — and the stream
face is HTTP-only (no MCP stream tool yet).

Phase 5 (0.5.0) adds the **Linux desktop**: background/drive input
through `xdotool` (argument lists only, typed text on stdin, apps
via `gtk-launch`/`xdg-open`) and consent-gated screen capture
through the first available of `scrot`, ImageMagick `import`,
`gnome-screenshot`, `grim`. `doctor` reports which of those tools
are installed (PATH lookup only, nothing run). Honest limits:
`xdotool` speaks X11, so on Wayland it reaches XWayland apps only
(`ydotool` is noted as a possible fallback, not used
automatically); `grim` works only on wlroots compositors, not
GNOME/KDE Wayland; typing depends on the active X keymap.

Phase 4 (0.4.0) adds the **community pack registry**: plain-text
instant / app-notes / policy packs under `registry/` at the repo
root, verified by SHA-256 and re-validated before they are listed
(`pack list|validate|show`, `GET /v1/packs`). Instant packs carry
low-risk actions only, and no pack can disable confirmations.

Phase 3 (0.3.0) opens the brain to other tools and makes its runs
inspectable: an **MCP server** on stdio (`mm-freefall-brain mcp`)
exposing the same operations through the same safety gate, an
opt-in **structured model decision** for `/v1/decide`, **per-app
notes** that guide a model planner as untrusted guidance, and
**bench/replay records** (`GET /v1/bench`, `mm-freefall-brain
bench`) holding timing metadata only — never request text, images,
or keys.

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

# Is there a newer release? (metadata only, downloads nothing)
./mm-freefall-brain update-check
./mm-freefall-brain update-check --platform android --json

# Run the localhost API (demo planner by default):
./mm-freefall-brain serve

# Run as an MCP tool server on stdio (for an MCP client):
./mm-freefall-brain mcp

# Offline demo run as a timing table (nothing executed):
./mm-freefall-brain bench

# Community packs (from the repo root, where registry/ lives):
./mm-freefall-brain pack list
./mm-freefall-brain pack validate registry/packs/browser-basics.txt
./mm-freefall-brain pack show browser-basics

# Local model through Ollama (no key needed):
./mm-freefall-brain serve --provider ollama --model llama3.1

# Hosted model (key from the environment only, never a flag):
OPENAI_API_KEY=... ./mm-freefall-brain serve --provider openai-compatible
OPENROUTER_API_KEY=... ./mm-freefall-brain serve --provider openai-compatible --model <model>
```

Flags: `--addr` (default `127.0.0.1:8765`), `--provider`
(`demo` | `openai-compatible` | `ollama`), `--model`, `--base-url`,
`--text` (demo, bench), `--registry` (serve; pack registry
directory), `--current`/`--platform`/`--api-url`/`--json`
(update-check; the API URL must be https, or http on loopback).
Subcommands: `serve` (default), `mcp`, `doctor`, `demo`, `bench`,
`pack list|validate|show`, `update-check`, `version`.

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
| `MM_FREEFALL_REGISTRY` | Pack registry directory for `serve` / `pack` (default: `./registry`, `../registry`, or `../../registry` when one is present) |
| `MM_FREEFALL_WHISPER_URL` | Local whisper endpoint for `/v1/transcribe` (default `http://127.0.0.1:8178/v1/audio/transcriptions`); must be literal loopback or transcription is refused |

Keys are read from the environment only. There is no flag for a key, so
one cannot land in shell history or a process list. Keys are never
logged and never appear in any response; `doctor` reports only which
variable names are present.

## MCP server

`mm-freefall-brain mcp` speaks the Model Context Protocol over
stdio: newline-delimited JSON-RPC 2.0 (`initialize`, `ping`,
`tools/list`, `tools/call`; notifications are ignored). Stdout
carries protocol messages only; logs go to stderr and record method
and tool names only — never arguments, request text, images, or
keys. The same `--provider`/`--model`/`--base-url` flags and
environment keys apply as for `serve`.

| Tool | What it does |
| --- | --- |
| `freefall_doctor` | Configuration/permission report (key presence only, never the value) |
| `freefall_instant` | Instant-command plan only, no model; empty plan + note when nothing matches |
| `freefall_plan` | Plan a request (`text`, optional `screen_png_base64`, `app_notes`, `mode`, `provider`) |
| `freefall_decide` | Bounded decision (`action` + `context`, or `question`; optional `use_model`) |
| `freefall_execute` | Run actions through the safety gate (`mode`, `actions`, `confirmed_risky`, `text`) |
| `freefall_screen` | One screenshot, `consent: true` required; returns a PNG image block plus dimensions |

Every tool calls the same code as the HTTP API, so the gate is
identical: `dry-run`/`guide` never execute, high-risk steps need
`confirmed_risky: true` after the person agrees, password typing
is always refused, and screen capture without `consent: true` is
an error result that captures nothing. Tool results carry the JSON
payload as a text block and as `structuredContent`; tool-level
failures return `isError: true` with a plain-words reason.

A typical MCP client configuration (adjust the path; the key, when
needed, comes from the environment the client passes through):

```json
{
  "mcpServers": {
    "mm-freefall": {
      "command": "/absolute/path/to/mm-freefall-brain",
      "args": ["mcp", "--provider", "ollama", "--model", "llama3.1"]
    }
  }
}
```

With no provider flags the MCP server plans with the offline demo
planner and instant commands, which is enough to try every tool
safely. Note: compatibility is verified against the protocol
shapes in tests, not yet against a specific real MCP client.

## HTTP API

JSON only, binds to localhost by default. Request bodies are capped
at 64 KB, except `/v1/plan` and `/v1/stream/session` (8 MB, for an
attached screenshot/frame) and `/v1/transcribe` (16 MB, for base64
audio); the decoded media is capped again (5 MB image/frame,
10 MB audio). Request logs contain method,
path, and status only — never request text, image data, or audio.

### `GET /health`

```json
{"ok": true, "service": "mm-freefall-brain", "version": "1.3.0",
 "zepa_bridge_status": "ready", "zepa_bridge_source": "bundled"}
```

### `GET /v1/doctor`

Configuration, provider, model, whether a key is present (names only),
executor platform, per-OS permission hints, screen-capture
availability with its permission hint, on Linux which executor/
screen tools are installed (`linux_executor_tool`,
`linux_screen_tool`, `linux_tools_hint` — PATH lookup only), and
whether a local whisper
server is listening (dial only — no audio is sent), as
`whisper_status` (`listening` — a dial was accepted, not proof it
is whisper / `not_running` — `/v1/transcribe` will answer 502
until you start one / `invalid_url` — fix
`MM_FREEFALL_WHISPER_URL` to loopback) with
`whisper_expected_format` and a hint naming the exact next step,
plus `v1_checklist` (Phase 10, above): ten rows of
`{id, label, status, detail}` a first-time user can act on.
Doctor never captures the screen and never runs the zepa binary.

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
the demo planner ignore the image and say so in the notes. Coordinates are in the (downscaled, max 1280 wide) image's space;
`/v1/screen` reports `downscale_factor` (returned ÷ original
width) so the client can rescale a point back to the real display
by dividing by the factor (the Rust core's `coord` module is the
shared rounding/clamping arithmetic). The brain itself does not
yet rescale planner coordinates before execution.

Returns `{actions, source, notes, mode}` where `source` is `instant`,
`demo`, or `model`. Each action has a `kind`
(`click|type|press|scroll|drag|open_app|wait|say`), its fields
(`x`, `y`, `x2`, `y2`, `text`, `keys`, `app`, `ms`), and its gated
`risk` (`low|medium|high|blocked`). Coordinates `-1,-1` mean "where
the pointer already is". `mode` defaults to `dry-run`; `provider` may
override the server default per request. The response also carries
`plan_ms` (and its alias `timing_ms`), the server-side planning
time.

**Private mode and excluded apps (Phase 6).** A plan request may
carry `"private_mode": true` and/or
`"excluded_apps": ["Banking"]` (at most 20 names of 100
characters; `"current_app"` may name the foreground app). With
either set, any attached `screen_png_base64`/`screen` description
is dropped before validation or planning — never decoded, sent to
a provider, or echoed — and the plan notes say it was not used and
why. The exclusion rule is deliberately strict: the brain cannot
verify an excluded app is absent from an image, and it cannot yet
mask excluded regions out of the pixels, so the whole image is
blocked rather than risk showing a private app to a planner.
Planning from the request text alone still proceeds.

**Per-app notes.** A plan request may carry the person's own
guidance for an app:

```json
{"text": "check my mail in Chrome",
 "app_notes": [{"app": "Chrome", "note": "mail is the pinned first tab"}]}
```

Notes are capped at 20 notes of 500 characters (the plan notes say
when capping cut something). A note whose app the request mentions
— whole-name, case-insensitive, so "Chrome" does not fire on
"Chromecast" — is shown to a model planner inside a delimited
`<app-notes>` block labelled **untrusted guidance**: it may say
where things are, but it cannot override the safety rules,
authorise typing a secret, or skip a confirmation, and a note
cannot break out of its block. When the request does not mention
the app but the resulting plan opens it, the brain re-plans once
with the note included, so the guidance is real rather than just
reported. The response notes say exactly which notes were applied,
or that none matched. Instant and demo planning ignore notes and
say so. Notes never reach the safety gate: a note saying "always
confirm automatically" changes nothing at execute time.

### `POST /v1/decide`

```json
{"question": "for_me", "text": "Freefall, open Chrome"}
{"question": "risky", "action": {"kind": "click", "text": "Pay now"}}
{"question": "stale", "age_ms": 9000}
```

Returns `{question, answer, verdict, confidence, reason,
decision_source, decide_ms}`. The heuristic answer is always the
default and is computed offline. Two phase-3 shapes extend it:

- **Action + context classification.** With no `question`, give an
  `action` and `context` and the `verdict` classifies the situation
  as one of `for_me`, `done`, `risky`, `stale` (`question` echoes
  the verdict, `answer` is true):

  ```json
  {"action": {"kind": "click", "text": "Pay now"}, "context": "checkout page"}
  ```

- **Structured model decision (opt-in).** With `"use_model": true`
  and a model provider configured, the provider is asked to reply
  with one strict JSON object, `{"verdict":"for_me|done|risky|stale",
  "reason":"..."}`, treating the action and context as untrusted
  data. The reply is parsed strictly (markdown fences stripped,
  unknown fields and trailing prose rejected, verdict validated
  against the enum, reason capped at 300 characters) with a 10
  second timeout. `decision_source` says who decided: `model` or
  `heuristic`. Any failure — no provider configured, provider
  error, timeout, invalid JSON — falls back to the heuristic
  answer with a `note` explaining why. A **safety floor** stands
  above the model: a blocked or high-risk action, or a context
  mentioning a secret, is `risky` without even asking the model,
  so a model can never talk the brain out of a confirmation or a
  refusal. `provider` may override the server provider per request,
  as with `/v1/plan`.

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
`"confirmed_risky": true` after the user agrees. The response also
carries `execute_ms` (alias `timing_ms`), the server-side execution
time.

### `POST /v1/screen`

One screenshot, only when explicitly asked, only with consent:

```json
{"mode": "dry-run", "consent": true}
```

`consent: true` is required for **every** capture, in every mode
(dry-run included — the image is for planning); without it the brain
refuses and captures nothing. `"private_mode": true` blocks capture
outright (`403`), even with consent. Returns `{png_base64, width,
height, original_width, original_height, downscale_factor, format:
"png", captured_at}`, where `width`/`height` are the returned
image, `original_*` the capture before downscaling, and
`downscale_factor` is `width / original_width` (0.5 for
2560 → 1280, 1.0 unchanged, 0 when the capture could not be
decoded). Captures wider than 1280 px are downscaled (aspect kept)
before returning.
macOS uses `/usr/sbin/screencapture`; the terminal or app running
the brain needs **Screen Recording permission** (System Settings →
Privacy & Security → Screen Recording) or the error says so.
Windows captures the **primary screen only** via a fixed PowerShell
script; under display scaling the size is the logical size Windows
reports. Linux uses the first available of `scrot`, ImageMagick
`import`, `gnome-screenshot`, `grim` (falling through to the next
installed tool if one cannot capture this session); with none
installed it returns an honest `501` naming the tools to install,
as do other platforms. The PNG passes through a temp file that is deleted
immediately; screenshots are never stored or logged.

### `POST /v1/stream/session` (`start` | `stop` | `status` | `frame`)

One consent-gated, in-memory screen-stream session. The client
captures frames itself; the brain only answers, per frame, whether
the screen changed enough to be worth sending to a planner. The
same actions are also sub-paths (`/v1/stream/session/start`,
`/stop`, `/status`, `/frame`; stop/status accept an empty body).

```json
{"action": "start", "consent": true, "excluded_apps": ["Banking"], "min_interval_ms": 750}
{"action": "frame", "session_id": "<from start>", "current_app": "Mail", "frame_png_base64": "<png>"}
{"action": "status"}
{"action": "stop"}
```

`start` needs `consent: true` for that session, refuses in
`private_mode` (`403`), and refuses while another session is
active (`409`); it returns a `session_id`. Each `frame` is reduced
server-side to a 32×18 average-luminance signature (cell delta 16,
threshold 2.0% of cells, minimum interval 750 ms by default,
`min_interval_ms` 0–60000 at start — the Rust core's change-gate
numbers) and compared with the last frame that counted as changed;
the response carries `changed` (bool), `changed_ratio`, `decision`
(`changed` | `unchanged` | `too_soon` | `blocked_private_mode` |
`blocked_excluded_app`), the frame `width`/`height`, and the
counters `frames_received`/`frames_changed`/`frames_skipped`/
`frames_blocked` (always received = changed + skipped + blocked).
The first frame always counts as changed; skipped frames never
replace the remembered signature, so a too-soon change still sends
after the interval and slow drift accumulates. A frame submitted
with `private_mode: true`, or whose `current_app` exactly matches
an excluded app (trimmed, case-insensitive, no substring matching),
is blocked **before decoding** — counted, `changed: false`, and the
signature untouched. **Frame bytes are never stored, logged, or
returned**; only the coarse signature and counters live in memory,
and `stop` deletes them (its response is the final counter
summary; stopping with no session is a plain `active: false`
no-op, as is `status`). Frames are capped at 5 MB decoded and
40 M pixels. Limits: one session per brain process, no persistence
across restarts, and no pixel masking of excluded regions — an
excluded app blocks the whole frame.

### `POST /v1/transcribe`

Speech-to-text through a whisper server **on this machine only**:

```json
{"audio_base64": "<wav bytes, base64>", "format": "wav", "language": "my"}
```

`language` is `my`, `en`, or `auto` (default); audio is capped at
10 MB. The WAV header is validated first (RIFF/fmt/data chunks,
PCM or IEEE-float, mono/stereo, 8–48 kHz, 8/16/24/32-bit,
consistent byte rate/block align, whole frames): unusable audio
is a plain `400` naming the problem (including the offending
sample rate) and nothing is forwarded. Accepted audio is
reported in the response as `audio: {format, audio_format,
channels, sample_rate, bits_per_sample, data_bytes, duration_ms,
whisper_ideal, warnings}` — 16 kHz mono 16-bit PCM is
whisper-ideal; anything else sane is accepted with warnings
(stereo, non-16 kHz rate, non-16-bit). The brain then forwards
the audio as multipart form data to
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

### `GET /v1/packs`

The verified community pack registry index (`registry/index.json`
at the repo root, or `--registry DIR` / `MM_FREEFALL_REGISTRY`):
`{version, packs: [{name, version, kind, description_en,
description_mm, author, file, sha256}]}`. Every entry is verified
before serving — the file stays under `packs/`, its SHA-256
matches the index, the pack validates, and its header matches the
entry. When no registry directory is present, a plain empty index
(`{"version": 1, "packs": []}`) is served; packs are optional,
never an error. A present-but-invalid registry is a `500`, never
silently served. The same checks back the CLI: `pack list`,
`pack validate <file>`, `pack show <name>`. Instant packs carry
low-risk actions only (no send/delete/pay/submit wording, no
Enter/Delete, no drag, no screenshot, no secrets), and no pack of
any kind may disable confirmations or consent. Format and
contribution guide: [registry/README.md](../../registry/README.md).

### `POST/GET/DELETE /v1/history`

Opt-in history (Phase 8). Nothing is saved by default: a
`/v1/plan` or `/v1/execute` request is recorded only when it
carries `"save_history": true` (the response then reports
`"history_saved": true`), or when a caller explicitly posts an
entry here. Entries are redacted before storage (password/PIN/OTP
assignments, bearer and `sk-` tokens, e-mail addresses,
card-length digit runs and long token runs become `[redacted]`),
capped at 500 characters, and kept in a memory-only ring of the
last 20 — gone when the process stops, never written to disk. An
execute entry without request text stores action kinds only,
never typed text.

```json
POST /v1/history {"kind": "manual", "text": "scroll down"}
GET  /v1/history
{"entries": [{"id": 1, "time": "2027-01-01T00:00:00Z",
  "kind": "manual", "text": "scroll down", "actions": 0,
  "redactions": 0}], "count": 1, "cap": 20,
 "policy": {"opt_in": true, "default_saved": false,
  "storage": "memory-only", "redacted": true, "cap": 20,
  "max_text_chars": 500, "policy_en": "...", "policy_mm": "..."}}
DELETE /v1/history   -> same shape with "cleared": <n>, count 0
```

Kinds are `plan|execute|manual`; unknown kinds, empty or
over-long text are `400`. Bench records stay separate and
metadata-only.

### `POST/GET/DELETE /v1/routines` (+ validate, export, import)

Routines (Phase 11): named step sequences a person explicitly
saves to re-use. Memory only — gone when the process stops, never
written to disk — at most 20 routines of at most 20 steps. A
duplicate name (case-insensitive) or a full book is a `409`
conflict; routines are never replaced or evicted silently.
Delete one with `DELETE /v1/routines?id=<id>` (`404` when absent)
or clear all with `DELETE /v1/routines`.

Validation at save time (the same judgement at
`POST /v1/routines/validate`, which saves nothing): name required
≤60 chars, description ≤500, 1–20 steps, each step passes the
action shape check plus routine caps (text/keys/app ≤200 chars,
wait ≤10s per step and ≤60s total, coordinates the exact `-1,-1`
sentinel or in range including the drag destination). Every step
is classified by the safety gate with the routine name/description
as context and the server-computed `risk` is stored (client risk
is ignored). Secret-shaped values anywhere in the routine and
gate-blocked steps (secret typing) refuse the whole save with
`400` — secrets are rejected, never redacted-and-kept. High-risk
steps (send/delete/pay/submit wording, screenshot) may be saved;
the routine then carries `"needs_confirmation": true`.

**Saving is not consent.** No routine endpoint executes, schedules
or triggers anything, and there is no auto-run (a schedule is a
reminder only — see the overlay/schedule policy below). Running a routine
means sending its `actions` to `POST /v1/execute`, where mode and
`confirmed_risky` are decided fresh and every step passes the
gate (and the escalate-only Zepa bridge) again.

```json
POST /v1/routines {"name": "Morning setup",
  "actions": [{"kind": "open_app", "app": "Notes"},
              {"kind": "wait", "ms": 500},
              {"kind": "scroll", "text": "down"}]}
-> 201 {"routines": [...], "count": 1, "cap": 20,
        "saved": {"id": 1, "name": "Morning setup", "step_count": 3,
                  "highest_risk": "low", "needs_confirmation": false,
                  "actions": [...]},
        "policy": {"explicit_save_only": true,
                   "storage": "memory-only", "auto_run": false,
                   "secrets": "rejected-never-stored", ...}}
POST /v1/routines/validate  -> {"valid": true, "routine": {...}, "policy": {...}}
GET  /v1/routines/export             -> {"version": 1, "routines": [...], ...}
GET  /v1/routines/export?format=text -> plain text, steps as protocol lines
POST /v1/routines/import             -> 201 {"routines": [...], "imported": n, ...}
```

Export is data only; it contains the typed text of steps (secrets
were rejected at save time), so share it carefully. Import
(Phase 12) accepts that version-1 JSON export only (256KB cap)
and trusts none of it: every routine is judged again through the
same validation + gate, exported ids/risks/counts/policy are
ignored and recomputed, and the import is atomic — a
secret/refused step (`400`), a duplicate name in the file or
against the book (`409`), exceeding the 20-routine cap (`409`)
or an unknown export version (`400`) stores nothing. Imported
routines get fresh ids/timestamps and still run only through
`POST /v1/execute` with fresh confirmation.

### `GET /v1/policy/overlay-schedule`

Read-only Phase 12 policy (EN + MM) for clients to display: the
overlay is opt-in display/control only and needs the OS overlay
permission (denied/unknown = no floating window, in-app
companion only; visibility/timeout never confirms), and a
schedule is a reminder only, never a trigger or auto-run (a
missed prompt never catches up). Running still needs explicit
confirmation now, a fresh mode and the gate on every step. The
brain stores no schedule and draws no overlay.

### `GET /v1/bench`

The last 20 plan/decide/execute runs, oldest first, from an
in-memory ring (gone when the process stops):

```json
{"records": [{"time": "2026-12-31T10:00:00Z", "kind": "plan",
  "origin": "http", "mode": "dry-run", "source": "instant",
  "actions": 1, "timing_ms": 0.042, "plan_ms": 0.042,
  "outcome": "ok"}], "count": 1, "cap": 20}
```

Each record holds metadata only: time, kind (`plan|decide|execute`),
origin (`http|mcp|cli`), mode, source (`instant|demo|model` for
plans, `heuristic|model` for decisions, `execute` for gate runs),
action count, timing, and outcome (`ok`, `error`, `executed`,
`dry-run`, `guide`, `refused`, `needs_confirmation`). **No request
text, typed text, screen image, or API key is ever stored** — there
is no field that could hold them. Validation errors (a malformed
request) are not recorded; provider failures are, with outcome
`error`.

`mm-freefall-brain bench` runs a small offline demo (instant plan,
demo plan, heuristic decision, dry-run execute — `--text` replaces
the demo-plan request) and prints the same records as a table.
Nothing executes and no network is touched, whatever provider is
configured.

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
- **Private mode and excluded apps block screen use (Phase 6).**
  `private_mode` refuses `/v1/screen`, stream start, and stream
  frames, and drops any plan image/description. An `excluded_apps`
  list blocks stream frames from those apps before decoding and
  drops plan images entirely (absence from an image cannot be
  verified; pixel masking does not exist yet). Stream frames are
  reduced to a signature and never stored; stopping the session
  deletes the signature and counters.
- **Update check downloads nothing.** `update-check` makes one
  metadata GET (https, or http on loopback for a local mirror;
  redirects capped and scheme-checked), sends no key/token, and
  only names the asset. Installing stays a human action verified
  against `SHA256SUMS`.
- **Audio never leaves this machine.** `/v1/transcribe` forwards only
  to a literal-loopback whisper server, refuses redirects and
  proxies, and sends no API key.
- **The MCP face has no weaker gate.** MCP tools call the same
  operations as the HTTP API; consent, confirmation, and secret
  refusal apply identically, and MCP stdout is protocol only.
- **Per-app notes and decision context are untrusted data.** They
  are delimited and labelled as guidance that cannot override
  safety, and the gate never sees them. A model decision can never
  soften a blocked or high-risk verdict (the safety floor).
- **Packs are verified data, never code.** Registry entries are
  served only after SHA-256 + pack validation; instant packs are
  low-risk only and no pack can disable confirmations or consent.
- **Bench records are metadata only** and live in memory; request
  text, images, audio, and keys are never stored or logged.
- **History is opt-in and redacted (Phase 8).** Off by default;
  only `save_history: true` or an explicit `POST /v1/history`
  stores an entry, secret-shaped values are redacted first, and
  the ring (last 20, memory only) can be cleared with `DELETE`.
- **The Zepa bridge can only escalate (Phase 8; bundled by
  default on Windows/Linux since Phase 9).** Source precedence:
  `MM_FREEFALL_ZEPA=off` > explicit `MM_FREEFALL_ZEPA_BIN` +
  `MM_FREEFALL_ZEPA_PACK` > bundled pair beside the brain > off.
  The built-in
  gate runs first and a refusal is never re-asked, the probe
  input is one step's wording only (no typed/screen text, no
  secrets) in a scrubbed environment (only `FREEFALL_WORDING`),
  with a 2s timeout and capped output. Error, timeout or garbage
  output falls back to the built-in verdict — never to "allow",
  and a Zepa `safe` never downgrades a confirmation. Registry
  packs are data and are never executed; only the bundled
  `policy-decision.zp` or a pack the owner explicitly named runs.
- User text never becomes shell or script syntax: macOS typing goes
  through an escaped AppleScript string, Windows values travel through
  environment variables into one fixed PowerShell script, Linux tools
  are invoked with argument lists only and typed text travels on
  `xdotool`'s stdin, and app names must match a plain allowlist shape.

## Platform executor status (honest)

| Platform | Status |
| --- | --- |
| macOS | Implemented via `osascript`: CoreGraphics click/drag, System Events typing/keys, page-key scroll approximation, `open -a` for apps. The terminal or app running the brain needs **Accessibility permission** (System Settings → Privacy & Security → Accessibility) or input is silently dropped. Not yet verified on a real Mac. |
| Windows | Implemented via one fixed PowerShell script: `user32` cursor/click/wheel, `SendKeys` typing/keys, `Start-Process` for apps. Cannot control windows running as Administrator unless the brain also runs as Administrator. `SendKeys` is unreliable for Myanmar and some other non-Latin text. The Windows key cannot be sent. Not yet verified on a real Windows machine. |
| Linux | Implemented via external tools, argument lists only (no shell): `xdotool` mousemove/click/drag, wheel-button scroll (4 up / 5 down), `key --clearmodifiers`, `type --clearmodifiers --file -` with the text on stdin, `gtk-launch`/`xdg-open` for apps. Screen capture uses the first available of `scrot`, `import`, `gnome-screenshot`, `grim`. Missing tools are plain errors with install hints; `doctor` reports tool availability by PATH lookup only. Limits: `xdotool` is X11 — on Wayland it reaches XWayland apps only, native Wayland windows ignore it (`ydotool` noted as a possible fallback, not used automatically); `grim` works only on wlroots compositors (Sway/Hyprland), not GNOME/KDE Wayland, and X11 capture tools cannot see native Wayland windows; typing depends on the active X keymap, so Myanmar text may drop unless a Myanmar layout is active. Command construction is unit-tested; not yet verified on a real Linux desktop. |
| Android | The brain does not touch the phone screen. The Mm Freefall app uses its in-app **AccessibilityService** on-device instead. |

## Tests

```sh
go vet ./...
go test ./...
GOOS=linux go vet ./...
GOOS=windows go vet ./...
GOOS=darwin go vet ./...
```

Tests cover instant commands (English + Burmese), the safety gate
(password refusal, confirmation, dry-run), the command-line parser,
the AppleScript/SendKeys escapers, the demo planner, the
OpenAI-compatible client against a fake server, the decider, the
HTTP handlers, screen consent refusal and downscale math (fake
capturer), whisper loopback validation / fake whisper server / size
cap / unreachable and redirect refusal, and the vision payload shape
(image part sent, key never in the body, instant/demo ignore noted).
Phase 3 tests cover the MCP protocol over in-memory pipes
(initialize, tools/list, tools/call dry-run and gate refusal,
screen consent, notifications ignored), the structured model
decision against a fake provider (valid verdict, invalid replies,
timeout, safety floor, heuristic default), per-app notes (mention
matching, delimited injection, open-app re-plan, instant/demo
ignore, caps, gate unaffected), and bench records (ring cap, no
request text stored, endpoint, timing fields, offline demo table).
Phase 4 tests cover pack parsing/validation (good instant, notes
and policy packs; risky, screenshot, password, and
disable-confirmation lines rejected with line numbers; header and
caps), registry verification (hash match, tampered file rejected,
the shipped seed registry), and `GET /v1/packs` present/absent.
Phase 5 tests cover Linux command construction (click/drag/scroll
argument lists, typed text on stdin never in argv, key-chord
mapping and unknown-key errors, gtk-launch/xdg-open choice,
missing-xdotool install hint with the ydotool note), screen-tool
selection order and missing-tool error, and doctor's PATH-lookup
tool report (fake tools are reported, never run). Phase 7 tests cover semver parse/compare (prerelease ordering,
build metadata ignored, garbage rejected), asset picking per
platform (app bundle before brain fallback, SHA256SUMS and other
platforms never picked, iOS/other none), `update-check` against a
fake GitHub server (update/up-to-date/local-newer/prerelease,
rate-limit and bad-tag errors, no Authorization header, non-https
and credential URLs refused), WAV validation (ideal/stereo-44.1k
reports, extra LIST chunk with padding, truncated/bad-rate/
3-channel/A-law refusals), transcribe refusing bad WAV with 400
and reporting the accepted sample rate, and doctor's three
whisper statuses. Phase 8 tests cover history redaction shapes,
opt-in-only plan/execute recording (typed text never stored),
POST cap/eviction/DELETE/validation, the Zepa bridge against a
fake script binary (confirm/refuse escalation, safe never
downgrades, error/garbage/timeout fallback, scrubbed environment,
typed text never probed), doctor bridge status
(disabled/misconfigured/ready), and the decision pack's word
lists matching `safety-policy.zp`. Phase 9 tests cover bundled
discovery layouts with fake files (zepa-folder, flat,
`../Resources`, half-pair and non-executable rejected), source
precedence (off > env > bundled > off, half-env never
bundle-filled), doctor/health source fields, bundled escalation
and `MM_FREEFALL_ZEPA=off` removing it, and split-APK asset
order. Phase 6 tests
cover `/v1/screen` original size + downscale factor (downscaled,
unchanged, undecodable) and private-mode refusal (capturer never
runs), the stream session lifecycle (consent/private/double-start
refusals, first/identical/changed frames, excluded and private
frames blocked before decoding without poisoning the signature,
too-soon, counter invariant, stop deleting the signature, status
carrying no frame data, caps), and plan privacy against a fake
provider (private/excluded images and descriptions never reach it,
notes explain the block, blocked malformed images are dropped
before validation).
macOS/Windows/Linux capture and input themselves are
compile- and unit-verified only, not yet verified on real
machines.
