package brain

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestParseAndCompareSemVer(t *testing.T) {
	ordered := []string{
		"0.6.0", "0.6.1", "0.7.0-alpha", "0.7.0-alpha.1", "0.7.0-alpha.beta",
		"0.7.0-beta", "0.7.0-beta.2", "0.7.0-beta.11", "0.7.0-rc.1", "0.7.0",
		"0.10.0", "1.0.0", "2.0.0",
	}
	for i := 0; i+1 < len(ordered); i++ {
		a, err := ParseSemVer(ordered[i])
		if err != nil {
			t.Fatalf("%s: %v", ordered[i], err)
		}
		b, err := ParseSemVer("v" + ordered[i+1]) // leading v accepted
		if err != nil {
			t.Fatalf("%s: %v", ordered[i+1], err)
		}
		if CompareSemVer(a, b) != -1 || CompareSemVer(b, a) != 1 || CompareSemVer(a, a) != 0 {
			t.Errorf("order %s < %s broken", ordered[i], ordered[i+1])
		}
	}
	// Build metadata never affects ordering.
	a, _ := ParseSemVer("v0.7.0+build.5")
	b, _ := ParseSemVer("0.7.0")
	if CompareSemVer(a, b) != 0 || a.String() != "0.7.0" {
		t.Errorf("build metadata: %v vs %v", a, b)
	}
	for _, bad := range []string{"", "0.7", "0.7.0.1", "v01.2.3", "0.7.x", "0.7.0-", "0.7.0-alpha..1", "latest"} {
		if _, err := ParseSemVer(bad); err == nil {
			t.Errorf("%q should not parse as semver", bad)
		}
	}
}

func TestPickReleaseAssetByPlatform(t *testing.T) {
	assets := []ReleaseAsset{
		{Name: "SHA256SUMS", URL: "https://example.invalid/SHA256SUMS"},
		{Name: "mm-freefall-windows.zip"},
		{Name: "mm-freefall-android-armeabi-v7a.apk"},
		{Name: "mm-freefall-android-arm64-v8a.apk"},
		{Name: "mm-freefall-android-x86_64.apk"},
		{Name: "mm-freefall-macos.zip"},
		{Name: "mm-freefall-linux.tar.gz"},
		{Name: "mm-freefall-brain-linux"},
	}
	want := map[string]string{
		"android": "mm-freefall-android-arm64-v8a.apk", // split APK, arm64 first
		"windows": "mm-freefall-windows.zip",
		"darwin":  "mm-freefall-macos.zip", // GOOS name normalised
		"macos":   "mm-freefall-macos.zip",
		"linux":   "mm-freefall-linux.tar.gz", // app bundle before brain
	}
	for platform, name := range want {
		got := PickReleaseAsset(platform, assets)
		if got == nil || got.Name != name {
			t.Errorf("%s: picked %+v, want %s", platform, got, name)
		}
	}
	for _, platform := range []string{"ios", "plan9", ""} {
		if got := PickReleaseAsset(platform, assets); got != nil {
			t.Errorf("%s: picked %+v, want none", platform, got)
		}
	}
	// Brain binary is the fallback; SHA256SUMS is never picked.
	only := []ReleaseAsset{{Name: "SHA256SUMS"}, {Name: "mm-freefall-brain-linux"}}
	if got := PickReleaseAsset("linux", only); got == nil || got.Name != "mm-freefall-brain-linux" {
		t.Errorf("linux fallback: %+v", got)
	}
	if got := PickReleaseAsset("windows", only); got != nil {
		t.Errorf("windows must not get the linux brain: %+v", got)
	}
	// Split-APK order (v0.9.0): arm64-v8a, then armeabi-v7a, then
	// x86_64, then the pre-0.9 universal name for old releases.
	for _, tc := range []struct {
		names []string
		want  string
	}{
		{[]string{"mm-freefall-android-x86_64.apk", "mm-freefall-android-armeabi-v7a.apk"},
			"mm-freefall-android-armeabi-v7a.apk"},
		{[]string{"mm-freefall-android.apk", "mm-freefall-android-x86_64.apk"},
			"mm-freefall-android-x86_64.apk"},
		{[]string{"mm-freefall-android.apk"}, "mm-freefall-android.apk"},
	} {
		var split []ReleaseAsset
		for _, name := range tc.names {
			split = append(split, ReleaseAsset{Name: name})
		}
		if got := PickReleaseAsset("android", split); got == nil || got.Name != tc.want {
			t.Errorf("android split pick %v: %+v, want %s", tc.names, got, tc.want)
		}
	}
}

