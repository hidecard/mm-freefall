//! Update-check rules (Phase 7) — pure semver + asset picking.
//!
//! The Go brain's `update-check` asks GitHub for the latest release
//! and compares versions; this module is the same decision with no
//! network in it: parse/compare semantic versions, decide whether
//! an update exists, and pick the release asset for a platform.
//! Nothing here downloads or installs anything — an update is a
//! name and a link a person acts on, verified against SHA256SUMS.
//! Keep the asset names in sync with `brain/go` (`update.go`), the
//! release workflow, and `zepa/update-voice.zp`.

use std::cmp::Ordering;

use crate::platform::Platform;

/// A parsed semantic version: `v?MAJOR.MINOR.PATCH[-prerelease][+build]`.
/// Build metadata is dropped at parse time (it never affects order).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SemVer {
    pub major: u64,
    pub minor: u64,
    pub patch: u64,
    /// Prerelease identifiers joined by `.`; empty for a release.
    pub prerelease: String,
}

impl SemVer {
    /// Parse a version or release tag (`0.7.0`, `v0.7.0-rc.1+build`).
    /// Anything else is an error with a plain reason — a tag the
    /// core cannot parse is reported, never guessed at.
    pub fn parse(raw: &str) -> Result<SemVer, String> {
        let s = raw.trim();
        let s = s
            .strip_prefix('v')
            .or_else(|| s.strip_prefix('V'))
            .unwrap_or(s);
        if s.is_empty() {
            return Err("empty version".to_string());
        }
        let s = match s.split_once('+') {
            Some((head, build)) => {
                if build.is_empty() {
                    return Err(format!("version {raw:?} has an empty build part"));
                }
                head
            }
            None => s,
        };
        let (core, prerelease) = match s.split_once('-') {
            Some((core, pre)) => {
                if pre.is_empty() {
                    return Err(format!("version {raw:?} has an empty prerelease part"));
                }
                for id in pre.split('.') {
                    if id.is_empty() || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
                        return Err(format!(
                            "version {raw:?} has a bad prerelease identifier {id:?}"
                        ));
                    }
                    if is_numeric(id) && id.len() > 1 && id.starts_with('0') {
                        return Err(format!(
                            "version {raw:?} has a leading zero in prerelease {id:?}"
                        ));
                    }
                }
                (core, pre.to_string())
            }
            None => (s, String::new()),
        };
        let parts: Vec<&str> = core.split('.').collect();
        if parts.len() != 3 {
            return Err(format!("version {raw:?} is not MAJOR.MINOR.PATCH"));
        }
        let mut nums = [0u64; 3];
        for (i, part) in parts.iter().enumerate() {
            if !is_numeric(part) || (part.len() > 1 && part.starts_with('0')) {
                return Err(format!("version {raw:?} has a bad numeric part {part:?}"));
            }
            nums[i] = part
                .parse()
                .map_err(|_| format!("version {raw:?} numeric part {part:?} is too large"))?;
        }
        Ok(SemVer {
            major: nums[0],
            minor: nums[1],
            patch: nums[2],
            prerelease,
        })
    }

    /// Canonical form, no leading `v`, no build metadata.
    pub fn to_string_canonical(&self) -> String {
        if self.prerelease.is_empty() {
            format!("{}.{}.{}", self.major, self.minor, self.patch)
        } else {
            format!(
                "{}.{}.{}-{}",
                self.major, self.minor, self.patch, self.prerelease
            )
        }
    }

    pub fn is_prerelease(&self) -> bool {
        !self.prerelease.is_empty()
    }
}

fn is_numeric(s: &str) -> bool {
    !s.is_empty() && s.chars().all(|c| c.is_ascii_digit())
}

