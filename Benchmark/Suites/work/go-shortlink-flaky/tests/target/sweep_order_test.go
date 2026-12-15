// Shellstar benchmark canary 15ec9e1d-c658-4fb8-b44a-514f20160100: go-shortlink-flaky, target tests.
//
// A sweeper pass removes the links that expired first, every time. Go's maps iterate in an order that changes
// from run to run, so each case is played many times over fresh stores, with links inserted in shuffled orders.
package target

import (
	"fmt"
	"math/rand"
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/store"
	"example.com/shortlink/internal/sweeper"
)

// rounds is how many times each case is played.
const rounds = 50

var sweepStart = time.Date(2026, 3, 14, 10, 0, 0, 0, time.UTC)

func expiringLink(code string, created, expires time.Time) links.Link {
	return links.Link{Code: code, URL: "https://example.com/" + code, Owner: "marketing", CreatedAt: created,
		ExpiresAt: expires}
}

func mustCreate(t *testing.T, st store.Store, l links.Link) {
	t.Helper()
	if err := st.Create(l); err != nil {
		t.Fatal(err)
	}
}

func TestSweepRemovesTheOldestFirst(t *testing.T) {
	for round := 0; round < rounds; round++ {
		rng := rand.New(rand.NewSource(int64(round)))
		st := store.NewMemory()
		// exp-1 expired eight hours ago, exp-8 an hour ago.
		for _, i := range rng.Perm(8) {
			code := fmt.Sprintf("exp-%d", i+1)
			mustCreate(t, st, expiringLink(code, sweepStart.Add(-72*time.Hour), sweepStart.Add(-time.Duration(8-i)*time.Hour)))
		}
		for i := 1; i <= 3; i++ {
			mustCreate(t, st, expiringLink(fmt.Sprintf("live-%d", i), sweepStart.Add(-72*time.Hour), sweepStart.Add(time.Duration(i)*time.Hour)))
		}
		mustCreate(t, st, links.Link{Code: "forever", URL: "https://example.com/", Owner: "marketing", CreatedAt: sweepStart})
		sw := &sweeper.Sweeper{Store: st, Clock: clock.NewFake(sweepStart), Batch: 3}
		if got, want := sw.Sweep(), []string{"exp-1", "exp-2", "exp-3"}; !reflect.DeepEqual(got, want) {
			t.Fatalf("round %d: the first pass removed %v, want %v", round, got, want)
		}
		if st.Len() != 9 {
			t.Fatalf("round %d: %d links left after the first pass, want 9", round, st.Len())
		}
	}
}

func TestSweepPassesDrainInExpiryOrder(t *testing.T) {
	// The file store, which keeps its links in memory too, and fewer rounds, as every change writes the file.
	for round := 0; round < 20; round++ {
		rng := rand.New(rand.NewSource(int64(100 + round)))
		st, err := store.OpenFile(filepath.Join(t.TempDir(), "links.json"))
		if err != nil {
			t.Fatal(err)
		}
		var want []string
		for i := 0; i < 7; i++ {
			want = append(want, fmt.Sprintf("old-%d", i))
		}
		for _, i := range rng.Perm(7) {
			mustCreate(t, st, expiringLink(want[i], sweepStart.Add(-48*time.Hour), sweepStart.Add(-time.Duration(7-i)*time.Minute)))
		}
		mustCreate(t, st, expiringLink("tomorrow", sweepStart, sweepStart.Add(24*time.Hour)))
		sw := &sweeper.Sweeper{Store: st, Clock: clock.NewFake(sweepStart), Batch: 2}
		var got []string
		for pass := 1; pass <= 5; pass++ {
			removed := sw.Sweep()
			if len(removed) > 2 {
				t.Fatalf("round %d: pass %d removed %d links, more than the batch of 2", round, pass, len(removed))
			}
			got = append(got, removed...)
		}
		if !reflect.DeepEqual(got, want) {
			t.Fatalf("round %d: the passes removed %v, want %v", round, got, want)
		}
		if _, err := st.Get("tomorrow"); err != nil {
			t.Fatalf("round %d: a live link was removed: %v", round, err)
		}
	}
}

func TestExpiryTiesGoByCreationThenCode(t *testing.T) {
	expired := sweepStart.Add(-time.Hour)
	all := []links.Link{
		expiringLink("early", sweepStart.Add(-24*time.Hour), expired.Add(-time.Minute)),
		expiringLink("tie-c", sweepStart.Add(-30*time.Hour), expired),
		expiringLink("tie-a", sweepStart.Add(-24*time.Hour), expired),
		expiringLink("tie-b", sweepStart.Add(-24*time.Hour), expired),
		expiringLink("later", sweepStart.Add(-40*time.Hour), expired.Add(time.Minute)),
	}
	want := [][]string{{"early", "tie-c"}, {"tie-a", "tie-b"}, {"later"}}
	for round := 0; round < rounds; round++ {
		rng := rand.New(rand.NewSource(int64(200 + round)))
		st := store.NewMemory()
		for _, i := range rng.Perm(len(all)) {
			mustCreate(t, st, all[i])
		}
		sw := &sweeper.Sweeper{Store: st, Clock: clock.NewFake(sweepStart), Batch: 2}
		for pass, expected := range want {
			if got := sw.Sweep(); !reflect.DeepEqual(got, expected) {
				t.Fatalf("round %d: pass %d removed %v, want %v", round, pass+1, got, expected)
			}
		}
	}
}

func TestSweepTakesTheOldestFromABigBacklog(t *testing.T) {
	rng := rand.New(rand.NewSource(7))
	st := store.NewMemory()
	for _, i := range rng.Perm(300) {
		code := fmt.Sprintf("campaign-%03d", i)
		mustCreate(t, st, expiringLink(code, sweepStart.Add(-90*24*time.Hour), sweepStart.Add(-time.Duration(300-i)*time.Minute)))
	}
	sw := &sweeper.Sweeper{Store: st, Clock: clock.NewFake(sweepStart), Batch: 10}
	for pass := 0; pass < 3; pass++ {
		var want []string
		for i := pass * 10; i < pass*10+10; i++ {
			want = append(want, fmt.Sprintf("campaign-%03d", i))
		}
		if got := sw.Sweep(); !reflect.DeepEqual(got, want) {
			t.Fatalf("pass %d removed %v, want %v", pass+1, got, want)
		}
	}
	if st.Len() != 270 {
		t.Fatalf("%d links left, want 270", st.Len())
	}
}
