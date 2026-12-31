package brain

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"image/png"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"
)

// Phase 6 stream + privacy policy.
//
// A stream session is the consent-gated, in-memory counterpart of
// the one-shot /v1/screen capture. The client captures frames
// itself and asks the brain one question per frame: did the screen
// change enough to be worth sending to a planner? The brain
// reduces each accepted frame to a coarse 32x18 luminance
// signature (the same grid, cell delta, threshold and minimum
// interval as the Rust core's frame change-gate), compares it with
// the last frame that counted as changed, and answers changed
// true/false. The frame bytes are never stored, never logged and
// never returned; only the signature cells and counters live in
// memory, and stopping the session deletes them.
//
// Privacy rules, enforced before any frame is decoded:
//   - starting a session needs "consent": true for that session;
//   - private_mode blocks capture outright: /v1/screen refuses, a
//     stream session cannot start, and a frame submitted with
//     private_mode is blocked without being decoded;
//   - excluded_apps names apps that must never be seen. A stream
//     frame whose current_app matches an excluded app is blocked
//     without being decoded. A plan request carrying an exclusion
//     list has its screen image/description dropped entirely (see
//     planScreenBlockNotes): the brain cannot verify an excluded
//     app is absent from an image, so it does not send the image
//     to a planner at all. Masking excluded regions out of the
//     pixels is not implemented; blocking is the honest behaviour
//     until it is.

const (
	// MaxExcludedApps caps an excluded_apps list.
	MaxExcludedApps = 20
	// MaxExcludedAppChars caps one excluded app name.
	MaxExcludedAppChars = 100
	// StreamGridWidth / StreamGridHeight are the signature grid,
	// mirroring the Rust core (32x18 = 576 cells).
	StreamGridWidth  = 32
	StreamGridHeight = 18
	// StreamCellChangeDelta is the luminance move (0-255) above
	// which a signature cell counts as changed.
	StreamCellChangeDelta = 16
	// StreamChangeThreshold is the changed-cell fraction strictly
	// above which a frame counts as changed (2.0%).
	StreamChangeThreshold = 0.02
	// DefaultStreamMinIntervalMs is the minimum gap between frames
	// that count as changed, unless the session overrides it.
	DefaultStreamMinIntervalMs = 750
	// MaxStreamMinIntervalMs caps a session's minimum interval.
	MaxStreamMinIntervalMs = 60000
	// MaxStreamFramePixels caps a decoded stream frame, so a small
	// PNG cannot expand into an unbounded bitmap.
	MaxStreamFramePixels = 40 << 20
)

// normalizeExcludedApps trims, drops empties and de-duplicates
// (case-insensitively) an excluded_apps list, enforcing the caps.
// The first spelling of a name is kept.
func normalizeExcludedApps(in []string) ([]string, error) {
	if len(in) > MaxExcludedApps {
		return nil, badRequest("excluded_apps must contain at most %d apps", MaxExcludedApps)
	}
	seen := map[string]bool{}
	out := []string{}
	for _, name := range in {
		name = strings.TrimSpace(name)
		if name == "" {
			continue
		}
		if utf8.RuneCountInString(name) > MaxExcludedAppChars {
			return nil, badRequest("each excluded_apps name must be at most %d characters", MaxExcludedAppChars)
		}
		key := strings.ToLower(name)
		if seen[key] {
			continue
		}
		seen[key] = true
		out = append(out, name)
	}
	return out, nil
}

// excludedAppMatch reports whether currentApp exactly matches an
// excluded app (trimmed, case-insensitive). Substring matching is
// deliberately not used: excluding "Mail" must not block
// "Mailbox", and a client that knows the foreground app can name
// it exactly.
func excludedAppMatch(excluded []string, currentApp string) bool {
	currentApp = strings.TrimSpace(currentApp)
	if currentApp == "" {
		return false
	}
	for _, name := range excluded {
		if strings.EqualFold(name, currentApp) {
			return true
		}
	}
	return false
}

