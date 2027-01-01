package brain

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// Update check (Phase 7, 0.7.0) is check-only by design: it asks the
// GitHub releases API for the latest release metadata, compares the
// tag with the running version, and names the asset for this
// platform. It never downloads, installs, or runs anything — the
// person downloads from the release page and verifies SHA256SUMS
// themselves (builds are unsigned; see docs/PLAN.md). No API key or
// token is ever sent: the planner keys in the environment are not
// GitHub credentials and must not travel with this request.

const (
	// DefaultUpdateAPIURL is the GitHub API endpoint for the latest
	// (non-draft, non-prerelease) Mm Freefall release.
	DefaultUpdateAPIURL = "https://api.github.com/repos/hidecard/mm-freefall/releases/latest"
	// UpdateReleasesURL is the human release page the check points at.
	UpdateReleasesURL = "https://github.com/hidecard/mm-freefall/releases"
)

// SemVer is a parsed semantic version: v?MAJOR.MINOR.PATCH with an
// optional -prerelease and +build (build is ignored when comparing,
// per semver.org). The same rules live in the Rust core
// (core/rust/src/update.rs) and, in integer-triple form, in
// zepa/update-voice.zp.
type SemVer struct {
	Major, Minor, Patch int
	Pre                 string // prerelease identifiers, "" for a release
}

// ParseSemVer parses "0.7.0", "v0.7.0", "v0.7.0-beta.1+build" and
// rejects anything else — a tag the brain cannot parse is reported,
// never guessed at. Leading zeroes in numeric parts are rejected,
// as semver requires.
func ParseSemVer(raw string) (SemVer, error) {
	s := strings.TrimSpace(raw)
	s = strings.TrimPrefix(s, "v")
	s = strings.TrimPrefix(s, "V")
	if s == "" {
		return SemVer{}, fmt.Errorf("empty version")
	}
	if i := strings.IndexByte(s, '+'); i >= 0 {
		if i == len(s)-1 {
			return SemVer{}, fmt.Errorf("version %q has an empty build part", raw)
		}
		s = s[:i] // build metadata never affects ordering
	}
	var v SemVer
	if i := strings.IndexByte(s, '-'); i >= 0 {
		v.Pre = s[i+1:]
		s = s[:i]
		if v.Pre == "" {
			return SemVer{}, fmt.Errorf("version %q has an empty prerelease part", raw)
		}
		for _, id := range strings.Split(v.Pre, ".") {
			if id == "" || !validSemVerIdent(id) {
				return SemVer{}, fmt.Errorf("version %q has a bad prerelease identifier %q", raw, id)
			}
			if isNumericIdent(id) && len(id) > 1 && id[0] == '0' {
				return SemVer{}, fmt.Errorf("version %q has a leading zero in prerelease %q", raw, id)
			}
		}
	}
	parts := strings.Split(s, ".")
	if len(parts) != 3 {
		return SemVer{}, fmt.Errorf("version %q is not MAJOR.MINOR.PATCH", raw)
	}
	nums := make([]int, 3)
	for i, p := range parts {
		if p == "" || !isNumericIdent(p) || (len(p) > 1 && p[0] == '0') {
			return SemVer{}, fmt.Errorf("version %q has a bad numeric part %q", raw, p)
		}
		n, err := strconv.Atoi(p)
		if err != nil {
			return SemVer{}, fmt.Errorf("version %q: %v", raw, err)
		}
		nums[i] = n
	}
	v.Major, v.Minor, v.Patch = nums[0], nums[1], nums[2]
	return v, nil
}

func isNumericIdent(s string) bool {
	for _, c := range s {
		if c < '0' || c > '9' {
			return false
		}
	}
	return s != ""
}

func validSemVerIdent(s string) bool {
	for _, c := range s {
		ok := c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '-'
		if !ok {
			return false
		}
	}
	return s != ""
}

// String renders the canonical form, without a leading v or build.
func (v SemVer) String() string {
	s := fmt.Sprintf("%d.%d.%d", v.Major, v.Minor, v.Patch)
	if v.Pre != "" {
		s += "-" + v.Pre
	}
	return s
}

