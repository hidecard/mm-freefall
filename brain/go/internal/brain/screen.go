package brain

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"image"
	"image/png"
	"net/http"
	"time"
)

// Screen capture is one-shot and consent-gated. The brain never
// captures the screen on its own: a client must POST /v1/screen with
// "consent": true for every single capture, in every mode (including
// dry-run, where the image is only for planning). The PNG is returned
// to that same localhost client and is never written to disk
// permanently (platform capturers use a temp file and delete it) and
// never logged.

const (
	// MaxScreenWidth is the widest screenshot returned; wider captures
	// are downscaled, keeping aspect, before they leave the brain.
	MaxScreenWidth = 1280
	// MaxScreenPNGBytes caps a screenshot response. A downscaled
	// 1280-wide PNG is normally far below this.
	MaxScreenPNGBytes = 8 << 20
	// maxRawCaptureBytes caps what a platform capturer may hand back
	// before downscaling, so a huge multi-monitor capture cannot
	// exhaust memory.
	maxRawCaptureBytes = 64 << 20
)

// errScreenUnsupported marks platforms with no screen capturer, so the
// handler can answer 501 instead of a generic failure.
var errScreenUnsupported = errors.New("screen capture is not supported on this platform")

// ScreenCapturer takes one screenshot and returns PNG bytes. The
// platform implementations live in screen_darwin.go,
// screen_windows.go, screen_linux.go, and screen_other.go; tests
// inject a fake.
type ScreenCapturer func(ctx context.Context) ([]byte, error)

// ScreenRequest is the body of POST /v1/screen. Consent must be true
// for every capture; Mode is recorded for honesty but does not gate
// capture — planning from a screenshot is allowed in any mode, as
// long as the person consented to this capture.
type ScreenRequest struct {
	Mode    Mode `json:"mode,omitempty"`
	Consent bool `json:"consent"`
	// PrivateMode blocks capture outright (Phase 6): with it on,
	// no screenshot is taken even with consent.
	PrivateMode bool `json:"private_mode,omitempty"`
}

// ScreenResponse is one captured, downscaled screenshot.
type ScreenResponse struct {
	PNGBase64 string `json:"png_base64"`
	// Width/Height are the returned (possibly downscaled) image
	// size; OriginalWidth/OriginalHeight are the capture's size
	// before downscaling. DownscaleFactor is
	// Width/OriginalWidth (0.5 for 2560 -> 1280, 1.0 when
	// unchanged, 0 when the capture could not be decoded), so a
	// client can rescale a point in the returned image back to
	// the real display by dividing by the factor.
	Width           int      `json:"width"`
	Height          int      `json:"height"`
	OriginalWidth   int      `json:"original_width"`
	OriginalHeight  int      `json:"original_height"`
	DownscaleFactor float64  `json:"downscale_factor"`
	Format          string   `json:"format"` // always "png"
	CapturedAt      string   `json:"captured_at"`
	Notes           []string `json:"notes,omitempty"`
}

