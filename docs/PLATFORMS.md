# Platforms

## macOS

- App: Flutter macOS build (`Mm Freefall.app` in the release zip).
  Unsigned in v0.1.0 — first open: right-click → Open, or
  System Settings → Privacy & Security → Open Anyway.
- Executor: Go brain drives System Events. Grant **Accessibility** to
  the app/terminal running the brain:
  System Settings → Privacy & Security → Accessibility.
  Without it, Drive steps fail with a plain message naming this page.
- Phase 2 adds Screen Recording + Microphone (voice/screen) and a
  global talk shortcut + menu-bar presence.

## Windows

- App: Flutter Windows build (zip; run `mm_freefall.exe`).
  Unsigned in v0.1.0 — SmartScreen: More info → Run anyway.
- Executor: Go brain uses user32 (cursor/click) + SendKeys (type/press).
  Some elevated/admin windows refuse synthetic input — that is Windows
  protecting you; Mm Freefall reports the failure instead of retrying.
- Phase 2 adds Graphics Capture screen frames, tray presence and a
  global talk shortcut.

## Android

- App: APK from the release (debug-signed in v0.1.0; allow install
  from unknown sources).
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
