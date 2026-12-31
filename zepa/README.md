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
| `platform-tts.zp` | Phase 5 platform capability matrix (Android/macOS/Windows/Linux/iOS/other: voice/screen/execution/guide-only, EN + MM limit notes, mode coercion) + TTS speak policy (result summary only, never secrets/screen text, 240-char cap, en-US/my-MM locale) |
| `stream-privacy.zp` | Phase 6 stream session + privacy policy: consent to start, private mode blocks capture, excluded apps (max 20 × 100 chars, exact match) never compared, plan image blocked when an exclusion list is set, frame outcomes/counters, downscale factor (permille) + coordinate rescaling with clamping |
| `update-voice.zp` | Phase 7 update check + voice wav rules: version-triple compare (prerelease older than release, never offered), asset per platform (never SHA256SUMS, none for iOS/other), wav verdict (16 kHz mono 16-bit whisper-ideal, 8-48 kHz accepted with warnings, bad header/rate/channels/bits refused), duration maths, doctor whisper statuses |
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
  semver/asset rules, WAV voice validation. Its tests pin
  the behaviour.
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
- No native `zepa` binary is installed in this VM, so the packs
  were **run and verified through the Zepa Studio WASM build**
  (`zepa-studio/wasm/pkg`, reporting `zepa-wasm 0.1.0
  (zepa-native 2.12.0)`) under Node: all four Phase 1–2 packs on
  2026-12-30, and all five packs (adding Phase 3 `live-notes.zp`)
  again on 2026-12-31 — every pack ran with `error: null`, asserts
  passed, and printed output was checked line by line.
  `pack-registry.zp` (Phase 4) was run the same way on
  2026-12-31: `error: null`, asserts passed, output checked.
  `platform-tts.zp` (Phase 5) plus all six earlier packs were run
  the same way on 2026-12-31: all seven `error: null`, asserts
  passed, output checked. `stream-privacy.zp` (Phase 6) plus all
  seven earlier packs were run the same way on 2027-01-01: all
  eight `error: null`, asserts passed, output checked.
  `update-voice.zp` (Phase 7) plus all eight earlier packs were
  run the same way on 2027-01-01: all nine `error: null`, asserts
  passed, output checked. Re-run with a native `zepa run` when one
  is available; behaviour differences, if any, would most likely
  come from the newer native version, not the pack contents.