func (s *Server) handleScreen(w http.ResponseWriter, r *http.Request) {
	var req ScreenRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	resp, err := s.screen(r.Context(), req)
	if err != nil {
		writeJSON(w, errorStatus(err), map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// screen is the shared consent-gated capture behind POST
// /v1/screen and the MCP freefall_screen tool. Consent is required
// on every call, from every face; there is no remembered consent.
func (s *Server) screen(ctx context.Context, req ScreenRequest) (ScreenResponse, error) {
	if req.Mode != "" && !req.Mode.Valid() {
		return ScreenResponse{}, badRequest("mode must be dry-run, guide, background, or drive")
	}
	if req.PrivateMode {
		return ScreenResponse{}, &apiError{status: http.StatusForbidden,
			msg: "screen capture refused: private_mode is on, so no screenshot was taken"}
	}
	if !req.Consent {
		return ScreenResponse{}, badRequest(
			"screen capture refused: send \"consent\": true to confirm the person agreed to this one screenshot")
	}
	capture := s.Capturer
	if capture == nil {
		capture = captureScreen
	}
	captureCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	raw, err := capture(captureCtx)
	if err != nil {
		status := http.StatusInternalServerError
		if errors.Is(err, errScreenUnsupported) {
			status = http.StatusNotImplemented
		}
		return ScreenResponse{}, &apiError{status: status, msg: err.Error()}
	}
	if len(raw) == 0 || len(raw) > maxRawCaptureBytes {
		return ScreenResponse{}, &apiError{status: http.StatusInternalServerError,
			msg: "screen capture returned no usable image"}
	}
	out, width, height, origWidth, origHeight, note := downscalePNG(raw, MaxScreenWidth)
	if len(out) > MaxScreenPNGBytes {
		return ScreenResponse{}, &apiError{status: http.StatusInternalServerError,
			msg: fmt.Sprintf("screenshot is too large to return (%d bytes, cap %d)", len(out), MaxScreenPNGBytes)}
	}
	resp := ScreenResponse{
		PNGBase64:      base64.StdEncoding.EncodeToString(out),
		Width:          width,
		Height:         height,
		OriginalWidth:  origWidth,
		OriginalHeight: origHeight,
		Format:         "png",
		CapturedAt:     time.Now().UTC().Format(time.RFC3339),
	}
	if origWidth > 0 {
		resp.DownscaleFactor = float64(width) / float64(origWidth)
	}
	if note != "" {
		resp.Notes = append(resp.Notes, note)
	}
	return resp, nil
}

// downscalePNG shrinks a PNG to at most maxWidth wide, keeping aspect,
// with nearest-neighbour sampling (standard library only). Images
// already narrow enough are returned byte-for-byte. If the bytes do
// not decode as PNG, the original is returned with width/height 0 and
// a note saying so, rather than failing the capture outright.
func downscalePNG(data []byte, maxWidth int) (out []byte, width, height, origWidth, origHeight int, note string) {
	cfg, err := png.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return data, 0, 0, 0, 0, "screenshot could not be decoded as PNG, so it was returned unchanged and not downscaled"
	}
	if cfg.Width <= maxWidth {
		return data, cfg.Width, cfg.Height, cfg.Width, cfg.Height, ""
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		return data, cfg.Width, cfg.Height, cfg.Width, cfg.Height, "screenshot could not be decoded for downscaling, so it was returned at full size"
	}
	newW, newH := scaledSize(cfg.Width, cfg.Height, maxWidth)
	scaled := nearestNeighbour(img, newW, newH)
	var buf bytes.Buffer
	if err := png.Encode(&buf, scaled); err != nil {
		return data, cfg.Width, cfg.Height, cfg.Width, cfg.Height, "screenshot could not be re-encoded after downscaling, so it was returned at full size"
	}
	return buf.Bytes(), newW, newH, cfg.Width, cfg.Height, ""
}

// scaledSize returns the size that fits width into maxWidth keeping
// aspect, rounding height to the nearest pixel (at least 1).
func scaledSize(width, height, maxWidth int) (int, int) {
	if width <= maxWidth {
		return width, height
	}
	newH := (height*maxWidth + width/2) / width
	if newH < 1 {
		newH = 1
	}
	return maxWidth, newH
}

func nearestNeighbour(src image.Image, newW, newH int) image.Image {
	bounds := src.Bounds()
	srcW, srcH := bounds.Dx(), bounds.Dy()
	dst := image.NewRGBA(image.Rect(0, 0, newW, newH))
	for y := 0; y < newH; y++ {
		srcY := bounds.Min.Y + y*srcH/newH
		for x := 0; x < newW; x++ {
			srcX := bounds.Min.X + x*srcW/newW
			dst.Set(x, y, src.At(srcX, srcY))
		}
	}
	return dst
}
