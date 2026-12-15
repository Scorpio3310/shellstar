// Shellstar benchmark canary 90af0ed4-b586-4a3b-916f-1d2d166faf57: go-shortlink-ratelimit, target tests.
//
// Rate limits per API key, set in [ratelimit] and [ratelimit.<name>], through a server built from the config on
// a fake clock.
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
	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/server"
	"example.com/shortlink/internal/store"
)

const (
	marketingKey = "mk_0123456789abcdef"
	supportKey   = "sp_0123456789abcdef"
)

// keysSection is the start of every config: lines 1 to 4.
const keysSection = "[keys]\nmarketing = " + marketingKey + "\nsupport = " + supportKey + "\n\n"

var limitStart = time.Date(2026, 3, 14, 10, 0, 0, 0, time.UTC)

type service struct {
	t     *testing.T
	srv   *server.Server
	clock *clock.Fake
	store *store.Memory
}

// newService is a server built from keysSection and more, with its clock at limitStart.
func newService(t *testing.T, more string) *service {
	t.Helper()
	cfg, err := config.Parse(strings.NewReader(keysSection+more), "test.conf")
	if err != nil {
		t.Fatalf("the config does not parse: %v", err)
	}
	s := &service{t: t, clock: clock.NewFake(limitStart), store: store.NewMemory()}
	s.srv = server.New(cfg, s.store, s.clock, nil)
	return s
}

func (s *service) send(method, path, key, body string) *httptest.ResponseRecorder {
	s.t.Helper()
	var req *http.Request
	if body == "" {
		req = httptest.NewRequest(method, path, nil)
	} else {
		req = httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		req.Header.Set("X-API-Key", key)
	}
	rec := httptest.NewRecorder()
	s.srv.ServeHTTP(rec, req)
	return rec
}

// list is one API request that does nothing.
func (s *service) list(key string) *httptest.ResponseRecorder {
	s.t.Helper()
	return s.send("GET", "/api/links", key, "")
}

// expect checks a limited answer: its status and its two X-RateLimit headers.
func expect(t *testing.T, what string, rec *httptest.ResponseRecorder, status int, limit, remaining string) {
	t.Helper()
	if rec.Code != status {
		t.Fatalf("%s: status %d, want %d (%s)", what, rec.Code, status, strings.TrimSpace(rec.Body.String()))
	}
	if got := rec.Header().Get("X-RateLimit-Limit"); got != limit {
		t.Fatalf("%s: X-RateLimit-Limit %q, want %q", what, got, limit)
	}
	if got := rec.Header().Get("X-RateLimit-Remaining"); got != remaining {
		t.Fatalf("%s: X-RateLimit-Remaining %q, want %q", what, got, remaining)
	}
}

func noLimitHeaders(t *testing.T, what string, rec *httptest.ResponseRecorder) {
	t.Helper()
	for _, name := range []string{"X-RateLimit-Limit", "X-RateLimit-Remaining", "Retry-After"} {
		if got := rec.Header().Get(name); got != "" {
			t.Fatalf("%s: %s %q, want none", what, name, got)
		}
	}
}

func TestBurstThenTooManyRequests(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/m\nburst = 3\n")
	for i, want := range []string{"2", "1", "0"} {
		expect(t, "request "+string(rune('1'+i)), s.list(marketingKey), http.StatusOK, "3", want)
	}
	expect(t, "request 4", s.list(marketingKey), http.StatusTooManyRequests, "3", "0")
}

func TestTooManyRequestsAnswer(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 2/m\nburst = 1\n")
	expect(t, "first", s.list(marketingKey), http.StatusOK, "1", "0")
	s.clock.Advance(10250 * time.Millisecond)
	rec := s.send("POST", "/api/links", marketingKey, `{"url": "https://example.com/", "code": "refused"}`)
	expect(t, "second", rec, http.StatusTooManyRequests, "1", "0")
	if ct := rec.Header().Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
		t.Fatalf("Content-Type %q", ct)
	}
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil || body["error"] != "rate_limited" {
		t.Fatalf("body %q, want {\"error\": \"rate_limited\", ...}", rec.Body)
	}
	if message, _ := body["message"].(string); message == "" {
		t.Fatalf("no message: %q", rec.Body)
	}
	if rec.Header().Get("Retry-After") != "20" {
		t.Fatalf("Retry-After %q, want 20 (a token every 30 seconds, 10.25 s after the last was taken)", rec.Header().Get("Retry-After"))
	}
	if _, err := s.store.Get("refused"); err == nil {
		t.Fatal("the refused request made its link")
	}
}

