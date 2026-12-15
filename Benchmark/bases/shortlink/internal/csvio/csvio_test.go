package csvio

import (
	"bytes"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

var chicago, _ = time.LoadLocation("America/Chicago")

var created = time.Date(2026, 3, 14, 15, 0, 0, 0, time.UTC)

func TestWriteThenRead(t *testing.T) {
	all := []links.Link{
		{Code: "spring", URL: "https://example.com/spring", Owner: "marketing", CreatedAt: created,
			ExpiresAt: created.Add(72 * time.Hour), Clicks: 12, LastClick: created.Add(time.Hour), Note: "posters, \"A3\""},
		{Code: "docs", URL: "https://example.com/docs?a=1,2", Owner: "support", CreatedAt: created, Disabled: true},
	}
	var out bytes.Buffer
	if err := Write(&out, all, chicago); err != nil {
		t.Fatal(err)
	}
	want := "code,url,owner,created_at,expires_at,clicks,last_click_at,disabled,note\n" +
		"spring,https://example.com/spring,marketing,2026-03-14T10:00:00-05:00,2026-03-17T10:00:00-05:00,12,2026-03-14T11:00:00-05:00,false,\"posters, \"\"A3\"\"\"\n" +
		"docs,\"https://example.com/docs?a=1,2\",support,2026-03-14T10:00:00-05:00,,0,,true,\n"
	if out.String() != want {
		t.Fatalf("Write:\n%s\nwant:\n%s", out.String(), want)
	}
	back, problems, err := Read(&out, Options{})
	if err != nil || len(problems) != 0 {
		t.Fatalf("Read: %v %v", problems, err)
	}
	if len(back) != 2 {
		t.Fatalf("read %d links", len(back))
	}
	for i := range all {
		if !sameLink(back[i], all[i]) {
			t.Errorf("link %d: read %+v, wrote %+v", i, back[i], all[i])
		}
	}
}

func sameLink(a, b links.Link) bool {
	return a.Code == b.Code && a.URL == b.URL && a.Owner == b.Owner && a.CreatedAt.Equal(b.CreatedAt) &&
		a.ExpiresAt.Equal(b.ExpiresAt) && a.Clicks == b.Clicks && a.LastClick.Equal(b.LastClick) &&
		a.Disabled == b.Disabled && a.Note == b.Note
}

func TestReadTakesAnyColumnOrder(t *testing.T) {
	text := "\ufeffURL, Code\nhttps://example.com/a,a-1\n\nhttp://Example.com,b-2\n"
	now := time.Date(2026, 3, 14, 10, 0, 0, 0, time.UTC)
	got, problems, err := Read(strings.NewReader(text), Options{Owner: "importer", Now: now})
	if err != nil || len(problems) != 0 {
		t.Fatalf("%v %v", problems, err)
	}
	want := []links.Link{
		{Code: "a-1", URL: "https://example.com/a", Owner: "importer", CreatedAt: now},
		{Code: "b-2", URL: "http://example.com/", Owner: "importer", CreatedAt: now},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %+v", got)
	}
}

func TestReadReportsEachBadRow(t *testing.T) {
	text := strings.Join([]string{
		"code,url,owner,expires_at,clicks,disabled",
		"good,https://example.com/,web,,,",
		"x,https://example.com/,web,,,",
		"nourl,,web,,,",
		"noowner,https://example.com/,,,,",
		"when,https://example.com/,web,tomorrow,,",
		"many,https://example.com/,web,,-3,",
		"maybe,https://example.com/,web,,,perhaps",
		"good,https://example.com/again,web,,,",
		"self,https://sho.rt/abc,web,,,",
	}, "\n")
	got, problems, err := Read(strings.NewReader(text), Options{SelfHost: "sho.rt"})
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || got[0].Code != "good" {
		t.Fatalf("links %+v", got)
	}
	want := []string{
		"line 3: invalid code",
		"line 4: invalid url",
		"line 5: no owner",
		"line 6: expires_at is not an RFC 3339 time",
		"line 7: clicks is not a whole number",
		"line 8: disabled is not true or false",
		"line 9: the code good is on line 2 too",
		"line 10: invalid url",
	}
	if len(problems) != len(want) {
		t.Fatalf("problems %v", problems)
	}
	for i, p := range problems {
		if !strings.HasPrefix(p.String(), want[i]) {
			t.Errorf("problem %d: %q, want it to start %q", i, p, want[i])
		}
	}
}

func TestReadNeedsAHeader(t *testing.T) {
	for _, text := range []string{"", "spring,https://example.com/\n", "code,target\n"} {
		if _, _, err := Read(strings.NewReader(text), Options{}); !errors.Is(err, ErrNoHeader) {
			t.Errorf("%q: %v", text, err)
		}
	}
	if _, _, err := Read(strings.NewReader("code,url,code\n"), Options{}); err == nil {
		t.Error("a column twice was taken")
	}
	if _, _, err := Read(strings.NewReader("code,url\n\"unterminated,x\n"), Options{}); err == nil {
		t.Error("broken CSV was taken")
	}
}
