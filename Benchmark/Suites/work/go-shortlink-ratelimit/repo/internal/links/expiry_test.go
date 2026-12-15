package links

import (
	"errors"
	"testing"
	"time"
)

func TestParseDuration(t *testing.T) {
	good := map[string]time.Duration{
		"90m":   90 * time.Minute,
		"36h":   36 * time.Hour,
		"1h30m": 90 * time.Minute,
		"7d":    7 * 24 * time.Hour,
		" 2d ":  48 * time.Hour,
	}
	for text, want := range good {
		got, err := ParseDuration(text)
		if err != nil || got != want {
			t.Errorf("ParseDuration(%q) = %v, %v; want %v", text, got, err, want)
		}
	}
	for _, text := range []string{"", "0", "-1h", "0d", "1.5d", "d", "week", "36501d"} {
		if _, err := ParseDuration(text); err == nil {
			t.Errorf("ParseDuration(%q) accepted it", text)
		}
	}
}

func TestEndOfDayIsTheNextMidnightInTheZone(t *testing.T) {
	zone := time.FixedZone("UTC-6", -6*60*60)
	got, err := EndOfDay("2026-12-20", zone)
	if err != nil {
		t.Fatal(err)
	}
	if want := time.Date(2026, 12, 21, 0, 0, 0, 0, zone); !got.Equal(want) {
		t.Fatalf("EndOfDay = %v, want %v", got, want)
	}
	if _, err := EndOfDay("20.12.2026", zone); err == nil {
		t.Error("a date in another form was accepted")
	}
}

func TestResolveEachForm(t *testing.T) {
	zone := time.FixedZone("UTC+1", 60*60)
	now := time.Date(2026, 3, 14, 12, 0, 0, 0, zone)
	cases := []struct {
		name   string
		expiry Expiry
		want   time.Time
	}{
		{"instant", Expiry{At: "2026-03-15T08:30:00Z"}, time.Date(2026, 3, 15, 9, 30, 0, 0, zone)},
		{"day", Expiry{Date: "2026-03-14"}, time.Date(2026, 3, 15, 0, 0, 0, 0, zone)},
		{"ttl", Expiry{TTL: "36h"}, now.Add(36 * time.Hour)},
		{"days", Expiry{TTL: "2d"}, now.Add(48 * time.Hour)},
	}
	for _, c := range cases {
		got, err := c.expiry.Resolve(now, 0, 0)
		if err != nil {
			t.Errorf("%s: %v", c.name, err)
			continue
		}
		if !got.Equal(c.want) || got.Location() != zone {
			t.Errorf("%s: %v, want %v in %v", c.name, got, c.want, zone)
		}
	}
}

func TestResolveDefaults(t *testing.T) {
	now := time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)
	never, err := Expiry{}.Resolve(now, 0, 0)
	if err != nil || !never.IsZero() {
		t.Errorf("no expiry, no default: %v, %v", never, err)
	}
	month, err := Expiry{}.Resolve(now, 30*24*time.Hour, 0)
	if err != nil || !month.Equal(now.Add(30*24*time.Hour)) {
		t.Errorf("the default TTL: %v, %v", month, err)
	}
}

func TestResolveRefuses(t *testing.T) {
	now := time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)
	cases := map[string]Expiry{
		"two forms":    {TTL: "1h", Date: "2026-03-20"},
		"past instant": {At: "2026-03-14T11:59:59Z"},
		"now":          {At: "2026-03-14T12:00:00Z"},
		"past day":     {Date: "2026-03-13"},
		"bad instant":  {At: "tomorrow"},
		"bad day":      {Date: "2026-02-30"},
		"bad ttl":      {TTL: "soon"},
		"too far":      {TTL: "400d"},
	}
	for name, expiry := range cases {
		_, err := expiry.Resolve(now, 0, 365*24*time.Hour)
		if err == nil {
			t.Errorf("%s: accepted", name)
		} else if !errors.Is(err, ErrBadExpiry) {
			t.Errorf("%s: %v is not an ErrBadExpiry", name, err)
		}
	}
}
