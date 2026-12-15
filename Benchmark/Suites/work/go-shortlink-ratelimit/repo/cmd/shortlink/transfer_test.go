package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// setup writes a config with a data file in a scratch folder, and returns the config's path and the folder.
func setup(t *testing.T) (string, string) {
	t.Helper()
	dir := t.TempDir()
	conf := filepath.Join(dir, "shortlink.conf")
	text := "[server]\nbase_url = https://sho.rt\ntimezone = America/Chicago\n[store]\npath = " +
		filepath.Join(dir, "links.json") + "\n[keys]\nmarketing = mk_0123456789abcdef\n"
	if err := os.WriteFile(conf, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
	return conf, dir
}

func runCommand(t *testing.T, args ...string) (int, string, string) {
	t.Helper()
	var out, errs strings.Builder
	status := run(args, &out, &errs)
	return status, out.String(), errs.String()
}

func TestImportThenExport(t *testing.T) {
	conf, dir := setup(t)
	csvPath := filepath.Join(dir, "in.csv")
	csv := "code,url,expires_at\nspring,https://example.com/spring,2026-04-01T00:00:00-05:00\ndocs,https://example.com/docs,\n"
	if err := os.WriteFile(csvPath, []byte(csv), 0o600); err != nil {
		t.Fatal(err)
	}
	if status, out, errs := runCommand(t, "-config", conf, "import", "-owner", "marketing", "-dry-run", csvPath); status != 0 || out != "2 links would be imported\n" {
		t.Fatalf("dry run: %d %q %q", status, out, errs)
	}
	if _, err := os.Stat(filepath.Join(dir, "links.json")); err == nil {
		t.Fatal("the dry run wrote the data file")
	}
	if status, out, errs := runCommand(t, "-config", conf, "import", "-owner", "marketing", csvPath); status != 0 || out != "2 links imported\n" {
		t.Fatalf("import: %d %q %q", status, out, errs)
	}
	status, out, errs := runCommand(t, "-config", conf, "export")
	if status != 0 {
		t.Fatalf("export: %d %q", status, errs)
	}
	lines := strings.Split(strings.TrimSpace(out), "\n")
	if len(lines) != 3 || !strings.HasPrefix(lines[1], "docs,https://example.com/docs,marketing,") ||
		!strings.HasPrefix(lines[2], "spring,https://example.com/spring,marketing,") ||
		!strings.Contains(lines[2], ",2026-04-01T00:00:00-05:00,0,,false,") {
		t.Fatalf("export:\n%s", out)
	}
	if status, _, errs := runCommand(t, "-config", conf, "import", "-owner", "marketing", csvPath); status != 1 ||
		!strings.Contains(errs, "the code spring is taken") {
		t.Fatalf("importing again: %d %q", status, errs)
	}
}

func TestImportRefusesAFileWithBadRows(t *testing.T) {
	conf, dir := setup(t)
	csvPath := filepath.Join(dir, "in.csv")
	if err := os.WriteFile(csvPath, []byte("code,url\nok-1,https://example.com/\nx,https://example.com/\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	status, _, errs := runCommand(t, "-config", conf, "import", "-owner", "marketing", csvPath)
	if status != 1 || !strings.Contains(errs, "in.csv:3: invalid code") || !strings.Contains(errs, "nothing imported: 1 problems") {
		t.Fatalf("%d %q", status, errs)
	}
	if _, err := os.Stat(filepath.Join(dir, "links.json")); err == nil {
		t.Fatal("a refused import wrote the data file")
	}
}

func TestImportNeedsAKnownOwnerAndAFile(t *testing.T) {
	conf, _ := setup(t)
	if status, _, errs := runCommand(t, "-config", conf, "import", "-owner", "ghost", "x.csv"); status != 2 || !strings.Contains(errs, "not a key") {
		t.Fatalf("unknown owner: %d %q", status, errs)
	}
	if status, _, _ := runCommand(t, "-config", conf, "import"); status != 2 {
		t.Fatalf("no file: %d", status)
	}
	if status, _, errs := runCommand(t, "-config", conf, "rename"); status != 2 || !strings.Contains(errs, "unknown command") {
		t.Fatalf("unknown command: %d %q", status, errs)
	}
}

func TestExportWithoutADataFile(t *testing.T) {
	dir := t.TempDir()
	conf := filepath.Join(dir, "shortlink.conf")
	if err := os.WriteFile(conf, []byte("[log]\nlevel = warn\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if status, _, errs := runCommand(t, "-config", conf, "export"); status != 1 || !strings.Contains(errs, "no [store] path") {
		t.Fatalf("%d %q", status, errs)
	}
}