// planScreenBlockNotes returns the plan notes explaining why a
// plan request's screen image/description must not be used, or nil
// when screen use is allowed. hadScreen says whether the request
// actually carried an image or description, so the note can say
// what was dropped versus what is blocked in general.
func planScreenBlockNotes(privateMode bool, excluded []string, hadScreen bool) []string {
	var notes []string
	if privateMode {
		if hadScreen {
			notes = append(notes,
				"screen image/description was not used: private_mode is on, so no screenshot was sent to the planner")
		} else {
			notes = append(notes,
				"private_mode is on: screen capture and screen images are blocked for this request")
		}
	}
	if len(excluded) > 0 {
		if hadScreen {
			notes = append(notes, fmt.Sprintf(
				"screen image/description was not used: excluded_apps is set (%d app(s)) and the brain cannot verify an excluded app is absent from the image, so it was not sent to the planner",
				len(excluded)))
		} else {
			notes = append(notes, fmt.Sprintf(
				"excluded_apps is set (%d app(s)): screen images are blocked for this request because the brain cannot verify an excluded app is absent from an image",
				len(excluded)))
		}
	}
	return notes
}

// streamSession is one in-memory stream session. It holds counters
// and the last changed frame's signature cells only — never frame
// bytes. Guarded by Server.streamMu.
type streamSession struct {
	id           string
	startedAt    time.Time
	lastFrameAt  time.Time
	excludedApps []string
	minInterval  time.Duration

	framesReceived int
	framesChanged  int
	framesSkipped  int
	framesBlocked  int

	signature     []uint8 // StreamGridWidth*StreamGridHeight cells, or nil
	sigWidth      int
	sigHeight     int
	lastChangedAt time.Time
}

// StreamSessionRequest is the body of POST /v1/stream/session and
// its /start, /stop, /status and /frame sub-paths. Action is only
// read on the unified endpoint; the sub-paths imply it.
type StreamSessionRequest struct {
	Action         string   `json:"action,omitempty"` // start|stop|status|frame
	Consent        bool     `json:"consent,omitempty"`
	PrivateMode    bool     `json:"private_mode,omitempty"`
	ExcludedApps   []string `json:"excluded_apps,omitempty"`
	CurrentApp     string   `json:"current_app,omitempty"`
	SessionID      string   `json:"session_id,omitempty"`
	MinIntervalMs  *int     `json:"min_interval_ms,omitempty"`
	FramePNGBase64 string   `json:"frame_png_base64,omitempty"`
}

// StreamSessionResponse is a session snapshot. Changed and
// ChangedRatio are present only on frame responses. There is no
// field that could hold frame bytes: frames are never stored or
// echoed.
type StreamSessionResponse struct {
	Active         bool     `json:"active"`
	SessionID      string   `json:"session_id,omitempty"`
	StartedAt      string   `json:"started_at,omitempty"`
	LastFrameAt    string   `json:"last_frame_at,omitempty"`
	PrivateMode    bool     `json:"private_mode"`
	ExcludedApps   []string `json:"excluded_apps"`
	MinIntervalMs  int64    `json:"min_interval_ms"`
	FramesReceived int      `json:"frames_received"`
	FramesChanged  int      `json:"frames_changed"`
	FramesSkipped  int      `json:"frames_skipped"`
	FramesBlocked  int      `json:"frames_blocked"`
	Changed        *bool    `json:"changed,omitempty"`
	ChangedRatio   *float64 `json:"changed_ratio,omitempty"`
	Decision       string   `json:"decision,omitempty"` // changed|unchanged|too_soon|blocked_private_mode|blocked_excluded_app
	Width          int      `json:"width,omitempty"`
	Height         int      `json:"height,omitempty"`
	Notes          []string `json:"notes,omitempty"`
}

