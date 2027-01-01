package brain

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
)

func getRoutines(t *testing.T, base string) RoutinesResponse {
	t.Helper()
	resp, err := http.Get(base + "/v1/routines")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /v1/routines status=%d", resp.StatusCode)
	}
	var out RoutinesResponse
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	return out
}

const morningRoutine = `{"name":"Morning setup","description":"Open notes and scroll","actions":[{"kind":"open_app","app":"Notes"},{"kind":"wait","ms":500},{"kind":"scroll","text":"down"},{"kind":"type","text":"hello"}]}`

func TestRoutinesSaveListExportDelete(t *testing.T) {
	srv := testServer(t)

	// Empty book with the policy served up front.
	book := getRoutines(t, srv.URL)
	if book.Count != 0 || book.Cap != MaxRoutines ||
		!book.Policy.ExplicitSaveOnly || book.Policy.AutoRun ||
		book.Policy.Storage != "memory-only" ||
		book.Policy.Secrets != "rejected-never-stored" ||
		book.Policy.PolicyEN == "" || book.Policy.PolicyMM == "" {
		t.Fatalf("empty book/policy: %+v", book)
	}

	// Validate first: verdict without saving anything.
	status, body := postJSON(t, srv.URL+"/v1/routines/validate", morningRoutine)
	if status != http.StatusOK || body["valid"] != true {
		t.Fatalf("validate: %d %+v", status, body)
	}
	if book = getRoutines(t, srv.URL); book.Count != 0 {
		t.Fatalf("validate must save nothing, count=%d", book.Count)
	}

	// Explicit save.
	status, body = postJSON(t, srv.URL+"/v1/routines", morningRoutine)
	if status != http.StatusCreated {
		t.Fatalf("save: %d %+v", status, body)
	}
	book = getRoutines(t, srv.URL)
	if book.Count != 1 || len(book.Routines) != 1 {
		t.Fatalf("after save: %+v", book)
	}
	r := book.Routines[0]
	if r.ID != 1 || r.Name != "Morning setup" || r.StepCount != 4 ||
		r.HighestRisk != RiskLow || r.NeedsConfirmation || r.CreatedAt == "" {
		t.Errorf("saved routine: %+v", r)
	}
	for _, a := range r.Actions {
		if a.Risk != RiskLow {
			t.Errorf("step risk not server-computed low: %+v", a)
		}
	}

	// Duplicate name (any case) is a conflict, never a replacement.
	dup := strings.Replace(morningRoutine, "Morning setup", "morning SETUP", 1)
	if status, _ := postJSON(t, srv.URL+"/v1/routines", dup); status != http.StatusConflict {
		t.Errorf("duplicate status=%d, want 409", status)
	}

	// JSON export carries version + the routine; text export renders
	// protocol lines. Neither executes anything.
	resp, err := http.Get(srv.URL + "/v1/routines/export")
	if err != nil {
		t.Fatal(err)
	}
	var export RoutineExport
	if err := json.NewDecoder(resp.Body).Decode(&export); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if export.Version != RoutineExportVersion || export.Count != 1 ||
		export.Routines[0].Name != "Morning setup" {
		t.Errorf("json export: %+v", export)
	}
	resp, err = http.Get(srv.URL + "/v1/routines/export?format=text")
	if err != nil {
		t.Fatal(err)
	}
	text, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	for _, want := range []string{"Morning setup", "open Notes", "wait 500",
		"scroll down", "type hello", "Saving is not consent"} {
		if !strings.Contains(string(text), want) {
			t.Errorf("text export missing %q:\n%s", want, text)
		}
	}
	if resp, err := http.Get(srv.URL + "/v1/routines/export?format=yaml"); err != nil ||
		resp.StatusCode != http.StatusBadRequest {
		t.Errorf("bad format: %v %v", resp, err)
	} else {
		resp.Body.Close()
	}

	// Delete one by id, then it is gone; deleting again is 404.
	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/v1/routines?id=1", nil)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var after RoutinesResponse
	if err := json.NewDecoder(resp.Body).Decode(&after); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || after.Count != 0 ||
		after.Cleared == nil || *after.Cleared != 1 {
		t.Errorf("delete one: %d %+v", resp.StatusCode, after)
	}
	req, _ = http.NewRequest(http.MethodDelete, srv.URL+"/v1/routines?id=1", nil)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Errorf("delete missing status=%d, want 404", resp.StatusCode)
	}
}

