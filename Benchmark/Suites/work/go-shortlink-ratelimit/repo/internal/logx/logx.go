// Package logx writes the service's log: one line per event, stamped by the service's clock, with a level, a
// message and key=value pairs.
//
//	2026-12-20T17:59:59-06:00 INFO sweep removed=3 codes=q8Lm2aX,Zx91kdQ,tT0pPa4
//
// Values with spaces, quotes or equals signs are quoted. A nil *Logger logs nothing, so code that is handed no
// logger needs no checks.
package logx

import (
	"fmt"
	"io"
	"strconv"
	"strings"
	"sync"
	"time"

	"example.com/shortlink/internal/clock"
)

// Level is how much a line matters.
type Level int

const (
	Debug Level = iota
	Info
	Warn
	Error
)

func (l Level) String() string {
	switch l {
	case Debug:
		return "DEBUG"
	case Info:
		return "INFO"
	case Warn:
		return "WARN"
	default:
		return "ERROR"
	}
}

// ParseLevel reads "debug", "info", "warn" or "error".
func ParseLevel(text string) (Level, error) {
	switch strings.ToLower(strings.TrimSpace(text)) {
	case "debug":
		return Debug, nil
	case "info":
		return Info, nil
	case "warn", "warning":
		return Warn, nil
	case "error":
		return Error, nil
	}
	return Info, fmt.Errorf("not a log level: %q (debug, info, warn or error)", text)
}

// Logger writes lines at or above its level to one writer. It is safe for concurrent use.
type Logger struct {
	mu    sync.Mutex
	out   io.Writer
	clock clock.Clock
	level Level
}

// New logs to out at Info and above, stamping lines with c's time.
func New(out io.Writer, c clock.Clock) *Logger {
	return &Logger{out: out, clock: c, level: Info}
}

// SetLevel changes the lowest level written.
func (l *Logger) SetLevel(level Level) {
	if l == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	l.level = level
}

func (l *Logger) Debug(msg string, kv ...any) { l.log(Debug, msg, kv) }
func (l *Logger) Info(msg string, kv ...any)  { l.log(Info, msg, kv) }
func (l *Logger) Warn(msg string, kv ...any)  { l.log(Warn, msg, kv) }
func (l *Logger) Error(msg string, kv ...any) { l.log(Error, msg, kv) }

func (l *Logger) log(level Level, msg string, kv []any) {
	if l == nil || l.out == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if level < l.level {
		return
	}
	var b strings.Builder
	b.WriteString(l.clock.Now().Format(time.RFC3339))
	b.WriteByte(' ')
	b.WriteString(level.String())
	b.WriteByte(' ')
	b.WriteString(msg)
	for i := 0; i < len(kv); i += 2 {
		key := fmt.Sprint(kv[i])
		value := "(missing)"
		if i+1 < len(kv) {
			value = format(kv[i+1])
		}
		b.WriteByte(' ')
		b.WriteString(key)
		b.WriteByte('=')
		b.WriteString(value)
	}
	b.WriteByte('\n')
	_, _ = io.WriteString(l.out, b.String())
}

func format(value any) string {
	var text string
	switch v := value.(type) {
	case time.Time:
		text = v.Format(time.RFC3339)
	case time.Duration:
		text = v.String()
	case error:
		text = v.Error()
	default:
		text = fmt.Sprint(v)
	}
	if text == "" || strings.ContainsAny(text, " \t\n\"=") {
		return strconv.Quote(text)
	}
	return text
}
