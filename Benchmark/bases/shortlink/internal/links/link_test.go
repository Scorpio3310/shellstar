package links

import (
	"sort"
	"testing"
	"time"
)

var noon = time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)

func TestExpiredAtIsFromTheInstantOn(t *testing.T) {
	l := Link{Code: "abc", ExpiresAt: noon}
	if l.ExpiredAt(noon.Add(-time.Nanosecond)) {
		t.Error("expired a nanosecond early")
	}
	if !l.ExpiredAt(noon) {
		t.Error("still works at its expiry time")
	}
	if (Link{Code: "never"}).ExpiredAt(noon.AddDate(100, 0, 0)) {
		t.Error("a link without an expiry expired")
	}
}

func TestUsable(t *testing.T) {
	cases := []struct {
		link Link
		want bool
	}{
		{Link{}, true},
		{Link{Disabled: true}, false},
		{Link{ExpiresAt: noon.Add(time.Hour)}, true},
		{Link{ExpiresAt: noon}, false},
	}
	for i, c := range cases {
		if got := c.link.Usable(noon); got != c.want {
			t.Errorf("case %d: Usable = %v, want %v", i, got, c.want)
		}
	}
}

func TestExpiresFirst(t *testing.T) {
	all := []Link{
		{Code: "never", CreatedAt: noon},
		{Code: "late", ExpiresAt: noon.Add(2 * time.Hour), CreatedAt: noon},
		{Code: "tie-b", ExpiresAt: noon.Add(time.Hour), CreatedAt: noon.Add(-time.Hour)},
		{Code: "tie-newer", ExpiresAt: noon.Add(time.Hour), CreatedAt: noon},
		{Code: "tie-a", ExpiresAt: noon.Add(time.Hour), CreatedAt: noon.Add(-time.Hour)},
		{Code: "early", ExpiresAt: noon, CreatedAt: noon},
	}
	sort.Slice(all, func(i, j int) bool { return ExpiresFirst(all[i], all[j]) })
	want := []string{"early", "tie-a", "tie-b", "tie-newer", "late", "never"}
	for i, l := range all {
		if l.Code != want[i] {
			t.Fatalf("order %v, want %v", codes(all), want)
		}
	}
}

func TestNewestFirst(t *testing.T) {
	all := []Link{
		{Code: "b", CreatedAt: noon},
		{Code: "old", CreatedAt: noon.Add(-time.Hour)},
		{Code: "a", CreatedAt: noon},
		{Code: "new", CreatedAt: noon.Add(time.Hour)},
	}
	sort.Slice(all, func(i, j int) bool { return NewestFirst(all[i], all[j]) })
	if got := codes(all); got != "new a b old" {
		t.Fatalf("order %q", got)
	}
}

func codes(all []Link) string {
	text := ""
	for i, l := range all {
		if i > 0 {
			text += " "
		}
		text += l.Code
	}
	return text
}
