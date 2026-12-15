package links

import (
	"bytes"
	"errors"
	"strings"
	"testing"
)

func TestGeneratedCodes(t *testing.T) {
	g := NewGenerator(7)
	seen := map[string]bool{}
	for i := 0; i < 200; i++ {
		code, err := g.Next()
		if err != nil {
			t.Fatal(err)
		}
		if len(code) != 7 {
			t.Fatalf("code %q is not 7 long", code)
		}
		for _, r := range code {
			if !strings.ContainsRune(Alphabet, r) {
				t.Fatalf("code %q has %q, outside the alphabet", code, r)
			}
		}
		if CheckCode(code) != nil {
			t.Fatalf("generated code %q fails CheckCode", code)
		}
		seen[code] = true
	}
	if len(seen) < 199 {
		t.Fatalf("only %d different codes in 200", len(seen))
	}
}

func TestGeneratorSkipsBiasedBytes(t *testing.T) {
	// 255 is above the largest multiple of the alphabet's size, so it is skipped; 0 and 1 map to "2" and "3".
	g := &Generator{Length: 3, Rand: bytes.NewReader([]byte{255, 0, 255, 1, 0, 255, 9, 9, 9, 9, 9, 9})}
	code, err := g.Next()
	if err != nil {
		t.Fatal(err)
	}
	if code != "232" {
		t.Fatalf("code %q, want 232", code)
	}
}

func TestGeneratorLengthAndSource(t *testing.T) {
	if _, err := NewGenerator(2).Next(); err == nil {
		t.Error("a 2-character code was made")
	}
	g := &Generator{Length: 5, Rand: bytes.NewReader(nil)}
	if _, err := g.Next(); err == nil {
		t.Error("no error when the randomness runs out")
	}
}

func TestCheckCode(t *testing.T) {
	good := []string{"abc", "Spring-Sale_2026", "x9z", strings.Repeat("a", 32)}
	for _, code := range good {
		if err := CheckCode(code); err != nil {
			t.Errorf("CheckCode(%q) = %v", code, err)
		}
	}
	bad := []string{"", "ab", strings.Repeat("a", 33), "-abc", "_abc", "a b", "a/b", "ünï", "API", "healthz"}
	for _, code := range bad {
		err := CheckCode(code)
		if err == nil {
			t.Errorf("CheckCode(%q) accepted it", code)
		} else if !errors.Is(err, ErrBadCode) {
			t.Errorf("CheckCode(%q) = %v, not an ErrBadCode", code, err)
		}
	}
}
