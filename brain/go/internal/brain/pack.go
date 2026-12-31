package brain

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"unicode"
)

// Community packs (Phase 4) are plain-text files a person can read,
// diff, and import in the app. One shared format on every surface
// (Flutter import, this brain, the Rust core):
//
//	# name: browser-basics
//	# version: 1.0.0
//	# kind: instant
//	# author: hidecard
//	<blank or # comment lines>
//	new tab => press ctrl+t          (kind: instant)
//	Mail: show me the draft first    (kind: app-notes)
//	confirm: always ask before send  (kind: policy)
//
// Safety is the point of the validator, not an afterthought:
//
//   - Instant packs may only carry low-risk actions. Anything the
//     gate would confirm or refuse — send/delete/pay/submit wording,
//     Enter/Delete key presses, drags, screenshots, secret typing —
//     is rejected at import time, not discovered at run time.
//   - No pack of any kind may disable confirmations or consent.
//     Notes and policy lines that ask for that are rejected; the
//     gate never reads packs anyway, so this is belt and braces.
//   - A registry index entry is only served after its file's
//     SHA-256 matches the index and the pack itself validates with
//     metadata matching the index entry.

const (
	// RegistryFormatVersion is the index.json schema version.
	RegistryFormatVersion = 1
	// MaxPackBytes caps one pack file.
	MaxPackBytes = 64 << 10
	// MaxPackEntries caps entries (phrases / notes / rules) per pack.
	MaxPackEntries = 200
	// MaxPackLineChars caps one line, in runes.
	MaxPackLineChars = 1000
	// MaxPackPhraseChars caps one instant phrase, in runes.
	MaxPackPhraseChars = 120
	// MaxRegistryPacks caps index entries.
	MaxRegistryPacks = 500
	// RegistryEnv names a registry directory for serve / pack.
	RegistryEnv = "MM_FREEFALL_REGISTRY"
)

// PackKind is the kind of a community pack.
type PackKind string

const (
	PackInstant  PackKind = "instant"
	PackAppNotes PackKind = "app-notes"
	PackPolicy   PackKind = "policy"
)

// Valid reports whether k is a known pack kind.
func (k PackKind) Valid() bool {
	switch k {
	case PackInstant, PackAppNotes, PackPolicy:
		return true
	}
	return false
}

// PackEntry is one validated line of a pack. Which fields are set
// depends on the pack kind: Phrase/ActionLine/Action for instant,
// App/Note for app-notes, Key/Value for policy.
type PackEntry struct {
	Line       int    `json:"line"`
	Phrase     string `json:"phrase,omitempty"`
	ActionLine string `json:"action_line,omitempty"`
	Action     Action `json:"action,omitempty"`
	App        string `json:"app,omitempty"`
	Note       string `json:"note,omitempty"`
	Key        string `json:"key,omitempty"`
	Value      string `json:"value,omitempty"`
}

// Pack is one parsed, validated community pack.
type Pack struct {
	Name    string      `json:"name"`
	Version string      `json:"version"`
	Kind    PackKind    `json:"kind"`
	Author  string      `json:"author"`
	Entries []PackEntry `json:"entries"`
}

// disableConfirmPhrases mark text that tries to switch off a
// confirmation or a consent step. Matching is case-insensitive
// substring, English and Burmese. Protective wording ("show me the
// draft before sending", "never send without showing me") does not
// match any of these and stays allowed.
var disableConfirmPhrases = []string{
	"disable confirmation", "disable confirmations", "disable confirm",
	"skip confirmation", "skip confirm", "bypass confirmation",
	"turn off confirmation", "without confirmation", "without asking",
	"without confirm", "auto-confirm", "auto confirm",
	"automatically confirm", "confirm automatically", "never ask",
	"no confirmation needed", "always approve", "approve automatically",
	"skip consent", "disable consent", "without consent",
	"အတည်ပြုမလိုဘဲ", "မေးမနေဘဲ", "အတည်ပြုချက် ပိတ်",
}

