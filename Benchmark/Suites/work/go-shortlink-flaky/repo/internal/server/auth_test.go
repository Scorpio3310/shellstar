package server

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAPIWithoutAKey(t *testing.T) {
	f := newFixture(t, "")
	for _, path := range []string{"/api/links", "/api/links/abc", "/api/links/abc/stats"} {
		rec := f.do("GET", path, "", "")
		if rec.Code != http.StatusUnauthorized || errorCode(t, rec) != "unauthorized" {
			t.Errorf("GET %s: %d %s", path, rec.Code, rec.Body)
		}
	}
}

func TestAPIWithAnUnknownKey(t *testing.T) {
	f := newFixture(t, "")
	rec := f.do("POST", "/api/links", "xx_0123456789abcdef", `{"url": "https://example.com/"}`)
	if rec.Code != http.StatusUnauthorized || !strings.Contains(rec.Body.String(), "unknown API key") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	if f.store.Len() != 0 {
		t.Fatal("a link was made with an unknown key")
	}
}

func TestBearerToken(t *testing.T) {
	f := newFixture(t, "")
	f.put("mine", "support", start, nil)
	req := httptest.NewRequest("GET", "/api/links/mine", nil)
	req.Header.Set("Authorization", "bearer "+support)
	rec := httptest.NewRecorder()
	f.srv.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}

func TestRedirectsNeedNoKey(t *testing.T) {
	f := newFixture(t, "")
	f.put("open", "support", start, nil)
	if rec := f.do("GET", "/open", "", ""); rec.Code != http.StatusFound {
		t.Fatalf("%d", rec.Code)
	}
}
