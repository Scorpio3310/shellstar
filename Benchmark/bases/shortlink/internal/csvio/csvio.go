// Package csvio writes links as CSV and reads them back, for shortlink export and shortlink import.
//
// The columns are Header's. A file to read needs a header row; its columns may come in any order, and only code
// and url are required, so a spreadsheet of codes and targets imports as it is.
package csvio

import (
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"
	"time"

	"example.com/shortlink/internal/links"
)

// Header is the columns Write writes, in order.
var Header = []string{"code", "url", "owner", "created_at", "expires_at", "clicks", "last_click_at", "disabled", "note"}

// Write writes a header row and a row per link. Times are RFC 3339 in loc; a time that is not set is empty.
func Write(w io.Writer, all []links.Link, loc *time.Location) error {
	out := csv.NewWriter(w)
	if err := out.Write(Header); err != nil {
		return err
	}
	for _, l := range all {
		row := []string{
			l.Code,
			l.URL,
			l.Owner,
			formatTime(l.CreatedAt, loc),
			formatTime(l.ExpiresAt, loc),
			strconv.FormatInt(l.Clicks, 10),
			formatTime(l.LastClick, loc),
			strconv.FormatBool(l.Disabled),
			l.Note,
		}
		if err := out.Write(row); err != nil {
			return err
		}
	}
	out.Flush()
	return out.Error()
}

func formatTime(t time.Time, loc *time.Location) string {
	if t.IsZero() {
		return ""
	}
	return t.In(loc).Format(time.RFC3339)
}

// Options are what Read needs to make links from rows.
type Options struct {
	// Owner is the owner of rows without one; when it is empty, a row without an owner is a problem.
	Owner string
	// Now is the creation time of rows without one.
	Now time.Time
	// MaxURLLength and SelfHost are as links.NormalizeURL takes them.
	MaxURLLength int
	SelfHost     string
}

// Problem is a row that Read could not take, by its line in the file.
type Problem struct {
	Line int
	Msg  string
}

func (p Problem) String() string { return fmt.Sprintf("line %d: %s", p.Line, p.Msg) }

// ErrNoHeader is returned for a file whose first row is not a header with code and url.
var ErrNoHeader = errors.New("the first row is not a header with code and url columns")

// Read reads rows into links. Rows it cannot take are problems, and the others are links: the caller decides
// whether a file with problems is taken at all. The error is for a file that cannot be read as CSV.
func Read(r io.Reader, opts Options) ([]links.Link, []Problem, error) {
	in := csv.NewReader(r)
	in.FieldsPerRecord = -1
	in.TrimLeadingSpace = true
	header, err := in.Read()
	if errors.Is(err, io.EOF) {
		return nil, nil, ErrNoHeader
	}
	if err != nil {
		return nil, nil, err
	}
	columns := map[string]int{}
	for i, name := range header {
		name = strings.ToLower(strings.TrimSpace(strings.TrimPrefix(name, "\ufeff")))
		if _, twice := columns[name]; twice {
			return nil, nil, fmt.Errorf("the column %s comes twice", name)
		}
		columns[name] = i
	}
	if _, ok := columns["code"]; !ok {
		return nil, nil, ErrNoHeader
	}
	if _, ok := columns["url"]; !ok {
		return nil, nil, ErrNoHeader
	}
	var (
		all      []links.Link
		problems []Problem
		seen     = map[string]int{}
	)
	for {
		row, err := in.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, nil, err
		}
		line, _ := in.FieldPos(0)
		if len(row) == 1 && strings.TrimSpace(row[0]) == "" {
			continue // a blank line
		}
		cell := func(name string) string {
			if i, ok := columns[name]; ok && i < len(row) {
				return strings.TrimSpace(row[i])
			}
			return ""
		}
		l, msg := readRow(cell, opts)
		if msg == "" {
			if first, twice := seen[l.Code]; twice {
				msg = fmt.Sprintf("the code %s is on line %d too", l.Code, first)
			}
		}
		if msg != "" {
			problems = append(problems, Problem{Line: line, Msg: msg})
			continue
		}
		seen[l.Code] = line
		all = append(all, l)
	}
	return all, problems, nil
}

// readRow makes a link of one row, or says what is wrong with it.
func readRow(cell func(string) string, opts Options) (links.Link, string) {
	l := links.Link{Code: cell("code"), Owner: cell("owner"), Note: cell("note"), CreatedAt: opts.Now}
	if err := links.CheckCode(l.Code); err != nil {
		return l, err.Error()
	}
	target, err := links.NormalizeURL(cell("url"), opts.MaxURLLength, opts.SelfHost)
	if err != nil {
		return l, err.Error()
	}
	l.URL = target
	if l.Owner == "" {
		l.Owner = opts.Owner
	}
	if l.Owner == "" {
		return l, "no owner, and none was given for the file"
	}
	for _, field := range []struct {
		name string
		into *time.Time
	}{{"created_at", &l.CreatedAt}, {"expires_at", &l.ExpiresAt}, {"last_click_at", &l.LastClick}} {
		text := cell(field.name)
		if text == "" {
			continue
		}
		t, err := time.Parse(time.RFC3339, text)
		if err != nil {
			return l, fmt.Sprintf("%s is not an RFC 3339 time: %q", field.name, text)
		}
		*field.into = t
	}
	if text := cell("clicks"); text != "" {
		n, err := strconv.ParseInt(text, 10, 64)
		if err != nil || n < 0 {
			return l, fmt.Sprintf("clicks is not a whole number: %q", text)
		}
		l.Clicks = n
	}
	if text := cell("disabled"); text != "" {
		disabled, err := strconv.ParseBool(text)
		if err != nil {
			return l, fmt.Sprintf("disabled is not true or false: %q", text)
		}
		l.Disabled = disabled
	}
	return l, ""
}
