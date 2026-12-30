# Privacy — what leaves your device

Short version: **in Demo and Dry-run, nothing leaves your device.**
With a hosted model, your request text (and, from Phase 2, screen
frames you consent to) goes to the provider *you* chose — and the app
tells you that before the first send.

| Situation | What is sent | To whom |
| --- | --- | --- |
| Instant commands | Nothing | — |
| Demo planner | Nothing | — |
| Dry-run / Guide with a model | Your request text | Your chosen provider |
| Background / Drive with a model | Your request text; actions execute locally | Your chosen provider (text only) |
| Ollama (local) | Your request text | Your own machine (`127.0.0.1`) |
| Phase 2 screen/voice | Frames / audio you consent to, per-app exclusion, private mode | Your chosen provider |

Details:

- **API keys** live in environment variables (Go brain) or app memory
  only (v0.1.0 app). They are never logged, never sent anywhere except
  the provider endpoint you configured, and never written to disk by us.
  Secure OS storage is Phase 2.
- **Step logs** stay on your device. They contain action summaries and
  timestamps, not passwords (password steps are refused before logging
  any secret).
- **The Go brain** logs method/path/status only — not request text,
  not keys. It binds localhost by default; binding elsewhere is your
  explicit choice and your responsibility.
- **No account, no analytics, no tracking** in v0.1.0.
- **Android AccessibilityService** can see screen content when you
  enable it — that is how Android automation works. Mm Freefall uses
  it only to perform the actions you approved, and you can disable it
  in Android Settings at any time.
