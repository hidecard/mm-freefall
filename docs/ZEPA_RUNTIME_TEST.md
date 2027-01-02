# Zepa runtime test — native binary vs the 9 packs

Tested 2027-01-01 (Asia/Yangon) on this Linux x86_64 VM against the
packs in `../zepa/*.zp`. No shipping code was changed for this test;
the Go bridge below is a design prototype only.

> **Update (Phase 8, v0.8.0): the bridge is now implemented** as
> designed — opt-in `MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK`,
> built-in gate first, escalate-only `max()`, 2s timeout, scrubbed
> env (only the `FREEFALL_WORDING` probe input), fallback to the
> built-in gate on any error, `doctor` status — with a dedicated
> trusted probe pack `../zepa/policy-decision.zp` whose word lists
> are pinned to `safety-policy.zp` by a Go test. Native zepa
> 2.14.0 now runs all 11 packs (the original 9 plus
> `history-packs.zp` and `policy-decision.zp`); the WASM build
> runs 10/11, since `policy-decision.zp` needs native env access.
> The test record below is kept as written.
>
> **Update (Phase 9, v0.9.0): Zepa is primary by default in
> desktop packages.** The release workflow downloads the pinned
> zepa 2.14.0 Linux/Windows assets, verifies SHA-256 (Linux
> against the digest recorded below,
> `3f6421a94efdc61f2b2a7a41afe8d3a7efa71ee03df0ea13b9a2e6298d3790b2`,
> and the release `.sha256`; Windows against its release
> `.sha256`), and places `zepa/zepa[.exe]` +
> `zepa/policy-decision.zp` beside the brain. The brain
> auto-detects that pair (or flat beside the brain, or under
> `../Resources`); explicit `MM_FREEFALL_ZEPA_BIN`/`PACK` win,
> `MM_FREEFALL_ZEPA=off` disables, and doctor/health/app report
> source bundled/env/off. macOS still has no zepa binary asset,
> so it ships without bundled zepa and the built-in gate runs
> alone there by default. A 12th pack, `bundled-zepa.zp`, mirrors
> the precedence + split-APK rules.
>
> **Update (Phase 13, v1.3.0): pinned zepa 2.15.0 on
> Windows/Linux/macOS.** Zepa v2.15.0 ships a macOS ARM64 asset
> (`zepa-2.15.0-macos-arm64.tar.gz`), so the release workflow
> bundles the pinned binary + `policy-decision.zp` on all three
> desktop OSes (macOS under `Contents/Resources/zepa` beside
> the brain), SHA-256 verified against each asset's release
> `.sha256` file and smoke-tested per OS; CI runs every pack
> under pinned zepa 2.15.0. No literal 2.15.0 digests are
> recorded here — none were obtained from the release, and
> none are invented; verification is against the release
> checksum files. The v2.14.0 test record below is kept as
> written, including the `zepa check` Burmese panic, which is
> not assumed fixed in 2.15.0 (`zepa run` stays the gate).

## Verdict

- **Native execution works.** All 9 packs run under the real native
  `zepa 2.14.0` Linux binary: exit 0, empty stderr, all 137 `assert`
  self-checks pass, output deterministic across 6 runs each.
- **`zepa check` is broken on 4 of the 9 packs** in v2.14.0: it
  panics (exit 101) on a UTF-8 char-boundary bug when the source
  contains certain Burmese strings. `zepa run` is unaffected. Do not
  use `zepa check` as a CI gate for these packs until that is fixed
  upstream; use `zepa run` (which executes the asserts) instead.
- **Latency is a non-issue.** A full pack run — process spawn,
  asserts, printing — takes ~3–5 ms median. A policy-decision call
  prototyped the same way took 4.17 ms median over 20 runs. Spawning
  `zepa` per gated step is cheap next to planner latency; spawning
  it per screen frame would still be wasteful and is not proposed.
- **Recommendation:** adopt Zepa as an *optional, escalate-only*
  second opinion beside the built-in Go/Rust gate (design below),
  and run all 9 packs natively in CI. Do not replace the built-in
  gate with it: the pack's substring matching already diverges from
  the Rust whole-word gate (see "Known divergence"), and `check`
  panicking shows the native tooling still has rough edges with
  Burmese text.

## Getting the native binary (exact result)

- `gh release view v2.14.0 --repo hidecard/zepa` failed: gh is not
  authenticated in this VM ("please run: gh auth login").
- Plain `curl` to the public GitHub API worked (HTTP 200):
  `https://api.github.com/repos/hidecard/zepa/releases/tags/v2.14.0`
- Release `v2.14.0` assets are only:
  `zepa-2.14.0-linux-x86_64.tar.gz` (4,640,042 bytes),
  `zepa-2.14.0-windows-x86_64.zip` (4,137,391 bytes), and a
  `.sha256` file for each. **There is no macOS asset in v2.14.0**,
  so a brain bridge could not ship a bundled binary for macOS from
  this release.
- Downloaded the Linux tarball and its `.sha256`;
  `sha256sum -c` → OK
  (`3f6421a94efdc61f2b2a7a41afe8d3a7efa71ee03df0ea13b9a2e6298d3790b2`,
  matching the API digest). Extracted `zepa/bin/zepa` (11 MB,
  ELF x86-64, dynamically linked).
