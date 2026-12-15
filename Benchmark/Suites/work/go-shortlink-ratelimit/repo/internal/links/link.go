// Package links is what a short link is: its code, where it points, who made it, when it stops working, and the
// rules for each of those.
package links

import "time"

// Link is one short link. Links are values: the store hands out copies, and a change goes back through it.
type Link struct {
	// Code is the part of the short URL after the slash. Codes are case-sensitive.
	Code string
	// URL is where a visit is redirected, normalized (see NormalizeURL).
	URL string
	// Owner is the name of the API key that made the link; only that key sees and changes it.
	Owner string
	// CreatedAt is when the link was made, by the service's clock.
	CreatedAt time.Time
	// ExpiresAt is when the link stops working; the zero time means never.
	ExpiresAt time.Time
	// Clicks counts the visits redirected; LastClick is the latest (zero: none yet).
	Clicks    int64
	LastClick time.Time
	// Disabled links answer 410 Gone until they are enabled again.
	Disabled bool
	// Note is free text for the owner.
	Note string
}

// Expires reports whether the link has an expiry time at all.
func (l Link) Expires() bool {
	return !l.ExpiresAt.IsZero()
}

// ExpiredAt reports whether the link has expired at now. A link works up to its ExpiresAt and not at it: a link
// that expires at midnight still works at 23:59:59.999 and is gone at 00:00.
func (l Link) ExpiredAt(now time.Time) bool {
	return l.Expires() && !now.Before(l.ExpiresAt)
}

// Usable reports whether a visit at now is redirected.
func (l Link) Usable(now time.Time) bool {
	return !l.Disabled && !l.ExpiredAt(now)
}

// ExpiresFirst orders links for removal: the one that expired first comes first; of two that expired at the same
// time, the one created first; then by code, so that the order never depends on how they were stored. Links that
// never expire come after all others.
func ExpiresFirst(a, b Link) bool {
	if a.Expires() != b.Expires() {
		return a.Expires()
	}
	if !a.ExpiresAt.Equal(b.ExpiresAt) {
		return a.ExpiresAt.Before(b.ExpiresAt)
	}
	if !a.CreatedAt.Equal(b.CreatedAt) {
		return a.CreatedAt.Before(b.CreatedAt)
	}
	return a.Code < b.Code
}

// NewestFirst orders links for listing: the most recently created first, then by code.
func NewestFirst(a, b Link) bool {
	if !a.CreatedAt.Equal(b.CreatedAt) {
		return a.CreatedAt.After(b.CreatedAt)
	}
	return a.Code < b.Code
}
