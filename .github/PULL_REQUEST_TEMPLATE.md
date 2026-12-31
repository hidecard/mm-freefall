## What this changes

<!-- One or two sentences. Link the issue it addresses, if any: Fixes #… -->

## Why

<!-- The user task or bug behind this change. -->

## How it was verified

<!-- Tick what you actually ran. Do not tick what you did not run —
     "not run" stated plainly is better than a green box. -->

- [ ] `flutter analyze --no-fatal-infos`
- [ ] `flutter test`
- [ ] Go: `go vet ./...` and `go test ./...` in `brain/go`
- [ ] Rust: `cargo test` in `core/rust`
- [ ] Zepa packs run (`zepa run zepa/<pack>.zp`) — if packs changed
- [ ] Registry: both pack validators + `pack list` hash check — if `registry/` changed
- [ ] Tested on a real device / real machine (name it): …
- [ ] Not run / could not run: … (say what and why)

## Safety and privacy

- [ ] The safety gate still decides every action; no new path bypasses it.
- [ ] Password/secret entry is still always refused.
- [ ] Dry-run/Guide still click nothing and send nothing.
- [ ] No pack, note, or model wording can disable confirmations or consent.
- [ ] Nothing new leaves the device; or, if it does, it is opt-in,
      explained in the app before the first send, and documented in
      `docs/PRIVACY.md`.
- [ ] No API keys, passwords, or private content in code, tests, logs,
      or screenshots.

## Consistency

- [ ] If the instant grammar, gate rules, or protocol changed, Dart, Go,
      Rust, and the Zepa packs still agree (same rules, every surface).
- [ ] User-facing text added in English **and** Burmese, or the gap is
      noted here: …
- [ ] UI changes checked at phone and desktop widths, light and dark.
- [ ] Docs updated where behaviour changed (README / `docs/`), including
      honest limits — nothing is claimed that is not built and tested.

## Screenshots

<!-- For UI changes: real screens only, phone and desktop. Remove
     anything private. Delete this section if not applicable. -->
