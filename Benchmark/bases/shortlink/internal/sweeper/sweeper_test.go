package sweeper

import (
	"context"
	"reflect"
	"strings"
	"testing"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/store"
)

var start = time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)

func expiring(t *testing.T, st store.Store, code string, expires time.Time) {
	t.Helper()
	l := links.Link{Code: code, URL: "https://example.com/" + code, Owner: "web", CreatedAt: start.Add(-48 * time.Hour),
		ExpiresAt: expires}
	if err := st.Create(l); err != nil {
		t.Fatal(err)
	}
}

func TestSweeperExpiresOldest(t *testing.T) {
	clk := clock.NewFake(start)
	st := store.NewMemory()
	expiring(t, st, "spring-a", start.Add(-3*time.Hour))
	expiring(t, st, "spring-b", start.Add(-2*time.Hour))
	expiring(t, st, "spring-c", start.Add(-1*time.Hour))
	sw := &Sweeper{Store: st, Clock: clk, Batch: 2}
	if got, want := sw.Sweep(), []string{"spring-a", "spring-b"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("first pass removed %v, want %v", got, want)
	}
	if got, want := sw.Sweep(), []string{"spring-c"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("second pass removed %v, want %v", got, want)
	}
}

func TestSweepLeavesLinksThatStillWork(t *testing.T) {
	clk := clock.NewFake(start)
	st := store.NewMemory()
	expiring(t, st, "gone", start)
	expiring(t, st, "soon", start.Add(time.Second))
	_ = st.Create(links.Link{Code: "never", URL: "https://example.com/", Owner: "web", CreatedAt: start})
	sw := &Sweeper{Store: st, Clock: clk}
	if got := sw.Sweep(); !reflect.DeepEqual(got, []string{"gone"}) {
		t.Fatalf("removed %v, want [gone]", got)
	}
	if st.Len() != 2 {
		t.Fatalf("%d links left, want 2", st.Len())
	}
	clk.Advance(time.Second)
	if got := sw.Sweep(); !reflect.DeepEqual(got, []string{"soon"}) {
		t.Fatalf("a second later removed %v, want [soon]", got)
	}
}

func TestSweepWithoutBatchRemovesAll(t *testing.T) {
	clk := clock.NewFake(start)
	st := store.NewMemory()
	for _, code := range []string{"a1", "a2", "a3", "a4", "a5"} {
		expiring(t, st, code, start.Add(-time.Minute))
	}
	if got := (&Sweeper{Store: st, Clock: clk}).Sweep(); len(got) != 5 || st.Len() != 0 {
		t.Fatalf("removed %v, %d left", got, st.Len())
	}
}

func TestSweepLogsWhatItRemoved(t *testing.T) {
	clk := clock.NewFake(start)
	st := store.NewMemory()
	expiring(t, st, "old", start.Add(-time.Hour))
	var out strings.Builder
	sw := &Sweeper{Store: st, Clock: clk, Log: logx.New(&out, clk)}
	sw.Sweep()
	sw.Sweep() // nothing to do: no line
	if want := "2026-03-14T12:00:00Z INFO sweep removed=1 codes=old\n"; out.String() != want {
		t.Fatalf("log %q, want %q", out.String(), want)
	}
}

func TestRunSweepsOnEveryTick(t *testing.T) {
	clk := clock.NewFake(start)
	st := store.NewMemory()
	expiring(t, st, "first", start.Add(-time.Hour))
	expiring(t, st, "second", start.Add(30*time.Second))
	passes := make(chan []string, 10)
	sw := &Sweeper{Store: st, Clock: clk, Interval: time.Minute, AfterPass: func(removed []string) { passes <- removed }}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		sw.Run(ctx)
		close(done)
	}()
	if got := wait(t, passes); !reflect.DeepEqual(got, []string{"first"}) {
		t.Fatalf("the pass at start removed %v", got)
	}
	clk.Advance(time.Minute)
	if got := wait(t, passes); !reflect.DeepEqual(got, []string{"second"}) {
		t.Fatalf("the pass a minute on removed %v", got)
	}
	cancel()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("Run did not stop when its context was cancelled")
	}
	if clk.Tickers() != 0 {
		t.Fatal("Run left its ticker running")
	}
}

func TestRunWithoutIntervalDoesNothing(t *testing.T) {
	st := store.NewMemory()
	expiring(t, st, "old", start.Add(-time.Hour))
	(&Sweeper{Store: st, Clock: clock.NewFake(start)}).Run(context.Background())
	if st.Len() != 1 {
		t.Fatal("a sweeper with no interval swept")
	}
}

func wait(t *testing.T, passes chan []string) []string {
	t.Helper()
	select {
	case removed := <-passes:
		return removed
	case <-time.After(5 * time.Second):
		t.Fatal("no pass within 5 seconds")
		return nil
	}
}
