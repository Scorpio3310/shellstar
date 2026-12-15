package config

import (
	"fmt"
	"regexp"
	"strconv"
	"time"
)

// Throttle is one API key's rate limit: a request every Every, up to Burst at once.
type Throttle struct {
	Every time.Duration
	Burst int
}

// limitSection is what one [ratelimit] or [ratelimit.<name>] section says; zero fields are not set.
type limitSection struct {
	line    int
	rateSet bool
	off     bool
	n       int
	per     time.Duration
	burst   int
}

var ratePattern = regexp.MustCompile(`^([0-9]+)/([smh])$`)

func (p *parser) limitSection() *limitSection {
	l := &limitSection{line: p.section.line}
	for _, e := range p.section.entries {
		switch e.key {
		case "rate":
			l.rateSet = true
			if e.value == "off" {
				l.off = true
				continue
			}
			m := ratePattern.FindStringSubmatch(e.value)
			if m == nil {
				p.fail(e, "%q is not N/s, N/m, N/h or off", e.value)
				continue
			}
			n, err := strconv.Atoi(m[1])
			if err != nil || n < 1 {
				p.fail(e, "%q: N is a whole number of at least 1", e.value)
				continue
			}
			l.n = n
			l.per = map[string]time.Duration{"s": time.Second, "m": time.Minute, "h": time.Hour}[m[2]]
		case "burst":
			l.burst = p.integer(e, 1, 1<<20)
		default:
			p.unknown(e)
		}
	}
	return l
}

// throttles works out each key's limit from the sections: a key's own, then [ratelimit]'s, and a burst set
// in neither is the N of the rate. Keys whose rate is off are left out.
func throttles(source string, keys []Key, base *limitSection, own map[string]*limitSection) (map[string]Throttle, error) {
	known := map[string]bool{}
	for _, k := range keys {
		known[k.Name] = true
	}
	for name, section := range own {
		if !known[name] {
			return nil, &Error{source, section.line, fmt.Sprintf("[ratelimit.%s] is for a key that [keys] does not have", name)}
		}
	}
	result := map[string]Throttle{}
	for _, k := range keys {
		chosen := *base
		if mine := own[k.Name]; mine != nil {
			if mine.rateSet {
				chosen.off, chosen.n, chosen.per = mine.off, mine.n, mine.per
			}
			if mine.burst > 0 {
				chosen.burst = mine.burst
			}
		}
		if chosen.off || chosen.n == 0 {
			continue
		}
		burst := chosen.burst
		if burst == 0 {
			burst = chosen.n
		}
		result[k.Name] = Throttle{Every: chosen.per / time.Duration(chosen.n), Burst: burst}
	}
	return result, nil
}
