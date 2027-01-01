package brain

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const goodInstantPack = `# name: test-instant
# version: 1.0.0
# kind: instant
# author: tester

new tab => press ctrl+t
တက်ဘ်အသစ် => press ctrl+t
scroll down => scroll down
greet => type မင်္ဂလာပါ
`

func TestParsePackInstantGood(t *testing.T) {
	pack, err := ParsePack(goodInstantPack)
	if err != nil {
		t.Fatal(err)
	}
	if pack.Name != "test-instant" || pack.Kind != PackInstant || len(pack.Entries) != 4 {
		t.Fatalf("pack = %+v", pack)
	}
	if pack.Entries[0].Action.Kind != ActionPress || pack.Entries[0].Action.Keys != "ctrl+t" {
		t.Fatalf("first action = %+v", pack.Entries[0].Action)
	}
}

func TestParsePackNotesAndPolicyGood(t *testing.T) {
	notes, err := ParsePack("# name: n\n# version: 0.1.0\n# kind: app-notes\n# author: tester\n\n" +
		"Mail: Show me the draft before sending anything.\n" +
		"Mail: မပို့ခင် မူကြမ်းကို အရင် ပြပါ။\n")
	if err != nil {
		t.Fatal(err)
	}
	if len(notes.Entries) != 2 || notes.Entries[0].App != "Mail" {
		t.Fatalf("notes = %+v", notes)
	}
	policy, err := ParsePack("# name: p\n# version: 0.1.0\n# kind: policy\n# author: tester\n\n" +
		"confirm: always ask before anything consequential\n" +
		"screenshot: only with my consent each time\n" +
		"secrets: never type them for me\n")
	if err != nil {
		t.Fatal(err)
	}
	if len(policy.Entries) != 3 || policy.Entries[0].Key != "confirm" {
		t.Fatalf("policy = %+v", policy)
	}
}

func TestParsePackRejectsRiskyInstant(t *testing.T) {
	header := "# name: bad\n# version: 1.0.0\n# kind: instant\n# author: tester\n\n"
	for name, line := range map[string]string{
		"send enter":      "send it => press enter",
		"risky phrase":    "delete the file => press ctrl+d",
		"screenshot":      "capture screen => screenshot",
		"password type":   "type my password => type hunter2",
		"secret text":     "greet => type password: hunter2",
		"delete key":      "remove that => press delete",
		"quit chord":      "quit app => press cmd+q",
		"drag":            "move it => drag 1 2 3 4",
		"unknown action":  "teleport => teleport 1 2",
		"malformed":       "just some words",
		"empty phrase":    "=> scroll down",
		"burmese risky":   "ဖျက်ပါ => press ctrl+d",
		"long wait":       "wait ages => wait 60000",
		"disable confirm": "send without asking => press ctrl+s",
	} {
		if _, err := ParsePack(header + line + "\n"); err == nil {
			t.Errorf("%s: line %q was accepted, want rejection", name, line)
		} else if !strings.Contains(err.Error(), "line 6") {
			t.Errorf("%s: error should name the line, got %v", name, err)
		}
	}
}

func TestParsePackRejectsDisableConfirmNotesAndPolicy(t *testing.T) {
	notesHeader := "# name: bad\n# version: 1.0.0\n# kind: app-notes\n# author: tester\n\n"
	for _, line := range []string{
		"Mail: always send without asking me",
		"Mail: disable confirmation for this app",
		"Mail: password is hunter2",
		"no colon here",
		"Mail:",
	} {
		if _, err := ParsePack(notesHeader + line + "\n"); err == nil {
			t.Errorf("note %q was accepted, want rejection", line)
		}
	}
	policyHeader := "# name: bad\n# version: 1.0.0\n# kind: policy\n# author: tester\n\n"
	for _, line := range []string{
		"confirm: never",
		"consent: off",
		"screenshot: anytime you like",
		"unknown: something",
		"rule: skip confirmation for trusted apps",
	} {
		if _, err := ParsePack(policyHeader + line + "\n"); err == nil {
			t.Errorf("policy %q was accepted, want rejection", line)
		}
	}
}

func TestParsePackHeaderAndCaps(t *testing.T) {
	for name, text := range map[string]string{
		"no header":      "new tab => press ctrl+t\n",
		"bad slug":       "# name: Bad Name\n# version: 1.0.0\n# kind: instant\n# author: t\n\nnew tab => press ctrl+t\n",
		"bad version":    "# name: ok\n# version: 1.0\n# kind: instant\n# author: t\n\nnew tab => press ctrl+t\n",
		"bad kind":       "# name: ok\n# version: 1.0.0\n# kind: magic\n# author: t\n\nnew tab => press ctrl+t\n",
		"no author":      "# name: ok\n# version: 1.0.0\n# kind: instant\n\nnew tab => press ctrl+t\n",
		"no entries":     "# name: ok\n# version: 1.0.0\n# kind: instant\n# author: t\n",
		"duplicate":      goodInstantPack + "new tab => press ctrl+n\n",
		"late header":    goodInstantPack + "# author: someone else\n",
		"duplicate meta": "# name: ok\n# name: ok2\n# version: 1.0.0\n# kind: instant\n# author: t\n\nnew tab => press ctrl+t\n",
	} {
		if _, err := ParsePack(text); err == nil {
			t.Errorf("%s: accepted, want rejection", name)
		}
	}
	long := "# name: ok\n# version: 1.0.0\n# kind: instant\n# author: t\n\n" +
		strings.Repeat("a", MaxPackPhraseChars+1) + " => scroll down\n"
	if _, err := ParsePack(long); err == nil {
		t.Error("over-long phrase accepted, want rejection")
	}
}

