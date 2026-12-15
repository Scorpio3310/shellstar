// Package store keeps the links: Memory holds them in a map, and File is a Memory that writes itself to a JSON
// file after every change.
package store

import (
	"errors"
	"time"

	"example.com/shortlink/internal/links"
)

var (
	// ErrNotFound is returned for a code the store does not have.
	ErrNotFound = errors.New("store: no such link")
	// ErrExists is returned when a new link's code is taken.
	ErrExists = errors.New("store: code already taken")
)

// Store keeps links by code. Implementations are safe for concurrent use; links go in and come out by value.
type Store interface {
	// Create adds a new link; ErrExists when its code is taken.
	Create(l links.Link) error
	// Get returns the link with code, or ErrNotFound.
	Get(code string) (links.Link, error)
	// Update applies change to the link with code and keeps the result, unless change returns an error.
	Update(code string, change func(*links.Link) error) (links.Link, error)
	// Delete removes the link with code, or returns ErrNotFound.
	Delete(code string) error
	// Click counts a visit at the given time and returns the link as it is now.
	Click(code string, at time.Time) (links.Link, error)
	// List returns one page of owner's links, newest first, and how many owner has in all.
	List(owner string, page Page) ([]links.Link, int)
	// Expired returns up to limit links that have expired at now (all of them when limit is 0 or less), in the
	// order they are to be removed: those that expired first first, then those created first (links.ExpiresFirst).
	Expired(now time.Time, limit int) []links.Link
	// Len is how many links the store holds.
	Len() int
}

// Both stores are Stores.
var (
	_ Store = (*Memory)(nil)
	_ Store = (*File)(nil)
)

// Page is a window on a list: Limit items (all when 0) after skipping Offset.
type Page struct {
	Limit  int
	Offset int
}

// window cuts one page out of all.
func window(all []links.Link, page Page) []links.Link {
	if page.Offset >= len(all) {
		return []links.Link{}
	}
	if page.Offset > 0 {
		all = all[page.Offset:]
	}
	if page.Limit > 0 && len(all) > page.Limit {
		all = all[:page.Limit]
	}
	return all
}
