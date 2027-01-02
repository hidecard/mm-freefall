//! Bundled-Zepa source rules + Android split-APK assets (Phase 9,
//! v0.9.0) — the pure mirror of the Go brain's resolution
//! (`brain/go/internal/brain/zepa_bridge.go` + `config.go`) and the
//! release workflow's asset names. This module decides nothing
//! about the filesystem: callers report what they found, it says
//! which source wins. It never runs zepa and never downloads.
//!
//! The precedence every surface must agree on:
//!
//! 1. `MM_FREEFALL_ZEPA=off` — explicit off, always wins.
//! 2. Explicit `MM_FREEFALL_ZEPA_BIN` / `MM_FREEFALL_ZEPA_PACK` —
//!    source `env`; a half-set pair is misconfigured and the
//!    bundle never silently fills the other half.
//! 3. A bundled pair auto-detected beside the brain (or in
//!    `../Resources`) — source `bundled`, the desktop-package
//!    default on Windows/Linux/macOS (pinned zepa 2.15.0 since
//!    v1.3.0; macOS pair under `Contents/Resources/zepa`).
//! 4. Nothing found — source `off`, built-in gate only.
//!
//! The bridge itself stays escalate-only in every case: the
//! built-in gate runs first and Zepa can only make a step
//! stricter, never weaker.

/// Where the brain's Zepa bridge pair came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ZepaSource {
    /// Auto-detected beside the brain executable (desktop default).
    Bundled,
    /// Explicit `MM_FREEFALL_ZEPA_BIN` / `MM_FREEFALL_ZEPA_PACK`.
    Env,
    /// `MM_FREEFALL_ZEPA=off`, or nothing bundled/explicit.
    Off,
}

impl ZepaSource {
    pub fn as_str(&self) -> &'static str {
        match self {
            ZepaSource::Bundled => "bundled",
            ZepaSource::Env => "env",
            ZepaSource::Off => "off",
        }
    }

    /// Plain-words reason, English + Burmese.
    pub fn reason(&self) -> (&'static str, &'static str) {
        match self {
            ZepaSource::Bundled => (
                "bundled beside the brain, on by default; MM_FREEFALL_ZEPA=off disables it",
                "brain ဘေးမှာ ပါလာပြီး ပုံမှန် ဖွင့်ထားပါတယ်၊ MM_FREEFALL_ZEPA=off နဲ့ ပိတ်နိုင်ပါတယ်",
            ),
            ZepaSource::Env => (
                "named explicitly by MM_FREEFALL_ZEPA_BIN/MM_FREEFALL_ZEPA_PACK",
                "MM_FREEFALL_ZEPA_BIN/MM_FREEFALL_ZEPA_PACK နဲ့ ကိုယ်တိုင် သတ်မှတ်ထားပါတယ်",
            ),
            ZepaSource::Off => (
                "off; the built-in safety gate runs alone",
                "ပိတ်ထားပါတယ်၊ built-in safety gate တစ်ခုတည်း run ပါတယ်",
            ),
        }
    }
}

/// Bridge status beside the source: `ready` | `misconfigured` |
/// `disabled`, the same words the Go doctor and `/health` report.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ZepaBridgeStatus {
    Ready,
    Misconfigured,
    Disabled,
}

impl ZepaBridgeStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            ZepaBridgeStatus::Ready => "ready",
            ZepaBridgeStatus::Misconfigured => "misconfigured",
            ZepaBridgeStatus::Disabled => "disabled",
        }
    }
}

/// Whether an `MM_FREEFALL_ZEPA` value means off. `off` is the
/// documented value; plain synonyms are accepted so a natural
/// spelling never silently enables what was meant off.
pub fn zepa_explicit_off(raw: &str) -> bool {
    matches!(
        raw.trim().to_ascii_lowercase().as_str(),
        "off" | "false" | "0" | "no" | "disabled"
    )
}

