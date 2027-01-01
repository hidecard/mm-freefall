# Platforms

## macOS

- App: Flutter macOS build (`Mm Freefall.app` in the release zip).
  No bundled zepa on macOS: zepa 2.14.0 has no macOS binary, so
  the brain's built-in gate runs alone unless you set
  `MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK` yourself.
  Unsigned in v0.1.0 — first open: right-click → Open, or
  System Settings → Privacy & Security → Open Anyway.
- Executor: Go brain drives System Events. Grant **Accessibility** to
  the app/terminal running the brain:
  System Settings → Privacy & Security → Accessibility.
  Without it, Drive steps fail with a plain message naming this page.
- Phase 2 adds Screen Recording + Microphone (voice/screen) and a
  global talk shortcut + menu-bar presence.

## Windows

- App: Flutter Windows build (zip; run `mm_freefall.exe`). The
  zip includes the Go brain plus bundled zepa 2.14.0
  (`zepa/zepa.exe` + `zepa/policy-decision.zp`) beside it; the
  escalate-only Zepa bridge is on by default
  (`MM_FREEFALL_ZEPA=off` disables it).
  Unsigned in v0.1.0 — SmartScreen: More info → Run anyway.
- Executor: Go brain uses user32 (cursor/click) + SendKeys (type/press).
  Some elevated/admin windows refuse synthetic input — that is Windows
  protecting you; Mm Freefall reports the failure instead of retrying.
- Phase 2 adds Graphics Capture screen frames, tray presence and a
  global talk shortcut.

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
- Phase 2 adds MediaProjection screen capture (with the system consent
  dialog every session) and on-device speech recognition.

## Linux / iOS

Not in v0.1.0. Linux is Phase 4. iOS cannot automate other apps, so
an iOS build would be Guide-only; that limit will be stated in the app
itself if/when it ships.