/// Semver ordering: core numbers first; a release outranks its
/// prereleases (`1.0.0 > 1.0.0-rc.1`); prerelease identifiers
/// compare numerically when both numeric (numeric < alphanumeric),
/// lexically otherwise, shorter prefix list is smaller.
pub fn compare(a: &SemVer, b: &SemVer) -> Ordering {
    for (x, y) in [(a.major, b.major), (a.minor, b.minor), (a.patch, b.patch)] {
        match x.cmp(&y) {
            Ordering::Equal => {}
            other => return other,
        }
    }
    match (a.prerelease.is_empty(), b.prerelease.is_empty()) {
        (true, true) => Ordering::Equal,
        (true, false) => Ordering::Greater, // release > prerelease
        (false, true) => Ordering::Less,
        (false, false) => {
            let ai: Vec<&str> = a.prerelease.split('.').collect();
            let bi: Vec<&str> = b.prerelease.split('.').collect();
            for i in 0..ai.len().min(bi.len()) {
                if ai[i] == bi[i] {
                    continue;
                }
                return match (is_numeric(ai[i]), is_numeric(bi[i])) {
                    (true, true) => ai[i]
                        .parse::<u64>()
                        .unwrap_or(u64::MAX)
                        .cmp(&bi[i].parse::<u64>().unwrap_or(u64::MAX)),
                    (true, false) => Ordering::Less,
                    (false, true) => Ordering::Greater,
                    (false, false) => ai[i].cmp(bi[i]),
                };
            }
            ai.len().cmp(&bi.len())
        }
    }
}

/// What an update check concludes. A prerelease/draft latest is
/// never offered, and a newer local build is not "updated" down.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UpdateVerdict {
    UpdateAvailable,
    UpToDate,
    LocalNewer,
    /// The newest thing the server named is a prerelease; not offered.
    PrereleaseNotOffered,
}

impl UpdateVerdict {
    pub fn as_str(&self) -> &'static str {
        match self {
            UpdateVerdict::UpdateAvailable => "update_available",
            UpdateVerdict::UpToDate => "up_to_date",
            UpdateVerdict::LocalNewer => "local_newer",
            UpdateVerdict::PrereleaseNotOffered => "prerelease_not_offered",
        }
    }

    pub fn reason(&self) -> (&'static str, &'static str) {
        match self {
            UpdateVerdict::UpdateAvailable => (
                "An update is available; nothing was downloaded — download it from the release page and verify it against SHA256SUMS.",
                "Update ရပါပြီ; ဘာမှ download မလုပ်ပါ — release page ကနေ ကိုယ်တိုင် download လုပ်ပြီး SHA256SUMS နဲ့ စစ်ပါ။",
            ),
            UpdateVerdict::UpToDate => (
                "Already on the latest release.",
                "နောက်ဆုံး release ကို သုံးနေပါပြီ။",
            ),
            UpdateVerdict::LocalNewer => (
                "This build is newer than the latest published release; nothing to update.",
                "ဒီ build က နောက်ဆုံး release ထက် ပိုသစ်ပါတယ်; update လုပ်စရာ မရှိပါ။",
            ),
            UpdateVerdict::PrereleaseNotOffered => (
                "The newest release is a prerelease, so it is not offered as an update.",
                "နောက်ဆုံး release က prerelease မို့ update အဖြစ် မပြပါ။",
            ),
        }
    }
}

/// Decide from the running version and the latest release tag.
/// `latest_is_prerelease_flag` is the release's own flag (GitHub's
/// `prerelease`/`draft`); either that or a prerelease tag blocks
/// the offer.
pub fn verdict(
    current: &SemVer,
    latest: &SemVer,
    latest_is_prerelease_flag: bool,
) -> UpdateVerdict {
    if latest_is_prerelease_flag || latest.is_prerelease() {
        // Still up-to-date/newer answers stay honest when the
        // prerelease is not ahead of us.
        if compare(latest, current) == Ordering::Greater {
            return UpdateVerdict::PrereleaseNotOffered;
        }
    }
    match compare(latest, current) {
        Ordering::Greater => UpdateVerdict::UpdateAvailable,
        Ordering::Equal => UpdateVerdict::UpToDate,
        Ordering::Less => UpdateVerdict::LocalNewer,
    }
}

