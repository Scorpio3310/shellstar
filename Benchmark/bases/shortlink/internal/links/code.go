package links

import (
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"strings"
)

// Alphabet is what generated codes are made of: letters and digits without the ones people mix up (0 and O,
// 1, l and I).
const Alphabet = "23456789abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ"

// Bounds of a code's length, generated or chosen.
const (
	MinCodeLength = 3
	MaxCodeLength = 32
)

// Reserved are codes that would shadow the service's own paths.
var Reserved = []string{"api", "healthz", "admin", "static", "login", "logout"}

// ErrBadCode is wrapped by every reason a chosen code is refused.
var ErrBadCode = errors.New("invalid code")

// Generator makes random codes of one length from Alphabet.
type Generator struct {
	Length int
	// Rand is the source of randomness; nil means crypto/rand.
	Rand io.Reader
}

// NewGenerator makes codes of length characters from crypto/rand.
func NewGenerator(length int) *Generator {
	return &Generator{Length: length}
}

// Next is a new random code. It draws bytes until each falls inside the largest multiple of the alphabet's
// size, so every character is equally likely.
func (g *Generator) Next() (string, error) {
	length := g.Length
	if length < MinCodeLength || length > MaxCodeLength {
		return "", fmt.Errorf("links: code length %d is outside %d-%d", length, MinCodeLength, MaxCodeLength)
	}
	source := g.Rand
	if source == nil {
		source = rand.Reader
	}
	limit := 256 - 256%len(Alphabet)
	code := make([]byte, 0, length)
	buffer := make([]byte, length*2)
	for len(code) < length {
		if _, err := io.ReadFull(source, buffer); err != nil {
			return "", fmt.Errorf("links: no randomness: %w", err)
		}
		for _, b := range buffer {
			if int(b) >= limit {
				continue
			}
			code = append(code, Alphabet[int(b)%len(Alphabet)])
			if len(code) == length {
				break
			}
		}
	}
	return string(code), nil
}

// CheckCode says why a code someone chose cannot be used, or nil. A chosen code is 3 to 32 letters, digits,
// hyphens and underscores, starts with a letter or digit, and is not one of the Reserved words in any case.
func CheckCode(code string) error {
	if len(code) < MinCodeLength || len(code) > MaxCodeLength {
		return fmt.Errorf("%w: %q must be %d to %d characters", ErrBadCode, code, MinCodeLength, MaxCodeLength)
	}
	for i, r := range code {
		letterOrDigit := (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9')
		if i == 0 && !letterOrDigit {
			return fmt.Errorf("%w: %q must start with a letter or digit", ErrBadCode, code)
		}
		if !letterOrDigit && r != '-' && r != '_' {
			return fmt.Errorf("%w: %q may hold only letters, digits, '-' and '_'", ErrBadCode, code)
		}
	}
	for _, word := range Reserved {
		if strings.EqualFold(code, word) {
			return fmt.Errorf("%w: %q is reserved", ErrBadCode, code)
		}
	}
	return nil
}
