package store

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const oneOh = `{
  "links": {
    "spring": {"target": "https://example.com/spring", "owner": "marketing", "created": "2026-01-20T09:30:00Z", "hits": 41},
    "docs": {"target": "https://example.com/docs", "owner": "support", "created": "2026-01-12T16:00:00Z"}
  }
}`

func TestOpenFileReadsA10File(t *testing.T) {
	path := filepath.Join(t.TempDir(), "links.json")
	if err := os.WriteFile(path, []byte(oneOh), 0o600); err != nil {
		t.Fatal(err)
	}
	f, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	spring := mustGet(t, f, "spring")
	if spring.URL != "https://example.com/spring" || spring.Owner != "marketing" || spring.Clicks != 41 ||
		!spring.CreatedAt.Equal(time.Date(2026, 1, 20, 9, 30, 0, 0, time.UTC)) || spring.Expires() {
		t.Fatalf("spring %+v", spring)
	}
	// Opening does not write; the next flush writes the current format.
	if data, _ := os.ReadFile(path); string(data) != oneOh {
		t.Fatal("opening rewrote the file")
	}
	if err := f.Flush(); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var snap snapshot
	if err := json.Unmarshal(data, &snap); err != nil || snap.Version != snapshotVersion || len(snap.Links) != 2 {
		t.Fatalf("after a flush: %v %s", err, data)
	}
	again, err := OpenFile(path)
	if err != nil || mustGet(t, again, "docs").Owner != "support" {
		t.Fatalf("reopened: %v", err)
	}
}

func TestOpenFileRefusesABroken10File(t *testing.T) {
	folder := t.TempDir()
	for name, text := range map[string]string{
		"empty-object.json": `{}`,
		"no-target.json":    `{"links": {"a": {"owner": "web"}}}`,
		"wrong-shape.json":  `{"links": ["a", "b"]}`,
	} {
		path := filepath.Join(folder, name)
		if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := OpenFile(path); err == nil || !strings.HasPrefix(err.Error(), "store: ") {
			t.Errorf("%s: %v", name, err)
		}
	}
}
