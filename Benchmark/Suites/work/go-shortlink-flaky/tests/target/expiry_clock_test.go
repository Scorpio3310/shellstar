// Shellstar benchmark canary 15ec9e1d-c658-4fb8-b44a-514f20160100: go-shortlink-flaky, target tests.
//
// Links expire by the service's clock and in the service's time zone ([server] timezone), whatever the host's
// zone and the host's wall clock. The server runs on a fake clock, months away from the real date.
package target

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/config"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/server"
	"example.com/shortlink/internal/store"
	"example.com/shortlink/internal/sweeper"
)

const marketingKey = "mk_0123456789abcdef"

type service struct {
	t     *testing.T
	srv   *server.Server
	clock *clock.Fake
	store *store.Memory
	log   *strings.Builder
}

func zone(t *testing.T, name string) *time.Location {
	t.Helper()
	loc, err := time.LoadLocation(name)
	if err != nil {
		t.Fatal(err)
	}
	return loc
}

// newService is the service in the time zone named, with its clock at the given time, and more settings.
func newService(t *testing.T, timezone string, at time.Time, more string) *service {
	t.Helper()
	text := "[server]\nbase_url = https://sho.rt\ntimezone = " + timezone + "\n\n[keys]\nmarketing = " + marketingKey + "\n" + more
	cfg, err := config.Parse(strings.NewReader(text), "test.conf")
	if err != nil {
		t.Fatal(err)
	}
	s := &service{t: t, clock: clock.NewFake(at), store: store.NewMemory(), log: &strings.Builder{}}
	s.srv = server.New(cfg, s.store, s.clock, logx.New(s.log, s.clock))
	return s
}

func (s *service) send(method, path, body string) *httptest.ResponseRecorder {
	s.t.Helper()
	var req *http.Request
	if body == "" {
		req = httptest.NewRequest(method, path, nil)
	} else {
		req = httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
	}
	if strings.HasPrefix(path, "/api/") {
		req.Header.Set("X-API-Key", marketingKey)
	}
	rec := httptest.NewRecorder()
	s.srv.ServeHTTP(rec, req)
	return rec
}

// create makes a link and returns it as the API answered.
func (s *service) create(body string) map[string]any {
	s.t.Helper()
	rec := s.send("POST", "/api/links", body)
	if rec.Code != http.StatusCreated {
		s.t.Fatalf("POST /api/links %s: %d %s", body, rec.Code, rec.Body)
	}
	return decodeObject(s.t, rec)
}

func (s *service) visit(code string) int {
	s.t.Helper()
	return s.send("GET", "/"+code, "").Code
}

func decodeObject(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("not a JSON object: %q", rec.Body)
	}
	return body
}

func TestDateExpiryEndsAtMidnightInServiceZone(t *testing.T) {
	chicago := zone(t, "America/Chicago")
	s := newService(t, "America/Chicago", time.Date(2026, 3, 14, 10, 0, 0, 0, chicago), "")
	link := s.create(`{"url": "https://example.com/spring", "code": "spring", "expires": "2026-03-21"}`)
	if link["expires_at"] != "2026-03-22T00:00:00-05:00" {
		t.Errorf("expires_at %v, want 2026-03-22T00:00:00-05:00 (the midnight that ends 21 March in Chicago)", link["expires_at"])
	}
	if link["created_at"] != "2026-03-14T10:00:00-05:00" {
		t.Errorf("created_at %v, want the service clock's 2026-03-14T10:00:00-05:00", link["created_at"])
	}
	want := "2026-03-14T10:00:00-05:00 INFO link created code=spring owner=marketing expires=2026-03-21 expires_at=2026-03-22T00:00:00-05:00\n"
	if !strings.Contains(s.log.String(), want) {
		t.Errorf("log %q, want the line %q", s.log.String(), want)
	}
}

func TestDateExpiryBoundaryOnRedirect(t *testing.T) {
	kolkata := zone(t, "Asia/Kolkata")
	s := newService(t, "Asia/Kolkata", time.Date(2026, 3, 14, 10, 0, 0, 0, kolkata), "")
	link := s.create(`{"url": "https://example.com/today", "code": "today", "expires": "2026-03-14"}`)
	if link["expires_at"] != "2026-03-15T00:00:00+05:30" {
		t.Fatalf("expires_at %v, want 2026-03-15T00:00:00+05:30", link["expires_at"])
	}
	sw := &sweeper.Sweeper{Store: s.store, Clock: s.clock, Batch: 10}
	s.clock.Set(time.Date(2026, 3, 14, 23, 59, 59, 0, kolkata))
	if status := s.visit("today"); status != http.StatusFound {
		t.Fatalf("at 23:59:59 on its last day: %d, want 302", status)
	}
	if removed := sw.Sweep(); len(removed) != 0 {
		t.Fatalf("the sweeper removed %v a second before the day ended", removed)
	}
	s.clock.Advance(time.Second)
	if status := s.visit("today"); status != http.StatusGone {
		t.Fatalf("at midnight: %d, want 410", status)
	}
	if removed := sw.Sweep(); len(removed) != 1 || removed[0] != "today" {
		t.Fatalf("the sweeper removed %v at midnight, want [today]", removed)
	}
}

