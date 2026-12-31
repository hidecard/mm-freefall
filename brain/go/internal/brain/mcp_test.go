package brain

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"strings"
	"testing"
)

// runMCP feeds request lines through in-memory pipes and returns
// the decoded response lines, exactly as a stdio MCP client would
// see them.
func runMCP(t *testing.T, server *Server, lines ...string) []map[string]any {
	t.Helper()
	inR, inW := io.Pipe()
	var out bytes.Buffer
	done := make(chan error, 1)
	go func() {
		done <- (&MCPServer{Server: server}).Serve(inR, &out)
	}()
	for _, line := range lines {
		if _, err := io.WriteString(inW, line+"\n"); err != nil {
			t.Fatalf("write request: %v", err)
		}
	}
	if err := inW.Close(); err != nil {
		t.Fatal(err)
	}
	if err := <-done; err != nil {
		t.Fatalf("mcp serve: %v", err)
	}
	var responses []map[string]any
	for _, line := range strings.Split(strings.TrimSpace(out.String()), "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		var resp map[string]any
		if err := json.Unmarshal([]byte(line), &resp); err != nil {
			t.Fatalf("stdout line is not JSON-RPC: %q (%v)", line, err)
		}
		responses = append(responses, resp)
	}
	return responses
}

func demoBrainServer(t *testing.T) *Server {
	t.Helper()
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	return NewServer(cfg)
}

// toolPayload extracts structuredContent from a tools/call response.
func toolPayload(t *testing.T, resp map[string]any) map[string]any {
	t.Helper()
	result, ok := resp["result"].(map[string]any)
	if !ok {
		t.Fatalf("response has no result: %+v", resp)
	}
	payload, ok := result["structuredContent"].(map[string]any)
	if !ok {
		t.Fatalf("result has no structuredContent: %+v", result)
	}
	return payload
}

func TestMCPInitializeToolsListPing(t *testing.T) {
	responses := runMCP(t, demoBrainServer(t),
		`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}`,
		`{"jsonrpc":"2.0","method":"notifications/initialized"}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/list"}`,
		`{"jsonrpc":"2.0","id":"ping-1","method":"ping"}`,
		`{"jsonrpc":"2.0","id":3,"method":"resources/list"}`,
		`not json at all`,
	)
	// The notification must produce no response: 6 lines in,
	// 5 responses out.
	if len(responses) != 5 {
		t.Fatalf("responses=%d, want 5 (notification ignored): %+v", len(responses), responses)
	}
	init := responses[0]["result"].(map[string]any)
	if init["protocolVersion"] != "2025-03-26" {
		t.Errorf("protocolVersion=%v, want echoed 2025-03-26", init["protocolVersion"])
	}
	info := init["serverInfo"].(map[string]any)
	if info["name"] != "mm-freefall-brain" || info["version"] != Version {
		t.Errorf("serverInfo=%+v", info)
	}
	tools := responses[1]["result"].(map[string]any)["tools"].([]any)
	want := []string{"freefall_doctor", "freefall_instant", "freefall_plan",
		"freefall_decide", "freefall_execute", "freefall_screen"}
	if len(tools) != len(want) {
		t.Fatalf("tools=%d, want %d", len(tools), len(want))
	}
	for i, name := range want {
		tool := tools[i].(map[string]any)
		if tool["name"] != name {
			t.Errorf("tool %d name=%v, want %s", i, tool["name"], name)
		}
		schema := tool["inputSchema"].(map[string]any)
		if schema["type"] != "object" {
			t.Errorf("tool %s schema type=%v", name, schema["type"])
		}
		if tool["description"] == "" {
			t.Errorf("tool %s has no description", name)
		}
	}
	// Ping answers with an empty result and keeps the string id.
	if responses[2]["id"] != "ping-1" {
		t.Errorf("ping id=%v, want ping-1", responses[2]["id"])
	}
	// Unknown method is a JSON-RPC method-not-found error.
	errObj := responses[3]["error"].(map[string]any)
	if errObj["code"].(float64) != -32601 {
		t.Errorf("unknown method error=%+v", errObj)
	}
	// Garbage is a parse error with a null id, not a crash.
	errObj = responses[4]["error"].(map[string]any)
	if errObj["code"].(float64) != -32700 || responses[4]["id"] != nil {
		t.Errorf("parse error response=%+v", responses[4])
	}
}

