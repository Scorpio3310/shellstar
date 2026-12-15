// Shellstar benchmark canary 90af0ed4-b586-4a3b-916f-1d2d166faf57: go-shortlink-ratelimit, keep tests.
//
// What worked before rate limits and must still work: a config without [ratelimit] limits nothing, and the API
// answers as it did.
package keep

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

const plainConfig = "[server]\nbase_url = https://sho.rt\n\n[keys]\nmarketing = " + marketingKey + "\nsupport = " + supportKey + "\n"

var keepStart = time.Date(2026, 3, 14, 10, 0, 0, 0, time.UTC)

type service struct {
	t     *testing.T
	srv   *server.Server
	store *store.Memory
}

func newService(t *testing.T) *service {
	t.Helper()
	cfg, err := config.Parse(strings.NewReader(plainConfig), "test.conf")
	if err != nil {
		t.Fatal(err)
	}
	s := &service{t: t, store: store.NewMemory()}
	s.srv = server.New(cfg, s.store, clock.NewFake(keepStart), nil)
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

func object(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("not a JSON object: %q", rec.Body)
	}
	return body
}

func (s *service) put(code, owner string) {
	s.t.Helper()
	l := links.Link{Code: code, URL: "https://example.com/" + code, Owner: owner, CreatedAt: keepStart}
	if err := s.store.Create(l); err != nil {
		s.t.Fatal(err)
	}
}

func TestWithoutRateLimitNothingIsLimited(t *testing.T) {
	s := newService(t)
	for i := 0; i < 300; i++ {
		rec := s.send("GET", "/api/links", marketingKey, "")
		if rec.Code != http.StatusOK {
			t.Fatalf("request %d: %d", i+1, rec.Code)
		}
		for _, name := range []string{"X-RateLimit-Limit", "X-RateLimit-Remaining", "Retry-After"} {
			if got := rec.Header().Get(name); got != "" {
				t.Fatalf("request %d: %s %q without [ratelimit]", i+1, name, got)
			}
		}
	}
}

func TestCreateAnswersWithTheLink(t *testing.T) {
	s := newService(t)
	rec := s.send("POST", "/api/links", marketingKey, `{"url": "https://example.com/spring", "code": "spring"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	link := object(t, rec)
	if link["code"] != "spring" || link["short_url"] != "https://sho.rt/spring" || link["url"] != "https://example.com/spring" {
		t.Fatalf("link %v", link)
	}
	again := s.send("POST", "/api/links", supportKey, `{"url": "https://example.com/", "code": "spring"}`)
	if again.Code != http.StatusConflict || object(t, again)["error"] != "code_taken" {
		t.Fatalf("a taken code: %d %s", again.Code, again.Body)
	}
}

func TestBulkCreate(t *testing.T) {
	s := newService(t)
	rec := s.send("POST", "/api/links/bulk", marketingKey, `{"links": [{"url": "https://example.com/a"}, {"url": "nope"}]}`)
	body := object(t, rec)
	if rec.Code != http.StatusOK || body["created"] != float64(1) || body["failed"] != float64(1) {
		t.Fatalf("%d %v", rec.Code, body)
	}
}

func TestRedirectCountsVisits(t *testing.T) {
	s := newService(t)
	s.put("promo", "marketing")
	for i := 0; i < 3; i++ {
		rec := s.send("GET", "/promo", "", "")
		if rec.Code != http.StatusFound || rec.Header().Get("Location") != "https://example.com/promo" {
			t.Fatalf("visit %d: %d", i+1, rec.Code)
		}
	}
	if got, _ := s.store.Get("promo"); got.Clicks != 3 {
		t.Fatalf("clicks %d", got.Clicks)
	}
}

func TestUnknownCodeIs404(t *testing.T) {
	s := newService(t)
	if rec := s.send("GET", "/missing", "", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("%d", rec.Code)
	}
}

func TestAPIKeyIsRequired(t *testing.T) {
	s := newService(t)
	rec := s.send("GET", "/api/links", "", "")
	if rec.Code != http.StatusUnauthorized || object(t, rec)["error"] != "unauthorized" {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	req := httptest.NewRequest("GET", "/api/links", nil)
	req.Header.Set("Authorization", "Bearer "+supportKey)
	bearer := httptest.NewRecorder()
	s.srv.ServeHTTP(bearer, req)
	if bearer.Code != http.StatusOK {
		t.Fatalf("Authorization: Bearer: %d", bearer.Code)
	}
}

func TestKeysSeeOnlyTheirOwnLinks(t *testing.T) {
	s := newService(t)
	s.put("ours", "marketing")
	s.put("theirs", "support")
	list := object(t, s.send("GET", "/api/links", marketingKey, ""))
	if list["total"] != float64(1) {
		t.Fatalf("list %v", list)
	}
	if rec := s.send("DELETE", "/api/links/theirs", marketingKey, ""); rec.Code != http.StatusNotFound {
		t.Fatalf("deleting another key's link: %d", rec.Code)
	}
	if rec := s.send("DELETE", "/api/links/ours", marketingKey, ""); rec.Code != http.StatusNoContent {
		t.Fatalf("deleting its own: %d", rec.Code)
	}
}

func TestConfigStillRefusesUnknownSections(t *testing.T) {
	_, err := config.Parse(strings.NewReader(plainConfig+"\n[ratelimits]\nrate = 10/m\n"), "test.conf")
	if err == nil || !strings.HasPrefix(err.Error(), "test.conf:8:") {
		t.Fatalf("[ratelimits] on line 8: %v, want an error for that line", err)
	}
	_, err = config.Parse(strings.NewReader(plainConfig+"\n[server]\nport = 80\n"), "test.conf")
	if err == nil || !strings.HasPrefix(err.Error(), "test.conf:") {
		t.Fatalf("a second [server]: %v", err)
	}
}
