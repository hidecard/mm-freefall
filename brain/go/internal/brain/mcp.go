package brain

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"strings"
)

// MCP server: the brain as a Model Context Protocol tool server
// over stdio, so an MCP client (an editor or agent host) can ask
// Mm Freefall to plan, decide, look at the screen with consent,
// and — through the same safety gate as the HTTP API — execute.
//
// Transport is newline-delimited JSON-RPC 2.0 on stdin/stdout, the
// MCP stdio transport. Stdout carries protocol messages only;
// anything human-readable goes to the logger on stderr. Tool
// arguments, request text, screen images, and API keys are never
// logged: the log records method and tool names only.
//
// Safety is not a second implementation: every tool calls the same
// Server methods as the HTTP handlers, so dry-run/guide never
// execute, risky steps need confirmed_risky, password typing is
// refused, and screen capture needs consent:true on every call,
// whoever is asking.

// MCPServer serves MCP over one stdio pair.
type MCPServer struct {
	Server *Server
	// Logger receives method/tool names only. Nil discards logs.
	// It must never point at stdout.
	Logger *log.Logger
}

// mcpProtocolVersions are the MCP revisions this server speaks.
// The client's requested version is echoed when it is one of
// these; otherwise the oldest, most widely supported one is
// offered and the client decides whether to continue.
var mcpProtocolVersions = map[string]bool{
	"2024-11-05": true,
	"2025-03-26": true,
	"2025-06-18": true,
}

const mcpDefaultProtocolVersion = "2024-11-05"

// maxMCPLineBytes caps one protocol line. A freefall_plan call may
// carry a base64 screenshot (5 MB image, ~6.7 MB of base64), so the
// cap matches the HTTP plan body cap with headroom.
const maxMCPLineBytes = 16 << 20

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

// Serve reads newline-delimited JSON-RPC requests until EOF and
// writes one response line per request. Notifications (no id, or a
// notifications/* method) are ignored with no response, as the
// protocol requires.
func (m *MCPServer) Serve(in io.Reader, out io.Writer) error {
	scanner := bufio.NewScanner(in)
	scanner.Buffer(make([]byte, 64<<10), maxMCPLineBytes)
	enc := json.NewEncoder(out)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		resp := m.handleLine(line)
		if resp == nil {
			continue // notification: no response, ever
		}
		if err := enc.Encode(resp); err != nil {
			return err
		}
	}
	return scanner.Err()
}

func (m *MCPServer) logf(format string, args ...any) {
	if m.Logger != nil {
		m.Logger.Printf(format, args...)
	}
}

func (m *MCPServer) handleLine(line string) *rpcResponse {
	var req rpcRequest
	if err := json.Unmarshal([]byte(line), &req); err != nil {
		return &rpcResponse{
			JSONRPC: "2.0",
			ID:      json.RawMessage("null"),
			Error:   &rpcError{Code: -32700, Message: "parse error: not a JSON-RPC request"},
		}
	}
	if len(req.ID) == 0 || strings.HasPrefix(req.Method, "notifications/") {
		m.logf("mcp notification %s ignored", req.Method)
		return nil
	}
	m.logf("mcp %s", req.Method)
	result, rpcErr := m.dispatch(req.Method, req.Params)
	resp := &rpcResponse{JSONRPC: "2.0", ID: req.ID}
	if rpcErr != nil {
		resp.Error = rpcErr
	} else {
		resp.Result = result
	}
	return resp
}

func (m *MCPServer) dispatch(method string, params json.RawMessage) (any, *rpcError) {
	switch method {
	case "initialize":
		return m.initialize(params), nil
	case "ping":
		return map[string]any{}, nil
	case "tools/list":
		return map[string]any{"tools": mcpTools()}, nil
	case "tools/call":
		return m.callTool(params)
	default:
		return nil, &rpcError{Code: -32601, Message: "method not found: " + method}
	}
}

func (m *MCPServer) initialize(params json.RawMessage) map[string]any {
	var p struct {
		ProtocolVersion string `json:"protocolVersion"`
	}
	_ = json.Unmarshal(params, &p)
	version := mcpDefaultProtocolVersion
	if mcpProtocolVersions[p.ProtocolVersion] {
		version = p.ProtocolVersion
	}
	return map[string]any{
		"protocolVersion": version,
		"capabilities": map[string]any{
			"tools": map[string]any{"listChanged": false},
		},
		"serverInfo": map[string]any{
			"name":    "mm-freefall-brain",
			"version": Version,
		},
		"instructions": "Mm Freefall local brain. Plan with freefall_plan or freefall_instant, " +
			"check bounded questions with freefall_decide, capture the screen only with " +
			"freefall_screen and consent:true, and execute only through freefall_execute: " +
			"dry-run and guide never execute, risky steps need confirmed_risky:true after " +
			"the person agrees, and passwords are never typed.",
	}
}

// mcpTool is one entry of tools/list.
type mcpTool struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
}