func TestRoutinesSafetyAtSaveTime(t *testing.T) {
	srv := testServer(t)

	// Risky steps may be saved but are marked needs_confirmation;
	// client-supplied risk is ignored and recomputed.
	status, _ := postJSON(t, srv.URL+"/v1/routines",
		`{"name":"Send report","actions":[{"kind":"click","x":10,"y":10,"text":"Send","risk":"low"}]}`)
	if status != http.StatusCreated {
		t.Fatalf("risky save status=%d", status)
	}
	book := getRoutines(t, srv.URL)
	if !book.Routines[0].NeedsConfirmation ||
		book.Routines[0].HighestRisk != RiskHigh ||
		book.Routines[0].Actions[0].Risk != RiskHigh {
		t.Errorf("risky routine must need confirmation: %+v", book.Routines[0])
	}
	// Screenshot is high too.
	status, _ = postJSON(t, srv.URL+"/v1/routines",
		`{"name":"Capture","actions":[{"kind":"screenshot"}]}`)
	if status != http.StatusCreated {
		t.Fatalf("screenshot save status=%d", status)
	}
	if book = getRoutines(t, srv.URL); !book.Routines[1].NeedsConfirmation {
		t.Errorf("screenshot routine must need confirmation: %+v", book.Routines[1])
	}

	// Secrets are rejected whole, never stored or redacted-and-kept:
	// secret typing, secret-shaped values, secret in the name, and a
	// type step under a password-mentioning name (gate context).
	for _, bad := range []string{
		`{"name":"Login","actions":[{"kind":"type","text":"password hunter2"}]}`,
		`{"name":"Key","actions":[{"kind":"type","text":"api_key=abc123"}]}`,
		`{"name":"password hunter2","actions":[{"kind":"scroll","text":"down"}]}`,
		`{"name":"Password help","actions":[{"kind":"type","text":"hunter2"}]}`,
		`{"name":"Card","actions":[{"kind":"say","text":"4111-1111-1111-1111"}]}`,
	} {
		if status, _ := postJSON(t, srv.URL+"/v1/routines", bad); status != http.StatusBadRequest {
			t.Errorf("secret routine %s status=%d, want 400", bad, status)
		}
		if status, _ := postJSON(t, srv.URL+"/v1/routines/validate", bad); status != http.StatusBadRequest {
			t.Errorf("secret validate %s status=%d, want 400", bad, status)
		}
	}
	if book = getRoutines(t, srv.URL); book.Count != 2 {
		t.Fatalf("secret routines must not be stored, count=%d", book.Count)
	}
	for _, r := range book.Routines {
		raw, _ := json.Marshal(r)
		if strings.Contains(string(raw), "hunter2") {
			t.Errorf("secret stored: %s", raw)
		}
	}
}

