package store

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"

	"example.com/shortlink/internal/links"
)

// snapshotVersion is the version of the file's format. A file with a newer version is refused, not misread.
const snapshotVersion = 1

// File is a Memory that keeps a copy of itself in a JSON file. Creating, changing and deleting a link rewrite the
// file: to a temporary file beside it, then renamed over it, so a crash leaves the old file or the new one, never
// half of one. Clicks only mark the store dirty; they are written with the next change, or by Flush, which the
// service calls every few seconds and when it stops.
type File struct {
	*Memory
	path  string
	mu    sync.Mutex // one save at a time
	dirty bool
}

type snapshot struct {
	Version int      `json:"version"`
	Saved   string   `json:"saved,omitempty"`
	Links   []record `json:"links"`
}

type record struct {
	Code      string     `json:"code"`
	URL       string     `json:"url"`
	Owner     string     `json:"owner"`
	CreatedAt time.Time  `json:"created_at"`
	ExpiresAt *time.Time `json:"expires_at,omitempty"`
	Clicks    int64      `json:"clicks,omitempty"`
	LastClick *time.Time `json:"last_click,omitempty"`
	Disabled  bool       `json:"disabled,omitempty"`
	Note      string     `json:"note,omitempty"`
}

// OpenFile loads the store kept at path, or starts an empty one there when there is no file yet. The folder must
// exist. A file from 1.0, which had no version, is read too, and written in the current format at the next save.
func OpenFile(path string) (*File, error) {
	f := &File{Memory: NewMemory(), path: path}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return f, nil
	}
	if err != nil {
		return nil, fmt.Errorf("store: %w", err)
	}
	legacy, err := isLegacy(data)
	if err != nil {
		return nil, fmt.Errorf("store: %s is not a links file: %w", path, err)
	}
	if legacy {
		all, err := readLegacy(data)
		if err != nil {
			return nil, fmt.Errorf("store: %s: %w", path, err)
		}
		f.Memory.replace(all)
		f.dirty = true
		return f, nil
	}
	var snap snapshot
	if err := json.Unmarshal(data, &snap); err != nil {
		return nil, fmt.Errorf("store: %s is not a links file: %w", path, err)
	}
	if snap.Version < 1 || snap.Version > snapshotVersion {
		return nil, fmt.Errorf("store: %s has format version %d; this build reads %d", path, snap.Version, snapshotVersion)
	}
	all := make([]links.Link, 0, len(snap.Links))
	seen := make(map[string]bool, len(snap.Links))
	for _, r := range snap.Links {
		if r.Code == "" || seen[r.Code] {
			return nil, fmt.Errorf("store: %s: a link with an empty or repeated code %q", path, r.Code)
		}
		seen[r.Code] = true
		all = append(all, fromRecord(r))
	}
	f.Memory.replace(all)
	return f, nil
}

// Path is the file the store is kept in.
func (f *File) Path() string { return f.path }

func (f *File) Create(l links.Link) error {
	if err := f.Memory.Create(l); err != nil {
		return err
	}
	return f.save()
}

func (f *File) Update(code string, change func(*links.Link) error) (links.Link, error) {
	l, err := f.Memory.Update(code, change)
	if err != nil {
		return l, err
	}
	return l, f.save()
}

func (f *File) Delete(code string) error {
	if err := f.Memory.Delete(code); err != nil {
		return err
	}
	return f.save()
}

func (f *File) Click(code string, at time.Time) (links.Link, error) {
	l, err := f.Memory.Click(code, at)
	if err == nil {
		f.mu.Lock()
		f.dirty = true
		f.mu.Unlock()
	}
	return l, err
}

// Flush writes the file if clicks were counted since it was last written.
func (f *File) Flush() error {
	f.mu.Lock()
	dirty := f.dirty
	f.mu.Unlock()
	if !dirty {
		return nil
	}
	return f.save()
}

func (f *File) save() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	all := f.Memory.all()
	sort.Slice(all, func(i, j int) bool { return all[i].Code < all[j].Code })
	snap := snapshot{Version: snapshotVersion, Links: make([]record, 0, len(all))}
	for _, l := range all {
		snap.Links = append(snap.Links, toRecord(l))
	}
	data, err := json.MarshalIndent(snap, "", "  ")
	if err != nil {
		return fmt.Errorf("store: %w", err)
	}
	temporary, err := os.CreateTemp(filepath.Dir(f.path), "."+filepath.Base(f.path)+".*")
	if err != nil {
		return fmt.Errorf("store: %w", err)
	}
	name := temporary.Name()
	_, writeErr := temporary.Write(append(data, '\n'))
	syncErr := temporary.Sync()
	closeErr := temporary.Close()
	if err := errors.Join(writeErr, syncErr, closeErr); err != nil {
		os.Remove(name)
		return fmt.Errorf("store: writing %s: %w", f.path, err)
	}
	if err := os.Rename(name, f.path); err != nil {
		os.Remove(name)
		return fmt.Errorf("store: %w", err)
	}
	f.dirty = false
	return nil
}

func toRecord(l links.Link) record {
	r := record{Code: l.Code, URL: l.URL, Owner: l.Owner, CreatedAt: l.CreatedAt, Clicks: l.Clicks,
		Disabled: l.Disabled, Note: l.Note}
	if !l.ExpiresAt.IsZero() {
		at := l.ExpiresAt
		r.ExpiresAt = &at
	}
	if !l.LastClick.IsZero() {
		at := l.LastClick
		r.LastClick = &at
	}
	return r
}

func fromRecord(r record) links.Link {
	l := links.Link{Code: r.Code, URL: r.URL, Owner: r.Owner, CreatedAt: r.CreatedAt, Clicks: r.Clicks,
		Disabled: r.Disabled, Note: r.Note}
	if r.ExpiresAt != nil {
		l.ExpiresAt = *r.ExpiresAt
	}
	if r.LastClick != nil {
		l.LastClick = *r.LastClick
	}
	return l
}
