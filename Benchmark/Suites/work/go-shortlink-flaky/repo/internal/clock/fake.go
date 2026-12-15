package clock

import (
	"sort"
	"sync"
	"time"
)

// Fake is a clock that moves only when told to. Its tickers fire as Advance passes their times, so a test can
// run a goroutine that waits on a ticker without sleeping.
type Fake struct {
	mu      sync.Mutex
	now     time.Time
	tickers []*fakeTicker
}

// NewFake returns a clock stopped at start, in start's location.
func NewFake(start time.Time) *Fake {
	return &Fake{now: start}
}

// Now is the clock's time.
func (f *Fake) Now() time.Time {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.now
}

// Set puts the clock at t, forwards or back. Tickers do not fire; they go on from t.
func (f *Fake) Set(t time.Time) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.now = t
	for _, ticker := range f.tickers {
		ticker.next = t.Add(ticker.period)
	}
}

// Advance moves the clock forward by d. Each running ticker fires once for every period that ends on the way,
// in time order; a tick whose channel is still full is dropped, as time.Ticker drops it.
func (f *Fake) Advance(d time.Duration) {
	if d < 0 {
		panic("clock: Advance by a negative duration")
	}
	type tick struct {
		ticker *fakeTicker
		at     time.Time
	}
	f.mu.Lock()
	end := f.now.Add(d)
	var due []tick
	for _, ticker := range f.tickers {
		for !ticker.stopped && !ticker.next.After(end) {
			due = append(due, tick{ticker, ticker.next})
			ticker.next = ticker.next.Add(ticker.period)
		}
	}
	f.now = end
	f.mu.Unlock()
	sort.SliceStable(due, func(i, j int) bool { return due[i].at.Before(due[j].at) })
	for _, t := range due {
		select {
		case t.ticker.ch <- t.at:
		default:
		}
	}
}

// NewTicker returns a ticker that fires as the clock is advanced past each period.
func (f *Fake) NewTicker(d time.Duration) Ticker {
	if d <= 0 {
		panic("clock: non-positive interval for NewTicker")
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	t := &fakeTicker{clock: f, ch: make(chan time.Time, 1), period: d, next: f.now.Add(d)}
	f.tickers = append(f.tickers, t)
	return t
}

// Tickers is how many tickers are running. A test that starts a goroutine waits for its ticker before it
// advances the clock, or the ticks would go by before anyone listens.
func (f *Fake) Tickers() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	running := 0
	for _, t := range f.tickers {
		if !t.stopped {
			running++
		}
	}
	return running
}

type fakeTicker struct {
	clock   *Fake
	ch      chan time.Time
	period  time.Duration
	next    time.Time
	stopped bool
}

func (t *fakeTicker) C() <-chan time.Time { return t.ch }

func (t *fakeTicker) Stop() {
	t.clock.mu.Lock()
	defer t.clock.mu.Unlock()
	t.stopped = true
}