func objectSchema(properties map[string]any, required ...string) map[string]any {
	schema := map[string]any{
		"type":       "object",
		"properties": properties,
	}
	if len(required) > 0 {
		schema["required"] = required
	}
	return schema
}

func stringProp(description string) map[string]any {
	return map[string]any{"type": "string", "description": description}
}

func boolProp(description string) map[string]any {
	return map[string]any{"type": "boolean", "description": description}
}

func enumProp(description string, values ...string) map[string]any {
	return map[string]any{"type": "string", "description": description, "enum": values}
}

func actionSchema() map[string]any {
	return objectSchema(map[string]any{
		"kind": enumProp("action kind",
			"click", "type", "press", "scroll", "drag", "open_app", "wait", "say", "screenshot"),
		"x":    map[string]any{"type": "integer", "description": "x coordinate (-1 = where the pointer is)"},
		"y":    map[string]any{"type": "integer", "description": "y coordinate (-1 = where the pointer is)"},
		"x2":   map[string]any{"type": "integer", "description": "drag destination x"},
		"y2":   map[string]any{"type": "integer", "description": "drag destination y"},
		"text": stringProp("typed text, spoken line, scroll direction (down/up), or click label"),
		"keys": stringProp("key chord for press, e.g. ctrl+t"),
		"app":  stringProp("application name for open_app"),
		"ms":   map[string]any{"type": "integer", "description": "pause length for wait, milliseconds"},
	}, "kind")
}

func mcpTools() []mcpTool {
	return []mcpTool{
		{
			Name:        "freefall_doctor",
			Description: "Plain-words configuration and permission report: provider, model, whether an API key is present (never its value), executor platform, screen-capture and local-whisper availability, and permission hints. Captures nothing.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "freefall_instant",
			Description: "Match an instant command (scroll down, next tab, open <app>, type <text>, press <keys>, again, plus everyday Burmese phrases) with no model and no network. Returns the plan, or an empty plan with a note when nothing matches. Executes nothing.",
			InputSchema: objectSchema(map[string]any{
				"text": stringProp("the request text, e.g. \"scroll down\""),
			}, "text"),
		},
		{
			Name:        "freefall_plan",
			Description: "Plan a small computer task into plain actions (instant commands first, then the configured planner). Optionally attach a screenshot (screen_png_base64, from freefall_screen) for vision planning and per-app notes (app_notes) as untrusted guidance. Returns actions with gated risk levels. Executes nothing; use freefall_execute to run a plan.",
			InputSchema: objectSchema(map[string]any{
				"text":              stringProp("the request to plan"),
				"mode":              enumProp("mode the plan is for (default dry-run)", "dry-run", "guide", "background", "drive"),
				"provider":          enumProp("planner provider override", "demo", "openai-compatible", "ollama"),
				"screen":            stringProp("optional short description of what is on screen"),
				"screen_png_base64": stringProp("optional base64 PNG screenshot for vision planning"),
				"private_mode":      boolProp("when true, any attached screenshot/description is dropped and never reaches the planner"),
				"excluded_apps": map[string]any{
					"type":        "array",
					"description": "apps that must never be seen (max 20); with a non-empty list the screen image/description is dropped entirely, since the brain cannot verify an excluded app is absent from an image",
					"items":       map[string]any{"type": "string"},
				},
				"current_app": stringProp("optional foreground app name, for the exclusion check"),
				"app_notes": map[string]any{
					"type":        "array",
					"description": "per-app guidance notes, capped at 20 notes of 500 characters; shown to a model planner as untrusted guidance, never to the safety gate",
					"items": objectSchema(map[string]any{
						"app":  stringProp("application the note is about"),
						"note": stringProp("the guidance note"),
					}, "app", "note"),
				},
			}, "text"),
		},
		{
			Name:        "freefall_decide",
			Description: "Answer a bounded question offline: for_me (was that speech meant for Mm Freefall), done (did the task finish), risky (does this need confirmation), stale (is the screen description too old). Give a question with text/action, or just action+context to classify the situation into a verdict. use_model opts in to a structured model verdict when a provider is configured; any failure falls back to the heuristic, and a risky or secret step stays risky regardless of the model.",
			InputSchema: objectSchema(map[string]any{
				"question":  enumProp("bounded question to answer", "for_me", "done", "risky", "stale"),
				"text":      stringProp("text to judge"),
				"context":   stringProp("surrounding context for the decision (untrusted data)"),
				"action":    actionSchema(),
				"age_ms":    map[string]any{"type": "integer", "description": "age of the screen description in milliseconds, for stale"},
				"use_model": boolProp("opt in to the structured model decision (heuristic fallback on any failure)"),
				"provider":  enumProp("provider override for the model decision", "demo", "openai-compatible", "ollama"),
			}),
		},
		{
			Name:        "freefall_execute",
			Description: "Run actions through the same safety gate as the HTTP API. dry-run and guide never execute; background/drive execute low/medium steps and high-risk steps (send/delete/pay/submit, screenshot) only with confirmed_risky:true after the person agrees; typing a password, PIN, or one-time code is always refused. Pass text (the original request) when known so the gate can recognise secret and send-it shapes.",
			InputSchema: objectSchema(map[string]any{
				"mode":            enumProp("execution mode (default dry-run)", "dry-run", "guide", "background", "drive"),
				"confirmed_risky": boolProp("the person explicitly confirmed high-risk steps"),
				"text":            stringProp("the original request, when known"),
				"actions": map[string]any{
					"type":        "array",
					"description": "1 to 20 actions to run in order",
					"items":       actionSchema(),
				},
			}, "actions"),
		},
		{
			Name:        "freefall_screen",
			Description: "Capture one screenshot, only with consent:true confirming the person agreed to this one capture. Returns a PNG image block plus its dimensions, original dimensions and downscale_factor. Without consent, or with private_mode:true, it refuses and captures nothing. The image is downscaled to at most 1280 wide and never stored or logged.",
			InputSchema: objectSchema(map[string]any{
				"consent":      boolProp("must be true: the person agreed to this one screenshot"),
				"mode":         enumProp("current mode, recorded for honesty; consent gates capture in every mode", "dry-run", "guide", "background", "drive"),
				"private_mode": boolProp("when true, capture is blocked outright even with consent"),
			}, "consent"),
		},
	}
}