func TestMCPToolsCallDryRunAndGate(t *testing.T) {
	responses := runMCP(t, demoBrainServer(t),
		`{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"freefall_instant","arguments":{"text":"scroll down"}}}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"freefall_plan","arguments":{"text":"search for Myanmar weather"}}}`,
		`{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"freefall_execute","arguments":{"mode":"dry-run","actions":[{"kind":"scroll","text":"down"}]}}}`,
		`{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"freefall_execute","arguments":{"mode":"drive","actions":[{"kind":"click","x":5,"y":5,"text":"Send"}]}}}`,
		`{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"freefall_execute","arguments":{"mode":"drive","confirmed_risky":true,"actions":[{"kind":"type","text":"password: hunter2"}]}}}`,
		`{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"freefall_decide","arguments":{"action":{"kind":"click","x":5,"y":5,"text":"Pay now"},"context":"checkout page"}}}`,
		`{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"freefall_doctor","arguments":{}}}`,
		`{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"nope","arguments":{}}}`,
	)
	if len(responses) != 8 {
		t.Fatalf("responses=%d, want 8", len(responses))
	}
	instant := toolPayload(t, responses[0])
	if instant["source"] != "instant" || len(instant["actions"].([]any)) != 1 {
		t.Errorf("instant payload=%+v", instant)
	}
	plan := toolPayload(t, responses[1])
	if plan["source"] != "demo" {
		t.Errorf("plan source=%v, want demo", plan["source"])
	}
	if _, ok := plan["plan_ms"]; !ok {
		t.Errorf("plan payload missing plan_ms: %+v", plan)
	}
	dry := toolPayload(t, responses[2])
	if dry["executed"].(float64) != 0 ||
		dry["results"].([]any)[0].(map[string]any)["status"] != "dry-run" {
		t.Errorf("dry-run execute=%+v", dry)
	}
	// The MCP gate is the HTTP gate: risky without confirmation
	// stops, password typing is refused even when confirmed.
	risky := toolPayload(t, responses[3])
	if risky["results"].([]any)[0].(map[string]any)["status"] != "needs_confirmation" {
		t.Errorf("risky execute=%+v", risky)
	}
	secret := toolPayload(t, responses[4])
	if secret["results"].([]any)[0].(map[string]any)["status"] != "refused" {
		t.Errorf("password execute=%+v", secret)
	}
	decide := toolPayload(t, responses[5])
	if decide["verdict"] != "risky" || decide["decision_source"] != "heuristic" {
		t.Errorf("decide payload=%+v", decide)
	}
	doctor := toolPayload(t, responses[6])
	if doctor["version"] != Version {
		t.Errorf("doctor payload=%+v", doctor)
	}
	if _, leaked := doctor["api_key"]; leaked {
		t.Error("doctor must never contain an api_key field")
	}
	if errObj, ok := responses[7]["error"].(map[string]any); !ok ||
		errObj["code"].(float64) != -32602 {
		t.Errorf("unknown tool response=%+v", responses[7])
	}
}

func TestMCPScreenConsent(t *testing.T) {
	server := demoBrainServer(t)
	called := false
	server.Capturer = func(context.Context) ([]byte, error) {
		called = true
		return syntheticPNG(t, 100, 50), nil
	}
	responses := runMCP(t, server,
		`{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"freefall_screen","arguments":{}}}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"freefall_screen","arguments":{"consent":false}}}`,
	)
	for i, resp := range responses {
		result := resp["result"].(map[string]any)
		if result["isError"] != true {
			t.Errorf("response %d: screen without consent must be an error result: %+v", i, result)
		}
		text := result["content"].([]any)[0].(map[string]any)["text"].(string)
		if !strings.Contains(text, "consent") {
			t.Errorf("response %d: error should name consent, got %q", i, text)
		}
	}
	if called {
		t.Error("capturer must never run without consent")
	}

	responses = runMCP(t, server,
		`{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"freefall_screen","arguments":{"consent":true}}}`,
	)
	result := responses[0]["result"].(map[string]any)
	if result["isError"] != false {
		t.Fatalf("consented screen errored: %+v", result)
	}
	content := result["content"].([]any)
	image := content[0].(map[string]any)
	if image["type"] != "image" || image["mimeType"] != "image/png" ||
		image["data"] == "" {
		t.Errorf("image content block=%+v", image)
	}
	dims := toolPayload(t, responses[0])
	if dims["width"].(float64) != 100 || dims["height"].(float64) != 50 {
		t.Errorf("screen dims=%+v", dims)
	}
}
