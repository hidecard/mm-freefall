# Platforms

## macOS

- App: Flutter macOS build (`Mm Freefall.app` in the release zip).
  Since v1.3.0 the app bundles pinned zepa 2.15.0 (macOS ARM64)
  + `policy-decision.zp` under `Contents/Resources/zepa` beside
  the brain; the escalate-only Zepa bridge is on by default
  (`MM_FREEFALL_ZEPA=off` disables it). Intel Macs have no
  bundled pair — the built-in gate runs alone there unless you
  set `MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK` yourself.
  Unsigned — first open: right-click → Open, or
  System Settings → Privacy & Security → Open Anyway.
- Executor: Go brain drives System Events. Grant **Accessibility** to
  the app/terminal running the brain:
  System Settings → Privacy & Security → Accessibility.
  Without it, Drive steps fail with a plain message naming this page.
- Voice uses the native recognizer (Microphone + Speech
  Recognition permission); screen attach needs Screen Recording
  for the app/terminal running the brain. A global talk shortcut
  + menu-bar presence is still roadmap (plugin versions lag the
  pinned Flutter).

## Windows

- App: Flutter Windows build (zip; run `mm_freefall.exe`). The
  zip includes the Go brain plus bundled zepa 2.15.0
  (`zepa/zepa.exe` + `zepa/policy-decision.zp`) beside it; the
  escalate-only Zepa bridge is on by default
  (`MM_FREEFALL_ZEPA=off` disables it).
  Unsigned — SmartScreen: More info → Run anyway.
- Executor: Go brain uses user32 (cursor/click) + SendKeys (type/press).
  Some elevated/admin windows refuse synthetic input — that is Windows
  protecting you; Mm Freefall reports the failure instead of retrying.
- Voice records the microphone locally and transcribes with a
  whisper server through the brain (final text only, no
  partials; audio never leaves the machine). Screen attach goes
  through the brain. Tray presence + a global talk shortcut are
  still roadmap.

## Android

- App: split-per-ABI APK from the release (debug-signed; allow
  install from unknown sources). Since v0.9.0 there is no
  universal APK: `mm-freefall-android-arm64-v8a.apk` for most
  phones (try it first), `mm-freefall-android-armeabi-v7a.apk`
  for older 32-bit ARM phones, `mm-freefall-android-x86_64.apk`
  for emulators/Chromebooks. Android refuses a wrong-CPU APK
  with a plain install error — then try the next one.
- Executor: in-app **AccessibilityService**. Enable it yourself:
  Android Settings → Accessibility → Installed apps → Mm Freefall → On.
  Then Drive/Background can click, swipe and use back/home/recents.
  Disable it in the same place at any time.
- No Go brain needed on Android; the app plans on-device (instant +
  Demo) or calls your provider directly.
- Screen attach uses MediaProjection (system consent dialog
  every session); voice uses the on-device speech recognizer.
  Named-target click + typing read visible labels on-device
  only; password fields are refused.

## Linux

- App: Linux bundle in the release tarball, with the Go brain +
  bundled zepa 2.15.0 beside it (bridge on by default;
  `MM_FREEFALL_ZEPA=off` disables).
- Executor/screen: through the brain — `xdotool` for input,
  first available of `scrot`/`import`/`gnome-screenshot`/`grim`
  for capture. `doctor` reports which tools it found (PATH
  lookup only). Limits: xdotool speaks X11, so on Wayland it
  reaches XWayland apps only; grim works only on wlroots
  compositors; typing depends on the active X keymap.
- Voice: records with `arecord` (alsa-utils) or `parecord`,
  transcribed by local whisper through the brain. Speak results
  can use `espeak-ng`/`spd-say` if installed. Missing tools are
  reported plainly, never pretended.

## iOS

Guide/Dry-run only: iOS cannot control other apps, so Background
and Drive are disabled rather than faked. Typing, instant
commands, the planners and Guide steps work; voice and screen
attach are not available. That limit is stated in the app
itself.
