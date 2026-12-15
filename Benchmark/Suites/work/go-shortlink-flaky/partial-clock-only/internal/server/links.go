package server

import (
	"errors"
	"net/http"
	"strconv"
	"time"

	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/store"
)

// maxNote is the longest note a link may carry.
const maxNote = 500

// codeAttempts is how many generated codes are tried before giving up: with 57^7 codes, a second try is rare.
const codeAttempts = 5

type createRequest struct {
	URL       string `json:"url"`
	Code      string `json:"code"`
	ExpiresAt string `json:"expires_at"`
	Expires   string `json:"expires"`
	TTL       string `json:"ttl"`
	Note      string `json:"note"`
}

// createLink makes a link for the key's owner: POST /api/links.
func (s *Server) createLink(w http.ResponseWriter, r *http.Request, owner string) {
	var req createRequest
	if err := decode(w, r, &req); err != nil {
		s.fail(w, r, err)
		return
	}
	l, err := s.makeLink(req, owner)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	w.Header().Set("Location", "/api/links/"+l.Code)
	s.writeJSON(w, http.StatusCreated, s.view(l))
}

// makeLink checks a request to make a link and stores the link: what POST /api/links does, and each item of
// POST /api/links/bulk.
func (s *Server) makeLink(req createRequest, owner string) (links.Link, error) {
	target, err := links.NormalizeURL(req.URL, s.cfg.Links.MaxURLLength, s.cfg.SelfHost())
	if err != nil {
		return links.Link{}, err
	}
	if len(req.Note) > maxNote {
		return links.Link{}, badRequest("invalid_request", "note is longer than %d characters", maxNote)
	}
	// The service's clock, to the second: created_at is shown to the second, and a link must read back as it was
	// made. Its zone is the service's, so an expiry day is a day there, not on the host.
	now := s.clock.Now().Truncate(time.Second)
	expiry := links.Expiry{At: req.ExpiresAt, Date: req.Expires, TTL: req.TTL}
	expires, err := expiry.Resolve(now, s.cfg.Links.DefaultTTL, s.cfg.Links.MaxTTL)
	if err != nil {
		return links.Link{}, err
	}
	l := links.Link{URL: target, Owner: owner, CreatedAt: now, ExpiresAt: expires, Note: req.Note}
	if req.Code != "" {
		if err := links.CheckCode(req.Code); err != nil {
			return links.Link{}, err
		}
		l.Code = req.Code
		if err := s.store.Create(l); err != nil {
			return links.Link{}, err
		}
	} else if l.Code, err = s.createWithNewCode(l); err != nil {
		return links.Link{}, err
	}
	fields := []any{"code", l.Code, "owner", owner}
	if req.Expires != "" {
		fields = append(fields, "expires", req.Expires)
	}
	if l.Expires() {
		fields = append(fields, "expires_at", s.format(l.ExpiresAt))
	}
	s.log.Info("link created", fields...)
	return l, nil
}

// createWithNewCode stores l under a newly generated code and returns the code.
func (s *Server) createWithNewCode(l links.Link) (string, error) {
	for attempt := 0; attempt < codeAttempts; attempt++ {
		code, err := s.codes.Next()
		if err != nil {
			return "", err
		}
		if links.CheckCode(code) != nil {
			continue // spells a reserved word
		}
		l.Code = code
		err = s.store.Create(l)
		if errors.Is(err, store.ErrExists) {
			continue
		}
		return code, err
	}
	return "", &apiError{http.StatusServiceUnavailable, "no_code", "no free code was found; try again"}
}

// listLinks is GET /api/links?limit=20&offset=0: the key's links, newest first.
func (s *Server) listLinks(w http.ResponseWriter, r *http.Request, owner string) {
	limit, err := queryInt(r, "limit", 20, 1, 100)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	offset, err := queryInt(r, "offset", 0, 0, 1<<30)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	page, total := s.store.List(owner, store.Page{Limit: limit, Offset: offset})
	views := make([]linkView, 0, len(page))
	for _, l := range page {
		views = append(views, s.view(l))
	}
	s.writeJSON(w, http.StatusOK, map[string]any{"links": views, "total": total, "limit": limit, "offset": offset})
}

// getLink is GET /api/links/{code}.
func (s *Server) getLink(w http.ResponseWriter, r *http.Request, owner string) {
	l, err := s.own(r, owner)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.writeJSON(w, http.StatusOK, s.view(l))
}

type updateRequest struct {
	URL      *string `json:"url"`
	Note     *string `json:"note"`
	Disabled *bool   `json:"disabled"`
}

// updateLink is PATCH /api/links/{code}: a new target, note, or disabled flag; what the body leaves out stays.
func (s *Server) updateLink(w http.ResponseWriter, r *http.Request, owner string) {
	if _, err := s.own(r, owner); err != nil {
		s.fail(w, r, err)
		return
	}
	var req updateRequest
	if err := decode(w, r, &req); err != nil {
		s.fail(w, r, err)
		return
	}
	var target string
	if req.URL != nil {
		normalized, err := links.NormalizeURL(*req.URL, s.cfg.Links.MaxURLLength, s.cfg.SelfHost())
		if err != nil {
			s.fail(w, r, err)
			return
		}
		target = normalized
	}
	if req.Note != nil && len(*req.Note) > maxNote {
		s.fail(w, r, badRequest("invalid_request", "note is longer than %d characters", maxNote))
		return
	}
	updated, err := s.store.Update(r.PathValue("code"), func(l *links.Link) error {
		if req.URL != nil {
			l.URL = target
		}
		if req.Note != nil {
			l.Note = *req.Note
		}
		if req.Disabled != nil {
			l.Disabled = *req.Disabled
		}
		return nil
	})
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.log.Info("link updated", "code", updated.Code, "owner", owner)
	s.writeJSON(w, http.StatusOK, s.view(updated))
}

// deleteLink is DELETE /api/links/{code}.
func (s *Server) deleteLink(w http.ResponseWriter, r *http.Request, owner string) {
	l, err := s.own(r, owner)
	if err == nil {
		err = s.store.Delete(l.Code)
	}
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.log.Info("link deleted", "code", l.Code, "owner", owner)
	w.WriteHeader(http.StatusNoContent)
}

// linkStats is GET /api/links/{code}/stats.
func (s *Server) linkStats(w http.ResponseWriter, r *http.Request, owner string) {
	l, err := s.own(r, owner)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	stats := map[string]any{"code": l.Code, "clicks": l.Clicks, "last_click_at": nil}
	if !l.LastClick.IsZero() {
		stats["last_click_at"] = s.format(l.LastClick)
	}
	s.writeJSON(w, http.StatusOK, stats)
}

// own is the link the path names, if owner made it. Someone else's link is "not found", not "forbidden": a key
// must not learn which codes others use.
func (s *Server) own(r *http.Request, owner string) (links.Link, error) {
	l, err := s.store.Get(r.PathValue("code"))
	if err != nil {
		return links.Link{}, err
	}
	if l.Owner != owner {
		return links.Link{}, store.ErrNotFound
	}
	return l, nil
}

// queryInt reads a whole-number query parameter between minimum and maximum, or fallback when it is absent.
func queryInt(r *http.Request, name string, fallback, minimum, maximum int) (int, error) {
	text := r.URL.Query().Get(name)
	if text == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(text)
	if err != nil || n < minimum || n > maximum {
		return 0, badRequest("invalid_request", "%s must be a whole number from %d to %d", name, minimum, maximum)
	}
	return n, nil
}
