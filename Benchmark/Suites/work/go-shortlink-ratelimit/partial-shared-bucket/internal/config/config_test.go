package config

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/ratelimit"
)

const full = `
; shortlink.conf
[server]
addr = 127.0.0.1:9000
base_url = https://sho.rt/
timezone = America/Chicago
read_timeout = 3s
write_timeout = 1m

[store]
path = data/links.json   ; kept across restarts
flush_interval = 30s

[links]
code_length = 8
max_url_length = 4096
default_ttl = 30d
max_ttl = 365d

[sweeper]
interval = 5m
batch = 100

[log]
level = debug

[keys]
marketing = mk_0123456789abcdef
support   = "sp_0123456789abcdef"
`

func TestParseEverySetting(t *testing.T) {
	cfg, err := Parse(strings.NewReader(full), "shortlink.conf")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Server.Addr != "127.0.0.1:9000" || cfg.Server.BaseURL != "https://sho.rt" {
		t.Errorf("server: %+v", cfg.Server)
	}
	if cfg.Server.Location.String() != "America/Chicago" {
		t.Errorf("timezone: %v", cfg.Server.Location)
	}
	if cfg.Server.ReadTimeout != 3*time.Second || cfg.Server.WriteTimeout != time.Minute {
		t.Errorf("timeouts: %v %v", cfg.Server.ReadTimeout, cfg.Server.WriteTimeout)
	}
	if cfg.Store.Path != "data/links.json" || cfg.Store.FlushInterval != 30*time.Second {
		t.Errorf("store: %+v", cfg.Store)
	}
	if cfg.Links.CodeLength != 8 || cfg.Links.MaxURLLength != 4096 || cfg.Links.DefaultTTL != 30*24*time.Hour ||
		cfg.Links.MaxTTL != 365*24*time.Hour {
		t.Errorf("links: %+v", cfg.Links)
	}
	if cfg.Sweeper.Interval != 5*time.Minute || cfg.Sweeper.Batch != 100 {
		t.Errorf("sweeper: %+v", cfg.Sweeper)
	}
	if cfg.Log.Level != logx.Debug {
		t.Errorf("log: %+v", cfg.Log)
	}
	if len(cfg.Keys) != 2 || cfg.Keys[1] != (Key{"support", "sp_0123456789abcdef"}) {
		t.Errorf("keys: %+v", cfg.Keys)
	}
	if k, ok := cfg.Key("marketing"); !ok || k.Secret != "mk_0123456789abcdef" {
		t.Errorf("Key(marketing) = %+v, %v", k, ok)
	}
	if cfg.SelfHost() != "sho.rt" {
		t.Errorf("SelfHost = %q", cfg.SelfHost())
	}
}

func TestDefaults(t *testing.T) {
	cfg, err := Parse(strings.NewReader("# nothing set\n"), "empty.conf")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Server.Location != time.UTC || cfg.Links.CodeLength != 7 || cfg.Sweeper.Interval != time.Minute ||
		cfg.Sweeper.Batch != 500 || cfg.Links.DefaultTTL != 0 || len(cfg.Keys) != 0 || cfg.Source != "empty.conf" {
		t.Fatalf("defaults: %+v", cfg)
	}
	if Default().Source != "" {
		t.Fatal("Default has a source")
	}
}

func TestOffMeansNone(t *testing.T) {
	cfg, err := Parse(strings.NewReader("[sweeper]\ninterval = off\n[links]\ndefault_ttl = none\n"), "x.conf")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Sweeper.Interval != 0 || cfg.Links.DefaultTTL != 0 {
		t.Fatalf("off: %+v %+v", cfg.Sweeper, cfg.Links)
	}
}

