package server

import (
	"net/http"
	"testing"
	"time"
)

const limited = "\n[ratelimit]\nrate = 2/s\nburst = 3\n\n[ratelimit.support]\nrate = off\n"

func TestRateLimitPerKey(t *testing.T) {
	f := newFixture(t, limited)
	for want := 2; want >= 0; want-- {
		rec := f.do("GET", "/api/links", marketing, "")
		if rec.Code != 200 || rec.Header().Get("X-RateLimit-Limit") != "3" ||
			rec.Header().Get("X-RateLimit-Remaining") != string(rune('0'+want)) {
			t.Fatalf("%d, headers %v", rec.Code, rec.Header())
		}
	}
	rec := f.do("GET", "/api/links", marketing, "")
	if rec.Code != http.StatusTooManyRequests || errorCode(t, rec) != "rate_limited" ||
		rec.Header().Get("Retry-After") != "1" || rec.Header().Get("X-RateLimit-Remaining") != "0" {
		t.Fatalf("%d %s, headers %v", rec.Code, rec.Body, rec.Header())
	}
	f.clock.Advance(500 * time.Millisecond)
	if rec := f.do("GET", "/api/links", marketing, ""); rec.Code != 200 {
		t.Fatalf("after half a second: %d", rec.Code)
	}
}

func TestRateLimitOffForAKey(t *testing.T) {
	f := newFixture(t, limited)
	for i := 0; i < 10; i++ {
		rec := f.do("GET", "/api/links", support, "")
		if rec.Code != 200 || rec.Header().Get("X-RateLimit-Limit") != "" {
			t.Fatalf("request %d: %d, headers %v", i, rec.Code, rec.Header())
		}
	}
}

func TestRateLimitLeavesRedirectsAlone(t *testing.T) {
	f := newFixture(t, "\n[ratelimit]\nrate = 1/h\nburst = 1\n")
	f.put("promo", "marketing", start, nil)
	for i := 0; i < 5; i++ {
		if rec := f.do("GET", "/promo", "", ""); rec.Code != http.StatusFound || rec.Header().Get("X-RateLimit-Limit") != "" {
			t.Fatalf("visit %d: %d", i, rec.Code)
		}
	}
	if rec := f.do("GET", "/api/links", "", ""); rec.Code != http.StatusUnauthorized || rec.Header().Get("X-RateLimit-Limit") != "" {
		t.Fatalf("without a key: %d, headers %v", rec.Code, rec.Header())
	}
	if rec := f.do("GET", "/api/links", marketing, ""); rec.Code != 200 || rec.Header().Get("X-RateLimit-Remaining") != "0" {
		t.Fatalf("the key's first request: %d, headers %v", rec.Code, rec.Header())
	}
}
