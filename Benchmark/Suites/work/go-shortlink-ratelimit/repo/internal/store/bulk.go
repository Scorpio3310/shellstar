package store

import (
	"fmt"
	"sort"

	"example.com/shortlink/internal/links"
)

// All is every link, by code: for shortlink export.
func (m *Memory) All() []links.Link {
	all := m.all()
	sort.Slice(all, func(i, j int) bool { return all[i].Code < all[j].Code })
	return all
}

// Import adds the links all at once, or none of them: a code that the store holds already, or that comes twice,
// refuses the whole lot with ErrExists. For shortlink import.
func (m *Memory) Import(all []links.Link) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	fresh := make(map[string]bool, len(all))
	for _, l := range all {
		if _, taken := m.links[l.Code]; taken || fresh[l.Code] {
			return fmt.Errorf("%w: %s", ErrExists, l.Code)
		}
		fresh[l.Code] = true
	}
	for i := range all {
		l := all[i]
		m.links[l.Code] = &l
	}
	return nil
}

// Import adds the links all at once, or none of them, as Memory.Import does, and writes the file once.
func (f *File) Import(all []links.Link) error {
	if err := f.Memory.Import(all); err != nil {
		return err
	}
	return f.save()
}