- `zepa --version` → `zepa 2.14.0 (native)`, exit 0.
  `zepa --help` shows `run`, `check [--json]`, `lint`, `fmt`,
  `test`, etc. The binary was kept in `/tmp`, not committed.

## Results per pack

Method: `zepa run <pack>` 6 times (first run + 5 repeats; median of
the repeats, wall-clock including process spawn, output captured),
plus one `zepa check --json <pack>`. Plain `zepa check` gave the
same pass/panic split as `--json`.

| Pack | Lines | Asserts | `run` exit | Output lines | First ms | Median ms | `check` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| app-notes.example.zp | 44 | 2 | 0 | 8 | 3.78 | 3.00 | ok |
| instant-commands.zp | 68 | 5 | 0 | 24 | 5.20 | 3.50 | **panic 101** |
| live-notes.zp | 152 | 17 | 0 | 35 | 3.77 | 3.94 | ok |
| pack-registry.zp | 64 | 4 | 0 | 16 | 3.77 | 3.26 | **panic 101** |
| platform-tts.zp | 161 | 28 | 0 | 24 | 7.29 | 4.87 | ok |
| safety-policy.zp | 71 | 6 | 0 | 13 | 3.74 | 3.88 | **panic 101** |
| stream-privacy.zp | 217 | 36 | 0 | 28 | 4.73 | 4.48 | ok |
| update-voice.zp | 205 | 27 | 0 | 31 | 5.69 | 4.31 | ok |
| voice-screen.zp | 122 | 12 | 0 | 22 | 3.43 | 3.36 | **panic 101** |

Spot-checked output ends, all correct, e.g.
`lookup demo: အောက်ဆင်း -> scroll down`,
`verdict demo: 'Delete account' -> confirm`,
`stop demo: 'တော်ပြီ' -> true`,
`speak demo: screen-text -> false, result-summary -> true`.

### The `check` panic (Zepa bug, not a pack bug)

The same packs run fine; only the `check` path panics, slicing a
source line at a byte offset inside a multi-byte Burmese character:

- instant-commands.zp — `src/lib.rs:3953:42`, byte 25 inside `က`
  in `assert(lookup("အောက်ဆင်း") == "scroll down", …)`
- voice-screen.zp — `src/lib.rs:3953:42`, byte 30 inside `ာ`
  in `assert(contains_stop("တော်ပြီ") == true, …)`
- pack-registry.zp — `src/lib.rs:2878:48`, byte 30 inside `ပ`
  in `contains(line, "အတည်ပြုမလိုဘဲ")`
- safety-policy.zp — `src/lib.rs:2878:48`, byte 56 inside `ိ`
  in `append(lines, "   စကားဝှက်ကို …")`

5 packs pass `check --json` with `{"ok":true,…,"diagnostics":[]}`.
This needs an upstream fix in hidecard/zepa (char-boundary-safe
slicing in the checker); the packs should not be rewritten to dodge
it — Burmese strings are the point of these packs.

### Failure behaviour (probed in /tmp, packs untouched)

| Probe | Result |
| --- | --- |
| Failing `assert(1 == 2, "boom")` | exit 1, `Zepa error: TypeError: boom: expected true, got false` |
| Syntax error | exit 1, `Zepa error: SyntaxError: … at 1:12` |
| Missing file | exit 1, `source read failed: No such file or directory` |
| Extra CLI argument (`zepa run x.zp extra`) | exit 2, usage text — **no argv channel** |
| Infinite `while true:` loop | exit 1, `OverflowError: loop limit exceeded: maximum is 100000` (built-in guard) |
| `env("X")` / `has_env("X")` | works — environment is the input channel |
| stdin | ignored by a plain script (no documented stdin reader used) |

## Policy-decision prototype (not shipped)

The packs are standalone scripts that print on load; there is no
import of `safety-policy.zp` as a library. The prototype therefore
concatenated the pack with one extra line in a temp copy:

```zepa
say "VERDICT=" + wording_verdict(env("FREEFALL_WORDING"))
```

Results (exit 0 each, verdict parsed from the last line):

| `FREEFALL_WORDING` | Verdict |
| --- | --- |
| `Delete account` | confirm |
| `Scroll down` | safe |
| `password field` | refuse |
| `sender name` | confirm (divergence, below) |
| `ဖျက်ပါ` | confirm |
| `Send money now` | confirm |

20 runs of the `Delete account` case: median 4.17 ms, min 3.8 ms,
max 5.82 ms, including the pack's asserts and 13 lines of printing.

### Known divergence

`safety-policy.zp` matches substrings, so `sender name` → `confirm`
(it contains "send"). The Rust gate matches English risky words
whole, so "sender" is safe there (already documented in
`../zepa/README.md`). This is exactly why the bridge must be
escalate-only: a Zepa `confirm`/`refuse` may raise the built-in
verdict, a Zepa `safe` must never lower it.

## Proposed Go brain bridge (design only)

