# Launch post drafts — Mm Freefall

Drafts only; nothing here has been posted. Before posting anywhere,
check that community's self-promotion and AI-content rules, post once,
and answer replies in that post's own comments. Keep the disclosure
and the honest-limits sections in — they are part of the post, not
fine print to trim for length.

Links used below: repo <https://github.com/hidecard/mm-freefall>,
releases <https://github.com/hidecard/mm-freefall/releases>.

---

## Draft 1 — dev.to

**Title:** Talk, it clicks: Mm Freefall, a voice + screen agent that
starts in Dry-run (English + Burmese, any model or no model)

**Tags:** opensource, flutter, ai, accessibility

I built Mm Freefall, an open-source (MIT) voice + screen agent for
Android, Windows, and macOS, with Linux execution through its local
brain and an iOS Guide/Dry-run-only mode. You talk or type what you
want; it plans the steps, shows them, and — only in modes you allow —
clicks and types for you.

**Disclosure up front:** this project was built with AI assistance,
under my direction and review. It is an original implementation
inspired by the open-source Freefall project (MIT); no Freefall code
is copied. The stack is my own: Flutter app, Go brain (local server +
CLI + desktop executor), Rust core (safety gate, grammar, protocol),
and editable Zepa (`.zp`) rule packs.

### The idea: safety is the product

An agent that can click your screen needs fences more than it needs
cleverness, so:

- **Dry-run is the default.** First launch plans and shows every step.
  It clicks nothing and sends nothing. Background/Drive modes require
  explicit consent, and Stop is always available.
- **One safety gate for everything.** Instant commands, the offline
  Demo planner, model plans, MCP calls, and community packs all pass
  the same gate — implemented and tested in Dart, Go, and Rust.
  Send/delete/pay/submit pause for confirmation. **Password entry is
  always refused**; you type secrets yourself.
- **Any model, or no model.** Instant commands (`scroll down`,
  `အောက်ဆင်း`, `open Calculator`, `press ctrl+t`, `နောက်ပြန်`) and
  the Demo planner work offline with no key and no network. With a
  model, it is an OpenAI-compatible endpoint or local Ollama — your
  choice, your key, stored in OS secure storage or environment
  variables, never logged.
- **English + Burmese throughout** — UI, instant phrases, voice
  (my-MM + English where the OS speech service supports it), and
  plain-word permission explanations.
- **Packs are data, never code.** Community instant/app-note packs live
  in a SHA-256-indexed registry; validators reject risky actions,
  secrets, and any wording that tries to disable confirmations.

### What is in v1.2.0

New in v1.2.0: **overlay + schedule policy and routine import**.
The overlay is opt-in display/control only and needs the OS
overlay permission (denied/unknown = no floating window, in-app
companion only); showing, hiding or timing it out is not consent
and never confirms a risky step. A schedule is a reminder only,
never a trigger: at its time it may only prompt you, a missed or
ignored prompt does nothing and never catches up, and creating
one is not consent — running still needs your explicit
confirmation now, a fresh mode and the safety gate on every
step. The local brain also gains routine import
(`POST /v1/routines/import`): every imported routine is
re-validated and re-gated, exported risks/confirmation marks are
recomputed, and one bad routine stores nothing. Same decisions
in the Rust core and Zepa packs (15 packs).

### What was in v1.1.0

New in v1.1.0: **routines** — named command sequences you
explicitly save to re-use (in the app: instant/Demo lines in OS
secure storage with plain-text import/export, never a provider and
never a screen sent; the local brain mirrors the same rules as a
memory-only API). At most 20 routines of at most 20 steps. Every
step is validated and gate-classified at save time: secret-shaped
values refuse the whole save (secrets are never stored), and a
risky step marks the routine as needing confirmation. Saving is
not consent and nothing auto-runs or schedules: running a routine
goes through the same run/execute path with a fresh mode and
confirmation, gate first, every time. The same rules are mirrored
in the Rust core and a Zepa pack.

### What was in v1.0.0

Four modes (Dry-run, Guide, Background, Drive), push-to-talk voice
that fills the field for your review and never auto-runs, one-shot
screen attach sent to a vision model only when you attached it *and*
the send-screen toggle is on (default off), opt-in turn-based Live
sessions, per-app notes that can never disable confirms, replay/bench
timing, an MCP server behind the same gate, Android named-target
click + typing, Linux execution via the brain, optional
speak-results, continuous change-gated Live frames with private
mode, opt-in redacted history, the escalate-only Zepa policy
bridge (bundled on Windows/Linux), split-per-ABI Android APKs,
Demo live fully offline, and a brain `doctor` v1.0 checklist
that names what is ready, what needs your action, and what is
optional — mirrored in Rust and Zepa.