func TestRoutinesValidationCaps(t *testing.T) {
	srv := testServer(t)
	longName := strings.Repeat("က", MaxRoutineNameChars+1)
	longText := strings.Repeat("x", MaxRoutineTextChars+1)
	manySteps := make([]string, MaxRoutineSteps+1)
	for i := range manySteps {
		manySteps[i] = `{"kind":"scroll","text":"down"}`
	}
	bad := []string{
		`{"name":"","actions":[{"kind":"scroll","text":"down"}]}`,
		`{"name":"` + longName + `","actions":[{"kind":"scroll","text":"down"}]}`,
		`{"name":"Empty","actions":[]}`,
		`{"name":"Many","actions":[` + strings.Join(manySteps, ",") + `]}`,
		`{"name":"Unknown","actions":[{"kind":"yolo"}]}`,
		`{"name":"Long text","actions":[{"kind":"type","text":"` + longText + `"}]}`,
		`{"name":"Long wait","actions":[{"kind":"wait","ms":10001}]}`,
		`{"name":"Waits","actions":[{"kind":"wait","ms":10000},{"kind":"wait","ms":10000},{"kind":"wait","ms":10000},{"kind":"wait","ms":10000},{"kind":"wait","ms":10000},{"kind":"wait","ms":10000},{"kind":"wait","ms":1}]}`,
		`{"name":"Off screen","actions":[{"kind":"click","x":-5,"y":10}]}`,
		`{"name":"Half sentinel","actions":[{"kind":"click","x":-1,"y":10}]}`,
		`{"name":"Drag out","actions":[{"kind":"drag","x":0,"y":0,"x2":99999,"y2":0}]}`,
		`{"name":"Bad scroll","actions":[{"kind":"scroll","text":"sideways"}]}`,
	}
	for _, body := range bad {
		if status, resp := postJSON(t, srv.URL+"/v1/routines", body); status != http.StatusBadRequest {
			t.Errorf("bad routine status=%d, want 400: %s -> %+v", status, body, resp)
		}
	}
	// The exact pointer sentinel is allowed.
	if status, _ := postJSON(t, srv.URL+"/v1/routines",
		`{"name":"Click here","actions":[{"kind":"click","x":-1,"y":-1}]}`); status != http.StatusCreated {
		t.Errorf("sentinel click status=%d, want 201", status)
	}
}

func TestRoutinesBookCapAndClearAll(t *testing.T) {
	srv := testServer(t)
	for i := 0; i < MaxRoutines; i++ {
		body := fmt.Sprintf(
			`{"name":"Routine %d","actions":[{"kind":"scroll","text":"down"}]}`, i)
		if status, _ := postJSON(t, srv.URL+"/v1/routines", body); status != http.StatusCreated {
			t.Fatalf("save %d status=%d", i, status)
		}
	}
	// Full book refuses; nothing is evicted silently.
	if status, _ := postJSON(t, srv.URL+"/v1/routines",
		`{"name":"One more","actions":[{"kind":"scroll","text":"down"}]}`); status != http.StatusConflict {
		t.Errorf("full book status=%d, want 409", status)
	}
	book := getRoutines(t, srv.URL)
	if book.Count != MaxRoutines || book.Routines[0].Name != "Routine 0" {
		t.Fatalf("full book must keep every routine: %+v", book.Routines[0])
	}
	// Clear all.
	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/v1/routines", nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var cleared RoutinesResponse
	if err := json.NewDecoder(resp.Body).Decode(&cleared); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if cleared.Count != 0 || cleared.Cleared == nil || *cleared.Cleared != MaxRoutines {
		t.Errorf("clear all: %+v", cleared)
	}
	// Wrong methods are refused.
	req, _ = http.NewRequest(http.MethodPut, srv.URL+"/v1/routines", nil)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("PUT status=%d, want 405", resp.StatusCode)
	}
	if status, _ := postJSON(t, srv.URL+"/v1/routines/export", `{}`); status != http.StatusMethodNotAllowed {
		t.Errorf("POST export status=%d, want 405", status)
	}
}

