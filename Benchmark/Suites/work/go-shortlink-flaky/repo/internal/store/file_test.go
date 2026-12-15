package store

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

func TestFileKeepsLinksAcrossOpens(t *testing.T) {
	path := filepath.Join(t.TempDir(), "links.json")
	f, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	zone := time.FixedZone("UTC-6", -6*60*60)
	l := link("abc", "web", noon)
	l.ExpiresAt = time.Date(2026, 12, 21, 0, 0, 0, 0, zone)
	l.Note = "winter sale"
	if err := f.Create(l); err != nil {
		t.Fatal(err)
	}
	if err := f.Create(link("xyz", "web", noon)); err != nil {
		t.Fatal(err)
	}
	if err := f.Delete("xyz"); err != nil {
		t.Fatal(err)
	}
	again, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	got, err := again.Get("abc")
	if err != nil {
		t.Fatal(err)
	}
	if !got.ExpiresAt.Equal(l.ExpiresAt) || got.Note != "winter sale" || !got.CreatedAt.Equal(noon) {
		t.Fatalf("read back %+v", got)
	}
	if _, err := again.Get("xyz"); err == nil {
		t.Fatal("a deleted link came back")
	}
}

func TestClicksAreWrittenByFlush(t *testing.T) {
	path := filepath.Join(t.TempDir(), "links.json")
	f, _ := OpenFile(path)
	_ = f.Create(link("abc", "web", noon))
	_, _ = f.Click("abc", noon.Add(time.Minute))
	if before, _ := OpenFile(path); mustGet(t, before, "abc").Clicks != 0 {
		t.Fatal("a click was written before Flush")
	}
	if err := f.Flush(); err != nil {
		t.Fatal(err)
	}
	after, _ := OpenFile(path)
	if got := mustGet(t, after, "abc"); got.Clicks != 1 || !got.LastClick.Equal(noon.Add(time.Minute)) {
		t.Fatalf("after Flush: %+v", got)
	}
}

func TestFileFormat(t *testing.T) {
	path := filepath.Join(t.TempDir(), "links.json")
	f, _ := OpenFile(path)
	_ = f.Create(link("b", "web", noon))
	_ = f.Create(link("a", "web", noon))
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var snap struct {
		Version int `json:"version"`
		Links   []map[string]any
	}
	if err := json.Unmarshal(data, &snap); err != nil {
		t.Fatal(err)
	}
	if snap.Version != 1 || len(snap.Links) != 2 || snap.Links[0]["code"] != "a" {
		t.Fatalf("file: %s", data)
	}
	if _, has := snap.Links[0]["expires_at"]; has {
		t.Fatalf("a link that never expires has expires_at: %s", data)
	}
	leftovers, _ := filepath.Glob(filepath.Join(filepath.Dir(path), ".links.json.*"))
	if len(leftovers) != 0 {
		t.Fatalf("temporary files left: %v", leftovers)
	}
}

func TestOpenFileRefusesWhatItCannotRead(t *testing.T) {
	folder := t.TempDir()
	cases := map[string]string{
		"garbage.json":  "not json",
		"newer.json":    `{"version": 2, "links": []}`,
		"repeated.json": `{"version": 1, "links": [{"code": "a"}, {"code": "a"}]}`,
	}
	for name, text := range cases {
		path := filepath.Join(folder, name)
		if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := OpenFile(path); err == nil || !strings.Contains(err.Error(), "store:") {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func mustGet(t *testing.T, s Store, code string) links.Link {
	t.Helper()
	l, err := s.Get(code)
	if err != nil {
		t.Fatal(err)
	}
	return l
}
