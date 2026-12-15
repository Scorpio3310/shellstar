package server

import (
	"net/http"
	"strings"
	"testing"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/config"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/store"
)

func TestHealth(t *testing.T) {
	f := newFixture(t, "")
	f.put("one", "marketing", start, nil)
	rec := f.do("GET", "/healthz", "", "")
	body := object(t, rec)
	if rec.Code != 200 || body["status"] != "ok" || body["links"] != float64(1) || body["time"] != "2026-03-14T10:00:00-05:00" {
		t.Fatalf("%d %v", rec.Code, body)
	}
	if ct := rec.Header().Get("Content-Type"); ct != "application/json; charset=utf-8" {
		t.Fatalf("Content-Type %q", ct)
	}
}

func TestWrongMethod(t *testing.T) {
	f := newFixture(t, "")
	rec := f.do("PUT", "/api/links", marketing, `{}`)
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("PUT /api/links: %d", rec.Code)
	}
}

func TestTimesAreInTheServiceZone(t *testing.T) {
	f := newFixture(t, "")
	f.put("utc", "marketing", start.UTC(), nil)
	got := object(t, f.do("GET", "/api/links/utc", marketing, ""))
	if got["created_at"] != "2026-03-14T10:00:00-05:00" {
		t.Fatalf("created_at %v", got["created_at"])
	}
}

// panicky is a store whose Len fails the way a bug would.
type panicky struct{ *store.Memory }

func (panicky) Len() int { panic("store is broken") }

func TestPanicIsA500(t *testing.T) {
	cfg, err := config.Parse(strings.NewReader(baseConfig), "test.conf")
	if err != nil {
		t.Fatal(err)
	}
	var out strings.Builder
	clk := clock.NewFake(start)
	srv := New(cfg, panicky{store.NewMemory()}, clk, logx.New(&out, clk))
	f := &fixture{t: t, srv: srv, clock: clk, log: &out}
	rec := f.do("GET", "/healthz", "", "")
	if rec.Code != http.StatusInternalServerError || errorCode(t, rec) != "internal" {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	if !strings.Contains(out.String(), `ERROR panic method=GET path=/healthz panic="store is broken"`) {
		t.Fatalf("log %q", out.String())
	}
}

func TestDebugLogsEachRequest(t *testing.T) {
	f := newFixture(t, "\n[log]\nlevel = debug\n")
	f.srv.log.SetLevel(logx.Debug)
	f.do("GET", "/healthz", "", "")
	if !strings.Contains(f.log.String(), "DEBUG request method=GET path=/healthz status=200 took=0s") {
		t.Fatalf("log %q", f.log.String())
	}
}