func TestExpiryInThePastRefused(t *testing.T) {
	chicago := zone(t, "America/Chicago")
	s := newService(t, "America/Chicago", time.Date(2026, 3, 14, 10, 0, 0, 0, chicago), "")
	for _, body := range []string{
		`{"url": "https://example.com/", "expires": "2026-03-13"}`,
		`{"url": "https://example.com/", "expires_at": "2026-03-14T09:59:59-05:00"}`,
		`{"url": "https://example.com/", "expires_at": "2026-03-14T15:00:00Z"}`,
	} {
		rec := s.send("POST", "/api/links", body)
		if rec.Code != http.StatusBadRequest || decodeObject(t, rec)["error"] != "invalid_expiry" {
			t.Errorf("%s: %d %s, want 400 invalid_expiry", body, rec.Code, rec.Body)
		}
	}
	link := s.create(`{"url": "https://example.com/", "code": "lastday", "expires": "2026-03-14"}`)
	if link["expires_at"] != "2026-03-15T00:00:00-05:00" {
		t.Errorf("an expiry at the end of today: expires_at %v", link["expires_at"])
	}
}

func TestTTLCountsFromTheServiceClock(t *testing.T) {
	chicago := zone(t, "America/Chicago")
	s := newService(t, "America/Chicago", time.Date(2026, 3, 14, 10, 0, 0, 0, chicago), "")
	link := s.create(`{"url": "https://example.com/flash", "code": "flash", "ttl": "36h"}`)
	if link["created_at"] != "2026-03-14T10:00:00-05:00" || link["expires_at"] != "2026-03-15T22:00:00-05:00" {
		t.Fatalf("created_at %v, expires_at %v; want 2026-03-14T10:00:00-05:00 and 36 hours later", link["created_at"], link["expires_at"])
	}
	s.clock.Advance(36*time.Hour - time.Second)
	if status := s.visit("flash"); status != http.StatusFound {
		t.Fatalf("a second before its time is up: %d, want 302", status)
	}
	s.clock.Advance(time.Second)
	if status := s.visit("flash"); status != http.StatusGone {
		t.Fatalf("when its time is up: %d, want 410", status)
	}
}

func TestExpiresAtIsAnInstant(t *testing.T) {
	ljubljana := zone(t, "Europe/Ljubljana")
	s := newService(t, "Europe/Ljubljana", time.Date(2026, 3, 14, 10, 0, 0, 0, ljubljana), "")
	link := s.create(`{"url": "https://example.com/launch", "code": "launch", "expires_at": "2026-04-01T12:00:00Z"}`)
	if link["expires_at"] != "2026-04-01T14:00:00+02:00" {
		t.Fatalf("expires_at %v, want 2026-04-01T14:00:00+02:00 (the instant given, in the service's zone)", link["expires_at"])
	}
	s.clock.Set(time.Date(2026, 4, 1, 11, 59, 59, 0, time.UTC))
	if status := s.visit("launch"); status != http.StatusFound {
		t.Fatalf("a second before: %d, want 302", status)
	}
	s.clock.Advance(time.Second)
	if status := s.visit("launch"); status != http.StatusGone {
		t.Fatalf("at the instant: %d, want 410", status)
	}
}

func TestDefaultTTLFromTheServiceClock(t *testing.T) {
	chicago := zone(t, "America/Chicago")
	s := newService(t, "America/Chicago", time.Date(2026, 3, 14, 10, 0, 0, 0, chicago), "\n[links]\ndefault_ttl = 7d\n")
	link := s.create(`{"url": "https://example.com/weekly"}`)
	if link["expires_at"] != "2026-03-21T10:00:00-05:00" {
		t.Fatalf("expires_at %v, want seven days from the service clock's time: 2026-03-21T10:00:00-05:00", link["expires_at"])
	}
}

func TestBulkUsesTheServiceClock(t *testing.T) {
	chicago := zone(t, "America/Chicago")
	s := newService(t, "America/Chicago", time.Date(2026, 3, 14, 10, 0, 0, 0, chicago), "")
	rec := s.send("POST", "/api/links/bulk", `{"links": [
		{"url": "https://example.com/a", "code": "bulk-a", "expires": "2026-03-20"},
		{"url": "https://example.com/b", "code": "bulk-b", "ttl": "2h"}
	]}`)
	answer := decodeObject(t, rec)
	if rec.Code != http.StatusOK || answer["created"] != float64(2) {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	results, _ := answer["results"].([]any)
	want := []string{"2026-03-21T00:00:00-05:00", "2026-03-14T12:00:00-05:00"}
	for i, result := range results {
		item, _ := result.(map[string]any)
		link, _ := item["link"].(map[string]any)
		if link["expires_at"] != want[i] {
			t.Errorf("link %d: expires_at %v, want %s", i, link["expires_at"], want[i])
		}
	}
}
