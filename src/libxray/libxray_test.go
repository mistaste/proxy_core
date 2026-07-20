package libxray

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestConsumeProbeResponseReadsSustainedPayload(t *testing.T) {
	payload := strings.Repeat("x", int(probeVerificationBytes))
	response := &http.Response{
		StatusCode:    http.StatusOK,
		ContentLength: int64(len(payload)),
		Body:          io.NopCloser(strings.NewReader(payload)),
	}

	read, err := consumeProbeResponse(response)
	if err != nil {
		t.Fatal(err)
	}
	if read != probeVerificationBytes {
		t.Fatalf("read=%d want=%d", read, probeVerificationBytes)
	}
}

func TestConsumeProbeResponseRejectsTruncatedKnownLength(t *testing.T) {
	response := &http.Response{
		StatusCode:    http.StatusOK,
		ContentLength: probeVerificationBytes,
		Body:          io.NopCloser(strings.NewReader("too short")),
	}

	if _, err := consumeProbeResponse(response); err == nil {
		t.Fatal("expected truncated response to fail")
	}
}

func TestConsumeProbeResponseAcceptsNoContent(t *testing.T) {
	response := &http.Response{
		StatusCode:    http.StatusNoContent,
		ContentLength: 0,
		Body:          http.NoBody,
	}

	read, err := consumeProbeResponse(response)
	if err != nil || read != 0 {
		t.Fatalf("read=%d err=%v", read, err)
	}
}
