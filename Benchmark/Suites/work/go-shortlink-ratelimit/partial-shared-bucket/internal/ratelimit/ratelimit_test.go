package ratelimit

import (
	"testing"
	"time"

	"example.com/shortlink/internal/clock"
)

var start = time.Date(2026, 3, 14, 10, 0, 0, 0, time.UTC)

func TestParseRate(t *testing.T) {
	good := map[string]Rate{
		"120/m":  {120, time.Minute},
		"5/s":    {5, time.Second},
		"1000/h": {1000, time.Hour},
		"off":    {},
	}
	for text, want := range good {
		got, err := ParseRate(text)
		if err != nil || got != want {
			t.Errorf("ParseRate(%q) = %v, %v; want %v", text, got, err, want)
		}
		if got.String() != text {
			t.Errorf("%v.String() = %q", got, got.String())
		}
	}
	for _, text := range []string{"", "120", "120/min", "0/m", "-1/s", "1.5/s", "ten/s", "/m"} {
		if _, err := ParseRate(text); err == nil {
			t.Errorf("ParseRate(%q) took it", text)
		}
	}
}

func TestBurstThenRefusal(t *testing.T) {
	clk := clock.NewFake(start)
	l := New(clk, map[string]Limit{"web": {Rate{2, time.Second}, 3}})
	for want := 2; want >= 0; want-- {
		d := l.Take("web")
		if !d.Allowed || !d.Limited || d.Remaining != want || d.Limit != 3 {
			t.Fatalf("Take = %+v, want %d remaining", d, want)
		}
	}
	d := l.Take("web")
	if d.Allowed || d.RetryAfter != 500*time.Millisecond || d.RetryAfterSeconds() != 1 {
		t.Fatalf("an empty bucket: %+v", d)
	}
	clk.Advance(750 * time.Millisecond)
	if d := l.Take("web"); !d.Allowed || d.Remaining != 0 {
		t.Fatalf("after 750ms: %+v", d)
	}
}

func TestRefillIsCappedAtBurst(t *testing.T) {
	clk := clock.NewFake(start)
	l := New(clk, map[string]Limit{"web": {Rate{10, time.Second}, 4}})
	l.Take("web")
	clk.Advance(time.Hour)
	if d := l.Take("web"); d.Remaining != 3 {
		t.Fatalf("after an hour: %+v", d)
	}
}

func TestKeysWithoutALimit(t *testing.T) {
	l := New(clock.NewFake(start), map[string]Limit{"off": {Rate{}, 5}})
	for _, key := range []string{"off", "unknown"} {
		if d := l.Take(key); d.Limited || !d.Allowed {
			t.Errorf("%s: %+v", key, d)
		}
	}
}

func TestBurstDefaultsToTheRate(t *testing.T) {
	l := New(clock.NewFake(start), map[string]Limit{"web": {Rate: Rate{30, time.Minute}}})
	if d := l.Take("web"); d.Limit != 30 || d.Remaining != 29 {
		t.Fatalf("%+v", d)
	}
}