func TestErrorsNameTheLine(t *testing.T) {
	cases := []struct{ text, want string }{
		{"[server]\nport = 80\n", "x.conf:2: unknown setting port in [server]"},
		{"\n[serve]\n", "x.conf:2: unknown section [serve]"},
		{"addr = :80\n", "x.conf:1: addr comes before any [section]"},
		{"[server]\naddr\n", "x.conf:2: not key = value: addr"},
		{"[server]\n[server]\n", "x.conf:2: section [server] again (first on line 1)"},
		{"[links]\ncode_length = 3\n", "x.conf:2: code_length: must be 4 to 16, not 3"},
		{"[links]\ncode_length = seven\n", "x.conf:2: code_length: not a whole number"},
		{"[server]\ntimezone = Mars/Olympus\n", "x.conf:2: timezone: not a time zone name"},
		{"[server]\nbase_url = sho.rt\n", "x.conf:2: base_url: not an http or https URL"},
		{"[sweeper]\ninterval = often\n", "x.conf:2: interval: not a duration"},
		{"[log]\nlevel = loud\n", "x.conf:2: level: not a log level"},
		{"[keys]\nweb = short\n", "x.conf:2: web: a secret is at least 16 characters"},
		{"[keys]\nWeb = 0123456789abcdef\n", "x.conf:2: not a setting name"},
		{"[keys]\na = 0123456789abcdef\nb = 0123456789abcdef\n", "x.conf:3: b: the same secret as a"},
		{"[keys]\na = 0123456789abcdef\na = 0123456789abcdeg\n", "x.conf:3: a again in [keys] (first on line 2)"},
		{"[links]\ndefault_ttl = 2d\nmax_ttl = 1d\n", "x.conf:1: [links] default_ttl 48h0m0s is longer than max_ttl 24h0m0s"},
		{"[ratelimit]\nrate = 120 a minute\n", "x.conf:2: rate: not a rate"},
		{"[ratelimit]\nrate = 0/s\n", "x.conf:2: rate: a rate is at least 1 request"},
		{"[ratelimit]\nburst = 0\n", "x.conf:2: burst: must be 1 to 1000000, not 0"},
		{"[ratelimit]\nwindow = 1m\n", "x.conf:2: unknown setting window in [ratelimit]"},
		{"[keys]\nweb = 0123456789abcdef\n[ratelimit.wbe]\nrate = 1/s\n", "x.conf:3: [ratelimit.wbe]: there is no key wbe in [keys]"},
	}
	for _, c := range cases {
		text, want := c.text, c.want
		_, err := Parse(strings.NewReader(text), "x.conf")
		if err == nil {
			t.Errorf("%q: no error, want %q", text, want)
			continue
		}
		var configErr *Error
		if !errors.As(err, &configErr) {
			t.Errorf("%q: %T is not a *config.Error", text, err)
		}
		if !strings.HasPrefix(err.Error(), want) {
			t.Errorf("%q: %q, want it to start %q", text, err, want)
		}
	}
}

func TestComments(t *testing.T) {
	text := "# a comment\n[server]\n  ; another\naddr = :9000 ; trailing\nbase_url = \"https://sho.rt\" # quoted\n"
	cfg, err := Parse(strings.NewReader(text), "x.conf")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Server.Addr != ":9000" || cfg.Server.BaseURL != "https://sho.rt" {
		t.Fatalf("server: %+v", cfg.Server)
	}
	keep, err := Parse(strings.NewReader("[keys]\nweb = abc;def#0123456789\n"), "x.conf")
	if err != nil || keep.Keys[0].Secret != "abc;def#0123456789" {
		t.Fatalf("a ; or # inside a value: %+v, %v", keep, err)
	}
}

func TestLoad(t *testing.T) {
	path := filepath.Join(t.TempDir(), "shortlink.conf")
	if err := os.WriteFile(path, []byte("[server]\naddr = :7000\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := Load(path)
	if err != nil || cfg.Server.Addr != ":7000" || cfg.Source != path {
		t.Fatalf("Load = %+v, %v", cfg, err)
	}
	if _, err := Load(path + ".missing"); err == nil || !strings.Contains(err.Error(), "no such file") {
		t.Fatalf("a missing file: %v", err)
	}
}

func TestTheExampleIsTheDefaults(t *testing.T) {
	cfg, err := Load(filepath.Join("..", "..", "shortlink.conf.example"))
	if err != nil {
		t.Fatal(err)
	}
	want := Default()
	want.Source = cfg.Source
	if cfg.Server != want.Server || cfg.Store != want.Store || cfg.Links != want.Links || cfg.Sweeper != want.Sweeper ||
		cfg.Log != want.Log || len(cfg.Keys) != 0 {
		t.Fatalf("the example sets\n%+v\nnot the defaults\n%+v", cfg, want)
	}
}

func TestRateLimits(t *testing.T) {
	text := `
[ratelimit.web]
burst = 50

[ratelimit]
rate = 120/m

[keys]
web = 0123456789abcdef
app = 0123456789abcdeg
ops = 0123456789abcdeh
batch = 0123456789abcdei

[ratelimit.ops]
rate = off

[ratelimit.batch]
rate = 10/h
`
	cfg, err := Parse(strings.NewReader(text), "x.conf")
	if err != nil {
		t.Fatal(err)
	}
	perMinute := ratelimit.Rate{N: 120, Per: time.Minute}
	want := map[string]ratelimit.Limit{
		"web":   {Rate: perMinute, Burst: 50},
		"app":   {Rate: perMinute, Burst: 120},
		"batch": {Rate: ratelimit.Rate{N: 10, Per: time.Hour}, Burst: 10},
	}
	got := cfg.Limits()
	if len(got) != len(want) {
		t.Fatalf("Limits = %v, want %v", got, want)
	}
	for name, limit := range want {
		if got[name] != limit {
			t.Errorf("%s: %v, want %v", name, got[name], limit)
		}
	}
	if len(Default().Limits()) != 0 {
		t.Fatal("limits without [ratelimit]")
	}
}