func TestValidateRoutineDirect(t *testing.T) {
	r, err := ValidateRoutine(RoutineRequest{
		Name: "  နံနက်   routine ",
		Actions: []Action{
			{Kind: ActionPress, Keys: "enter"},
			{Kind: ActionSay, Text: "done"},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if r.Name != "နံနက် routine" || r.StepCount != 2 || r.ID != 0 || r.CreatedAt != "" {
		t.Errorf("validated routine: %+v", r)
	}
	if r.HighestRisk != RiskMedium || r.NeedsConfirmation {
		t.Errorf("enter is medium, not confirmation: %+v", r)
	}
	if _, err := ValidateRoutine(RoutineRequest{Name: "x"}); err == nil {
		t.Error("no steps must be refused")
	}
}

func TestRoutinesImportRevalidatesAtomically(t *testing.T) {
	srv := testServer(t)
	// Exported metadata lies (id/risk/counts/needs_confirmation):
	// import must ignore and recompute all of it. The screenshot
	// step is high risk whatever the file claims.
	imp := `{"version":1,"count":99,"cap":99,"policy":{"auto_run":true},"routines":[` +
		`{"id":777,"name":"Capture","step_count":1,"highest_risk":"low","needs_confirmation":false,` +
		`"actions":[{"kind":"screenshot","risk":"low"}]},` +
		`{"id":778,"name":"Morning setup","actions":[{"kind":"open_app","app":"Notes"}]}]}`
	status, body := postJSON(t, srv.URL+"/v1/routines/import", imp)
	if status != http.StatusCreated || body["imported"] != float64(2) {
		t.Fatalf("import: %d %+v", status, body)
	}
	book := getRoutines(t, srv.URL)
	if book.Count != 2 || book.Routines[0].ID == 777 ||
		!book.Routines[0].NeedsConfirmation ||
		book.Routines[0].HighestRisk != RiskHigh ||
		book.Routines[0].Actions[0].Risk != RiskHigh {
		t.Fatalf("import must re-gate and recompute: %+v", book.Routines)
	}
	if !book.Policy.ImportRevalidates || book.Policy.ScheduleAutoRun || book.Policy.AutoRun {
		t.Fatalf("policy: %+v", book.Policy)
	}

	// Round-trip: the real export re-imports into a fresh brain.
	resp, err := http.Get(srv.URL + "/v1/routines/export")
	if err != nil {
		t.Fatal(err)
	}
	exported, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	srv2 := testServer(t)
	if status, _ := postJSON(t, srv2.URL+"/v1/routines/import", string(exported)); status != http.StatusCreated {
		t.Fatalf("round-trip import status=%d", status)
	}
	if book2 := getRoutines(t, srv2.URL); book2.Count != 2 {
		t.Fatalf("round-trip count=%d", book2.Count)
	}

	// Atomic refusals: a secret in the second routine stores
	// neither routine; same for duplicates (in-file and vs book),
	// wrong version, and exceeding the cap.
	bad := []struct {
		body string
		want int
	}{
		{`{"version":1,"routines":[{"name":"Ok","actions":[{"kind":"scroll","text":"down"}]},{"name":"Bad","actions":[{"kind":"type","text":"password hunter2"}]}]}`, http.StatusBadRequest},
		{`{"version":1,"routines":[{"name":"Twin","actions":[{"kind":"scroll","text":"down"}]},{"name":"twin","actions":[{"kind":"scroll","text":"up"}]}]}`, http.StatusConflict},
		{`{"version":1,"routines":[{"name":"capture","actions":[{"kind":"scroll","text":"down"}]}]}`, http.StatusConflict},
		{`{"version":2,"routines":[]}`, http.StatusBadRequest},
		{`{"routines":[]}`, http.StatusBadRequest},
	}
	for _, c := range bad {
		if status, _ := postJSON(t, srv.URL+"/v1/routines/import", c.body); status != c.want {
			t.Errorf("import %s status=%d want %d", c.body, status, c.want)
		}
		if book = getRoutines(t, srv.URL); book.Count != 2 {
			t.Fatalf("refused import must store nothing, count=%d", book.Count)
		}
	}
	// Empty version-1 import is a no-op success.
	if status, body := postJSON(t, srv.URL+"/v1/routines/import", `{"version":1,"routines":[]}`); status != http.StatusCreated || body["imported"] != float64(0) {
		t.Errorf("empty import: %d %+v", status, body)
	}
	// GET on import is refused.
	if resp, err := http.Get(srv.URL + "/v1/routines/import"); err != nil || resp.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("GET import status=%v err=%v", resp, err)
	} else {
		resp.Body.Close()
	}
}

func TestRoutinesImportCapConflict(t *testing.T) {
	srv := testServer(t)
	var b strings.Builder
	b.WriteString(`{"version":1,"routines":[`)
	for i := 0; i <= MaxRoutines; i++ {
		if i > 0 {
			b.WriteString(",")
		}
		fmt.Fprintf(&b, `{"name":"R%d","actions":[{"kind":"scroll","text":"down"}]}`, i)
	}
	b.WriteString(`]}`)
	if status, _ := postJSON(t, srv.URL+"/v1/routines/import", b.String()); status != http.StatusConflict {
		t.Fatalf("over-cap import status=%d, want 409", status)
	}
	if book := getRoutines(t, srv.URL); book.Count != 0 {
		t.Fatalf("over-cap import stored %d, want 0", book.Count)
	}
}
