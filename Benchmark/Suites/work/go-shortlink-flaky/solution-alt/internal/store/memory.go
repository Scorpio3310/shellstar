package store

import (
	"container/heap"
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
	if limit <= 0 {
		var expired []links.Link
		for _, l := range m.links {
			if l.ExpiredAt(now) {
				expired = append(expired, *l)
			}
		}
		m.mu.RUnlock()
		sort.Slice(expired, func(i, j int) bool { return links.ExpiresFirst(expired[i], expired[j]) })
		return expired
	}
	// Keep the limit links that go first in a heap whose top is the one that goes last of them: a later link
	// replaces it. So a big backlog is never copied whole, and map order does not matter.
	kept := &lastFirst{}
	for _, l := range m.links {
		if !l.ExpiredAt(now) {
			continue
		}
		if kept.Len() < limit {
			heap.Push(kept, *l)
		} else if links.ExpiresFirst(*l, (*kept)[0]) {
			(*kept)[0] = *l
			heap.Fix(kept, 0)
		}
	}
	m.mu.RUnlock()
	expired := []links.Link(*kept)
	sort.Slice(expired, func(i, j int) bool { return links.ExpiresFirst(expired[i], expired[j]) })
	return expired
}

// lastFirst is a heap of links whose top is the one removed last.
type lastFirst []links.Link

func (h lastFirst) Len() int           { return len(h) }
func (h lastFirst) Less(i, j int) bool { return links.ExpiresFirst(h[j], h[i]) }
func (h lastFirst) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *lastFirst) Push(x any)        { *h = append(*h, x.(links.Link)) }
func (h *lastFirst) Pop() any {
	old := *h
	last := old[len(old)-1]
	*h = old[:len(old)-1]
	return last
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
