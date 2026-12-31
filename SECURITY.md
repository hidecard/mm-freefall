# Security Policy

Mm Freefall can click and type on your device, capture your screen with
consent, and talk to a model provider you choose. Security reports are
taken seriously, and the limits below are stated plainly.

## Supported versions

Only the **latest release** receives security fixes. Older versions are
not patched — please upgrade before reporting, and check whether the
issue still exists in the current release.

## Reporting a vulnerability

**Do not open a public issue with exploit details.**

1. Use GitHub's private vulnerability reporting for this repository
   (the **Security** tab → **Report a vulnerability**), if it is
   available.
2. If that is not available, open a minimal public issue that says only
   that you have a security report and asks how to send it privately —
   no steps, no payloads, no screenshots of private content.

Never include real API keys, passwords, one-time codes, or other
people's private screen/request content in a report. A redacted step
log and the exact phrase/mode/platform are usually enough.

This is a small, maintainer-led project: there is **no guaranteed
response-time SLA**. Reports are read and acted on as promptly as
possible, and a fix ships in a new release with the issue described
honestly once users can upgrade.

## What counts as a security issue here

- Bypassing the safety gate: acting in Dry-run/Guide, or executing
  send/delete/pay/submit steps without confirmation.
- Typing, storing, logging, or transmitting passwords or other secrets.
- Sending request text or screen frames anywhere without the user's
  consent and the relevant toggle (send-screen defaults OFF).
- The Go brain accepting non-local connections by default, or logging /
  returning API keys or request text.
- A pack, per-app note, or model response disabling confirmations or
  consent, or a pack validator accepting risky/secret content.
- MCP or brain endpoints executing actions outside the single safety
  gate.
- Release assets that do not match their published `SHA256SUMS`.

## What is not a vulnerability (known, stated limits)

- **Unsigned builds.** Android/Windows/macOS first-open warnings
  (unknown sources, SmartScreen, Gatekeeper) are expected until signed
  builds ship. Verify downloads against `SHA256SUMS`.
- Permissions you granted yourself: Android AccessibilityService, macOS
  Accessibility, screen capture, microphone. Mm Freefall never grants
  itself OS permissions; you can revoke them in system Settings at any
  time.
- Your chosen model provider seeing the request text (and, only with
  attachment + toggle, a screen frame) that you sent it. See
  [docs/PRIVACY.md](docs/PRIVACY.md).
- Windows refusing synthetic input to elevated/admin windows, and other
  OS protections working as intended.
- A model suggesting a bad plan that the gate then pauses or refuses —
  that is the gate doing its job. Report it as a bug if the wording is
  misleading.

## Safety design, in one paragraph

Dry-run is the default; Background/Drive need explicit consent; every
action from every source passes the same gate (implemented and tested
in Dart, Go, and Rust); risky steps confirm; password entry is always
refused; unknown command lines are reported, not guessed; the brain
binds localhost by default with keys from environment variables only.
Details: [docs/SAFETY.md](docs/SAFETY.md) and
[docs/PRIVACY.md](docs/PRIVACY.md).
