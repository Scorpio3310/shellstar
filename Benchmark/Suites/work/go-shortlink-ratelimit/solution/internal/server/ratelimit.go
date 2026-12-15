package server

import (
	"fmt"
	"net/http"
	"strconv"
)

// allow takes a token from the key's rate limit for the request. With a limit, the answer says it in
// X-RateLimit-Limit (the burst) and X-RateLimit-Remaining (whole tokens left); when no token is left, allow answers
// 429 with Retry-After itself and says no. Without a limit it says yes and adds nothing.
func (s *Server) allow(w http.ResponseWriter, r *http.Request, owner string) bool {
	d := s.limiter.Take(owner)
	if !d.Limited {
		return true
	}
	w.Header().Set("X-RateLimit-Limit", strconv.Itoa(d.Limit))
	w.Header().Set("X-RateLimit-Remaining", strconv.Itoa(d.Remaining))
	if d.Allowed {
		return true
	}
	retry := d.RetryAfterSeconds()
	w.Header().Set("Retry-After", strconv.Itoa(retry))
	s.log.Info("rate limited", "owner", owner, "method", r.Method, "path", r.URL.Path, "retry_after", retry)
	s.fail(w, r, &apiError{http.StatusTooManyRequests, "rate_limited",
		fmt.Sprintf("too many requests for this API key; try again in %d seconds", retry)})
	return false
}
