package config

import (
	"strings"
	"testing"
)

func TestStripComment(t *testing.T) {
	cases := map[string]string{
		"; whole line":                 "",
		"   # indented":                "",
		"key = value ; note":           "key = value ",
		"key = value\t# note":          "key = value\t",
		"key = a;b#c":                  "key = a;b#c",
		`key = "a ; b" ; note`:         `key = "a ; b" `,
		"key = value":                  "key = value",
		`key = "unterminated ; quoted`: `key = "unterminated ; quoted`,
	}
	for line, want := range cases {
		if got := stripComment(line); got != want {
			t.Errorf("stripComment(%q) = %q, want %q", line, got, want)
		}
	}
}

func TestParseINIKeepsLinesAndOrder(t *testing.T) {
	text := "; head\n\n[server]\naddr = :80\n\n[ratelimit.web]\nrate = 1/s\nburst = 3\n"
	sections, err := parseINI(strings.NewReader(text), "x.conf")
	if err != nil {
		t.Fatal(err)
	}
	if len(sections) != 2 || sections[0].name != "server" || sections[0].line != 3 {
		t.Fatalf("sections %+v", sections)
	}
	web := sections[1]
	if web.name != "ratelimit.web" || web.line != 6 || len(web.entries) != 2 {
		t.Fatalf("second section %+v", web)
	}
	if e := web.entries[1]; e.key != "burst" || e.value != "3" || e.line != 8 {
		t.Fatalf("entry %+v", e)
	}
}

func TestUnquote(t *testing.T) {
	for in, want := range map[string]string{`"a b"`: "a b", `"`: `"`, `""`: "", `a"`: `a"`, "plain": "plain"} {
		if got := unquote(in); got != want {
			t.Errorf("unquote(%q) = %q, want %q", in, got, want)
		}
	}
}