/// Resolve (source, status) from what the caller found. Pure:
/// `bundled_found` means both bundled files exist and the binary
/// is executable (the Go brain stats them; this crate does not).
pub fn resolve_zepa_source(
    explicit_off: bool,
    env_bin_set: bool,
    env_pack_set: bool,
    bundled_found: bool,
) -> (ZepaSource, ZepaBridgeStatus) {
    if explicit_off {
        return (ZepaSource::Off, ZepaBridgeStatus::Disabled);
    }
    if env_bin_set || env_pack_set {
        let status = if env_bin_set && env_pack_set {
            ZepaBridgeStatus::Ready
        } else {
            ZepaBridgeStatus::Misconfigured
        };
        return (ZepaSource::Env, status);
    }
    if bundled_found {
        return (ZepaSource::Bundled, ZepaBridgeStatus::Ready);
    }
    (ZepaSource::Off, ZepaBridgeStatus::Disabled)
}

/// Bundled pair layouts the brain searches, as (binary, pack)
/// paths relative to the brain executable's directory, in order.
/// The first is what the release workflow ships — a `zepa/` folder
/// beside the brain (a file named `zepa` and a folder named
/// `zepa` cannot share one directory) — then the flat layout,
/// then both again under `../Resources` (macOS app bundle).
pub fn bundled_pair_layouts(windows: bool) -> Vec<(String, String)> {
    let bin = if windows { "zepa.exe" } else { "zepa" };
    let mut layouts = Vec::new();
    for base in ["", "../Resources/"] {
        layouts.push((
            format!("{base}zepa/{bin}"),
            format!("{base}zepa/policy-decision.zp"),
        ));
        layouts.push((format!("{base}{bin}"), format!("{base}policy-decision.zp")));
    }
    layouts
}

/// Android split-per-ABI release assets (v0.9.0), best first:
/// arm64-v8a for most phones, armeabi-v7a for older 32-bit ARM,
/// x86_64 for emulators/Chromebooks. There is no universal APK
/// any more; the pre-0.9 universal name stays as a fallback in
/// [`crate::update::preferred_asset_names`] for old releases.
pub const ANDROID_SPLIT_ASSETS: [&str; 3] = [
    "mm-freefall-android-arm64-v8a.apk",
    "mm-freefall-android-armeabi-v7a.apk",
    "mm-freefall-android-x86_64.apk",
];

/// The split asset for one Android ABI name, or `None` for an ABI
/// the release does not ship (never another ABI's file).
pub fn android_asset_for_abi(abi: &str) -> Option<&'static str> {
    match abi.trim() {
        "arm64-v8a" => Some(ANDROID_SPLIT_ASSETS[0]),
        "armeabi-v7a" => Some(ANDROID_SPLIT_ASSETS[1]),
        "x86_64" => Some(ANDROID_SPLIT_ASSETS[2]),
        _ => None,
    }
}

/// Pinned bundled zepa version (v1.3.0; Windows/Linux/macOS).
pub const PINNED_ZEPA_VERSION: &str = "2.15.0";

