// Package ratelimit limits how often each API key may call the API: a token bucket per key.
//
// A key's bucket holds up to Burst tokens and starts full. Every request takes one; tokens come back at the
// key's Rate, continuously, by the service's clock, up to Burst again. A request that finds less than one token
// is refused, and takes nothing.
package ratelimit

import (
	"fmt"
	"math"
	"strconv"
	"strings"
	"sync"
	"time"

	"example.com/shortlink/internal/clock"
)

// Rate is N requests per Per. The zero Rate is off: no limit.
type Rate struct {
	N   int
	Per time.Duration
}

// Off says the rate is no limit.
func (r Rate) Off() bool { return r.N <= 0 || r.Per <= 0 }

// String writes the rate as the config does: "120/m", or "off".
func (r Rate) String() string {
	if r.Off() {
		return "off"
	}
	unit := map[time.Duration]string{time.Second: "s", time.Minute: "m", time.Hour: "h"}[r.Per]
	return fmt.Sprintf("%d/%s", r.N, unit)
}

// perSecond is how many tokens come back a second.
func (r Rate) perSecond() float64 { return float64(r.N) / r.Per.Seconds() }

// ParseRate reads a rate as the config writes it: N/s, N/m or N/h with N a whole number of at least 1, or "off".
func ParseRate(text string) (Rate, error) {
	text = strings.TrimSpace(text)
	if text == "off" {
		return Rate{}, nil
	}
	count, unit, found := strings.Cut(text, "/")
	n, err := strconv.Atoi(strings.TrimSpace(count))
	per := map[string]time.Duration{"s": time.Second, "m": time.Minute, "h": time.Hour}[strings.TrimSpace(unit)]
	if !found || err != nil || per == 0 {
		return Rate{}, fmt.Errorf("not a rate (like 120/m, 5/s or 1000/h, or off): %q", text)
	}
	if n < 1 {
		return Rate{}, fmt.Errorf("a rate is at least 1 request: %q", text)
	}
	return Rate{N: n, Per: per}, nil
}

// Limit is one key's limit.
type Limit struct {
	Rate  Rate
	Burst int
}

// Decision is what the limiter says about one request.
type Decision struct {
	// Limited says the key has a limit at all; when it does not, the request is allowed and nothing else is set.
	Limited bool
	// Allowed says the request may go ahead; it has taken a token.
	Allowed bool
	// Limit is the key's burst: the most requests it can make at once.
	Limit int
	// Remaining is how many whole tokens are left after this request.
	Remaining int
	// RetryAfter, for a refused request, is how long until a token is back.
	RetryAfter time.Duration
}

// RetryAfterSeconds is RetryAfter in whole seconds, rounded up, and at least 1: what Retry-After says.
func (d Decision) RetryAfterSeconds() int {
	seconds := int(math.Ceil(d.RetryAfter.Seconds()))
	if seconds < 1 {
		seconds = 1
	}
	return seconds
}

// Limiter holds a bucket for each key with a limit.
type Limiter struct {
	clock   clock.Clock
	limits  map[string]Limit
	mu      sync.Mutex
	buckets map[string]*bucket
}

type bucket struct {
	tokens float64
	at     time.Time
}

// New is a limiter for the keys in limits, by name; a key that is not there, or whose rate is off, has no limit.
func New(clk clock.Clock, limits map[string]Limit) *Limiter {
	kept := map[string]Limit{}
	for name, limit := range limits {
		if !limit.Rate.Off() {
			if limit.Burst < 1 {
				limit.Burst = limit.Rate.N
			}
			kept[name] = limit
		}
	}
	return &Limiter{clock: clk, limits: kept, buckets: map[string]*bucket{}}
}

// Take asks for a token for one request of the key named.
func (l *Limiter) Take(key string) Decision {
	limit, ok := l.limits[key]
	if !ok {
		return Decision{Allowed: true}
	}
	now := l.clock.Now()
	l.mu.Lock()
	defer l.mu.Unlock()
	b := l.buckets[key]
	if b == nil {
		b = &bucket{tokens: float64(limit.Burst), at: now}
		l.buckets[key] = b
	}
	if elapsed := now.Sub(b.at); elapsed > 0 {
		b.tokens = math.Min(float64(limit.Burst), b.tokens+elapsed.Seconds()*limit.Rate.perSecond())
		b.at = now
	}
	d := Decision{Limited: true, Limit: limit.Burst}
	if b.tokens >= 1 {
		b.tokens--
		d.Allowed = true
		d.Remaining = int(math.Floor(b.tokens))
		return d
	}
	wait := (1 - b.tokens) / limit.Rate.perSecond()
	d.RetryAfter = time.Duration(wait * float64(time.Second))
	return d
}
