package store

import (
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"example.com/shortlink/internal/links"
)

var noon = time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)

func link(code, owner string, created time.Time) links.Link {
	return links.Link{Code: code, URL: "https://example.com/" + code, Owner: owner, CreatedAt: created}
}

func TestCreateAndGet(t *testing.T) {
	m := NewMemory()
	if err := m.Create(link("abc", "web", noon)); err != nil {
		t.Fatal(err)
	}
	if err := m.Create(link("abc", "other", noon)); !errors.Is(err, ErrExists) {
		t.Fatalf("a second abc: %v, want ErrExists", err)
	}
	got, err := m.Get("abc")
	if err != nil || got.Owner != "web" {
		t.Fatalf("Get = %+v, %v", got, err)
	}
	if _, err := m.Get("ABC"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("codes are case-sensitive: Get(ABC) = %v", err)
	}
	if m.Len() != 1 {
		t.Fatalf("Len = %d", m.Len())
	}
}

func TestLinksAreCopies(t *testing.T) {
	m := NewMemory()
	l := link("abc", "web", noon)
	_ = m.Create(l)
	l.URL = "https://changed.example/"
	got, _ := m.Get("abc")
	got.Clicks = 99
	again, _ := m.Get("abc")
	if again.URL != "https://example.com/abc" || again.Clicks != 0 {
		t.Fatalf("the store's link changed from outside: %+v", again)
	}
}

func TestUpdate(t *testing.T) {
	m := NewMemory()
	_ = m.Create(link("abc", "web", noon))
	updated, err := m.Update("abc", func(l *links.Link) error {
		l.Note = "spring sale"
		l.Code = "sneaky"
		return nil
	})
	if err != nil || updated.Note != "spring sale" || updated.Code != "abc" {
		t.Fatalf("Update = %+v, %v", updated, err)
	}
	refused := errors.New("no")
	if _, err := m.Update("abc", func(l *links.Link) error { l.Note = "lost"; return refused }); err != refused {
		t.Fatalf("a refused change: %v", err)
	}
	if got, _ := m.Get("abc"); got.Note != "spring sale" {
		t.Fatalf("a refused change was kept: %q", got.Note)
	}
	if _, err := m.Update("nope", func(*links.Link) error { return nil }); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Update(nope) = %v", err)
	}
}

func TestDeleteAndClick(t *testing.T) {
	m := NewMemory()
	_ = m.Create(link("abc", "web", noon))
	first, _ := m.Click("abc", noon.Add(time.Minute))
	second, _ := m.Click("abc", noon) // a late report of an earlier visit
	if first.Clicks != 1 || second.Clicks != 2 || !second.LastClick.Equal(noon.Add(time.Minute)) {
		t.Fatalf("clicks: %+v then %+v", first, second)
	}
	if err := m.Delete("abc"); err != nil {
		t.Fatal(err)
	}
	if err := m.Delete("abc"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("a second Delete: %v", err)
	}
	if _, err := m.Click("abc", noon); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Click after Delete: %v", err)
	}
}

func TestListIsNewestFirstAndPaged(t *testing.T) {
	m := NewMemory()
	for i := 0; i < 5; i++ {
		_ = m.Create(link(fmt.Sprintf("web%d", i), "web", noon.Add(time.Duration(i)*time.Minute)))
	}
	_ = m.Create(link("theirs", "other", noon.Add(time.Hour)))
	all, total := m.List("web", Page{})
	if total != 5 || codes(all) != "web4 web3 web2 web1 web0" {
		t.Fatalf("List = %s (%d)", codes(all), total)
	}
	page, total := m.List("web", Page{Limit: 2, Offset: 2})
	if total != 5 || codes(page) != "web2 web1" {
		t.Fatalf("page = %s (%d)", codes(page), total)
	}
	past, _ := m.List("web", Page{Offset: 9})
	if past == nil || len(past) != 0 {
		t.Fatalf("a page past the end: %#v", past)
	}
}

func TestExpiredInRemovalOrder(t *testing.T) {
	m := NewMemory()
	expiring := func(code string, created, expires time.Time) {
		l := link(code, "web", created)
		l.ExpiresAt = expires
		_ = m.Create(l)
	}
	expiring("late", noon.Add(-time.Hour), noon.Add(-time.Minute))
	expiring("early", noon.Add(-time.Hour), noon.Add(-2*time.Hour))
	expiring("now", noon.Add(-time.Hour), noon)
	expiring("later", noon.Add(-time.Hour), noon.Add(time.Nanosecond))
	_ = m.Create(link("never", "web", noon.Add(-time.Hour)))
	if got := codes(m.Expired(noon, 0)); got != "early late now" {
		t.Fatalf("Expired = %s", got)
	}
	if got := codes(m.Expired(noon.Add(-time.Hour), 0)); got != "early" {
		t.Fatalf("an hour earlier = %s", got)
	}
	if got := m.Expired(noon.Add(-3*time.Hour), 0); len(got) != 0 {
		t.Fatalf("before any expired: %s", codes(got))
	}
}

func TestConcurrentClicks(t *testing.T) {
	m := NewMemory()
	_ = m.Create(link("abc", "web", noon))
	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 50; j++ {
				_, _ = m.Click("abc", noon)
			}
		}()
	}
	wg.Wait()
	if got, _ := m.Get("abc"); got.Clicks != 1000 {
		t.Fatalf("Clicks = %d, want 1000", got.Clicks)
	}
}

func codes(all []links.Link) string {
	text := ""
	for i, l := range all {
		if i > 0 {
			text += " "
		}
		text += l.Code
	}
	return text
}
