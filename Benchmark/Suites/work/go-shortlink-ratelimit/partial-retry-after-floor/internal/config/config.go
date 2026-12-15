// Package config reads the service's settings from its config file. docs/config.md lists every setting.
//
// Every setting has a default, so an empty file is a valid one, except that a service without an API key can only
// redirect. An unknown section or setting is an error: a misspelt setting that is silently ignored is worse than
// one that stops the service from starting.
package config

import (
	"fmt"
	"io"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"

	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/ratelimit"
)

// Config is every setting.
type Config struct {
	Server  Server
	Store   Store
	Links   Links
	Sweeper Sweeper
	Log     Log
	// Keys are the API keys, in file order.
	Keys []Key
	// RateLimit is [ratelimit] and the [ratelimit.<key>] sections.
	RateLimit RateLimit
	// Source is the file the settings came from; empty for the defaults.
	Source string
}

// Server is the [server] section.
type Server struct {
	// Addr is where the service listens (addr, default ":8080").
	Addr string
	// BaseURL is what short URLs start with (base_url, default "http://localhost:8080"); no trailing slash.
	BaseURL string
	// Location is the service's time zone (timezone, an IANA name, default UTC): expiry dates are days there,
	// and times in responses and the log are written in it.
	Location *time.Location
	// ReadTimeout and WriteTimeout bound one request (read_timeout, write_timeout; defaults 5s and 10s).
	ReadTimeout  time.Duration
	WriteTimeout time.Duration
}

// Store is the [store] section.
type Store struct {
	// Path is the JSON file the links are kept in (path); empty keeps them in memory only.
	Path string
	// FlushInterval is how often clicks are written to the file (flush_interval, default 10s).
	FlushInterval time.Duration
}

// Links is the [links] section.
type Links struct {
	// CodeLength is the length of generated codes (code_length, 4-16, default 7).
	CodeLength int
	// MaxURLLength is the longest target accepted (max_url_length, default 2048).
	MaxURLLength int
	// DefaultTTL is the time to live of a link made without an expiry (default_ttl; default none, never).
	DefaultTTL time.Duration
	// MaxTTL is the furthest ahead an expiry may be (max_ttl; default none, no limit).
	MaxTTL time.Duration
}

// Sweeper is the [sweeper] section.
type Sweeper struct {
	// Interval is the time between passes (interval, default 1m); "off" turns the sweeper off.
	Interval time.Duration
	// Batch is the most links one pass removes (batch, default 500; 0 for no limit).
	Batch int
}

// Log is the [log] section.
type Log struct {
	// Level is the lowest level written (level: debug, info, warn or error; default info).
	Level logx.Level
}

// RateLimit is how often each API key may call the API: [ratelimit] for every key, and [ratelimit.<name>] for
// the key named. A key's section may set rate, burst or both; what it leaves out comes from [ratelimit], and a
// burst set in neither is the N of the key's rate.
type RateLimit struct {
	// Rate is [ratelimit] rate; the zero Rate is off, as without the section.
	Rate ratelimit.Rate
	// Burst is [ratelimit] burst; 0 when it is not set.
	Burst int
	// Keys are the [ratelimit.<name>] sections, by key name.
	Keys map[string]KeyRateLimit
}

// KeyRateLimit is one [ratelimit.<name>] section.
type KeyRateLimit struct {
	// Rate is the key's own rate, or nil to use [ratelimit]'s.
	Rate *ratelimit.Rate
	// Burst is the key's own burst, or 0.
	Burst int
	line  int
}

// Limits is each key's limit, by key name; keys whose rate is off are left out.
func (c *Config) Limits() map[string]ratelimit.Limit {
	limits := map[string]ratelimit.Limit{}
	for _, key := range c.Keys {
		rate, burst := c.RateLimit.Rate, c.RateLimit.Burst
		if own, ok := c.RateLimit.Keys[key.Name]; ok {
			if own.Rate != nil {
				rate = *own.Rate
			}
			if own.Burst > 0 {
				burst = own.Burst
			}
		}
		if rate.Off() {
			continue
		}
		if burst == 0 {
			burst = rate.N
		}
		limits[key.Name] = ratelimit.Limit{Rate: rate, Burst: burst}
	}
	return limits
}

// Key is one API key from [keys]: name = secret. The name is who owns the links the key makes.
type Key struct {
	Name   string
	Secret string
}