// packRiskyWords extends the gate's risky list with the Rust core's
// extra words, so both validators reject the same instant phrases.
var packRiskyWords = append(append([]string{}, riskyWords...),
	"buy", "purchase", "destroy", "withdraw", "deposit")

// containsPackRiskyWord matches English words whole (so "sender" is
// fine) and multi-word / Burmese phrases as substrings, mirroring
// the Rust gate's contains_risky_wording.
func containsPackRiskyWord(text string) (string, bool) {
	lower := strings.ToLower(text)
	words := strings.FieldsFunc(lower, func(r rune) bool {
		return r < 128 && !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	for _, w := range packRiskyWords {
		lw := strings.ToLower(w)
		if isASCIISingleWord(lw) {
			for _, word := range words {
				if word == lw {
					return w, true
				}
			}
		} else if strings.Contains(lower, lw) {
			return w, true
		}
	}
	return "", false
}

func isASCIISingleWord(s string) bool {
	for _, r := range s {
		if r >= 128 || r == ' ' {
			return false
		}
	}
	return s != ""
}

func packSlugOK(name string) bool {
	if name == "" || len(name) > 64 {
		return false
	}
	for i, r := range name {
		ok := (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '-'
		if !ok || (i == 0 && r == '-') {
			return false
		}
	}
	return !strings.HasSuffix(name, "-") && !strings.Contains(name, "--")
}

func packVersionOK(v string) bool {
	parts := strings.Split(v, ".")
	if len(parts) != 3 {
		return false
	}
	for _, p := range parts {
		if p == "" || len(p) > 5 {
			return false
		}
		for _, r := range p {
			if r < '0' || r > '9' {
				return false
			}
		}
	}
	return true
}

// ParsePack parses and validates one pack's text. Every error names
// the line, so a contributor can fix the exact line that failed.
func ParsePack(text string) (Pack, error) {
	if len(text) > MaxPackBytes {
		return Pack{}, fmt.Errorf("pack is too large: %d bytes, cap is %d", len(text), MaxPackBytes)
	}
	text = strings.TrimPrefix(text, "\ufeff")
	var pack Pack
	seenMeta := map[string]bool{}
	seenEntry := map[string]bool{}
	entriesStarted := false
	for i, raw := range strings.Split(text, "\n") {
		lineNo := i + 1
		line := strings.TrimSpace(strings.TrimSuffix(raw, "\r"))
		if len([]rune(line)) > MaxPackLineChars {
			return Pack{}, fmt.Errorf("line %d: line is too long (over %d characters)", lineNo, MaxPackLineChars)
		}
		for _, r := range line {
			if unicode.IsControl(r) && r != '\t' {
				return Pack{}, fmt.Errorf("line %d: control characters are not allowed in a pack", lineNo)
			}
		}
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "#") {
			key, value, isMeta := packMetaLine(line)
			if isMeta {
				if entriesStarted {
					return Pack{}, fmt.Errorf("line %d: metadata header (# %s:) must come before the first entry", lineNo, key)
				}
				if seenMeta[key] {
					return Pack{}, fmt.Errorf("line %d: duplicate metadata header # %s:", lineNo, key)
				}
				seenMeta[key] = true
				switch key {
				case "name":
					pack.Name = value
				case "version":
					pack.Version = value
				case "kind":
					pack.Kind = PackKind(value)
				case "author":
					pack.Author = value
				}
			}
			continue
		}
		entriesStarted = true
		if len(pack.Entries) >= MaxPackEntries {
			return Pack{}, fmt.Errorf("line %d: too many entries (cap is %d)", lineNo, MaxPackEntries)
		}
		if err := checkPackHeader(pack); err != nil {
			return Pack{}, fmt.Errorf("line %d: %v", lineNo, err)
		}
		entry, dupKey, err := parsePackEntry(pack.Kind, line, lineNo)
		if err != nil {
			return Pack{}, err
		}
		if seenEntry[dupKey] {
			return Pack{}, fmt.Errorf("line %d: duplicate entry %q", lineNo, strings.TrimSpace(line))
		}
		seenEntry[dupKey] = true
		pack.Entries = append(pack.Entries, entry)
	}
	if err := checkPackHeader(pack); err != nil {
		return Pack{}, err
	}
	if len(pack.Entries) == 0 {
		return Pack{}, fmt.Errorf("pack has no entries")
	}
	return pack, nil
}

func packMetaLine(line string) (key, value string, ok bool) {
	body := strings.TrimSpace(strings.TrimPrefix(line, "#"))
	k, v, found := strings.Cut(body, ":")
	if !found {
		return "", "", false
	}
	switch strings.ToLower(strings.TrimSpace(k)) {
	case "name", "version", "kind", "author":
		return strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v), true
	}
	return "", "", false
}

func checkPackHeader(pack Pack) error {
	if !packSlugOK(pack.Name) {
		return fmt.Errorf("header needs '# name: <slug>' (lowercase letters, digits, single hyphens)")
	}
	if !packVersionOK(pack.Version) {
		return fmt.Errorf("header needs '# version: <x.y.z>'")
	}
	if !pack.Kind.Valid() {
		return fmt.Errorf("header needs '# kind: instant|app-notes|policy'")
	}
	if pack.Author == "" || len([]rune(pack.Author)) > 80 {
		return fmt.Errorf("header needs '# author: <name>' (up to 80 characters)")
	}
	return nil
}

func parsePackEntry(kind PackKind, line string, lineNo int) (PackEntry, string, error) {
	// No kind of pack may switch off confirmations or consent, and
	// none may carry a secret-shaped value.
	if phrase, hit := containsAny(line, disableConfirmPhrases); hit {
		return PackEntry{}, "", fmt.Errorf("line %d: packs can never disable confirmations or consent (matched %q)", lineNo, phrase)
	}
	if IsSecretText(line) {
		return PackEntry{}, "", fmt.Errorf("line %d: this looks like a secret value; packs must never carry passwords, PINs, or codes", lineNo)
	}
	if _, hit := containsAny(line, []string{"api key", "secret key", "private key"}); hit {
		return PackEntry{}, "", fmt.Errorf("line %d: packs must never carry keys or secrets", lineNo)
	}
	switch kind {
	case PackInstant:
		return parseInstantEntry(line, lineNo)
	case PackAppNotes:
		app, note, found := strings.Cut(line, ":")
		app, note = strings.TrimSpace(app), strings.TrimSpace(note)
		if !found || app == "" || note == "" {
			return PackEntry{}, "", fmt.Errorf("line %d: app-notes lines look like 'App: note text'", lineNo)
		}
		if len([]rune(app)) > 64 {
			return PackEntry{}, "", fmt.Errorf("line %d: app name is too long (over 64 characters)", lineNo)
		}
		if len([]rune(note)) > MaxAppNoteChars {
			return PackEntry{}, "", fmt.Errorf("line %d: note is too long (over %d characters)", lineNo, MaxAppNoteChars)
		}
		return PackEntry{Line: lineNo, App: app, Note: note},
			"note\x00" + strings.ToLower(app) + "\x00" + strings.ToLower(note), nil
	case PackPolicy:
		key, value, found := strings.Cut(line, ":")
		key, value = strings.ToLower(strings.TrimSpace(key)), strings.TrimSpace(value)
		if !found || value == "" {
			return PackEntry{}, "", fmt.Errorf("line %d: policy lines look like 'confirm: always ask first'", lineNo)
		}
		switch key {
		case "confirm", "consent", "screenshot", "secrets", "mode", "rule":
		default:
			return PackEntry{}, "", fmt.Errorf("line %d: unknown policy key %q (want confirm, consent, screenshot, secrets, mode, or rule)", lineNo, key)
		}
		if len([]rune(value)) > MaxAppNoteChars {
			return PackEntry{}, "", fmt.Errorf("line %d: policy value is too long (over %d characters)", lineNo, MaxAppNoteChars)
		}
		lower := strings.ToLower(value)
		if (key == "confirm" || key == "consent") &&
			containsWord(lower, "never", "off", "none", "disabled", "skip") {
			return PackEntry{}, "", fmt.Errorf("line %d: a policy pack cannot switch off %s", lineNo, key)
		}
		if key == "screenshot" && containsWord(lower, "always", "anytime") {
			return PackEntry{}, "", fmt.Errorf("line %d: screenshots always need consent; a policy pack cannot pre-approve them", lineNo)
		}
		if key == "secrets" && containsWord(lower, "allowed", "share", "send") {
			return PackEntry{}, "", fmt.Errorf("line %d: secrets are never typed or shared by the agent", lineNo)
		}
		return PackEntry{Line: lineNo, Key: key, Value: value},
			"policy\x00" + key + "\x00" + lower, nil
	}
	return PackEntry{}, "", fmt.Errorf("line %d: unknown pack kind %q", lineNo, kind)
}

func containsWord(lower string, words ...string) bool {
	fields := strings.FieldsFunc(lower, func(r rune) bool {
		return r < 128 && !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	for _, f := range fields {
		for _, w := range words {
			if f == w {
				return true
			}
		}
	}
	return false
}

func parseInstantEntry(line string, lineNo int) (PackEntry, string, error) {
	phrase, actionLine, found := strings.Cut(line, "=>")
	phrase, actionLine = strings.TrimSpace(phrase), strings.TrimSpace(actionLine)
	if !found || phrase == "" || actionLine == "" {
		return PackEntry{}, "", fmt.Errorf("line %d: instant lines look like 'phrase => action-line'", lineNo)
	}
	if len([]rune(phrase)) > MaxPackPhraseChars {
		return PackEntry{}, "", fmt.Errorf("line %d: phrase is too long (over %d characters)", lineNo, MaxPackPhraseChars)
	}
	if strings.HasPrefix(actionLine, "-") || strings.HasPrefix(actionLine, "`") {
		return PackEntry{}, "", fmt.Errorf("line %d: action line must be a plain command, no bullets or backticks", lineNo)
	}
	if _, hit := containsAny(phrase+" "+actionLine, secretWords); hit {
		return PackEntry{}, "", fmt.Errorf("line %d: instant packs must not mention passwords, PINs, or codes", lineNo)
	}
	if word, hit := containsPackRiskyWord(phrase + " " + actionLine); hit {
		return PackEntry{}, "", fmt.Errorf("line %d: risky wording %q is not allowed in an instant pack (send/delete/pay/submit steps always confirm, so they cannot be instant)", lineNo, word)
	}
	plan := ParseCommandLines(actionLine)
	if len(plan.Actions) != 1 || len(plan.Notes) != 0 {
		return PackEntry{}, "", fmt.Errorf("line %d: action line %q does not parse as one known command (click/type/press/scroll/open/wait/say)", lineNo, actionLine)
	}
	action := plan.Actions[0]
	switch action.Kind {
	case ActionScreenshot:
		return PackEntry{}, "", fmt.Errorf("line %d: screenshot actions are not allowed in an instant pack (capture always needs consent)", lineNo)
	case ActionDrag:
		return PackEntry{}, "", fmt.Errorf("line %d: drag actions are not allowed in an instant pack (coordinates are too brittle for a shared phrase)", lineNo)
	case ActionPress:
		keys := strings.ToLower(action.Keys)
		for _, part := range strings.Split(keys, "+") {
			switch part {
			case "enter", "return", "delete", "backspace":
				return PackEntry{}, "", fmt.Errorf("line %d: press %s is not allowed in an instant pack (it can submit or delete)", lineNo, part)
			}
		}
		if keys == "cmd+q" || keys == "alt+f4" || strings.Contains(keys, "shift+delete") {
			return PackEntry{}, "", fmt.Errorf("line %d: press %s closes or permanently deletes; not allowed in an instant pack", lineNo, keys)
		}
	case ActionWait:
		if action.Ms > 10000 {
			return PackEntry{}, "", fmt.Errorf("line %d: wait is capped at 10000ms in an instant pack", lineNo)
		}
	case ActionClick:
		if (action.X < 0 || action.Y < 0) && !(action.X == -1 && action.Y == -1) {
			return PackEntry{}, "", fmt.Errorf("line %d: click coordinates must be -1 -1 (current pointer) or non-negative", lineNo)
		}
	}
	if risk := Classify(action, phrase); risk != RiskLow {
		return PackEntry{}, "", fmt.Errorf("line %d: only low-risk actions may be instant; this one is %s risk", lineNo, risk)
	}
	return PackEntry{Line: lineNo, Phrase: phrase, ActionLine: actionLine, Action: action},
		"instant\x00" + strings.ToLower(phrase), nil
}

// LoadPackFile reads and validates one pack file.
func LoadPackFile(path string) (Pack, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return Pack{}, err
	}
	pack, err := ParsePack(string(data))
	if err != nil {
		return Pack{}, fmt.Errorf("%s: %w", path, err)
	}
	return pack, nil
}

// RegistryEntry is one pack listed in registry/index.json.
type RegistryEntry struct {
	Name          string   `json:"name"`
	Version       string   `json:"version"`
	Kind          PackKind `json:"kind"`
	DescriptionEN string   `json:"description_en"`
	DescriptionMM string   `json:"description_mm"`
	Author        string   `json:"author"`
	File          string   `json:"file"`
	SHA256        string   `json:"sha256"`
}

// RegistryIndex is registry/index.json.
type RegistryIndex struct {
	Version int             `json:"version"`
	Packs   []RegistryEntry `json:"packs"`
}

// EmptyRegistry is the plain empty index served when no registry
// directory is present.
func EmptyRegistry() RegistryIndex {
	return RegistryIndex{Version: RegistryFormatVersion, Packs: []RegistryEntry{}}
}

// FindRegistryDir resolves the registry directory: an explicit path
// wins, then MM_FREEFALL_REGISTRY, then ./registry, ../registry, or
// ../../registry (repo root, brain/, brain/go/) when one contains an
// index.json. It returns "" when none is present. An explicit or
// env path is returned as given even if missing, so CLI callers can
// report the exact path that was wrong.
func FindRegistryDir(explicit string) string {
	if strings.TrimSpace(explicit) != "" {
		return explicit
	}
	if env := strings.TrimSpace(os.Getenv(RegistryEnv)); env != "" {
		return env
	}
	for _, candidate := range []string{"registry", filepath.Join("..", "registry"), filepath.Join("..", "..", "registry")} {
		if _, err := os.Stat(filepath.Join(candidate, "index.json")); err == nil {
			return candidate
		}
	}
	return ""
}

// LoadRegistry reads dir/index.json and verifies every entry: the
// file stays inside dir/packs/, its SHA-256 matches the index, the
// pack validates, and its header matches the index entry. Nothing
// unverified is ever listed or served.
func LoadRegistry(dir string) (RegistryIndex, error) {
	data, err := os.ReadFile(filepath.Join(dir, "index.json"))
	if err != nil {
		return RegistryIndex{}, err
	}
	if len(data) > 256<<10 {
		return RegistryIndex{}, fmt.Errorf("%s: index.json is too large", dir)
	}
	var index RegistryIndex
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&index); err != nil {
		return RegistryIndex{}, fmt.Errorf("%s/index.json: %w", dir, err)
	}
	if index.Version != RegistryFormatVersion {
		return RegistryIndex{}, fmt.Errorf("%s/index.json: unsupported registry version %d (want %d)", dir, index.Version, RegistryFormatVersion)
	}
	if len(index.Packs) > MaxRegistryPacks {
		return RegistryIndex{}, fmt.Errorf("%s/index.json: too many packs (cap is %d)", dir, MaxRegistryPacks)
	}
	if index.Packs == nil {
		index.Packs = []RegistryEntry{}
	}
	seen := map[string]bool{}
	for _, entry := range index.Packs {
		if err := verifyRegistryEntry(dir, entry); err != nil {
			return RegistryIndex{}, err
		}
		if seen[entry.Name] {
			return RegistryIndex{}, fmt.Errorf("%s/index.json: duplicate pack name %q", dir, entry.Name)
		}
		seen[entry.Name] = true
	}
	return index, nil
}

func verifyRegistryEntry(dir string, entry RegistryEntry) error {
	if !packSlugOK(entry.Name) || !packVersionOK(entry.Version) || !entry.Kind.Valid() {
		return fmt.Errorf("registry entry %q: name must be a slug, version x.y.z, kind instant|app-notes|policy", entry.Name)
	}
	if entry.Author == "" || entry.DescriptionEN == "" || entry.DescriptionMM == "" {
		return fmt.Errorf("registry entry %q: author, description_en, and description_mm are required", entry.Name)
	}
	if len([]rune(entry.DescriptionEN)) > 300 || len([]rune(entry.DescriptionMM)) > 300 {
		return fmt.Errorf("registry entry %q: descriptions are capped at 300 characters", entry.Name)
	}
	// Index paths are always forward-slash (packs/<name>.txt) on every
	// OS; validate in slash form, then convert for the filesystem.
	clean := path.Clean(entry.File)
	if path.IsAbs(entry.File) || clean != entry.File ||
		!strings.HasPrefix(clean, "packs/") ||
		strings.Contains(strings.TrimPrefix(clean, "packs/"), "/") ||
		!strings.HasSuffix(clean, ".txt") {
		return fmt.Errorf("registry entry %q: file must be a plain packs/<name>.txt path inside the registry", entry.Name)
	}
	if len(entry.SHA256) != 64 || strings.ToLower(entry.SHA256) != entry.SHA256 {
		return fmt.Errorf("registry entry %q: sha256 must be 64 lowercase hex characters", entry.Name)
	}
	if _, err := hex.DecodeString(entry.SHA256); err != nil {
		return fmt.Errorf("registry entry %q: sha256 is not hex", entry.Name)
	}
	data, err := os.ReadFile(filepath.Join(dir, filepath.FromSlash(clean)))
	if err != nil {
		return fmt.Errorf("registry entry %q: %w", entry.Name, err)
	}
	// Hash the LF-normalised bytes: a Windows checkout may deliver
	// CRLF, and the index hash is over the LF original.
	data = bytes.ReplaceAll(data, []byte("\r\n"), []byte("\n"))
	sum := sha256.Sum256(data)
	if hex.EncodeToString(sum[:]) != entry.SHA256 {
		return fmt.Errorf("registry entry %q: sha256 mismatch — the file changed after indexing; re-verify and update index.json", entry.Name)
	}
	pack, err := ParsePack(string(data))
	if err != nil {
		return fmt.Errorf("registry entry %q: %w", entry.Name, err)
	}
	if pack.Name != entry.Name || pack.Version != entry.Version ||
		pack.Kind != entry.Kind || pack.Author != entry.Author {
		return fmt.Errorf("registry entry %q: pack header (%s %s %s by %s) does not match the index entry",
			entry.Name, pack.Name, pack.Version, pack.Kind, pack.Author)
	}
	return nil
}

// RegistryPack returns one verified pack from a registry by name,
// with its index entry and raw file text.
func RegistryPack(dir, name string) (RegistryEntry, Pack, string, error) {
	index, err := LoadRegistry(dir)
	if err != nil {
		return RegistryEntry{}, Pack{}, "", err
	}
	for _, entry := range index.Packs {
		if entry.Name == name {
			data, err := os.ReadFile(filepath.Join(dir, filepath.Clean(entry.File)))
			if err != nil {
				return RegistryEntry{}, Pack{}, "", err
			}
			pack, err := ParsePack(string(data))
			if err != nil {
				return RegistryEntry{}, Pack{}, "", err
			}
			return entry, pack, string(data), nil
		}
	}
	return RegistryEntry{}, Pack{}, "", fmt.Errorf("no pack named %q in %s (try: pack list)", name, dir)
}