// CompareSemVer orders two versions: -1, 0 or +1. A release outranks
// its prereleases (1.0.0 > 1.0.0-rc.1); prerelease identifiers
// compare numerically when both numeric, lexically otherwise, and a
// shorter identifier list is smaller when it is a prefix.
func CompareSemVer(a, b SemVer) int {
	for _, pair := range [][2]int{{a.Major, b.Major}, {a.Minor, b.Minor}, {a.Patch, b.Patch}} {
		if pair[0] != pair[1] {
			return cmpInt(pair[0], pair[1])
		}
	}
	if a.Pre == b.Pre {
		return 0
	}
	if a.Pre == "" {
		return 1 // release > prerelease
	}
	if b.Pre == "" {
		return -1
	}
	ai, bi := strings.Split(a.Pre, "."), strings.Split(b.Pre, ".")
	for i := 0; i < len(ai) && i < len(bi); i++ {
		if ai[i] == bi[i] {
			continue
		}
		an, bn := isNumericIdent(ai[i]), isNumericIdent(bi[i])
		switch {
		case an && bn:
			x, _ := strconv.Atoi(ai[i])
			y, _ := strconv.Atoi(bi[i])
			return cmpInt(x, y)
		case an:
			return -1 // numeric < alphanumeric
		case bn:
			return 1
		default:
			return strings.Compare(ai[i], bi[i])
		}
	}
	return cmpInt(len(ai), len(bi))
}

func cmpInt(a, b int) int {
	if a < b {
		return -1
	}
	if a > b {
		return 1
	}
	return 0
}

// ReleaseAsset is one downloadable file on a GitHub release. The
// check only ever names it; downloading stays a human action.
type ReleaseAsset struct {
	Name string `json:"name"`
	URL  string `json:"browser_download_url"`
	Size int64  `json:"size"`
}

// PreferredAssetNames lists, per platform, the release asset to
// offer first — the app bundle, exactly as the release workflow
// names it. SHA256SUMS is deliberately never an "update asset": it
// is the checksum file to verify the download against.
func PreferredAssetNames(platform string) []string {
	switch NormalizePlatform(platform) {
	case "android":
		// Split-per-ABI APKs since v0.9.0 (smaller downloads):
		// arm64-v8a first (most phones), then armeabi-v7a (older
		// 32-bit), x86_64 (emulators/Chromebooks), then the old
		// universal name so pre-0.9 releases still resolve.
		return []string{
			"mm-freefall-android-arm64-v8a.apk",
			"mm-freefall-android-armeabi-v7a.apk",
			"mm-freefall-android-x86_64.apk",
			"mm-freefall-android.apk",
		}
	case "windows":
		return []string{"mm-freefall-windows.zip", "mm-freefall-brain-windows.exe"}
	case "macos":
		return []string{"mm-freefall-macos.zip", "mm-freefall-brain-macos"}
	case "linux":
		return []string{"mm-freefall-linux.tar.gz", "mm-freefall-brain-linux"}
	}
	return nil // ios / other: no downloadable asset is offered
}

// NormalizePlatform maps GOOS and friendly names onto the matrix
// names used across surfaces (darwin -> macos).
func NormalizePlatform(platform string) string {
	switch strings.ToLower(strings.TrimSpace(platform)) {
	case "android":
		return "android"
	case "windows", "win32":
		return "windows"
	case "macos", "mac-os", "darwin", "osx":
		return "macos"
	case "linux":
		return "linux"
	case "ios":
		return "ios"
	}
	return "other"
}

// PickReleaseAsset returns the preferred asset for a platform, or
// nil when the release carries none for it (never another
// platform's file, never SHA256SUMS).
func PickReleaseAsset(platform string, assets []ReleaseAsset) *ReleaseAsset {
	for _, want := range PreferredAssetNames(platform) {
		for i := range assets {
			if assets[i].Name == want {
				return &assets[i]
			}
		}
	}
	return nil
}

// UpdateReport is the whole answer of an update check.
type UpdateReport struct {
	Current         string        `json:"current"`
	Latest          string        `json:"latest"`
	UpdateAvailable bool          `json:"update_available"`
	Platform        string        `json:"platform"`
	Asset           *ReleaseAsset `json:"asset,omitempty"`
	ReleaseURL      string        `json:"release_url"`
	Note            string        `json:"note"`
}

