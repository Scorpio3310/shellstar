package server

import (
	"net/http"
)

// maxBulk is the most links one bulk request may make.
const maxBulk = 100

type bulkRequest struct {
	Links []createRequest `json:"links"`
}

// bulkResult is what became of one item of a bulk request: the link, or why it was not made.
type bulkResult struct {
	Index   int       `json:"index"`
	Link    *linkView `json:"link,omitempty"`
	Error   string    `json:"error,omitempty"`
	Message string    `json:"message,omitempty"`
}

// bulkCreate makes up to maxBulk links in one request: POST /api/links/bulk with {"links": [...]}, each item as
// POST /api/links takes it. The items are made one by one, in order, and one that fails does not stop the others:
// the answer is 200 with a result per item, in the order sent. A body that is not a list of 1 to maxBulk items is
// refused as a whole, and no link is made.
func (s *Server) bulkCreate(w http.ResponseWriter, r *http.Request, owner string) {
	var req bulkRequest
	if err := decode(w, r, &req); err != nil {
		s.fail(w, r, err)
		return
	}
	if len(req.Links) == 0 || len(req.Links) > maxBulk {
		s.fail(w, r, badRequest("invalid_request", "send 1 to %d links, not %d", maxBulk, len(req.Links)))
		return
	}
	results := make([]bulkResult, 0, len(req.Links))
	created := 0
	for i, item := range req.Links {
		l, err := s.makeLink(item, owner)
		if err != nil {
			answer := s.answer(r, err)
			results = append(results, bulkResult{Index: i, Error: answer.code, Message: answer.message})
			continue
		}
		view := s.view(l)
		results = append(results, bulkResult{Index: i, Link: &view})
		created++
	}
	s.log.Info("bulk create", "owner", owner, "created", created, "failed", len(req.Links)-created)
	s.writeJSON(w, http.StatusOK, map[string]any{
		"created": created,
		"failed":  len(req.Links) - created,
		"results": results,
	})
}
