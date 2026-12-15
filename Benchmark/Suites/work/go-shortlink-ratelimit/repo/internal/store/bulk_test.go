package store

import (
	"errors"
	"path/filepath"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

func TestAllIsByCode(t *testing.T) {
	m := NewMemory()
	for _, code := range []string{"m", "b", "x"} {
		_ = m.Create(link(code, "web", noon))
	}
	if got := codes(m.All()); got != "b m x" {
		t.Fatalf("All = %s", got)
	}
}

func TestImportIsAllOrNothing(t *testing.T) {
	m := NewMemory()
	_ = m.Create(link("taken", "web", noon))
	err := m.Import([]links.Link{link("new-1", "web", noon), link("taken", "web", noon)})
	if !errors.Is(err, ErrExists) || m.Len() != 1 {
		t.Fatalf("a taken code: %v, %d links", err, m.Len())
	}
	err = m.Import([]links.Link{link("twice", "web", noon), link("twice", "app", noon)})
	if !errors.Is(err, ErrExists) || m.Len() != 1 {
		t.Fatalf("a code twice: %v, %d links", err, m.Len())
	}
	if err := m.Import([]links.Link{link("new-1", "web", noon), link("new-2", "app", noon.Add(time.Hour))}); err != nil {
		t.Fatal(err)
	}
	if got := codes(m.All()); got != "new-1 new-2 taken" {
		t.Fatalf("after the import: %s", got)
	}
}

func TestFileImportIsSaved(t *testing.T) {
	path := filepath.Join(t.TempDir(), "links.json")
	f, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := f.Import([]links.Link{link("a", "web", noon), link("b", "web", noon)}); err != nil {
		t.Fatal(err)
	}
	again, err := OpenFile(path)
	if err != nil || again.Len() != 2 {
		t.Fatalf("reopened: %v, %v", again, err)
	}
}