/// Policy lines (EN, MM) every surface states the same way.
pub fn bundled_policy_lines() -> Vec<(&'static str, &'static str)> {
    vec![
        (
            "Windows/Linux/macOS desktop packages bundle pinned zepa 2.15.0 beside the brain (macOS: Contents/Resources/zepa); the escalate-only bridge is on by default (source: bundled).",
            "Windows/Linux/macOS desktop package တွေမှာ zepa 2.15.0 ကို brain ဘေး ထည့်ပေးထားပြီး (macOS: Contents/Resources/zepa) escalate-only bridge က ပုံမှန် ဖွင့်ထားပါတယ် (source: bundled)။",
        ),
        (
            "MM_FREEFALL_ZEPA=off disables the bridge outright; explicit MM_FREEFALL_ZEPA_BIN/PACK paths win over the bundle (source: env).",
            "MM_FREEFALL_ZEPA=off က bridge ကို လုံးဝ ပိတ်ပါတယ်၊ MM_FREEFALL_ZEPA_BIN/PACK ကိုယ်တိုင် သတ်မှတ်ရင် ပါလာတာထက် ဦးစားပေးပါတယ် (source: env)။",
        ),
        (
            "macOS bundles zepa 2.15.0 (macOS ARM64) in Contents/Resources/zepa beside the brain; Intel Macs have no bundled pair and run the built-in gate alone unless you set the env pair yourself.",
            "macOS မှာ zepa 2.15.0 (macOS ARM64) ကို Contents/Resources/zepa မှာ brain ဘေး ထည့်ပေးထားပါတယ်၊ Intel Mac မှာ ပါလာတဲ့ အတွဲ မရှိလို့ env အတွဲ ကိုယ်တိုင် မသတ်မှတ်ရင် built-in gate တစ်ခုတည်း run ပါတယ်။",
        ),
        (
            "Android ships split-per-ABI APKs (arm64-v8a first) instead of one universal APK, so each download is smaller.",
            "Android က universal APK တစ်ခုအစား split-per-ABI APK တွေ (arm64-v8a အရင်) ပေးလို့ download တစ်ခုချင်း ပိုသေးပါတယ်။",
        ),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn precedence_off_env_bundled_off() {
        // Explicit off wins over everything.
        assert_eq!(
            resolve_zepa_source(true, true, true, true),
            (ZepaSource::Off, ZepaBridgeStatus::Disabled)
        );
        // Env pair wins over the bundle.
        assert_eq!(
            resolve_zepa_source(false, true, true, true),
            (ZepaSource::Env, ZepaBridgeStatus::Ready)
        );
        // Half-set env is misconfigured, never bundle-filled.
        assert_eq!(
            resolve_zepa_source(false, true, false, true),
            (ZepaSource::Env, ZepaBridgeStatus::Misconfigured)
        );
        assert_eq!(
            resolve_zepa_source(false, false, true, true),
            (ZepaSource::Env, ZepaBridgeStatus::Misconfigured)
        );
        // Bundled default, then nothing-found off.
        assert_eq!(
            resolve_zepa_source(false, false, false, true),
            (ZepaSource::Bundled, ZepaBridgeStatus::Ready)
        );
        assert_eq!(
            resolve_zepa_source(false, false, false, false),
            (ZepaSource::Off, ZepaBridgeStatus::Disabled)
        );
        for source in [ZepaSource::Bundled, ZepaSource::Env, ZepaSource::Off] {
            let (en, mm) = source.reason();
            assert!(en.contains(|c: char| c.is_ascii_alphabetic()));
            assert!(mm.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c)));
        }
    }

    #[test]
    fn explicit_off_spellings() {
        for raw in ["off", "OFF", " false ", "0", "no", "disabled"] {
            assert!(zepa_explicit_off(raw), "{raw:?} must mean off");
        }
        for raw in ["", "on", "true", "1", "yes", "bundled"] {
            assert!(!zepa_explicit_off(raw), "{raw:?} must not mean off");
        }
    }

    #[test]
    fn layouts_match_release_package() {
        let linux = bundled_pair_layouts(false);
        assert_eq!(
            linux[0],
            (
                "zepa/zepa".to_string(),
                "zepa/policy-decision.zp".to_string()
            )
        );
        assert_eq!(
            linux[1],
            ("zepa".to_string(), "policy-decision.zp".to_string())
        );
        assert_eq!(linux[2].0, "../Resources/zepa/zepa");
        let windows = bundled_pair_layouts(true);
        assert_eq!(windows[0].0, "zepa/zepa.exe");
        assert_eq!(windows[0].1, "zepa/policy-decision.zp");
    }

    #[test]
    fn android_split_assets() {
        assert_eq!(
            android_asset_for_abi("arm64-v8a"),
            Some("mm-freefall-android-arm64-v8a.apk")
        );
        assert_eq!(
            android_asset_for_abi("armeabi-v7a"),
            Some("mm-freefall-android-armeabi-v7a.apk")
        );
        assert_eq!(
            android_asset_for_abi("x86_64"),
            Some("mm-freefall-android-x86_64.apk")
        );
        assert_eq!(android_asset_for_abi("x86"), None);
        assert_eq!(android_asset_for_abi(""), None);
        assert_eq!(PINNED_ZEPA_VERSION, "2.15.0");
        assert!(bundled_policy_lines()[0].0.contains("Windows/Linux/macOS"));
        assert!(bundled_policy_lines()[2].0.contains("Contents/Resources/zepa"));
        for (en, mm) in bundled_policy_lines() {
            assert!(!en.is_empty());
            assert!(mm.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c)));
        }
    }
}
