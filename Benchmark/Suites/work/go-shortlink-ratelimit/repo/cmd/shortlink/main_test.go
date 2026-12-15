package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"example.com/shortlink/internal/version"
)

func TestVersion(t *testing.T) {
	var out, errs strings.Builder
	if status := run([]string{"-version"}, &out, &errs); status != 0 {
		t.Fatalf("status %d: %s", status, errs.String())
	}
	if out.String() != "shortlink "+version.Version+"\n" {
		t.Fatalf("out %q", out.String())
	}
}

func TestCheck(t *testing.T) {
	path := filepath.Join(t.TempDir(), "shortlink.conf")
	text := "[server]\ntimezone = America/Chicago\n[keys]\nweb = 0123456789abcdef\n"
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
	var out, errs strings.Builder
	if status := run([]string{"-config", path, "-check"}, &out, &errs); status != 0 {
		t.Fatalf("status %d: %s", status, errs.String())
	}
	if want := path + ": OK (1 API keys, time zone America/Chicago)\n"; out.String() != want {
		t.Fatalf("out %q, want %q", out.String(), want)
	}
}

func TestCheckABadConfig(t *testing.T) {
	path := filepath.Join(t.TempDir(), "shortlink.conf")
	if err := os.WriteFile(path, []byte("[server]\nport = 80\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	var out, errs strings.Builder
	if status := run([]string{"-config", path, "-check"}, &out, &errs); status != 2 {
		t.Fatalf("status %d", status)
	}
	if !strings.Contains(errs.String(), "shortlink.conf:2: unknown setting port in [server]") {
		t.Fatalf("stderr %q", errs.String())
	}
}

func TestUnknownFlag(t *testing.T) {
	var out, errs strings.Builder
	if status := run([]string{"-colour"}, &out, &errs); status != 2 {
		t.Fatalf("status %d", status)
	}
}
