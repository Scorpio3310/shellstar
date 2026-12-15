package logx

import (
	"errors"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/clock"
)

func TestLineFormat(t *testing.T) {
	chicago := time.FixedZone("CST", -6*60*60)
	var out strings.Builder
	log := New(&out, clock.NewFake(time.Date(2026, 12, 20, 17, 59, 59, 0, chicago)))
	log.Info("sweep", "removed", 3, "codes", "a,b,c")
	want := "2026-12-20T17:59:59-06:00 INFO sweep removed=3 codes=a,b,c\n"
	if out.String() != want {
		t.Fatalf("got %q, want %q", out.String(), want)
	}
}

func TestQuotesAwkwardValues(t *testing.T) {
	var out strings.Builder
	log := New(&out, clock.NewFake(time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)))
	log.Warn("save", "err", errors.New("disk full"), "path", "", "odd")
	want := `2026-03-14T12:00:00Z WARN save err="disk full" path="" odd=(missing)` + "\n"
	if out.String() != want {
		t.Fatalf("got %q, want %q", out.String(), want)
	}
}

func TestLevels(t *testing.T) {
	var out strings.Builder
	log := New(&out, clock.NewFake(time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)))
	log.Debug("hidden")
	log.SetLevel(Debug)
	log.Debug("shown")
	if strings.Contains(out.String(), "hidden") || !strings.Contains(out.String(), "DEBUG shown") {
		t.Fatalf("levels: %q", out.String())
	}
	for text, want := range map[string]Level{"debug": Debug, "INFO": Info, "warning": Warn, "error": Error} {
		if got, err := ParseLevel(text); err != nil || got != want {
			t.Errorf("ParseLevel(%q) = %v, %v", text, got, err)
		}
	}
	if _, err := ParseLevel("loud"); err == nil {
		t.Error("ParseLevel(loud) is no error")
	}
}

func TestNilLoggerIsQuiet(t *testing.T) {
	var log *Logger
	log.Info("nothing", "at", "all")
	log.SetLevel(Debug)
}