func (sess *streamSession) snapshot(active bool) StreamSessionResponse {
	resp := StreamSessionResponse{
		Active:         active,
		SessionID:      sess.id,
		StartedAt:      sess.startedAt.UTC().Format(time.RFC3339),
		ExcludedApps:   append([]string{}, sess.excludedApps...),
		MinIntervalMs:  sess.minInterval.Milliseconds(),
		FramesReceived: sess.framesReceived,
		FramesChanged:  sess.framesChanged,
		FramesSkipped:  sess.framesSkipped,
		FramesBlocked:  sess.framesBlocked,
	}
	if !sess.lastFrameAt.IsZero() {
		resp.LastFrameAt = sess.lastFrameAt.UTC().Format(time.RFC3339)
	}
	return resp
}

func emptyStreamResponse() StreamSessionResponse {
	return StreamSessionResponse{
		Active:        false,
		ExcludedApps:  []string{},
		MinIntervalMs: DefaultStreamMinIntervalMs,
	}
}

func (s *Server) handleStreamSession(w http.ResponseWriter, r *http.Request) {
	var req StreamSessionRequest
	// A frame is a base64 PNG, capped again after decoding.
	if !decodeJSONLimit(w, r, &req, 8<<20, "8MB") {
		return
	}
	s.streamAction(w, req.Action, req)
}

// handleStreamSessionAction serves one fixed action under
// /v1/stream/session/<action>. The body is optional for stop and
// status, so a bare POST works.
func (s *Server) handleStreamSessionAction(action string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req StreamSessionRequest
		if r.ContentLength != 0 {
			if !decodeJSONLimit(w, r, &req, 8<<20, "8MB") {
				return
			}
		}
		s.streamAction(w, action, req)
	}
}