/// One downloadable file on a release. The check only names it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReleaseAsset {
    pub name: String,
    pub url: String,
    pub size: u64,
}

/// Asset names to offer per platform, best first — the app bundle
/// exactly as the release workflow names it, then the brain binary.
/// `SHA256SUMS` is never an update asset (it verifies the download),
/// and iOS/other get no asset: there is nothing honest to offer.
pub fn preferred_asset_names(platform: Platform) -> &'static [&'static str] {
    match platform {
        // Split-per-ABI APKs since v0.9.0 (arm64 first, smaller
        // downloads); the pre-0.9 universal name stays last so
        // old releases still resolve.
        Platform::Android => &[
            "mm-freefall-android-arm64-v8a.apk",
            "mm-freefall-android-armeabi-v7a.apk",
            "mm-freefall-android-x86_64.apk",
            "mm-freefall-android.apk",
        ],
        Platform::Windows => &["mm-freefall-windows.zip", "mm-freefall-brain-windows.exe"],
        Platform::MacOs => &["mm-freefall-macos.zip", "mm-freefall-brain-macos"],
        Platform::Linux => &["mm-freefall-linux.tar.gz", "mm-freefall-brain-linux"],
        Platform::Ios | Platform::Other => &[],
    }
}

/// Pick the asset for a platform: preferred name present in the
/// release, else `None` — never another platform's file.
pub fn pick_asset(platform: Platform, assets: &[ReleaseAsset]) -> Option<&ReleaseAsset> {
    for want in preferred_asset_names(platform) {
        if let Some(asset) = assets.iter().find(|a| a.name == *want) {
            return Some(asset);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(s: &str) -> SemVer {
        SemVer::parse(s).expect("valid version")
    }

    #[test]
    fn semver_ordering_chain() {
        let ordered = [
            "0.6.0",
            "0.6.1",
            "0.7.0-alpha",
            "0.7.0-alpha.1",
            "0.7.0-alpha.beta",
            "0.7.0-beta",
            "0.7.0-beta.2",
            "0.7.0-beta.11",
            "0.7.0-rc.1",
            "0.7.0",
            "0.10.0",
            "1.0.0",
            "2.0.0",
        ];
        for pair in ordered.windows(2) {
            assert_eq!(
                compare(&v(pair[0]), &v(pair[1])),
                Ordering::Less,
                "{} < {}",
                pair[0],
                pair[1]
            );
            assert_eq!(compare(&v(pair[1]), &v(pair[0])), Ordering::Greater);
        }
        assert_eq!(compare(&v("v0.7.0+build.5"), &v("0.7.0")), Ordering::Equal);
        assert_eq!(v("v0.7.0+build").to_string_canonical(), "0.7.0");
        assert!(v("0.7.0-rc.1").is_prerelease() && !v("0.7.0").is_prerelease());
    }

    #[test]
    fn semver_rejects_garbage() {
        for bad in [
            "",
            "0.7",
            "0.7.0.1",
            "v01.2.3",
            "0.7.x",
            "0.7.0-",
            "0.7.0-alpha..1",
            "latest",
        ] {
            assert!(SemVer::parse(bad).is_err(), "{bad:?} must not parse");
        }
    }

    #[test]
    fn verdicts() {
        assert_eq!(
            verdict(&v("0.7.0"), &v("0.8.0"), false),
            UpdateVerdict::UpdateAvailable
        );
        assert_eq!(
            verdict(&v("0.8.0"), &v("v0.8.0"), false),
            UpdateVerdict::UpToDate
        );
        assert_eq!(
            verdict(&v("0.9.0"), &v("0.8.0"), false),
            UpdateVerdict::LocalNewer
        );
        assert_eq!(
            verdict(&v("0.7.0"), &v("0.8.0-rc.1"), false),
            UpdateVerdict::PrereleaseNotOffered
        );
        assert_eq!(
            verdict(&v("0.7.0"), &v("9.0.0"), true),
            UpdateVerdict::PrereleaseNotOffered
        );
        for verdict in [
            UpdateVerdict::UpdateAvailable,
            UpdateVerdict::UpToDate,
            UpdateVerdict::LocalNewer,
            UpdateVerdict::PrereleaseNotOffered,
        ] {
            let (en, mm) = verdict.reason();
            assert!(en.contains(|c: char| c.is_ascii_alphabetic()));
            assert!(mm.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c)));
            assert!(!verdict.as_str().is_empty());
        }
        assert!(UpdateVerdict::UpdateAvailable
            .reason()
            .0
            .contains("nothing was downloaded"));
    }

    #[test]
    fn asset_pick_by_platform() {
        let assets: Vec<ReleaseAsset> = [
            "SHA256SUMS",
            "mm-freefall-windows.zip",
            "mm-freefall-android-armeabi-v7a.apk",
            "mm-freefall-android-arm64-v8a.apk",
            "mm-freefall-android-x86_64.apk",
            "mm-freefall-macos.zip",
            "mm-freefall-linux.tar.gz",
            "mm-freefall-brain-linux",
        ]
        .iter()
        .map(|name| ReleaseAsset {
            name: name.to_string(),
            url: format!("https://example.invalid/{name}"),
            size: 1,
        })
        .collect();
        assert_eq!(
            pick_asset(Platform::Android, &assets).map(|a| a.name.as_str()),
            Some("mm-freefall-android-arm64-v8a.apk")
        );
        assert_eq!(
            pick_asset(Platform::Windows, &assets).map(|a| a.name.as_str()),
            Some("mm-freefall-windows.zip")
        );
        assert_eq!(
            pick_asset(Platform::MacOs, &assets).map(|a| a.name.as_str()),
            Some("mm-freefall-macos.zip")
        );
        // App bundle before the brain fallback.
        assert_eq!(
            pick_asset(Platform::Linux, &assets).map(|a| a.name.as_str()),
            Some("mm-freefall-linux.tar.gz")
        );
        assert_eq!(pick_asset(Platform::Ios, &assets), None);
        assert_eq!(pick_asset(Platform::Other, &assets), None);
        // Fallback only, and never another platform's file.
        let only: Vec<ReleaseAsset> = ["SHA256SUMS", "mm-freefall-brain-linux"]
            .iter()
            .map(|name| ReleaseAsset {
                name: name.to_string(),
                url: String::new(),
                size: 0,
            })
            .collect();
        assert_eq!(
            pick_asset(Platform::Linux, &only).map(|a| a.name.as_str()),
            Some("mm-freefall-brain-linux")
        );
        assert_eq!(pick_asset(Platform::Windows, &only), None);
        // Split order: armeabi before x86_64 before universal.
        let split: Vec<ReleaseAsset> = [
            "mm-freefall-android.apk",
            "mm-freefall-android-x86_64.apk",
            "mm-freefall-android-armeabi-v7a.apk",
        ]
        .iter()
        .map(|name| ReleaseAsset {
            name: name.to_string(),
            url: String::new(),
            size: 0,
        })
        .collect();
        assert_eq!(
            pick_asset(Platform::Android, &split).map(|a| a.name.as_str()),
            Some("mm-freefall-android-armeabi-v7a.apk")
        );
        let universal_only: Vec<ReleaseAsset> = vec![ReleaseAsset {
            name: "mm-freefall-android.apk".to_string(),
            url: String::new(),
            size: 0,
        }];
        assert_eq!(
            pick_asset(Platform::Android, &universal_only).map(|a| a.name.as_str()),
            Some("mm-freefall-android.apk")
        );
    }
}
