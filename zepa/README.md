# Mm Freefall — Zepa packs

The agent's rules in Zepa (`.zp`), where a human can read, diff and
discuss them. These packs mirror the Rust core in `../core/rust/`;
the Rust gate is what actually runs before any executor acts, and
the Go brain / Flutter UI follow the same lists. When a phrase or
risky word changes, change it in every surface in the same pass.

| Pack | What it is |
| --- | --- |
| `instant-commands.zp` | Instant commands EN + MM → action lines, with a `lookup()` and patterns for payload commands (`type <text>`, `<app> ဖွင့်`, …) |
| `safety-policy.zp` | Risky/password/secret word lists, a wording-only verdict (`safe`/`confirm`/`refuse`), and the policy printed in EN + MM |
| `voice-screen.zp` | Phase 2 voice + screen rules: wake/stop phrases EN + MM, screen-consent rules, frame change-gate thresholds (32×18 grid, 20 permille = 2.0%, 750ms) with a `frame_decision()` mirror, speculative-planning timings |
| `live-notes.zp` | Phase 3 live + notes rules: six live states EN + MM, consent rules, Esc-twice window (700ms) + turn/time caps, decision verdicts (`for_me`/`done`/`risky`/`stale`) with the never-downgrade combine rule, notes-never-override policy |
| `pack-registry.zp` | Phase 4 community pack registry rules: three kinds (instant/app-notes/policy), shared plain-text format, low-risk-only instant actions, packs never disable confirmations/consent, SHA-256-verified index |
| `platform-tts.zp` | Phase 5 platform capability matrix, corrected in Phase 10 (Android/macOS/Windows/Linux/iOS/other: native voice, voice-via-brain-whisper, screen/execution/guide-only/TTS, EN + MM limit notes, mode coercion) + TTS speak policy (result summary only, never secrets/screen text, 240-char cap, en-US/my-MM locale) |
| `stream-privacy.zp` | Phase 6 stream session + privacy policy: consent to start, private mode blocks capture, excluded apps (max 20 × 100 chars, exact match) never compared, plan image blocked when an exclusion list is set, frame outcomes/counters, downscale factor (permille) + coordinate rescaling with clamping |
| `update-voice.zp` | Phase 7 update check + voice wav rules: version-triple compare (prerelease older than release, never offered), asset per platform (never SHA256SUMS, none for iOS/other), wav verdict (16 kHz mono 16-bit whisper-ideal, 8-48 kHz accepted with warnings, bad header/rate/channels/bits refused), duration maths, doctor whisper statuses |
| `history-packs.zp` | Phase 8 history policy + seed pack catalogue: opt-in only (off by default, memory only, redacted before storage, last 20, 500-char cap), save decision per kind, redaction verdict, six seed packs / 163 entries matching `registry/index.json` |
| `policy-decision.zp` | Phase 8 brain-Zepa bridge probe pack (native zepa only): reads one step wording from `FREEFALL_WORDING`, answers `VERDICT=safe\|confirm\|refuse` as the last line; word lists identical to `safety-policy.zp` (pinned by a Go test); escalate-only, never weakens the built-in gate |
| `bundled-zepa.zp` | Phase 9 bundled-Zepa + split-APK rules: source precedence (off > env > bundled > off, half-env misconfigured), bundled layouts beside the brain, pinned zepa 2.15.0 (Windows/Linux/macOS since v1.3.0), Android split-per-ABI assets (arm64-v8a first, no universal) |
| `diagnostics.zp` | Phase 10 v1.0 doctor checklist: ten rows (version/planner/listen/executor/screen/whisper/Zepa/gate/history/update), statuses ready/action_needed/optional/not_available, loopback + optional-means-supported rules, EN + MM |
| `routines.zp` | Phase 11 routines (+ Phase 12 import): explicit-save only, memory only, 20 routines × 20 steps, full book/duplicate name conflict (never evict/replace), secrets + gate-refused steps refuse the whole save, confirm steps mark needs_confirmation, saving is not consent (run via execute path, fresh confirmation), JSON/text export data-only, import re-validates atomically (exported risks/marks recomputed), EN + MM |
| `overlay-schedule.zp` | Phase 12 overlay + schedule policy: overlay opt-in display/control only (denied/unknown permission = in-app only, visibility/timeout never confirms), schedule reminder-only (never auto-run, never catch-up, creating one is not consent), running needs fresh confirmation + mode + gate, EN + MM |
| `app-notes.example.zp` | Per-app notes example (Mail sign-off style, draft-before-send, …). Copy to `app-notes.zp` and edit. Notes guide style only — they can never override the safety policy |

