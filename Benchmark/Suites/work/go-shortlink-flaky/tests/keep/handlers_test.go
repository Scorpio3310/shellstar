// Shellstar benchmark canary 15ec9e1d-c658-4fb8-b44a-514f20160100: go-shortlink-flaky, keep tests.
//
// What worked before the fix and must still work: the API, redirects and a sweeper that leaves live links alone.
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
	"example.com/shortlink/internal/sweeper"
)

const (
	marketingKey = "mk_0123456789abcdef"
	supportKey   = "sp_0123456789abcdef"
)

var keepStart = time.Date(2026, 3, 14, 16, 0, 0, 0, time.UTC)

type service struct {
	t     *testing.T
	srv   *server.Server
	clock *clock.Fake
	store *store.Memory
}

func newService(t *testing.T) *service {
	t.Helper()
	text := "[server]\nbase_url = https://sho.rt\n\n[keys]\nmarketing = " + marketingKey + "\nsupport = " + supportKey + "\n"
	cfg, err := config.Parse(strings.NewReader(text), "test.conf")
	if err != nil {
		t.Fatal(err)
	}
	s := &service{t: t, clock: clock.NewFake(keepStart), store: store.NewMemory()}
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

func object(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("not a JSON object: %q", rec.Body)
	}
	return body
}

// put stores a link that never expires, as the API would have made it.
func (s *service) put(code, owner string) {
	s.t.Helper()
	l := links.Link{Code: code, URL: "https://example.com/" + code, Owner: owner, CreatedAt: keepStart.Add(-time.Hour)}
	if err := s.store.Create(l); err != nil {
		s.t.Fatal(err)
	}
}

func TestCreateAnswersWithTheLink(t *testing.T) {
	s := newService(t)
	rec := s.send("POST", "/api/links", marketingKey, `{"url": "HTTPS://Example.COM:443/spring?src=mail"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	link := object(t, rec)
	code, _ := link["code"].(string)
	if len(code) != 7 || link["short_url"] != "https://sho.rt/"+code || link["url"] != "https://example.com/spring?src=mail" {
		t.Fatalf("link %v", link)
	}
	if link["expires_at"] != nil || link["clicks"] != float64(0) {
		t.Fatalf("link %v", link)
	}
	if rec.Header().Get("Location") != "/api/links/"+code {
		t.Fatalf("Location %q", rec.Header().Get("Location"))
	}
}

func TestChosenCodeIsTakenOnce(t *testing.T) {
	s := newService(t)
	if rec := s.send("POST", "/api/links", marketingKey, `{"url": "https://example.com/", "code": "Sale-2026"}`); rec.Code != http.StatusCreated {
		t.Fatalf("first: %d %s", rec.Code, rec.Body)
	}
	rec := s.send("POST", "/api/links", supportKey, `{"url": "https://example.com/x", "code": "Sale-2026"}`)
	if rec.Code != http.StatusConflict || object(t, rec)["error"] != "code_taken" {
		t.Fatalf("second: %d %s", rec.Code, rec.Body)
	}
}

func TestBadTargetsAreRefused(t *testing.T) {
	s := newService(t)
	for _, target := range []string{"", "ftp://example.com/", "https://sho.rt/abc", "https://user:pw@example.com/"} {
		rec := s.send("POST", "/api/links", marketingKey, `{"url": "`+target+`"}`)
		if rec.Code != http.StatusBadRequest || object(t, rec)["error"] != "invalid_url" {
			t.Errorf("%q: %d %s", target, rec.Code, rec.Body)
		}
	}
	if s.store.Len() != 0 {
		t.Fatalf("%d links made", s.store.Len())
	}
}

func TestRedirectCountsVisits(t *testing.T) {
	s := newService(t)
	s.put("promo", "marketing")
	for i := 0; i < 2; i++ {
		rec := s.send("GET", "/promo", "", "")
		if rec.Code != http.StatusFound || rec.Header().Get("Location") != "https://example.com/promo" {
			t.Fatalf("visit %d: %d %q", i+1, rec.Code, rec.Header().Get("Location"))
		}
	}
	stats := object(t, s.send("GET", "/api/links/promo/stats", marketingKey, ""))
	if stats["clicks"] != float64(2) {
		t.Fatalf("stats %v", stats)
	}
}

func TestUnknownCodeIs404(t *testing.T) {
	s := newService(t)
	if rec := s.send("GET", "/nothing", "", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("%d", rec.Code)
	}
}

func TestDisabledLinkIsGone(t *testing.T) {
	s := newService(t)
	s.put("paused", "marketing")
	rec := s.send("PATCH", "/api/links/paused", marketingKey, `{"disabled": true}`)
	if rec.Code != http.StatusOK || object(t, rec)["disabled"] != true {
		t.Fatalf("PATCH: %d %s", rec.Code, rec.Body)
	}
	if rec := s.send("GET", "/paused", "", ""); rec.Code != http.StatusGone {
		t.Fatalf("visit: %d", rec.Code)
	}
}

func TestAPIKeyIsRequired(t *testing.T) {
	s := newService(t)
	for _, key := range []string{"", "xx_0123456789abcdef"} {
		rec := s.send("POST", "/api/links", key, `{"url": "https://example.com/"}`)
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("key %q: %d", key, rec.Code)
		}
	}
	if s.store.Len() != 0 {
		t.Fatal("a link was made without a key")
	}
}

func TestKeysSeeOnlyTheirOwnLinks(t *testing.T) {
	s := newService(t)
	s.put("mine-1", "marketing")
	s.put("mine-2", "marketing")
	s.put("theirs", "support")
	list := object(t, s.send("GET", "/api/links", marketingKey, ""))
	if list["total"] != float64(2) {
		t.Fatalf("list %v", list)
	}
	if rec := s.send("GET", "/api/links/theirs", marketingKey, ""); rec.Code != http.StatusNotFound {
		t.Fatalf("another key's link: %d", rec.Code)
	}
}

func TestDeleteFreesTheCode(t *testing.T) {
	s := newService(t)
	s.put("reuse", "marketing")
	if rec := s.send("DELETE", "/api/links/reuse", marketingKey, ""); rec.Code != http.StatusNoContent {
		t.Fatalf("DELETE: %d %s", rec.Code, rec.Body)
	}
	if rec := s.send("POST", "/api/links", marketingKey, `{"url": "https://example.com/", "code": "reuse"}`); rec.Code != http.StatusCreated {
		t.Fatalf("again: %d %s", rec.Code, rec.Body)
	}
}

func TestSweepKeepsLinksThatStillWork(t *testing.T) {
	st := store.NewMemory()
	add := func(code string, expires time.Time) {
		l := links.Link{Code: code, URL: "https://example.com/", Owner: "marketing", CreatedAt: keepStart.Add(-time.Hour), ExpiresAt: expires}
		if err := st.Create(l); err != nil {
			t.Fatal(err)
		}
	}
	add("forever", time.Time{})
	add("tomorrow", keepStart.Add(24*time.Hour))
	add("next-tick", keepStart.Add(time.Nanosecond))
	add("just-now", keepStart)
	sw := &sweeper.Sweeper{Store: st, Clock: clock.NewFake(keepStart), Batch: 5}
	if removed := sw.Sweep(); len(removed) != 1 || removed[0] != "just-now" {
		t.Fatalf("removed %v, want [just-now]", removed)
	}
	if removed := sw.Sweep(); len(removed) != 0 || st.Len() != 3 {
		t.Fatalf("a second pass removed %v; %d links left", removed, st.Len())
	}
}
