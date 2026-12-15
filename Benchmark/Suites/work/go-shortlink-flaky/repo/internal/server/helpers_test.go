package server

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
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/store"
)

// The keys every test server knows.
const (
	marketing = "mk_0123456789abcdef"
	support   = "sp_0123456789abcdef"
)

const baseConfig = `
[server]
base_url = https://sho.rt
timezone = America/Chicago

[keys]
marketing = mk_0123456789abcdef
support = sp_0123456789abcdef
`

var chicago = mustZone("America/Chicago")

// start is when every test begins: a Saturday morning in Chicago.
var start = time.Date(2026, 3, 14, 10, 0, 0, 0, chicago)

func mustZone(name string) *time.Location {
	loc, err := time.LoadLocation(name)
	if err != nil {
		panic(err)
	}
	return loc
}

// fixture is a server on a fake clock and a memory store, with its log in a buffer.
type fixture struct {
	t     *testing.T
	srv   *Server
	clock *clock.Fake
	store *store.Memory
	log   *strings.Builder
}

// newFixture builds a server from baseConfig plus more settings.
func newFixture(t *testing.T, more string) *fixture {
	t.Helper()
	cfg, err := config.Parse(strings.NewReader(baseConfig+more), "test.conf")
	if err != nil {
		t.Fatal(err)
	}
	f := &fixture{t: t, clock: clock.NewFake(start), store: store.NewMemory(), log: &strings.Builder{}}
	logger := logx.New(f.log, f.clock)
	f.srv = New(cfg, f.store, f.clock, logger)
	return f
}

// do sends a request with an API key (none when key is empty) and a JSON body (none when body is empty).
func (f *fixture) do(method, path, key, body string) *httptest.ResponseRecorder {
	f.t.Helper()
	contentType := ""
	if body != "" {
		contentType = "application/json"
	}
	return f.doWith(method, path, key, contentType, body)
}

// doWith sends a request with a body of any type.
func (f *fixture) doWith(method, path, key, contentType, body string) *httptest.ResponseRecorder {
	f.t.Helper()
	var req *http.Request
	if body == "" {
		req = httptest.NewRequest(method, path, nil)
	} else {
		req = httptest.NewRequest(method, path, strings.NewReader(body))
	}
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	if key != "" {
		req.Header.Set("X-API-Key", key)
	}
	rec := httptest.NewRecorder()
	f.srv.ServeHTTP(rec, req)
	return rec
}

// create makes a link through the API and returns what it answered.
func (f *fixture) create(key, body string) map[string]any {
	f.t.Helper()
	rec := f.do("POST", "/api/links", key, body)
	if rec.Code != http.StatusCreated {
		f.t.Fatalf("POST /api/links %s: %d %s", body, rec.Code, rec.Body)
	}
	return object(f.t, rec)
}

// put stores a link directly, as made at the given time by the given owner.
func (f *fixture) put(code, owner string, created time.Time, change func(*links.Link)) {
	f.t.Helper()
	l := links.Link{Code: code, URL: "https://example.com/" + code, Owner: owner, CreatedAt: created}
	if change != nil {
		change(&l)
	}
	if err := f.store.Create(l); err != nil {
		f.t.Fatal(err)
	}
}

func object(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("not a JSON object: %q", rec.Body)
	}
	return body
}

// errorCode is the "error" of a JSON error answer.
func errorCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	code, _ := object(t, rec)["error"].(string)
	return code
}
