package clock

import (
	"testing"
	"time"
)

var start = time.Date(2026, 3, 14, 12, 0, 0, 0, time.UTC)

func TestRealReadsInItsLocation(t *testing.T) {
	loc := time.FixedZone("UTC-6", -6*60*60)
	now := NewReal(loc).Now()
	if now.Location() != loc {
		t.Fatalf("location %v, want %v", now.Location(), loc)
	}
	if now.String() != now.Round(0).String() {
		t.Fatalf("Now keeps a monotonic reading: %v", now)
	}
	if NewReal(nil).Location() != time.UTC {
		t.Fatal("a nil location is not UTC")
	}
}

func TestFakeStandsStill(t *testing.T) {
	f := NewFake(start)
	if !f.Now().Equal(start) || !f.Now().Equal(start) {
		t.Fatalf("Now = %v, want %v", f.Now(), start)
	}
	f.Advance(90 * time.Second)
	if want := start.Add(90 * time.Second); !f.Now().Equal(want) {
		t.Fatalf("after Advance: %v, want %v", f.Now(), want)
	}
	f.Set(start)
	if !f.Now().Equal(start) {
		t.Fatalf("after Set: %v", f.Now())
	}
}

func TestFakeTickerFiresOnAdvance(t *testing.T) {
	f := NewFake(start)
	ticker := f.NewTicker(time.Minute)
	defer ticker.Stop()
	f.Advance(59 * time.Second)
	select {
	case at := <-ticker.C():
		t.Fatalf("fired early at %v", at)
	default:
	}
	f.Advance(time.Second)
	select {
	case at := <-ticker.C():
		if want := start.Add(time.Minute); !at.Equal(want) {
			t.Fatalf("fired at %v, want %v", at, want)
		}
	default:
		t.Fatal("did not fire after a minute")
	}
}

func TestFakeTickerDropsTicksNobodyTakes(t *testing.T) {
	f := NewFake(start)
	ticker := f.NewTicker(time.Second)
	f.Advance(10 * time.Second)
	<-ticker.C()
	select {
	case at := <-ticker.C():
		t.Fatalf("a second tick was kept: %v", at)
	default:
	}
}

func TestFakeStoppedTicker(t *testing.T) {
	f := NewFake(start)
	ticker := f.NewTicker(time.Second)
	if f.Tickers() != 1 {
		t.Fatalf("Tickers = %d, want 1", f.Tickers())
	}
	ticker.Stop()
	if f.Tickers() != 0 {
		t.Fatalf("Tickers = %d after Stop, want 0", f.Tickers())
	}
	f.Advance(time.Minute)
	select {
	case <-ticker.C():
		t.Fatal("a stopped ticker fired")
	default:
	}
}
