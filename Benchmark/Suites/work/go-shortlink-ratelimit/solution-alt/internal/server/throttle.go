package server

import (
	"fmt"
	"net/http"
	"strconv"
	"sync"
	"time"

	"example.com/shortlink/internal/config"
)

// gcra limits each API key with the generic cell rate algorithm, which is a token bucket kept as one time per
// key: when the key's bucket would be full again. A request at now goes ahead while that time is at most
// (burst-1) requests' worth ahead of now, and pushes it one request further.
type gcra struct {
	throttles map[string]config.Throttle
	mu        sync.Mutex
	next      map[string]time.Time
}

// throttle checks the key's rate limit for a request, and says where the key stands in the answer's headers.
// The error is the 429 to answer; a refused request does not count.
func (s *Server) throttle(w http.ResponseWriter, key string) error {
	limit, ok := s.gcra.throttles[key]
	if !ok {
		return nil
	}
	now := s.clock.Now()
	s.gcra.mu.Lock()
	full := s.gcra.next[key]
	if full.Before(now) {
		full = now
	}
	tolerance := time.Duration(limit.Burst-1) * limit.Every
	ahead := full.Sub(now)
	allowed := ahead <= tolerance
	if allowed {
		s.gcra.next[key] = full.Add(limit.Every)
	}
	s.gcra.mu.Unlock()

	w.Header().Set("X-RateLimit-Limit", strconv.Itoa(limit.Burst))
	if allowed {
		w.Header().Set("X-RateLimit-Remaining", strconv.Itoa(int((tolerance-ahead)/limit.Every)))
		return nil
	}
	wait := ahead - tolerance
	seconds := int((wait + time.Second - 1) / time.Second)
	if seconds < 1 {
		seconds = 1
	}
	w.Header().Set("X-RateLimit-Remaining", "0")
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
	return &apiError{http.StatusTooManyRequests, "rate_limited", fmt.Sprintf("rate limit reached; retry in %ds", seconds)}
}
