package server

import (
	"crypto/subtle"
	"net/http"
	"strings"
)

// ownerHandler is an API handler: it runs for a request whose API key checked out, with the key's name.
type ownerHandler func(w http.ResponseWriter, r *http.Request, owner string)

// authenticated checks the request's API key and runs next with the key's name, or answers 401.
func (s *Server) authenticated(next ownerHandler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		owner, err := s.owner(r)
		if err == nil {
			err = s.throttle(w, owner)
		}
		if err != nil {
			s.fail(w, r, err)
			return
		}
		next(w, r, owner)
	})
}

// owner finds the key a request carries, in X-API-Key or as Authorization: Bearer <secret>, among the configured
// keys. Every secret is compared in constant time, so the answer's timing does not tell how much of a guess was
// right.
func (s *Server) owner(r *http.Request) (string, error) {
	secret := strings.TrimSpace(r.Header.Get("X-API-Key"))
	if secret == "" {
		if auth := r.Header.Get("Authorization"); len(auth) > 7 && strings.EqualFold(auth[:7], "Bearer ") {
			secret = strings.TrimSpace(auth[7:])
		}
	}
	if secret == "" {
		return "", &apiError{http.StatusUnauthorized, "unauthorized", "an API key is required: X-API-Key or Authorization: Bearer"}
	}
	found := ""
	for _, key := range s.cfg.Keys {
		if subtle.ConstantTimeCompare([]byte(key.Secret), []byte(secret)) == 1 {
			found = key.Name
		}
	}
	if found == "" {
		return "", &apiError{http.StatusUnauthorized, "unauthorized", "unknown API key"}
	}
	return found, nil
}