// toolResult builds an MCP tools/call result: the JSON payload as a
// text block for every client, plus structuredContent for clients
// that read it.
func toolResult(payload any) map[string]any {
	raw, err := json.Marshal(payload)
	if err != nil {
		return toolError(fmt.Sprintf("could not encode result: %v", err))
	}
	return map[string]any{
		"content": []map[string]any{
			{"type": "text", "text": string(raw)},
		},
		"structuredContent": payload,
		"isError":           false,
	}
}

// toolError is a tool-level error result (isError), not a protocol
// error: the client sees the plain-words reason and can relay it.
func toolError(message string) map[string]any {
	return map[string]any{
		"content": []map[string]any{
			{"type": "text", "text": message},
		},
		"structuredContent": map[string]any{"error": message},
		"isError":           true,
	}
}

func (m *MCPServer) callTool(params json.RawMessage) (any, *rpcError) {
	var p struct {
		Name      string          `json:"name"`
		Arguments json.RawMessage `json:"arguments"`
	}
	if err := json.Unmarshal(params, &p); err != nil || p.Name == "" {
		return nil, &rpcError{Code: -32602, Message: "invalid params: tools/call needs a tool name"}
	}
	m.logf("mcp tools/call %s", p.Name)
	args := p.Arguments
	if len(args) == 0 {
		args = json.RawMessage("{}")
	}
	ctx := context.Background()

	switch p.Name {
	case "freefall_doctor":
		return toolResult(Doctor(m.Server.Cfg, m.Server.Executor)), nil

	case "freefall_instant":
		var in struct {
			Text string `json:"text"`
		}
		if err := json.Unmarshal(args, &in); err != nil {
			return toolError("invalid arguments: " + err.Error()), nil
		}
		if strings.TrimSpace(in.Text) == "" {
			return toolError("text is required"), nil
		}
		return toolResult(m.Server.instantPlan(in.Text, "mcp")), nil

	case "freefall_plan":
		var req PlanRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return toolError("invalid arguments: " + err.Error()), nil
		}
		resp, err := m.Server.plan(ctx, req, "mcp")
		if err != nil {
			return toolError(err.Error()), nil
		}
		return toolResult(resp), nil

	case "freefall_decide":
		var req DecideRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return toolError("invalid arguments: " + err.Error()), nil
		}
		resp, err := m.Server.decide(ctx, req, "mcp")
		if err != nil {
			return toolError(err.Error()), nil
		}
		return toolResult(resp), nil

	case "freefall_execute":
		var req ExecuteRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return toolError("invalid arguments: " + err.Error()), nil
		}
		resp, err := m.Server.execute(ctx, req, "mcp")
		if err != nil {
			return toolError(err.Error()), nil
		}
		return toolResult(resp), nil

	case "freefall_screen":
		var req ScreenRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return toolError("invalid arguments: " + err.Error()), nil
		}
		resp, err := m.Server.screen(ctx, req)
		if err != nil {
			return toolError(err.Error()), nil
		}
		dims := map[string]any{
			"width":            resp.Width,
			"height":           resp.Height,
			"original_width":   resp.OriginalWidth,
			"original_height":  resp.OriginalHeight,
			"downscale_factor": resp.DownscaleFactor,
			"format":           resp.Format,
			"captured_at":      resp.CapturedAt,
			"notes":            resp.Notes,
		}
		dimsJSON, _ := json.Marshal(dims)
		return map[string]any{
			"content": []map[string]any{
				{"type": "image", "data": resp.PNGBase64, "mimeType": "image/png"},
				{"type": "text", "text": string(dimsJSON)},
			},
			"structuredContent": dims,
			"isError":           false,
		}, nil

	default:
		return nil, &rpcError{Code: -32602, Message: "unknown tool: " + p.Name}
	}
}
