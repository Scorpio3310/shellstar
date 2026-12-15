package server

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

func TestCreateGeneratesACode(t *testing.T) {
	f := newFixture(t, "")
	rec := f.do("POST", "/api/links", marketing, `{"url": "HTTPS://Shop.Example.com:443/sale?utm=email"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	body := object(t, rec)
	code, _ := body["code"].(string)
	if len(code) != 7 || links.CheckCode(code) != nil {
		t.Fatalf("code %q", code)
	}
	if body["url"] != "https://shop.example.com/sale?utm=email" || body["short_url"] != "https://sho.rt/"+code {
		t.Fatalf("body %v", body)
	}
	if body["expires_at"] != nil || body["clicks"] != float64(0) || body["disabled"] != false {
		t.Fatalf("body %v", body)
	}
	if rec.Header().Get("Location") != "/api/links/"+code {
		t.Fatalf("Location %q", rec.Header().Get("Location"))
	}
	if got, err := f.store.Get(code); err != nil || got.Owner != "marketing" {
		t.Fatalf("stored %+v, %v", got, err)
	}
}

func TestCreateWithChosenCode(t *testing.T) {
	f := newFixture(t, "")
	body := f.create(marketing, `{"url": "https://example.com/spring", "code": "Spring-Sale", "note": "posters"}`)
	if body["code"] != "Spring-Sale" || body["note"] != "posters" {
		t.Fatalf("body %v", body)
	}
	again := f.do("POST", "/api/links", support, `{"url": "https://example.com/other", "code": "Spring-Sale"}`)
	if again.Code != http.StatusConflict || errorCode(t, again) != "code_taken" {
		t.Fatalf("a taken code: %d %s", again.Code, again.Body)
	}
}

func TestCreateWithTTLHasAnExpiry(t *testing.T) {
	f := newFixture(t, "")
	body := f.create(marketing, `{"url": "https://example.com/", "ttl": "48h"}`)
	if body["expires_at"] == nil {
		t.Fatalf("no expires_at: %v", body)
	}
}

func TestCreateRefuses(t *testing.T) {
	f := newFixture(t, "")
	cases := []struct {
		body   string
		status int
		code   string
	}{
		{`{"url": "ftp://example.com/"}`, 400, "invalid_url"},
		{`{"url": ""}`, 400, "invalid_url"},
		{`{"url": "https://sho.rt/abc"}`, 400, "invalid_url"},
		{`{"url": "https://example.com/", "code": "ab"}`, 400, "invalid_code"},
		{`{"url": "https://example.com/", "code": "healthz"}`, 400, "invalid_code"},
		{`{"url": "https://example.com/", "ttl": "1h", "expires": "2099-01-01"}`, 400, "invalid_expiry"},
		{`{"url": "https://example.com/", "ttl": "soon"}`, 400, "invalid_expiry"},
		{`{"url": "https://example.com/", "colour": "blue"}`, 400, "invalid_request"},
		{`{"url": "https://example.com/", "note": "` + strings.Repeat("x", 501) + `"}`, 400, "invalid_request"},
		{`["https://example.com/"]`, 400, "invalid_request"},
		{`{"url": "https://example.com/"} {}`, 400, "invalid_request"},
	}
	for _, c := range cases {
		rec := f.do("POST", "/api/links", marketing, c.body)
		if rec.Code != c.status || errorCode(t, rec) != c.code {
			t.Errorf("%s: %d %s, want %d %s", c.body, rec.Code, rec.Body, c.status, c.code)
		}
	}
	if f.store.Len() != 0 {
		t.Fatalf("%d links made by refused requests", f.store.Len())
	}
}

func TestCreateNeedsJSON(t *testing.T) {
	f := newFixture(t, "")
	if empty := f.do("POST", "/api/links", marketing, ""); empty.Code != http.StatusBadRequest {
		t.Fatalf("an empty body: %d %s", empty.Code, empty.Body)
	}
	form := f.doWith("POST", "/api/links", marketing, "application/x-www-form-urlencoded", "url=https://example.com/")
	if form.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("a form: %d %s", form.Code, form.Body)
	}
}

func TestListIsNewestFirstAndOnlyTheKeys(t *testing.T) {
	f := newFixture(t, "")
	for i, code := range []string{"one", "two", "three"} {
		f.put(code, "marketing", start.Add(time.Duration(i)*time.Hour), nil)
	}
	f.put("theirs", "support", start.Add(time.Hour), nil)
	rec := f.do("GET", "/api/links", marketing, "")
	body := object(t, rec)
	if rec.Code != 200 || body["total"] != float64(3) || codesOf(body) != "three two one" {
		t.Fatalf("%d %v", rec.Code, body)
	}
	paged := object(t, f.do("GET", "/api/links?limit=1&offset=1", marketing, ""))
	if codesOf(paged) != "two" || paged["limit"] != float64(1) || paged["offset"] != float64(1) {
		t.Fatalf("page: %v", paged)
	}
	if bad := f.do("GET", "/api/links?limit=500", marketing, ""); bad.Code != 400 {
		t.Fatalf("limit=500: %d", bad.Code)
	}
	if theirs := object(t, f.do("GET", "/api/links", support, "")); codesOf(theirs) != "theirs" {
		t.Fatalf("support sees %v", theirs)
	}
}

func TestGetUpdateAndDelete(t *testing.T) {
	f := newFixture(t, "")
	f.put("promo", "marketing", start, nil)
	if got := object(t, f.do("GET", "/api/links/promo", marketing, "")); got["url"] != "https://example.com/promo" {
		t.Fatalf("GET: %v", got)
	}
	if other := f.do("GET", "/api/links/promo", support, ""); other.Code != http.StatusNotFound {
		t.Fatalf("another key's link: %d", other.Code)
	}
	rec := f.do("PATCH", "/api/links/promo", marketing, `{"url": "https://example.com/new", "disabled": true}`)
	updated := object(t, rec)
	if rec.Code != 200 || updated["url"] != "https://example.com/new" || updated["disabled"] != true {
		t.Fatalf("PATCH: %d %v", rec.Code, updated)
	}
	if bad := f.do("PATCH", "/api/links/promo", marketing, `{"url": "mailto:x@example.com"}`); bad.Code != 400 {
		t.Fatalf("PATCH to a bad url: %d", bad.Code)
	}
	if other := f.do("DELETE", "/api/links/promo", support, ""); other.Code != http.StatusNotFound {
		t.Fatalf("DELETE by another key: %d", other.Code)
	}
	if gone := f.do("DELETE", "/api/links/promo", marketing, ""); gone.Code != http.StatusNoContent {
		t.Fatalf("DELETE: %d %s", gone.Code, gone.Body)
	}
	if again := f.do("GET", "/api/links/promo", marketing, ""); again.Code != http.StatusNotFound {
		t.Fatalf("GET after DELETE: %d", again.Code)
	}
}

func TestStats(t *testing.T) {
	f := newFixture(t, "")
	f.put("promo", "marketing", start, nil)
	f.do("GET", "/promo", "", "")
	f.clock.Advance(90 * time.Minute)
	f.do("GET", "/promo", "", "")
	stats := object(t, f.do("GET", "/api/links/promo/stats", marketing, ""))
	if stats["clicks"] != float64(2) || stats["last_click_at"] != "2026-03-14T11:30:00-05:00" {
		t.Fatalf("stats %v", stats)
	}
}

func TestCreateIsLogged(t *testing.T) {
	f := newFixture(t, "")
	f.create(marketing, `{"url": "https://example.com/", "code": "logged"}`)
	want := "2026-03-14T10:00:00-05:00 INFO link created code=logged owner=marketing\n"
	if f.log.String() != want {
		t.Fatalf("log %q, want %q", f.log.String(), want)
	}
}

func codesOf(body map[string]any) string {
	list, _ := body["links"].([]any)
	codes := make([]string, 0, len(list))
	for _, item := range list {
		l, _ := item.(map[string]any)
		code, _ := l["code"].(string)
		codes = append(codes, code)
	}
	return strings.Join(codes, " ")
}