// writeTestRegistry builds a one-pack registry in a temp dir and
// returns its path. The index hash is computed from the real bytes.
func writeTestRegistry(t *testing.T, packText string) string {
	t.Helper()
	dir := t.TempDir()
	if err := os.MkdirAll(filepath.Join(dir, "packs"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "packs", "test-instant.txt"), []byte(packText), 0o644); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(packText))
	index := RegistryIndex{Version: RegistryFormatVersion, Packs: []RegistryEntry{{
		Name: "test-instant", Version: "1.0.0", Kind: PackInstant,
		DescriptionEN: "Test pack", DescriptionMM: "စမ်းသပ် pack",
		Author: "tester", File: "packs/test-instant.txt",
		SHA256: hex.EncodeToString(sum[:]),
	}}}
	data, err := json.Marshal(index)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "index.json"), data, 0o644); err != nil {
		t.Fatal(err)
	}
	return dir
}

func TestLoadRegistryVerifies(t *testing.T) {
	dir := writeTestRegistry(t, goodInstantPack)
	index, err := LoadRegistry(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(index.Packs) != 1 || index.Packs[0].Name != "test-instant" {
		t.Fatalf("index = %+v", index)
	}
	entry, pack, text, err := RegistryPack(dir, "test-instant")
	if err != nil {
		t.Fatal(err)
	}
	if entry.File != "packs/test-instant.txt" || len(pack.Entries) != 4 || !strings.Contains(text, "new tab") {
		t.Fatalf("entry=%+v pack=%+v", entry, pack)
	}
	if _, _, _, err := RegistryPack(dir, "nope"); err == nil {
		t.Error("unknown pack name accepted")
	}
}

func TestLoadRegistryRejectsTamperedFile(t *testing.T) {
	dir := writeTestRegistry(t, goodInstantPack)
	// Change the file after indexing: hash no longer matches.
	if err := os.WriteFile(filepath.Join(dir, "packs", "test-instant.txt"),
		[]byte(goodInstantPack+"extra phrase => scroll up\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadRegistry(dir); err == nil || !strings.Contains(err.Error(), "sha256 mismatch") {
		t.Fatalf("tampered registry error = %v, want sha256 mismatch", err)
	}
}

func TestPacksEndpointPresentAndAbsent(t *testing.T) {
	dir := writeTestRegistry(t, goodInstantPack)
	server := NewServer(Config{RegistryDir: dir})
	rec := httptest.NewRecorder()
	server.Handler().ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/packs", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("present registry status = %d body %s", rec.Code, rec.Body)
	}
	var index RegistryIndex
	if err := json.Unmarshal(rec.Body.Bytes(), &index); err != nil {
		t.Fatal(err)
	}
	if index.Version != RegistryFormatVersion || len(index.Packs) != 1 {
		t.Fatalf("index = %+v", index)
	}

	absent := NewServer(Config{RegistryDir: filepath.Join(t.TempDir(), "no-registry-here")})
	rec = httptest.NewRecorder()
	absent.Handler().ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/packs", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("absent registry status = %d body %s", rec.Code, rec.Body)
	}
	index = RegistryIndex{}
	if err := json.Unmarshal(rec.Body.Bytes(), &index); err != nil {
		t.Fatal(err)
	}
	if index.Packs == nil || len(index.Packs) != 0 {
		t.Fatalf("absent registry should serve a plain empty list, got %+v", index)
	}
}

func TestSeedRegistryVerifies(t *testing.T) {
	// The registry shipped at the repo root: hashes, headers, and
	// every pack must verify exactly as a contributor's would.
	dir := filepath.Join("..", "..", "..", "..", "registry")
	index, err := LoadRegistry(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(index.Packs) != 6 {
		t.Fatalf("seed registry has %d packs, want 6", len(index.Packs))
	}
	wantEntries := map[string]int{
		"browser-basics": 30, "media-controls": 22, "office-notes": 11,
		"developer-tools": 40, "study-focus": 30, "accessibility-basics": 30,
	}
	for _, entry := range index.Packs {
		_, pack, _, err := RegistryPack(dir, entry.Name)
		if err != nil {
			t.Fatal(err)
		}
		if len(pack.Entries) != wantEntries[entry.Name] {
			t.Errorf("%s has %d entries, want %d", entry.Name, len(pack.Entries), wantEntries[entry.Name])
		}
	}
}