// ValidateUpdateAPIURL keeps the check pointed at a place the person
// chose: https anywhere, or plain http only on literal loopback
// (tests, a local mirror). Credentials in the URL are refused — the
// check sends no key and needs none.
func ValidateUpdateAPIURL(raw string) error {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Host == "" {
		return fmt.Errorf("update API URL %q is not a valid URL", raw)
	}
	if u.User != nil {
		return fmt.Errorf("update API URL must not contain credentials; the check sends no key")
	}
	switch u.Scheme {
	case "https":
		return nil
	case "http":
		switch strings.ToLower(u.Hostname()) {
		case "127.0.0.1", "::1", "localhost":
			return nil
		}
		return fmt.Errorf("update API URL over http is only allowed on loopback (got host %q); use https", u.Hostname())
	}
	return fmt.Errorf("update API URL scheme %q is not https", u.Scheme)
}

type githubRelease struct {
	TagName    string         `json:"tag_name"`
	HTMLURL    string         `json:"html_url"`
	Draft      bool           `json:"draft"`
	Prerelease bool           `json:"prerelease"`
	Assets     []ReleaseAsset `json:"assets"`
}

// CheckForUpdate fetches latest-release metadata from apiURL and
// compares it with current. It performs exactly one GET (plus
// https/loopback redirects, capped), sends no credentials, and
// downloads no asset. client may be nil.
func CheckForUpdate(ctx context.Context, client *http.Client, apiURL, current, platform string) (UpdateReport, error) {
	cur, err := ParseSemVer(current)
	if err != nil {
		return UpdateReport{}, fmt.Errorf("current version: %v", err)
	}
	if apiURL == "" {
		apiURL = DefaultUpdateAPIURL
	}
	if err := ValidateUpdateAPIURL(apiURL); err != nil {
		return UpdateReport{}, err
	}
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	// Redirects must stay on https (or loopback http for a local
	// mirror) and are capped; a redirect is how a metadata check
	// could otherwise be pointed somewhere unexpected.
	guarded := *client
	guarded.CheckRedirect = func(req *http.Request, via []*http.Request) error {
		if len(via) >= 3 {
			return fmt.Errorf("too many redirects checking for updates")
		}
		return ValidateUpdateAPIURL(req.URL.String())
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, apiURL, nil)
	if err != nil {
		return UpdateReport{}, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "mm-freefall-brain/"+Version+" update-check")
	// Deliberately no Authorization header, ever.
	resp, err := guarded.Do(req)
	if err != nil {
		return UpdateReport{}, fmt.Errorf("could not reach the release server to check for updates (nothing was downloaded): %v", err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return UpdateReport{}, fmt.Errorf("could not read the release server's reply")
	}
	if resp.StatusCode != http.StatusOK {
		hint := ""
		if resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusTooManyRequests {
			hint = " (GitHub rate limit; try again later, or look at " + UpdateReleasesURL + ")"
		}
		return UpdateReport{}, fmt.Errorf("release server answered %s%s; no update was downloaded", resp.Status, hint)
	}
	var rel githubRelease
	if err := json.Unmarshal(raw, &rel); err != nil {
		return UpdateReport{}, fmt.Errorf("release server reply was not valid JSON; no update was downloaded")
	}
	latest, err := ParseSemVer(rel.TagName)
	if err != nil {
		return UpdateReport{}, fmt.Errorf("latest release tag %q is not a version the brain understands; check %s yourself", rel.TagName, UpdateReleasesURL)
	}
	plat := NormalizePlatform(platform)
	report := UpdateReport{
		Current:    cur.String(),
		Latest:     latest.String(),
		Platform:   plat,
		ReleaseURL: rel.HTMLURL,
	}
	if report.ReleaseURL == "" {
		report.ReleaseURL = UpdateReleasesURL
	}
	switch {
	case rel.Draft || rel.Prerelease:
		report.Note = "the newest release the server named is a draft/prerelease, so it is not offered as an update"
	case CompareSemVer(latest, cur) > 0:
		report.UpdateAvailable = true
		report.Asset = PickReleaseAsset(plat, rel.Assets)
		if report.Asset != nil {
			report.Note = "update available; nothing was downloaded — download it from the release page and verify it against SHA256SUMS"
		} else {
			report.Note = "update available, but this release has no asset for platform " + plat + "; nothing was downloaded — see the release page"
		}
	case CompareSemVer(latest, cur) == 0:
		report.Note = "already on the latest release"
	default:
		report.Note = "this build is newer than the latest published release (a local or pre-release build); nothing to update"
	}
	return report, nil
}