## Run

With a Zepa binary:

```sh
zepa run instant-commands.zp
zepa run safety-policy.zp
zepa run app-notes.example.zp
zepa run voice-screen.zp
zepa run live-notes.zp
zepa run pack-registry.zp
zepa run platform-tts.zp
zepa run stream-privacy.zp
zepa run update-voice.zp
zepa run history-packs.zp
zepa run policy-decision.zp
zepa run bundled-zepa.zp
zepa run diagnostics.zp
zepa run routines.zp
zepa run overlay-schedule.zp
FREEFALL_WORDING="Delete account" zepa run policy-decision.zp   # -> VERDICT=confirm
```

Each pack prints its contents and runs `assert` self-checks first,
so a broken edit fails loudly instead of printing wrong rules.

## How the surfaces use the same rules

- **Rust core** (`../core/rust/`): the executable truth — grammar,
  gate (with screen bounds and whole-word English matching), modes,
  decider (incl. structured verdicts), timing, frame change-gate,
  transcript logic, live-session state machine, bench log, notes
  policy, platform capability matrix, TTS speak policy, stream
  session + privacy policy, coordinate rescaling, update-check
  semver/asset rules, WAV voice validation, opt-in history
  policy/ring, bundled-Zepa source precedence + split-APK
  assets, v1.0 diagnostics checklist, Phase 11 routines +
  Phase 12 import, Phase 12 overlay/schedule policy. Its tests pin the
  behaviour.
- **Go brain** (`../brain/go/`): planner/executor on desktop; speaks
  the same one-action-per-line protocol and must pass every line
  through the gate rules before performing it.
- **Flutter app** (repo root): voice/UI; shows gate reasons in
  English/Burmese and collects the confirmation CONFIRM needs.
- **These packs**: the readable reference. One known simplification:
  `safety-policy.zp` matches substrings for readability, while the
  Rust gate matches English risky words whole (so "sender" is safe
  in Rust). Bounds checking and card-number detection also live
  only in Rust.

## Verification status (honest)

- Syntax was matched to real examples in the workspace
  (`zepa-examples-a8/examples/word-frequency`, `password-strength`;
  `zap-samples/examples/todo-cli`): `#` comments, `fn name(args):`
  with indented bodies, `let`, `say`, `for x in list:`, `if/else:`,
  `append`, `len`, `contains(haystack, needle)`, `lower`, `str`,
  `join`, maps/lists, `assert(cond, message)`. No syntax was
  invented beyond those examples.
- **Native verification (2027-01-01):** the real native
  `zepa 2.14.0` Linux binary (release tarball, SHA-256 verified)
  runs the packs directly — originally **9/9 packs** (all 137
  asserts, exit 0, deterministic output; full record in
  `../docs/ZEPA_RUNTIME_TEST.md`), and after Phase 8 **11/11
  packs** including `history-packs.zp` and `policy-decision.zp`
  (probe answers checked: `Sender name` → `VERDICT=confirm`,
  `Password field` → `VERDICT=refuse`, `Settings` →
  `VERDICT=safe`). Note `zepa check` panics on 4 of the original
  9 packs in v2.14.0 (UTF-8 char-boundary bug with Burmese
  strings); `zepa run` is unaffected and is the gate to use.
  CI now runs every pack under pinned zepa 2.15.0; the check
  panic is not assumed fixed there.
- The packs were also run through the Zepa Studio WASM build
  (`zepa-studio/wasm/pkg`, reporting `zepa-wasm 0.1.0
  (zepa-native 2.12.0)`) under Node: all packs through Phase 7
  (nine packs, `error: null`, asserts passed, output checked),
  and in Phase 8 **10/11** — `history-packs.zp` passes, while
  `policy-decision.zp` cannot run there because WASM untrusted
  mode disables environment access (`FREEFALL_WORDING`); it is a
  native-only probe pack by design, verified natively above.
  Syntax was matched to real examples in the workspace
  (`zepa-examples-a8/examples/word-frequency`,
  `password-strength`; `zap-samples/examples/todo-cli`): `#`
  comments, `fn name(args):` with indented bodies, `let`, `say`,
  `for x in list:`, `if/else:`, `append`, `len`,
  `contains(haystack, needle)`, `lower`, `str`, `join`,
  maps/lists, `assert(cond, message)`, plus `env`/`has_env` for
  the bridge probe (native only). No syntax was invented beyond
  those examples and the native runtime test.
