// Package sweeper removes expired links from the store in the background.
//
// A link stops working at its expiry time whether or not it has been swept (the redirect handler checks), so the
// sweeper is about space and tidy lists, not correctness of redirects. It works in passes of at most Batch links so
// that one pass never holds the store for long after a big campaign expires; the links that expired first go first,
// so a backlog drains in order.
package sweeper

import (
	"context"
	"errors"
	"strings"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/store"
)

// Sweeper removes expired links, a batch per pass.
type Sweeper struct {
	Store store.Store
	Clock clock.Clock
	// Interval is the time between passes in Run.
	Interval time.Duration
	// Batch is the most links one pass removes; 0 means no limit.
	Batch int
	// Log gets a line for each pass that removed anything. May be nil.
	Log *logx.Logger
	// AfterPass, when set, is called after each pass in Run with the codes it removed (tests wait on it).
	AfterPass func(removed []string)
}

// Sweep makes one pass: it removes up to Batch links that have expired by the clock's time, the ones that expired
// first first, and returns their codes in the order they were removed.
func (s *Sweeper) Sweep() []string {
	now := s.Clock.Now()
	expired := s.Store.Expired(now, s.Batch)
	removed := make([]string, 0, len(expired))
	for _, l := range expired {
		if err := s.Store.Delete(l.Code); err != nil {
			if !errors.Is(err, store.ErrNotFound) { // one deleted by its owner meanwhile is no matter
				s.Log.Error("sweep", "code", l.Code, "err", err)
			}
			continue
		}
		removed = append(removed, l.Code)
	}
	if len(removed) > 0 {
		s.Log.Info("sweep", "removed", len(removed), "codes", strings.Join(removed, ","))
	}
	return removed
}

// Run sweeps every Interval until ctx is done. It sweeps once at the start, so a service that was down for a
// while catches up at once.
func (s *Sweeper) Run(ctx context.Context) {
	if s.Interval <= 0 {
		return
	}
	ticker := s.Clock.NewTicker(s.Interval)
	defer ticker.Stop()
	s.pass()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C():
			s.pass()
		}
	}
}

func (s *Sweeper) pass() {
	removed := s.Sweep()
	if s.AfterPass != nil {
		s.AfterPass(removed)
	}
}
