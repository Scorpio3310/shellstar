package server

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func TestBulkMakesEachLinkItCan(t *testing.T) {
	f := newFixture(t, "")
	f.put("taken", "support", start, nil)
	body := `{"links": [
		{"url": "https://example.com/a", "code": "first"},
		{"url": "gopher://example.com/"},
		{"url": "https://example.com/c", "code": "taken"},
		{"url": "https://example.com/d", "note": "made last"}
	]}`
	rec := f.do("POST", "/api/links/bulk", marketing, body)
	if rec.Code != http.StatusOK {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	answer := object(t, rec)
	if answer["created"] != float64(2) || answer["failed"] != float64(2) {
		t.Fatalf("counts: %v", answer)
	}
	results, _ := answer["results"].([]any)
	if len(results) != 4 {
		t.Fatalf("results: %v", results)
	}
	want := []string{"link first", "error invalid_url", "error code_taken", "link"}
	for i, result := range results {
		item, _ := result.(map[string]any)
		if item["index"] != float64(i) {
			t.Errorf("result %d has index %v", i, item["index"])
		}
		got := "link"
		if link, ok := item["link"].(map[string]any); ok {
			if code := link["code"]; code == "first" {
				got = "link first"
			}
		} else {
			got = fmt.Sprintf("error %v", item["error"])
		}
		if got != want[i] {
			t.Errorf("result %d: %v, want %s", i, item, want[i])
		}
	}
	if f.store.Len() != 3 {
		t.Fatalf("%d links stored, want 3", f.store.Len())
	}
	if !strings.Contains(f.log.String(), "INFO bulk create owner=marketing created=2 failed=2") {
		t.Fatalf("log %q", f.log.String())
	}
}

func TestBulkRefusesTheWholeBody(t *testing.T) {
	f := newFixture(t, "")
	many := strings.Repeat(`{"url": "https://example.com/"},`, maxBulk+1)
	cases := []string{
		`{"links": []}`,
		`{"links": [` + strings.TrimSuffix(many, ",") + `]}`,
		`{"links": [{"url": "https://example.com/", "colour": "red"}]}`,
		`{"link": [{"url": "https://example.com/"}]}`,
	}
	for _, body := range cases {
		rec := f.do("POST", "/api/links/bulk", marketing, body)
		if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_request" {
			t.Errorf("%.60s: %d %s", body, rec.Code, rec.Body)
		}
	}
	if f.store.Len() != 0 {
		t.Fatalf("%d links made by refused bodies", f.store.Len())
	}
}

func TestBulkNeedsAKey(t *testing.T) {
	f := newFixture(t, "")
	rec := f.do("POST", "/api/links/bulk", "", `{"links": [{"url": "https://example.com/"}]}`)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("%d", rec.Code)
	}
}