### Honest limits

- Builds are **unsigned** — expect Android unknown-source, Windows
  SmartScreen, and macOS Gatekeeper first-open warnings. Verify
  downloads against `SHA256SUMS`. Signing is owner-gated on developer
  accounts/keystores.
- Desktop executors are CI-built and cross-compiled; **real-machine
  verification is still in progress**, so treat Drive mode as early.
- Voice is native on Android/macOS; Windows/Linux record locally
  and transcribe with whisper through the brain (final text
  only, no partials). Burmese recognition depends on your
  device/OS speech service.
- App routines persist in OS secure storage; the brain's routine
  book is memory-only (gone on brain restart; export + import,
  re-validated, is the carry-over path). A schedule is a
  reminder only — no trigger/auto-run anywhere, a missed prompt
  never catches up — and an export contains typed step text, so
  share it carefully.
- Screen is one-shot attach plus change-gated frames inside
  turn-based Live, **not realtime streaming**. Vision
  coordinates are rescaled frame→display when dimensions are
  known, never guessed.
- iOS cannot control other apps, so it is Guide/Dry-run only. Linux
  execution uses xdotool/scrot, with Wayland limits.
- The MCP server is built and tested locally; real third-party MCP
  client verification is still owed.

### Try it / help

Download from the releases page, stay in Dry-run, and tap "See it
work" — no key, no network, nothing clicked. Then tell me where it
breaks: real-device reports (device, OS, mode, redacted step log) are
the most valuable contribution right now. Pack submissions and
Burmese/English wording fixes are welcome too.

Repo: https://github.com/hidecard/mm-freefall — MIT licensed.
Roadmap and limits are in the repo docs, kept current with each
release.

---

## Draft 2 — Reddit

Post only in subreddits whose rules allow project posts, with the
disclosure intact. Shorter than the dev.to version on purpose.

**Title:** I built Mm Freefall — a voice + screen agent (EN + Burmese)
that starts in Dry-run and refuses to type passwords [open source]

Hi all. Mm Freefall is an MIT-licensed agent for Android, Windows, and
macOS (Linux via its local brain; iOS is Guide-only because iOS cannot
control other apps). You talk or type a task; it shows a step plan
first, and only clicks/types in modes you explicitly consent to.

Disclosure: built with AI assistance under my direction; original
implementation inspired by the open-source Freefall project (MIT), no
code copied. Flutter app + Go brain + Rust safety core + editable
rule packs.

Why I built it this way:

- Dry-run by default — plans and shows, clicks nothing, sends nothing.
- One safety gate for instant commands, demo, model plans, MCP, and
  community packs: send/delete/pay/submit always confirm, passwords
  are always refused, unknown command lines are reported, not guessed.
- Works with **no model at all** (instant commands + offline demo, in
  English and Burmese), or with any OpenAI-compatible endpoint /
  local Ollama. Keys stay in secure storage / env vars, never logged.
- Screen frames go to a provider only if you attached one and turned
  the send-screen toggle on (default off).

New in v1.2.0: overlay + schedule policy and routine import.
The overlay is opt-in display/control only (OS permission
required; denied/unknown = in-app only) and never confirms
anything by being shown, hidden or timed out. A schedule is a
reminder only, never a trigger or auto-run — it may only prompt
you, and a missed prompt never catches up. Brain routine import
re-validates/re-gates every routine atomically. (v1.1.0 added
routines: named saved sequences, 20 × 20, gate-checked at save
time, secrets refused, risky steps ask on every run.)

Honest limits, so nobody is surprised: builds are unsigned (expect
SmartScreen/Gatekeeper/unknown-source warnings; SHA256SUMS provided);
desktop executors are CI-built and real-machine verification is still
in progress; Windows/Linux voice is local recording + whisper via
the brain (no partials); screen is one-shot attach plus
change-gated Live frames, not realtime streaming; Burmese speech
depends on your device's speech service.

If you try it, start in Dry-run ("See it work" needs no key or
network). I would especially value: real-device bug reports, Burmese
phrase/wording corrections, and ideas for low-risk community packs.

Repo + releases: https://github.com/hidecard/mm-freefall