func (s *Server) streamAction(w http.ResponseWriter, action string, req StreamSessionRequest) {
	var resp StreamSessionResponse
	var err error
	switch action {
	case "start":
		resp, err = s.streamStart(req)
	case "stop":
		resp = s.streamStop()
	case "status":
		resp = s.streamStatus()
	case "frame":
		resp, err = s.streamFrame(req)
	default:
		writeJSON(w, http.StatusBadRequest, map[string]string{
			"error": "action must be start, stop, status, or frame",
		})
		return
	}
	if err != nil {
		writeJSON(w, errorStatus(err), map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (s *Server) streamStart(req StreamSessionRequest) (StreamSessionResponse, error) {
	if req.PrivateMode {
		return StreamSessionResponse{}, &apiError{status: http.StatusForbidden,
			msg: "stream session refused: private_mode is on, so screen capture is blocked"}
	}
	if !req.Consent {
		return StreamSessionResponse{}, badRequest(
			"stream session refused: send \"consent\": true to confirm the person agreed to this screen stream")
	}
	excluded, err := normalizeExcludedApps(req.ExcludedApps)
	if err != nil {
		return StreamSessionResponse{}, err
	}
	minInterval := time.Duration(DefaultStreamMinIntervalMs) * time.Millisecond
	if req.MinIntervalMs != nil {
		if *req.MinIntervalMs < 0 || *req.MinIntervalMs > MaxStreamMinIntervalMs {
			return StreamSessionResponse{}, badRequest(
				"min_interval_ms must be between 0 and %d", MaxStreamMinIntervalMs)
		}
		minInterval = time.Duration(*req.MinIntervalMs) * time.Millisecond
	}
	idBytes := make([]byte, 16)
	if _, err := rand.Read(idBytes); err != nil {
		return StreamSessionResponse{}, &apiError{status: http.StatusInternalServerError,
			msg: "could not create a stream session id"}
	}
	s.streamMu.Lock()
	defer s.streamMu.Unlock()
	if s.stream != nil {
		return StreamSessionResponse{}, &apiError{status: http.StatusConflict,
			msg: "a stream session is already active; stop it before starting another"}
	}
	s.stream = &streamSession{
		id:           hex.EncodeToString(idBytes),
		startedAt:    time.Now(),
		excludedApps: excluded,
		minInterval:  minInterval,
	}
	resp := s.stream.snapshot(true)
	resp.Notes = append(resp.Notes,
		"stream session started with consent; frames are reduced to a change signature and never stored")
	return resp, nil
}

// streamStop ends the session and deletes its signature. Stopping
// when nothing is active is a plain no-op, not an error.
func (s *Server) streamStop() StreamSessionResponse {
	s.streamMu.Lock()
	defer s.streamMu.Unlock()
	if s.stream == nil {
		resp := emptyStreamResponse()
		resp.Notes = append(resp.Notes, "no stream session was active")
		return resp
	}
	resp := s.stream.snapshot(false)
	resp.Notes = append(resp.Notes,
		"stream session stopped; its frame signature and counters were deleted")
	s.stream = nil
	return resp
}

func (s *Server) streamStatus() StreamSessionResponse {
	s.streamMu.Lock()
	defer s.streamMu.Unlock()
	if s.stream == nil {
		resp := emptyStreamResponse()
		resp.Notes = append(resp.Notes, "no stream session is active")
		return resp
	}
	return s.stream.snapshot(true)
}

// streamFrame answers changed true/false for one client-captured
// frame. Privacy blocks are checked before the frame is decoded;
// a blocked frame is counted and otherwise untouched. The decoded
// frame is reduced to a signature and discarded — only the
// signature of the last changed frame is kept.
func (s *Server) streamFrame(req StreamSessionRequest) (StreamSessionResponse, error) {
	s.streamMu.Lock()
	defer s.streamMu.Unlock()
	sess := s.stream
	if sess == nil {
		return StreamSessionResponse{}, &apiError{status: http.StatusConflict,
			msg: "no stream session is active; start one with consent before sending frames"}
	}
	if req.SessionID != "" && req.SessionID != sess.id {
		return StreamSessionResponse{}, &apiError{status: http.StatusConflict,
			msg: "session_id does not match the active stream session"}
	}
	now := time.Now()
	blocked := func(decision, note string) StreamSessionResponse {
		sess.framesReceived++
		sess.framesBlocked++
		sess.lastFrameAt = now
		resp := sess.snapshot(true)
		changed := false
		resp.Changed = &changed
		resp.Decision = decision
		resp.Notes = append(resp.Notes, note)
		return resp
	}
	if req.PrivateMode {
		return blocked("blocked_private_mode",
			"frame blocked: private_mode is on, so the frame was not decoded or compared"), nil
	}
	if excludedAppMatch(sess.excludedApps, req.CurrentApp) {
		return blocked("blocked_excluded_app",
			"frame blocked: the current app is on the exclusion list, so the frame was not decoded or compared"), nil
	}
	if strings.TrimSpace(req.FramePNGBase64) == "" {
		return StreamSessionResponse{}, badRequest("frame_png_base64 is required")
	}
	if len(req.FramePNGBase64) > base64.StdEncoding.EncodedLen(MaxScreenImageBytes)+1024 {
		return StreamSessionResponse{}, &apiError{status: http.StatusRequestEntityTooLarge,
			msg: fmt.Sprintf("frame_png_base64 is too large: one frame is capped at %d MB", MaxScreenImageBytes>>20)}
	}
	data, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.FramePNGBase64))
	if err != nil {
		return StreamSessionResponse{}, badRequest("frame_png_base64 is not valid base64")
	}
	if len(data) > MaxScreenImageBytes {
		return StreamSessionResponse{}, &apiError{status: http.StatusRequestEntityTooLarge,
			msg: fmt.Sprintf("frame_png_base64 is too large: one frame is capped at %d MB", MaxScreenImageBytes>>20)}
	}
	signature, width, height, err := frameSignature(data)
	if err != nil {
		return StreamSessionResponse{}, badRequest("%s", err.Error())
	}
	// data and the decoded image go out of scope here; only the
	// signature below may be kept, and only if the frame changed.

	sess.framesReceived++
	sess.lastFrameAt = now
	changed := false
	ratio := 1.0
	decision := ""
	var notes []string
	switch {
	case sess.signature == nil:
		changed = true
		decision = "changed"
		notes = append(notes, "first frame of this stream session")
	default:
		ratio = signatureChangedRatio(sess.signature, sess.sigWidth, sess.sigHeight,
			signature, width, height)
		switch {
		case ratio <= StreamChangeThreshold:
			decision = "unchanged"
			notes = append(notes, fmt.Sprintf(
				"screen barely changed (%.1f%% of cells, threshold %.1f%%)",
				ratio*100, StreamChangeThreshold*100))
		case now.Sub(sess.lastChangedAt) < sess.minInterval:
			decision = "too_soon"
			notes = append(notes, fmt.Sprintf(
				"screen changed (%.1f%% of cells) but the last changed frame was under %dms ago; the change is not lost, send again after the interval",
				ratio*100, sess.minInterval.Milliseconds()))
		default:
			changed = true
			decision = "changed"
			notes = append(notes, fmt.Sprintf(
				"screen changed (%.1f%% of cells)", ratio*100))
		}
	}
	if changed {
		sess.framesChanged++
		sess.signature = signature
		sess.sigWidth = width
		sess.sigHeight = height
		sess.lastChangedAt = now
	} else {
		// Skipped frames never replace the remembered signature,
		// so slow drift accumulates against the last changed
		// frame instead of being forgotten step by step.
		sess.framesSkipped++
	}
	resp := sess.snapshot(true)
	resp.Width = width
	resp.Height = height
	resp.Changed = &changed
	resp.ChangedRatio = &ratio
	resp.Decision = decision
	resp.Notes = notes
	return resp, nil
}

// frameSignature reduces PNG bytes to the 32x18 average-luminance
// signature. The decoded image is discarded by the caller.
func frameSignature(data []byte) (cells []uint8, width, height int, err error) {
	cfg, err := png.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return nil, 0, 0, fmt.Errorf("frame_png_base64 is not a PNG image")
	}
	if cfg.Width <= 0 || cfg.Height <= 0 ||
		int64(cfg.Width)*int64(cfg.Height) > MaxStreamFramePixels {
		return nil, 0, 0, fmt.Errorf("frame is too large: %dx%d exceeds the %d-pixel cap",
			cfg.Width, cfg.Height, MaxStreamFramePixels)
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, 0, 0, fmt.Errorf("frame_png_base64 could not be decoded as PNG")
	}
	bounds := img.Bounds()
	width, height = bounds.Dx(), bounds.Dy()
	sums := make([]uint64, StreamGridWidth*StreamGridHeight)
	counts := make([]uint64, StreamGridWidth*StreamGridHeight)
	for y := 0; y < height; y++ {
		cy := y * StreamGridHeight / height
		for x := 0; x < width; x++ {
			cx := x * StreamGridWidth / width
			r, g, b, _ := img.At(bounds.Min.X+x, bounds.Min.Y+y).RGBA()
			luminance := (299*(r>>8) + 587*(g>>8) + 114*(b>>8)) / 1000
			i := cy*StreamGridWidth + cx
			sums[i] += uint64(luminance)
			counts[i]++
		}
	}
	cells = make([]uint8, len(sums))
	for i := range sums {
		if counts[i] > 0 {
			cells[i] = uint8(sums[i] / counts[i])
		}
	}
	return cells, width, height, nil
}

// signatureChangedRatio is the fraction of cells whose luminance
// moved by more than StreamCellChangeDelta. A resized frame is a
// new screen: ratio 1.0, the safe direction.
func signatureChangedRatio(prev []uint8, prevW, prevH int, next []uint8, nextW, nextH int) float64 {
	if prevW != nextW || prevH != nextH || len(prev) != len(next) || len(prev) == 0 {
		return 1.0
	}
	changed := 0
	for i := range prev {
		diff := int(prev[i]) - int(next[i])
		if diff < 0 {
			diff = -diff
		}
		if diff > StreamCellChangeDelta {
			changed++
		}
	}
	return float64(changed) / float64(len(prev))
}