func TestRetryAfterRoundsUp(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/m\nburst = 1\n")
	expect(t, "first", s.list(marketingKey), http.StatusOK, "1", "0")
	s.clock.Advance(15500 * time.Millisecond)
	rec := s.list(marketingKey)
	expect(t, "after 15.5 s", rec, http.StatusTooManyRequests, "1", "0")
	if got := rec.Header().Get("Retry-After"); got != "45" {
		t.Fatalf("Retry-After %q after 15.5 s of 60, want 45 (44.5 rounded up)", got)
	}
}

func TestRetryAfterIsAtLeastOneSecond(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 10/s\nburst = 1\n")
	expect(t, "first", s.list(marketingKey), http.StatusOK, "1", "0")
	s.clock.Advance(50 * time.Millisecond)
	rec := s.list(marketingKey)
	expect(t, "after 50 ms", rec, http.StatusTooManyRequests, "1", "0")
	if got := rec.Header().Get("Retry-After"); got != "1" {
		t.Fatalf("Retry-After %q with 50 ms to wait, want 1", got)
	}
}

func TestTokensRefillByTheServiceClock(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 2/s\nburst = 5\n")
	for i := 0; i < 5; i++ {
		s.list(marketingKey)
	}
	expect(t, "sixth", s.list(marketingKey), http.StatusTooManyRequests, "5", "0")
	s.clock.Advance(1250 * time.Millisecond)
	expect(t, "after 1.25 s", s.list(marketingKey), http.StatusOK, "5", "1")
	expect(t, "then", s.list(marketingKey), http.StatusOK, "5", "0")
	expect(t, "and then", s.list(marketingKey), http.StatusTooManyRequests, "5", "0")
}

func TestRefusedRequestsTakeNoToken(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/s\nburst = 1\n")
	expect(t, "first", s.list(marketingKey), http.StatusOK, "1", "0")
	for i := 0; i < 5; i++ {
		expect(t, "refused", s.list(marketingKey), http.StatusTooManyRequests, "1", "0")
	}
	s.clock.Advance(1500 * time.Millisecond)
	expect(t, "1.5 s after the first", s.list(marketingKey), http.StatusOK, "1", "0")
}

func TestBucketIsCappedAtBurst(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 10/s\nburst = 4\n")
	expect(t, "first", s.list(marketingKey), http.StatusOK, "4", "3")
	s.clock.Advance(time.Hour)
	expect(t, "an hour later", s.list(marketingKey), http.StatusOK, "4", "3")
}

func TestEachKeyHasItsOwnBucket(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/h\nburst = 2\n")
	s.list(marketingKey)
	s.list(marketingKey)
	expect(t, "marketing's third", s.list(marketingKey), http.StatusTooManyRequests, "2", "0")
	expect(t, "support's first", s.list(supportKey), http.StatusOK, "2", "1")
}

func TestKeySectionsOverrideRateAndBurst(t *testing.T) {
	// No burst anywhere: each key's is the N of its own rate.
	s := newService(t, "[ratelimit]\nrate = 60/m\n\n[ratelimit.support]\nrate = 5/s\n")
	expect(t, "marketing", s.list(marketingKey), http.StatusOK, "60", "59")
	expect(t, "support", s.list(supportKey), http.StatusOK, "5", "4")

	// A burst in [ratelimit] is every key's, unless the key's section sets its own.
	s = newService(t, "[ratelimit.marketing]\nburst = 2\n\n[ratelimit]\nrate = 1/h\nburst = 3\n\n[ratelimit.support]\nrate = 6/m\n")
	expect(t, "marketing", s.list(marketingKey), http.StatusOK, "2", "1")
	expect(t, "support", s.list(supportKey), http.StatusOK, "3", "2")
	s.list(supportKey)
	s.list(supportKey)
	s.clock.Advance(2500 * time.Millisecond)
	rec := s.list(supportKey)
	expect(t, "support's fourth", rec, http.StatusTooManyRequests, "3", "0")
	if got := rec.Header().Get("Retry-After"); got != "8" {
		t.Fatalf("support's Retry-After %q, want 8 (7.5 s at its own rate, 6/m)", got)
	}
}

func TestRateOffLiftsTheLimit(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/h\nburst = 1\n\n[ratelimit.support]\nrate = off\n")
	for i := 0; i < 20; i++ {
		rec := s.list(supportKey)
		if rec.Code != http.StatusOK {
			t.Fatalf("support's request %d: %d", i+1, rec.Code)
		}
		noLimitHeaders(t, "support", rec)
	}
	expect(t, "marketing", s.list(marketingKey), http.StatusOK, "1", "0")

	s = newService(t, "[ratelimit]\nrate = off\n")
	for i := 0; i < 20; i++ {
		rec := s.list(marketingKey)
		if rec.Code != http.StatusOK {
			t.Fatalf("with rate = off, request %d: %d", i+1, rec.Code)
		}
		noLimitHeaders(t, "rate = off", rec)
	}
}

