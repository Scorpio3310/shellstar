package server

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"

	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/store"
)

// maxBody is the largest request body read.
const maxBody = 64 << 10

// apiError is an answer other than success: a status, a code for programs and a message for people.
//
//	{"error": "invalid_url", "message": "invalid url: only http and https links, not \"ftp\""}
type apiError struct {
	status  int
	code    string
	message string
}

func (e *apiError) Error() string { return e.code + ": " + e.message }

func badRequest(code, format string, args ...any) *apiError {
	return &apiError{http.StatusBadRequest, code, fmt.Sprintf(format, args...)}
}

// fail answers with the error, as answer describes it.
func (s *Server) fail(w http.ResponseWriter, r *http.Request, err error) {
	answer := s.answer(r, err)
	s.writeJSON(w, answer.status, map[string]string{"error": answer.code, "message": answer.message})
}

// answer is what the API says about an error: an apiError as it is, the store's and the link rules' errors as
// their statuses, anything else as a 500 that is logged and not shown.
func (s *Server) answer(r *http.Request, err error) *apiError {
	var answer *apiError
	switch {
	case errors.As(err, &answer):
	case errors.Is(err, store.ErrNotFound):
		answer = &apiError{http.StatusNotFound, "not_found", "no such link"}
	case errors.Is(err, store.ErrExists):
		answer = &apiError{http.StatusConflict, "code_taken", "that code is taken"}
	case errors.Is(err, links.ErrBadURL):
		answer = badRequest("invalid_url", "%v", err)
	case errors.Is(err, links.ErrBadCode):
		answer = badRequest("invalid_code", "%v", err)
	case errors.Is(err, links.ErrBadExpiry):
		answer = badRequest("invalid_expiry", "%v", err)
	default:
		s.log.Error("request failed", "method", r.Method, "path", r.URL.Path, "err", err)
		answer = &apiError{http.StatusInternalServerError, "internal", "something went wrong on our side"}
	}
	return answer
}

// writeJSON answers with a JSON body.
func (s *Server) writeJSON(w http.ResponseWriter, status int, body any) {
	data, err := json.Marshal(body)
	if err != nil {
		s.log.Error("encoding a response", "err", err)
		status = http.StatusInternalServerError
		data = []byte(`{"error":"internal","message":"something went wrong on our side"}`)
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_, _ = w.Write(append(data, '\n'))
}

// decode reads a JSON object into into. Unknown fields are errors: a typo in a field's name must not be ignored.
func decode(w http.ResponseWriter, r *http.Request, into any) error {
	if ct := r.Header.Get("Content-Type"); ct != "" && !strings.HasPrefix(ct, "application/json") {
		return &apiError{http.StatusUnsupportedMediaType, "unsupported_media_type", "send application/json"}
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(into); err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			return &apiError{http.StatusRequestEntityTooLarge, "too_large", fmt.Sprintf("the body is over %d bytes", maxBody)}
		}
		if errors.Is(err, io.EOF) {
			return badRequest("invalid_request", "the body is empty; send a JSON object")
		}
		return badRequest("invalid_request", "the body is not the JSON expected: %v", err)
	}
	if decoder.More() {
		return badRequest("invalid_request", "the body holds more than one JSON value")
	}
	return nil
}

// linkView is a link as the API shows it.
type linkView struct {
	Code        string  `json:"code"`
	URL         string  `json:"url"`
	ShortURL    string  `json:"short_url"`
	CreatedAt   string  `json:"created_at"`
	ExpiresAt   *string `json:"expires_at"`
	Clicks      int64   `json:"clicks"`
	LastClickAt *string `json:"last_click_at"`
	Disabled    bool    `json:"disabled"`
	Note        string  `json:"note,omitempty"`
}

func (s *Server) view(l links.Link) linkView {
	v := linkView{
		Code:      l.Code,
		URL:       l.URL,
		ShortURL:  s.cfg.Server.BaseURL + "/" + l.Code,
		CreatedAt: s.format(l.CreatedAt),
		Clicks:    l.Clicks,
		Disabled:  l.Disabled,
		Note:      l.Note,
	}
	if l.Expires() {
		at := s.format(l.ExpiresAt)
		v.ExpiresAt = &at
	}
	if !l.LastClick.IsZero() {
		at := s.format(l.LastClick)
		v.LastClickAt = &at
	}
	return v
}
