# Privacy — what leaves your device

Short version: **in Demo and Dry-run, nothing leaves your device.**
With a hosted model, your request text (and screen frames you
consent to attach) goes to the provider *you* chose — and the app
tells you that before the first send.

| Situation | What is sent | To whom |
| --- | --- | --- |
| Instant commands | Nothing | — |
| Demo planner | Nothing | — |
| Dry-run / Guide with a model | Your request text | Your chosen provider |
| Background / Drive with a model | Your request text; actions execute locally | Your chosen provider (text only) |
| Ollama (local) | Your request text | Your own machine (`127.0.0.1`) |
| Voice (Android/macOS) | Audio to the OS speech service you enabled | Your device OS speech service |
| Voice (Windows/Linux) | Recorded audio to the local brain, then to a whisper server on this machine only | Your own machine (127.0.0.1) |
| Screen attach (v0.2) | One frame, only when you attached it and send-screen is ON | Your chosen provider |
| Live frames (v0.6) | Change-gated frames inside a consented Live session; private mode / excluded apps block capture | Your chosen provider |
| Whisper-local transcribe | Audio to 127.0.0.1 only, redirects/proxies refused | Your own machine |
| Update check (v0.7) | One metadata request, no key/token | GitHub releases API |
| History (v0.8) | Nothing sent; saved only if you opt in (`save_history`), redacted, memory only, last 20 | Your own machine |
| Routines (v1.1) | Nothing sent; app routines are instant/Demo lines in OS secure storage (no provider, no screen), brain routines are explicit-save and memory only; secrets rejected at save time; export is local text you asked for and contains typed step text | Your own machine |
| Overlay + schedule + routine import (v1.2) | Nothing sent; the overlay is a local display/control surface (OS permission required, denied/unknown = in-app only), a schedule is a local reminder that never auto-runs, and brain import is a local file you post that is re-validated before anything is stored | Your own machine |
| Zepa bridge (v0.8; bundled on Windows/Linux since v0.9, `MM_FREEFALL_ZEPA=off` disables) | One step's wording (label/chord only; never typed/screen text or secrets) to a local zepa process beside the brain | Your own machine |

Details:

- **API keys** live in environment variables (Go brain) or OS secure
  storage (app, v0.2.0). They are never logged and never sent anywhere
  except the provider endpoint you configured.
- **Step logs** stay on your device. They contain action summaries and
  timestamps, not passwords (password steps are refused before logging
  any secret).
- **The Go brain** logs method/path/status only — not request text,
  not keys. It binds localhost by default; binding elsewhere is your
  explicit choice and your responsibility.
- **History (v0.8)** is off by default. Only an explicit opt-in
  stores an entry, secret-shaped values are redacted before
  storage, entries live in brain memory only (gone on restart),
  and `DELETE /v1/history` clears them.
- **Routines (v1.1)** exist only when you explicitly save one.
  App routines live in OS secure storage and run as instant/Demo
  lines only; brain routines live in brain memory only (gone on
  restart). Secret-shaped values are rejected at save/import time
  rather than stored, and import re-validates every step before
  storing anything. An export contains the typed text of steps,
  so treat it like the text.
- **Overlay + schedule (v1.2)** send nothing anywhere. The
  overlay shows status/controls locally only with its OS
  permission; a schedule is a local reminder that only prompts —
  it never runs, triggers or catches up by itself.
- **No account, no analytics, no tracking**.
- **Android AccessibilityService** can see screen content when you
  enable it (`canRetrieveWindowContent=true` since v0.5.0, for
  click-by-name) — that is how Android automation works. Visible
  labels are matched on-device only and are never sent anywhere
  by the service. Mm Freefall uses it only to perform the actions
  you approved, and you can disable it in Android Settings at
  any time.
