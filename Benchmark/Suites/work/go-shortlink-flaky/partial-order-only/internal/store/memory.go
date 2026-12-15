package store

import (
	"sort"
	"sync"
	"time"

	"example.com/shortlink/internal/links"
)

// Memory keeps links in a map. The zero value is not ready: use NewMemory.
type Memory struct {
	mu    sync.RWMutex
	links map[string]*links.Link
}

// NewMemory is an empty store.
func NewMemory() *Memory {
	return &Memory{links: make(map[string]*links.Link)}
}

func (m *Memory) Create(l links.Link) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, taken := m.links[l.Code]; taken {
		return ErrExists
	}
	stored := l
	m.links[l.Code] = &stored
	return nil
}

func (m *Memory) Get(code string) (links.Link, error) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	l, ok := m.links[code]
	if !ok {
		return links.Link{}, ErrNotFound
	}
	return *l, nil
}

func (m *Memory) Update(code string, change func(*links.Link) error) (links.Link, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	l, ok := m.links[code]
	if !ok {
		return links.Link{}, ErrNotFound
	}
	changed := *l
	if err := change(&changed); err != nil {
		return links.Link{}, err
	}
	changed.Code = code // the code is the key; it never changes
	*l = changed
	return changed, nil
}

func (m *Memory) Delete(code string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.links[code]; !ok {
		return ErrNotFound
	}
	delete(m.links, code)
	return nil
}

func (m *Memory) Click(code string, at time.Time) (links.Link, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	l, ok := m.links[code]
	if !ok {
		return links.Link{}, ErrNotFound
	}
	l.Clicks++
	if at.After(l.LastClick) {
		l.LastClick = at
	}
	return *l, nil
}

func (m *Memory) List(owner string, page Page) ([]links.Link, int) {
	m.mu.RLock()
	var mine []links.Link
	for _, l := range m.links {
		if l.Owner == owner {
			mine = append(mine, *l)
		}
	}
	m.mu.RUnlock()
	sort.Slice(mine, func(i, j int) bool { return links.NewestFirst(mine[i], mine[j]) })
	return window(mine, page), len(mine)
}

func (m *Memory) Expired(now time.Time, limit int) []links.Link {
	m.mu.RLock()
	var expired []links.Link
	for _, l := range m.links {
		if l.ExpiredAt(now) {
			expired = append(expired, *l)
		}
	}
	m.mu.RUnlock()
	// Sort first, then cut: the map is in no order, so the first limit links found are any limit links, not the
	// ones that expired first.
	sort.Slice(expired, func(i, j int) bool { return links.ExpiresFirst(expired[i], expired[j]) })
	if limit > 0 && len(expired) > limit {
		expired = expired[:limit]
	}
	return expired
}

func (m *Memory) Len() int {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return len(m.links)
}

// all is every link, in no order, for File to save.
func (m *Memory) all() []links.Link {
	m.mu.RLock()
	defer m.mu.RUnlock()
	found := make([]links.Link, 0, len(m.links))
	for _, l := range m.links {
		found = append(found, *l)
	}
	return found
}

// replace puts exactly these links in the store, for File to load.
func (m *Memory) replace(all []links.Link) {
	fresh := make(map[string]*links.Link, len(all))
	for i := range all {
		l := all[i]
		fresh[l.Code] = &l
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.links = fresh
}
