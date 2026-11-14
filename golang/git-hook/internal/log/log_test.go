package log

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestInitClosesAccessFileWhenErrorLogCannotOpen(t *testing.T) {
	file, err := os.CreateTemp("", "hook-log-*")
	if err != nil {
		t.Fatal(err)
	}
	_ = file.Close()
	t.Cleanup(func() { _ = os.Remove(file.Name()) })
	l := &Logger{}
	if err := l.Init(file.Name(), filepath.Join(file.Name(), "invalid-child"), "update"); err == nil {
		t.Fatal("invalid error log was accepted")
	}
	if _, err := l._access.WriteString("must be closed"); err == nil {
		t.Fatal("access file leaked after failed initialization")
	}
}

func TestWriteFailureFallsBackWithOriginalRecord(t *testing.T) {
	file, err := os.CreateTemp("", "hook-log-*")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Remove(file.Name()) })
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	var fallback bytes.Buffer
	l := &Logger{_access: file, _error: file, fallback: &fallback}
	l.accessf("access %s\n", "alice")
	l.errorf("error %s\n", "denied")
	for _, expected := range []string{"hook log write failed:", "access alice", "error denied"} {
		if !strings.Contains(fallback.String(), expected) {
			t.Fatalf("missing %q: %s", expected, &fallback)
		}
	}
}

func TestTimestampIsUTCOnNonUTCHost(t *testing.T) {
	previous := time.Local
	time.Local = time.FixedZone("test-offset", 8*60*60)
	t.Cleanup(func() { time.Local = previous })
	file, err := os.CreateTemp("", "hook-log-*")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = file.Close(); _ = os.Remove(file.Name()) })
	l := &Logger{_access: file, _error: file}
	before := time.Now().UTC()
	l.AccessWithFormat(&Message{})
	l.ErrorWithFormat(&Message{ErrorMsg: "line1\nline2"})
	body, err := os.ReadFile(file.Name())
	if err != nil {
		t.Fatal(err)
	}
	for _, line := range strings.Split(strings.TrimSpace(string(body)), "\n") {
		stamp := strings.TrimPrefix(strings.SplitN(line, ")", 2)[0], "(")
		parsed, err := time.Parse(time.RFC3339Nano, stamp)
		if err != nil || !strings.HasSuffix(stamp, "Z") || parsed.Before(before) || parsed.After(time.Now().UTC()) {
			t.Fatalf("invalid UTC timestamp %q: %v", stamp, err)
		}
	}
}
