package links

import (
	"errors"
	"strings"
	"testing"
)

func TestNormalizeURL(t *testing.T) {
	cases := map[string]string{
		"https://Example.COM":                     "https://example.com/",
		"  https://example.com/a?b=c#d  ":         "https://example.com/a?b=c#d",
		"HTTP://example.com:80/x":                 "http://example.com/x",
		"https://example.com:443/":                "https://example.com/",
		"https://example.com:8443/x":              "https://example.com:8443/x",
		"http://[2001:DB8::1]/":                   "http://[2001:db8::1]/",
		"http://[2001:db8::1]:8080/":              "http://[2001:db8::1]:8080/",
		"https://example.com/Path/With%20Space":   "https://example.com/Path/With%20Space",
		"https://shop.example.com/sale?utm=email": "https://shop.example.com/sale?utm=email",
	}
	for raw, want := range cases {
		got, err := NormalizeURL(raw, 0, "")
		if err != nil {
			t.Errorf("NormalizeURL(%q): %v", raw, err)
			continue
		}
		if got != want {
			t.Errorf("NormalizeURL(%q) = %q, want %q", raw, got, want)
		}
	}
}

func TestNormalizeURLRefuses(t *testing.T) {
	cases := map[string]string{
		"":                                  "required",
		"   ":                               "required",
		"example.com/x":                     "only http and https",
		"ftp://example.com/file":            "only http and https",
		"javascript:alert(1)":               "only http and https",
		"https://user:secret@example.com/":  "user name or password",
		"https:///path-only":                "no host",
		"https://sho.rt/abc":                "own links",
		"https://example.com/" + long(3000): "longer than 2048",
		"http://example.com/%zz":            "invalid url",
	}
	for raw, want := range cases {
		_, err := NormalizeURL(raw, 0, "sho.rt")
		if err == nil {
			t.Errorf("NormalizeURL(%q) accepted it", raw)
			continue
		}
		if !errors.Is(err, ErrBadURL) {
			t.Errorf("NormalizeURL(%q) = %v, not an ErrBadURL", raw, err)
		}
		if !strings.Contains(err.Error(), want) {
			t.Errorf("NormalizeURL(%q) = %q, want it to say %q", raw, err, want)
		}
	}
}

func TestNormalizeURLMaxLength(t *testing.T) {
	raw := "https://example.com/" + long(30)
	if _, err := NormalizeURL(raw, 40, ""); err == nil {
		t.Error("a 50-character url passed a 40-character limit")
	}
	if _, err := NormalizeURL(raw, 60, ""); err != nil {
		t.Errorf("a 50-character url failed a 60-character limit: %v", err)
	}
}

func long(n int) string { return strings.Repeat("a", n) }