// MinSecretLength is the shortest secret an API key may have.
const MinSecretLength = 16

var keyNamePattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,31}$`)

// Default is the settings with no config file.
func Default() *Config {
	return &Config{
		Server: Server{
			Addr:         ":8080",
			BaseURL:      "http://localhost:8080",
			Location:     time.UTC,
			ReadTimeout:  5 * time.Second,
			WriteTimeout: 10 * time.Second,
		},
		Store:   Store{FlushInterval: 10 * time.Second},
		Links:   Links{CodeLength: 7, MaxURLLength: links.DefaultMaxURLLength},
		Sweeper: Sweeper{Interval: time.Minute, Batch: 500},
		Log:     Log{Level: logx.Info},
	}
}

// Load reads the config file at path.
func Load(path string) (*Config, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, &Error{Source: path, Msg: strings.TrimPrefix(err.Error(), "open "+path+": ")}
	}
	defer f.Close()
	return Parse(f, path)
}

// Parse reads a config file's text; source names it in errors ("shortlink.conf:12: ...").
func Parse(r io.Reader, source string) (*Config, error) {
	sections, err := parseINI(r, source)
	if err != nil {
		return nil, err
	}
	cfg := Default()
	cfg.Source = source
	for _, s := range sections {
		p := &parser{source: source, section: s}
		switch s.name {
		case "server":
			p.server(&cfg.Server)
		case "store":
			p.store(&cfg.Store)
		case "links":
			p.links(&cfg.Links)
		case "sweeper":
			p.sweeper(&cfg.Sweeper)
		case "log":
			p.log(&cfg.Log)
		case "keys":
			p.keys(cfg)
		case "ratelimit":
			p.rateLimit(&cfg.RateLimit)
		default:
			name, isKey := strings.CutPrefix(s.name, "ratelimit.")
			if !isKey {
				return nil, &Error{source, s.line, fmt.Sprintf("unknown section [%s]", s.name)}
			}
			p.keyRateLimit(&cfg.RateLimit, name)
		}
		if p.err != nil {
			return nil, p.err
		}
	}
	// A key's section may come before [keys], so the names are checked once every section is read.
	for name, own := range cfg.RateLimit.Keys {
		if _, ok := cfg.Key(name); !ok {
			return nil, &Error{source, own.line, fmt.Sprintf("[ratelimit.%s]: there is no key %s in [keys]", name, name)}
		}
	}
	return cfg, nil
}

// Key returns the API key named name.
func (c *Config) Key(name string) (Key, bool) {
	for _, k := range c.Keys {
		if k.Name == name {
			return k, true
		}
	}
	return Key{}, false
}

// SelfHost is the host of BaseURL: links to it are refused.
func (c *Config) SelfHost() string {
	u, err := url.Parse(c.Server.BaseURL)
	if err != nil {
		return ""
	}
	return u.Hostname()
}

// parser reads one section's entries into a struct, keeping the first error.
type parser struct {
	source  string
	section *section
	err     error
}

func (p *parser) fail(e entry, format string, args ...any) {
	if p.err == nil {
		p.err = &Error{p.source, e.line, fmt.Sprintf("%s: %s", e.key, fmt.Sprintf(format, args...))}
	}
}

func (p *parser) unknown(e entry) {
	if p.err == nil {
		p.err = &Error{p.source, e.line, fmt.Sprintf("unknown setting %s in [%s]", e.key, p.section.name)}
	}
}

func (p *parser) server(s *Server) {
	for _, e := range p.section.entries {
		switch e.key {
		case "addr":
			if e.value == "" {
				p.fail(e, "an address is required")
			}
			s.Addr = e.value
		case "base_url":
			u, err := url.Parse(e.value)
			if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.RawQuery != "" {
				p.fail(e, "not an http or https URL without a query: %q", e.value)
				continue
			}
			s.BaseURL = strings.TrimRight(e.value, "/")
		case "timezone":
			loc, err := time.LoadLocation(e.value)
			if err != nil || e.value == "" || strings.EqualFold(e.value, "local") {
				p.fail(e, "not a time zone name (like UTC or America/Chicago): %q", e.value)
				continue
			}
			s.Location = loc
		case "read_timeout":
			s.ReadTimeout = p.duration(e)
		case "write_timeout":
			s.WriteTimeout = p.duration(e)
		default:
			p.unknown(e)
		}
	}
}

func (p *parser) store(s *Store) {
	for _, e := range p.section.entries {
		switch e.key {
		case "path":
			s.Path = e.value
		case "flush_interval":
			s.FlushInterval = p.duration(e)
		default:
			p.unknown(e)
		}
	}
}

func (p *parser) links(l *Links) {
	for _, e := range p.section.entries {
		switch e.key {
		case "code_length":
			l.CodeLength = p.integer(e, 4, 16)
		case "max_url_length":
			l.MaxURLLength = p.integer(e, 64, 65536)
		case "default_ttl":
			l.DefaultTTL = p.optionalDuration(e)
		case "max_ttl":
			l.MaxTTL = p.optionalDuration(e)
		default:
			p.unknown(e)
		}
	}
	if p.err == nil && l.MaxTTL > 0 && l.DefaultTTL > l.MaxTTL {
		p.err = &Error{p.source, p.section.line, fmt.Sprintf("[links] default_ttl %s is longer than max_ttl %s",
			l.DefaultTTL, l.MaxTTL)}
	}
}

func (p *parser) sweeper(s *Sweeper) {
	for _, e := range p.section.entries {
		switch e.key {
		case "interval":
			s.Interval = p.optionalDuration(e)
		case "batch":
			s.Batch = p.integer(e, 0, 1000000)
		default:
			p.unknown(e)
		}
	}
}

func (p *parser) log(l *Log) {
	for _, e := range p.section.entries {
		switch e.key {
		case "level":
			level, err := logx.ParseLevel(e.value)
			if err != nil {
				p.fail(e, "%v", err)
			}
			l.Level = level
		default:
			p.unknown(e)
		}
	}
}

func (p *parser) keys(cfg *Config) {
	secrets := map[string]string{}
	for _, e := range p.section.entries {
		if !keyNamePattern.MatchString(e.key) {
			p.fail(e, "a key's name is 1 to 32 lower-case letters, digits, '-' and '_'")
			continue
		}
		if len(e.value) < MinSecretLength || strings.ContainsAny(e.value, " \t") {
			p.fail(e, "a secret is at least %d characters, without spaces", MinSecretLength)
			continue
		}
		if other, dup := secrets[e.value]; dup {
			p.fail(e, "the same secret as %s", other)
			continue
		}
		secrets[e.value] = e.key
		cfg.Keys = append(cfg.Keys, Key{Name: e.key, Secret: e.value})
	}
}

func (p *parser) rateLimit(r *RateLimit) {
	for _, e := range p.section.entries {
		switch e.key {
		case "rate":
			r.Rate = p.rate(e)
		case "burst":
			r.Burst = p.integer(e, 1, 1000000)
		default:
			p.unknown(e)
		}
	}
}

func (p *parser) keyRateLimit(r *RateLimit, name string) {
	own := KeyRateLimit{line: p.section.line}
	for _, e := range p.section.entries {
		switch e.key {
		case "rate":
			rate := p.rate(e)
			own.Rate = &rate
		case "burst":
			own.Burst = p.integer(e, 1, 1000000)
		default:
			p.unknown(e)
		}
	}
	if r.Keys == nil {
		r.Keys = map[string]KeyRateLimit{}
	}
	r.Keys[name] = own
}

func (p *parser) rate(e entry) ratelimit.Rate {
	rate, err := ratelimit.ParseRate(e.value)
	if err != nil {
		p.fail(e, "%v", err)
	}
	return rate
}

func (p *parser) integer(e entry, minimum, maximum int) int {
	n, err := strconv.Atoi(e.value)
	if err != nil {
		p.fail(e, "not a whole number: %q", e.value)
		return 0
	}
	if n < minimum || n > maximum {
		p.fail(e, "must be %d to %d, not %d", minimum, maximum, n)
	}
	return n
}

func (p *parser) duration(e entry) time.Duration {
	d, err := links.ParseDuration(e.value)
	if err != nil {
		p.fail(e, "%v", err)
	}
	return d
}

// optionalDuration is a duration, or "off", "none" or "0" for none.
func (p *parser) optionalDuration(e entry) time.Duration {
	switch strings.ToLower(e.value) {
	case "off", "none", "0", "":
		return 0
	}
	return p.duration(e)
}