Opt-in, off by default, in `brain/go/internal/brain/` beside
`safety.go`. The built-in `Gate()`/`Classify()` always runs; Zepa
can only make the outcome stricter.

```go
// Sketch — not implemented.
type ZepaBridge struct {
    BinaryPath string        // pinned, SHA-256 verified at startup
    PackPath   string        // bundled safety pack (trusted, ours)
    Timeout    time.Duration // e.g. 250ms; measured need is ~5ms
}

// Verdict returns "safe" | "confirm" | "refuse", or an error.
// Callers combine: final = max(builtIn, zepa) on the
// safe < confirm < refuse scale. Zepa never downgrades.
func (b *ZepaBridge) Verdict(ctx context.Context, wording string) (string, error) {
    ctx, cancel := context.WithTimeout(ctx, b.Timeout)
    defer cancel()
    cmd := exec.CommandContext(ctx, b.BinaryPath, "run", b.PackPath)
    cmd.Env = []string{ // scrubbed: no inherited secrets/tokens
        "FREEFALL_WORDING=" + wording, // capped length, see below
        "PATH=/usr/bin:/bin",
    }
    cmd.Dir = os.TempDir()
    out, err := cmd.Output() // cap via a limited writer in real code
    if err != nil {
        return "", err // caller falls back to built-in gate only
    }
    // Strict parse: last line must be exactly VERDICT=safe|confirm|refuse.
    // Anything else is an error, never a silent "safe".
}
```

Rules that keep this from weakening safety:

1. **Built-in gate first, always.** If it refuses, Zepa is not even
   consulted. If Zepa errors, times out, exits non-zero, or prints
   anything unparseable, the built-in verdict stands alone and the
   failure is logged — fallback is to the existing gate, never to
   "allow".
2. **Escalate-only combination.** `final = max(built-in, zepa)`.
   Zepa `safe` changes nothing; Zepa `confirm`/`refuse` can only
   add a confirmation or a refusal.
3. **Never pass secrets.** Only the step's wording/button label is
   sent, length-capped, and only after the built-in secret check
   has passed. Type-action text and screen text are never sent.
   Env vars are visible to same-user processes (`/proc`), so treat
   the wording as non-secret by construction.
4. **Scrubbed environment, pinned binary.** No inherited env (the
   pack can read `env()`), binary path explicit (never PATH
   lookup), SHA-256 pinned per platform and verified before first
   use, output size capped, hard timeout with process kill
   (`CommandContext`).
5. **Trusted packs only.** A `.zp` file is code: the language has
   file/env helpers (`read_text`, `write_text`, `env` per its
   syntax guide), so running a pack is running a program with the
   brain's privileges. Only the bundled, reviewed pack may run.
   Community registry packs stay data, never code — that rule in
   `pack-registry.zp` must not be crossed by this bridge.
6. **One call per gated step, never per frame.** ~4 ms is fine
   beside a planner round-trip; it is not a per-frame filter.
7. **Dedicated decision pack later.** Concatenating
   `safety-policy.zp` + a verdict line works but prints the whole
   policy each call and duplicates nothing; a small generated
   `policy-decision.zp` would be cleaner, but then its word lists
   must be generated from / checked against the same source as
   `safety-policy.zp`, Rust and Go, or they will drift.

## Risks and open items

- **`zepa check` panic** on Burmese source (4/9 packs) — upstream
  fix needed; until then CI must gate on `zepa run`, and any
  future `lint`/`fmt --check` use needs the same Burmese test.
- **No macOS binary** in the v2.14.0 release (Linux + Windows
  only); the Windows zip was not tested here. A bundled-binary
  bridge is Linux/Windows-only until a macOS asset exists, and
  signing/notarization is unaddressed.
- **Substring vs whole-word divergence** (`sender` → confirm):
  acceptable as extra confirmations, unacceptable as a replacement
  gate. Expect some false-positive confirmations if enabled.
- **Version skew:** packs were previously verified on WASM
  `zepa-native 2.12.0`; native 2.14.0 runs them identically.
  Pin the binary version with the packs and re-run all 9 on every
  bump — that re-run is now cheap and scriptable.
- **Supply chain:** download only from the hidecard/zepa release,
  verify the published `.sha256`, pin the digest in the repo.
  Never fetch a binary at brain runtime.
- `../zepa/README.md` still says no native binary is available and
  verification was WASM-only; that section is now stale and should
  be updated to record this native run.

## Reproduce

```sh
curl -LO https://github.com/hidecard/zepa/releases/download/v2.14.0/zepa-2.14.0-linux-x86_64.tar.gz
curl -LO https://github.com/hidecard/zepa/releases/download/v2.14.0/zepa-2.14.0-linux-x86_64.tar.gz.sha256
sha256sum -c zepa-2.14.0-linux-x86_64.tar.gz.sha256
tar xzf zepa-2.14.0-linux-x86_64.tar.gz
./zepa/bin/zepa --version   # zepa 2.14.0 (native)
for f in ~/workspace/mm-freefall/zepa/*.zp; do
  ./zepa/bin/zepa run "$f" >/dev/null && echo "PASS $f" || echo "FAIL $f"
done
```
