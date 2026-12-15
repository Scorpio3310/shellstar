package server

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

func TestRedirectCountsTheVisit(t *testing.T) {
	f := newFixture(t, "")
	f.put("promo", "marketing", start, nil)
	rec := f.do("GET", "/promo", "", "")
	if rec.Code != http.StatusFound || rec.Header().Get("Location") != "https://example.com/promo" {
		t.Fatalf("%d %q", rec.Code, rec.Header().Get("Location"))
	}
	if rec.Header().Get("Cache-Control") != "private, max-age=90" {
		t.Fatalf("Cache-Control %q", rec.Header().Get("Cache-Control"))
	}
	if got, _ := f.store.Get("promo"); got.Clicks != 1 || !got.LastClick.Equal(start) {
		t.Fatalf("after one visit: %+v", got)
	}
}

func TestHeadIsNotAVisit(t *testing.T) {
	f := newFixture(t, "")
	f.put("promo", "marketing", start, nil)
	rec := f.do("HEAD", "/promo", "", "")
	if rec.Code != http.StatusFound {
		t.Fatalf("HEAD: %d", rec.Code)
	}
	if got, _ := f.store.Get("promo"); got.Clicks != 0 {
		t.Fatalf("HEAD was counted: %+v", got)
	}
}

func TestUnknownCodeIs404(t *testing.T) {
	f := newFixture(t, "")
	rec := f.do("GET", "/nope", "", "")
	if rec.Code != http.StatusNotFound || errorCode(t, rec) != "not_found" {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	if !strings.Contains(f.log.String(), "INFO visit code=nope status=404") {
		t.Fatalf("log %q", f.log.String())
	}
}

func TestCodesAreCaseSensitive(t *testing.T) {
	f := newFixture(t, "")
	f.put("Promo", "marketing", start, nil)
	if rec := f.do("GET", "/promo", "", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("/promo for Promo: %d", rec.Code)
	}
}

func TestDisabledLinkIsGone(t *testing.T) {
	f := newFixture(t, "")
	f.put("off", "marketing", start, func(l *links.Link) { l.Disabled = true })
	rec := f.do("GET", "/off", "", "")
	if rec.Code != http.StatusGone || !strings.Contains(rec.Body.String(), "disabled") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}

func TestExpiredLinkIsGoneBeforeTheSweeperComes(t *testing.T) {
	f := newFixture(t, "")
	f.put("brief", "marketing", start.Add(-time.Hour), func(l *links.Link) { l.ExpiresAt = start.Add(time.Minute) })
	if rec := f.do("GET", "/brief", "", ""); rec.Code != http.StatusFound {
		t.Fatalf("before it expires: %d", rec.Code)
	}
	f.clock.Advance(time.Minute)
	rec := f.do("GET", "/brief", "", "")
	if rec.Code != http.StatusGone || !strings.Contains(rec.Body.String(), "expired") {
		t.Fatalf("at its expiry: %d %s", rec.Code, rec.Body)
	}
	if got, _ := f.store.Get("brief"); got.Clicks != 1 {
		t.Fatalf("a refused visit was counted: %+v", got)
	}
}