func TestOnlyKeyedAPIRequestsAreLimited(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/h\nburst = 2\n")
	l := links.Link{Code: "promo", URL: "https://example.com/promo", Owner: "marketing", CreatedAt: limitStart}
	if err := s.store.Create(l); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 10; i++ {
		for _, rec := range []*httptest.ResponseRecorder{
			s.send("GET", "/promo", "", ""),
			s.send("GET", "/healthz", "", ""),
			s.send("GET", "/api/links", "", ""),
			s.send("GET", "/api/links", "xx_0123456789abcdef", ""),
		} {
			if rec.Code == http.StatusTooManyRequests {
				t.Fatalf("a request that needs no key, or failed the key check, was limited")
			}
			noLimitHeaders(t, "a request without a good key", rec)
		}
	}
	expect(t, "marketing's first", s.list(marketingKey), http.StatusOK, "2", "1")
}

func TestEveryAPIAnswerTakesAToken(t *testing.T) {
	s := newService(t, "[ratelimit]\nrate = 1/h\nburst = 5\n")
	expect(t, "a created link", s.send("POST", "/api/links", marketingKey, `{"url": "https://example.com/"}`), http.StatusCreated, "5", "4")
	expect(t, "a list", s.list(marketingKey), http.StatusOK, "5", "3")
	expect(t, "an unknown link", s.send("GET", "/api/links/nope", marketingKey, ""), http.StatusNotFound, "5", "2")
	expect(t, "a bad url", s.send("POST", "/api/links", marketingKey, `{"url": "ftp://example.com/"}`), http.StatusBadRequest, "5", "1")
	bulk := `{"links": [{"url": "https://example.com/a"}, {"url": "https://example.com/b"}, {"url": "https://example.com/c"}]}`
	expect(t, "a bulk create of three", s.send("POST", "/api/links/bulk", marketingKey, bulk), http.StatusOK, "5", "0")
	expect(t, "then", s.send("POST", "/api/links/bulk", marketingKey, bulk), http.StatusTooManyRequests, "5", "0")
	if s.store.Len() != 4 {
		t.Fatalf("%d links, want 4", s.store.Len())
	}
}

func TestRateLimitConfigErrorsNameTheLine(t *testing.T) {
	// keysSection is lines 1 to 4, so [ratelimit] is on line 5.
	cases := []struct{ more, prefix string }{
		{"[ratelimit]\nrate = 120 per minute\n", "test.conf:6:"},
		{"[ratelimit]\nrate = 0/m\n", "test.conf:6:"},
		{"[ratelimit]\nrate = 2.5/s\n", "test.conf:6:"},
		{"[ratelimit]\nrate = 10/d\n", "test.conf:6:"},
		{"[ratelimit]\nrate = 10/m\nburst = 0\n", "test.conf:7:"},
		{"[ratelimit]\nrate = 10/m\nburst = lots\n", "test.conf:7:"},
		{"[ratelimit]\nrate = 10/m\nwindow = 1m\n", "test.conf:7:"},
		{"[ratelimit]\nrate = 10/m\n\n[ratelimit.marketing]\nburst = -1\n", "test.conf:9:"},
		{"[ratelimit]\nrate = 10/m\n\n[ratelimit.ghost]\nrate = 1/s\n", "test.conf:8:"},
	}
	for _, c := range cases {
		_, err := config.Parse(strings.NewReader(keysSection+c.more), "test.conf")
		if err == nil {
			t.Errorf("%q: no error, want one starting %q", c.more, c.prefix)
			continue
		}
		if !strings.HasPrefix(err.Error(), c.prefix) {
			t.Errorf("%q: %q, want it to start %q", c.more, err, c.prefix)
		}
	}
	_, err := config.Parse(strings.NewReader(keysSection+"[ratelimit.ghost]\nrate = 1/s\n"), "test.conf")
	if err == nil || !strings.Contains(err.Error(), "ghost") {
		t.Errorf("a section for an unknown key: %v, want an error that names it", err)
	}
}

func TestRateLimitConfigForms(t *testing.T) {
	for _, more := range []string{
		"[ratelimit]\nrate = 120/m\nburst = 20\n",
		"[ratelimit]\nrate = 5/s\n",
		"[ratelimit]\nrate = 1000/h\n",
		"[ratelimit]\nrate = off\n",
		"[ratelimit.support]\nrate = 30/m\n\n[ratelimit]\nrate = 10/m\n",
		"[ratelimit.marketing]\nburst = 7\n",
	} {
		if _, err := config.Parse(strings.NewReader(keysSection+more), "test.conf"); err != nil {
			t.Errorf("%q: %v", more, err)
		}
	}
}
