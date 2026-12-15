package links

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// ErrBadExpiry is wrapped by every reason an expiry is refused.
var ErrBadExpiry = errors.New("invalid expiry")

// DateLayout is how an expiry day is written: 2026-12-20.
const DateLayout = "2006-01-02"

// ParseDuration reads a duration as Go writes them ("90m", "36h", "1h30m") or in whole days ("7d"). It must be
// positive.
func ParseDuration(text string) (time.Duration, error) {
	text = strings.TrimSpace(text)
	if strings.HasSuffix(text, "d") {
		days, err := strconv.Atoi(strings.TrimSuffix(text, "d"))
		if err != nil || days <= 0 {
			return 0, fmt.Errorf("not a number of days: %q", text)
		}
		if days > 36500 {
			return 0, fmt.Errorf("more than a hundred years: %q", text)
		}
		return time.Duration(days) * 24 * time.Hour, nil
	}
	d, err := time.ParseDuration(text)
	if err != nil {
		return 0, fmt.Errorf("not a duration: %q (like 90m, 36h or 7d)", text)
	}
	if d <= 0 {
		return 0, fmt.Errorf("not a positive duration: %q", text)
	}
	return d, nil
}

// EndOfDay is when a link that expires on date (YYYY-MM-DD) stops working: the midnight that ends that day in loc.
// Days are calendar days, so a day with a daylight saving change is 23 or 25 hours long.
func EndOfDay(date string, loc *time.Location) (time.Time, error) {
	day, err := time.ParseInLocation(DateLayout, strings.TrimSpace(date), loc)
	if err != nil {
		return time.Time{}, fmt.Errorf("not a date: %q (YYYY-MM-DD)", date)
	}
	return day.AddDate(0, 0, 1), nil
}

// Expiry is what a request to make a link says about when it stops working. At most one field is set:
//
//   - At: an instant, RFC 3339 ("2026-12-20T18:00:00-06:00");
//   - Date: a day, YYYY-MM-DD: the link works through the end of that day in the service's time zone;
//   - TTL: a time to live from now ("72h", "7d").
//
// None set means the service's default time to live, and a zero default means the link never expires.
type Expiry struct {
	At   string
	Date string
	TTL  string
}

// Resolve turns the request into an expiry time; the zero time means never. now is the service clock's time, and
// its location is the service's time zone: dates are read there and the result is in it. maxTTL, when positive,
// is the furthest ahead an expiry may be. An expiry that is not after now is refused.
func (e Expiry) Resolve(now time.Time, defaultTTL, maxTTL time.Duration) (time.Time, error) {
	given := 0
	for _, field := range []string{e.At, e.Date, e.TTL} {
		if strings.TrimSpace(field) != "" {
			given++
		}
	}
	if given > 1 {
		return time.Time{}, fmt.Errorf("%w: give one of expires_at, expires and ttl", ErrBadExpiry)
	}
	var at time.Time
	switch {
	case strings.TrimSpace(e.At) != "":
		parsed, err := time.Parse(time.RFC3339, strings.TrimSpace(e.At))
		if err != nil {
			return time.Time{}, fmt.Errorf("%w: expires_at is not an RFC 3339 time: %q", ErrBadExpiry, e.At)
		}
		at = parsed.In(now.Location())
	case strings.TrimSpace(e.Date) != "":
		day, err := EndOfDay(e.Date, now.Location())
		if err != nil {
			return time.Time{}, fmt.Errorf("%w: expires: %v", ErrBadExpiry, err)
		}
		at = day
	case strings.TrimSpace(e.TTL) != "":
		d, err := ParseDuration(e.TTL)
		if err != nil {
			return time.Time{}, fmt.Errorf("%w: ttl: %v", ErrBadExpiry, err)
		}
		at = now.Add(d)
	case defaultTTL > 0:
		at = now.Add(defaultTTL)
	default:
		return time.Time{}, nil
	}
	if !at.After(now) {
		return time.Time{}, fmt.Errorf("%w: %s is not in the future", ErrBadExpiry, at.Format(time.RFC3339))
	}
	if maxTTL > 0 && at.Sub(now) > maxTTL {
		return time.Time{}, fmt.Errorf("%w: %s is more than %s away", ErrBadExpiry, at.Format(time.RFC3339), maxTTL)
	}
	return at, nil
}
