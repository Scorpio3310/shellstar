// Package clock is the service's sense of time. Everything that needs the time asks a Clock, never the time
// package, so that the service keeps the time zone it is configured with and the tests can run on a Fake.
package clock

import "time"

// Clock tells the time and makes tickers.
type Clock interface {
	// Now is the current time, in the clock's location.
	Now() time.Time
	// NewTicker delivers the time on its channel every d. d must be positive.
	NewTicker(d time.Duration) Ticker
}

// Ticker is the part of a time.Ticker the service uses.
type Ticker interface {
	C() <-chan time.Time
	Stop()
}

// Real is the system clock, read in the service's time zone.
type Real struct {
	loc *time.Location
}

// NewReal returns the system clock in loc. A nil loc is UTC.
func NewReal(loc *time.Location) Real {
	if loc == nil {
		loc = time.UTC
	}
	return Real{loc: loc}
}

// Now is the system time in the clock's location, without a monotonic reading: the service stores and compares
// wall times, and a time read back from the store has none either.
func (r Real) Now() time.Time {
	return time.Now().In(r.Location()).Round(0)
}

// Location is the time zone the clock reads in.
func (r Real) Location() *time.Location {
	if r.loc == nil {
		return time.UTC
	}
	return r.loc
}

// NewTicker is a time.Ticker.
func (r Real) NewTicker(d time.Duration) Ticker {
	return realTicker{time.NewTicker(d)}
}

type realTicker struct {
	t *time.Ticker
}

func (t realTicker) C() <-chan time.Time { return t.t.C }
func (t realTicker) Stop()               { t.t.Stop() }
