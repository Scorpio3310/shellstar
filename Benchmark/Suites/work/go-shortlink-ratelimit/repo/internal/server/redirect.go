package server

import (
	"errors"
	"net/http"

	"example.com/shortlink/internal/store"
)

// redirect sends a visitor on: GET (or HEAD) /{code} answers 302 to the link's target and counts the visit.
// An unknown code is 404; a disabled or expired link is 410 Gone, whether or not the sweeper has removed it yet
// (once it has, the code is unknown and the answer 404). HEAD is not counted: link checkers are not visitors.
func (s *Server) redirect(w http.ResponseWriter, r *http.Request) {
	code := r.PathValue("code")
	l, err := s.store.Get(code)
	if errors.Is(err, store.ErrNotFound) {
		s.log.Info("visit", "code", code, "status", http.StatusNotFound)
		s.fail(w, r, err)
		return
	}
	if err != nil {
		s.fail(w, r, err)
		return
	}
	now := s.clock.Now()
	reason := ""
	switch {
	case l.Disabled:
		reason = "disabled"
	case l.ExpiredAt(now):
		reason = "expired"
	}
	if reason != "" {
		s.log.Info("visit", "code", code, "status", http.StatusGone, "reason", reason)
		s.fail(w, r, &apiError{http.StatusGone, "gone", "this link is " + reason})
		return
	}
	if r.Method == http.MethodGet {
		if _, err := s.store.Click(code, now); err != nil && !errors.Is(err, store.ErrNotFound) {
			s.log.Warn("counting a visit", "code", code, "err", err)
		}
	}
	s.log.Debug("visit", "code", code, "status", http.StatusFound)
	// Browsers may keep the answer for a minute and a half, not longer: a link can be changed or disabled.
	w.Header().Set("Cache-Control", "private, max-age=90")
	w.Header().Set("Location", l.URL)
	w.WriteHeader(http.StatusFound)
}