func fakeReleaseServer(t *testing.T, status int, body string, sawAuth *string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if sawAuth != nil {
			*sawAuth = r.Header.Get("Authorization")
		}
		if r.Method != http.MethodGet {
			t.Errorf("update check method = %s, want GET only", r.Method)
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_, _ = w.Write([]byte(body))
	}))
	t.Cleanup(srv.Close)
	return srv
}

const fakeReleaseJSON = `{
  "tag_name": "v0.8.0",
  "html_url": "https://github.com/hidecard/mm-freefall/releases/tag/v0.8.0",
  "draft": false, "prerelease": false,
  "assets": [
    {"name": "mm-freefall-android.apk", "browser_download_url": "https://example.invalid/android.apk", "size": 123},
    {"name": "mm-freefall-linux.tar.gz", "browser_download_url": "https://example.invalid/linux.tgz", "size": 456},
    {"name": "SHA256SUMS", "browser_download_url": "https://example.invalid/SHA256SUMS", "size": 10}
  ]
}`

func TestCheckForUpdateAgainstFakeGitHub(t *testing.T) {
	var auth string
	srv := fakeReleaseServer(t, http.StatusOK, fakeReleaseJSON, &auth)
	report, err := CheckForUpdate(context.Background(), nil, srv.URL, "0.7.0", "linux")
	if err != nil {
		t.Fatal(err)
	}
	if !report.UpdateAvailable || report.Latest != "0.8.0" || report.Current != "0.7.0" {
		t.Errorf("report: %+v", report)
	}
	if report.Asset == nil || report.Asset.Name != "mm-freefall-linux.tar.gz" {
		t.Errorf("asset: %+v", report.Asset)
	}
	if !strings.Contains(report.Note, "nothing was downloaded") {
		t.Errorf("note must say check-only: %q", report.Note)
	}
	if auth != "" {
		t.Error("update check must never send an Authorization header")
	}

	// Same version: no update. Newer local build: no update.
	for _, current := range []string{"0.8.0", "v0.9.0"} {
		report, err = CheckForUpdate(context.Background(), nil, srv.URL, current, "android")
		if err != nil || report.UpdateAvailable || report.Asset != nil {
			t.Errorf("current %s: %+v err=%v", current, report, err)
		}
	}
	// Platform with no asset in this release: update named, asset nil.
	report, err = CheckForUpdate(context.Background(), nil, srv.URL, "0.7.0", "windows")
	if err != nil || !report.UpdateAvailable || report.Asset != nil ||
		!strings.Contains(report.Note, "no asset for platform windows") {
		t.Errorf("windows report: %+v err=%v", report, err)
	}
}

func TestCheckForUpdateRefusalsAndErrors(t *testing.T) {
	// Plain http off loopback, and credentials, are refused before any request.
	for _, raw := range []string{
		"http://example.com/releases/latest",
		"https://user:pass@api.github.com/repos/x/y/releases/latest",
		"ftp://example.com/x",
		"not a url",
	} {
		if _, err := CheckForUpdate(context.Background(), nil, raw, "0.7.0", "linux"); err == nil {
			t.Errorf("%s should be refused", raw)
		}
	}
	if err := ValidateUpdateAPIURL(DefaultUpdateAPIURL); err != nil {
		t.Errorf("default API URL must validate: %v", err)
	}
	// Rate limit and bad tag are plain errors, not "no update".
	srv := fakeReleaseServer(t, http.StatusForbidden, `{"message":"rate limited"}`, nil)
	if _, err := CheckForUpdate(context.Background(), nil, srv.URL, "0.7.0", "linux"); err == nil ||
		!strings.Contains(err.Error(), "rate limit") {
		t.Errorf("403 should explain the rate limit: %v", err)
	}
	srv2 := fakeReleaseServer(t, http.StatusOK, `{"tag_name":"nightly"}`, nil)
	if _, err := CheckForUpdate(context.Background(), nil, srv2.URL, "0.7.0", "linux"); err == nil ||
		!strings.Contains(err.Error(), "nightly") {
		t.Errorf("bad tag should be reported: %v", err)
	}
	// A prerelease named by the server is never offered.
	srv3 := fakeReleaseServer(t, http.StatusOK,
		fmt.Sprintf(`{"tag_name":"v9.0.0","prerelease":true,"assets":[]}`), nil)
	report, err := CheckForUpdate(context.Background(), nil, srv3.URL, "0.7.0", "linux")
	if err != nil || report.UpdateAvailable {
		t.Errorf("prerelease must not be offered: %+v err=%v", report, err)
	}
}
