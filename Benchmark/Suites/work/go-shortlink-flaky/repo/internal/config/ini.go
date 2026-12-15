package config

import (
	"bufio"
	"fmt"
	"io"
	"regexp"
	"strings"
)

// The config file is INI: [section] lines, then key = value lines. Blank lines and lines that start with ; or #
// are comments, and so is the rest of a line after " ;" or " #". Keys and section names are lower case.

// Error is a problem in a config file, at a line (0 when it is about the file as a whole).
type Error struct {
	Source string
	Line   int
	Msg    string
}

func (e *Error) Error() string {
	if e.Line > 0 {
		return fmt.Sprintf("%s:%d: %s", e.Source, e.Line, e.Msg)
	}
	return fmt.Sprintf("%s: %s", e.Source, e.Msg)
}

type entry struct {
	key   string
	value string
	line  int
}

type section struct {
	name    string
	line    int
	entries []entry
}

var (
	sectionLine = regexp.MustCompile(`^\[([a-z0-9][a-z0-9_.-]*)\]$`)
	keyName     = regexp.MustCompile(`^[a-z0-9][a-z0-9_.-]*$`)
)

// parseINI reads the sections in file order. A key before any section, a section that appears twice, a key that
// appears twice in a section and a line that is neither a section nor key = value are errors.
func parseINI(r io.Reader, source string) ([]*section, error) {
	var sections []*section
	seen := map[string]int{}
	var current *section
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 1024*1024)
	number := 0
	for scanner.Scan() {
		number++
		line := strings.TrimSpace(stripComment(scanner.Text()))
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			m := sectionLine.FindStringSubmatch(line)
			if m == nil {
				return nil, &Error{source, number, fmt.Sprintf("not a section header: %s", line)}
			}
			if first, dup := seen[m[1]]; dup {
				return nil, &Error{source, number, fmt.Sprintf("section [%s] again (first on line %d)", m[1], first)}
			}
			seen[m[1]] = number
			current = &section{name: m[1], line: number}
			sections = append(sections, current)
			continue
		}
		key, value, found := strings.Cut(line, "=")
		if !found {
			return nil, &Error{source, number, fmt.Sprintf("not key = value: %s", line)}
		}
		key = strings.TrimSpace(key)
		value = unquote(strings.TrimSpace(value))
		if !keyName.MatchString(key) {
			return nil, &Error{source, number, fmt.Sprintf("not a setting name: %q", key)}
		}
		if current == nil {
			return nil, &Error{source, number, fmt.Sprintf("%s comes before any [section]", key)}
		}
		for _, e := range current.entries {
			if e.key == key {
				return nil, &Error{source, number, fmt.Sprintf("%s again in [%s] (first on line %d)", key, current.name, e.line)}
			}
		}
		current.entries = append(current.entries, entry{key, value, number})
	}
	if err := scanner.Err(); err != nil {
		return nil, &Error{source, 0, err.Error()}
	}
	return sections, nil
}

// stripComment drops a whole-line comment, or one that follows a value after a space.
func stripComment(line string) string {
	trimmed := strings.TrimSpace(line)
	if strings.HasPrefix(trimmed, ";") || strings.HasPrefix(trimmed, "#") {
		return ""
	}
	inQuotes := false
	for i, r := range line {
		switch {
		case r == '"':
			inQuotes = !inQuotes
		case (r == ';' || r == '#') && !inQuotes && i > 0 && (line[i-1] == ' ' || line[i-1] == '\t'):
			return line[:i]
		}
	}
	return line
}

// unquote takes the quotes off a value written "like this", so that it can hold ; and # and edge spaces.
func unquote(value string) string {
	if len(value) >= 2 && value[0] == '"' && value[len(value)-1] == '"' {
		return value[1 : len(value)-1]
	}
	return value
}
