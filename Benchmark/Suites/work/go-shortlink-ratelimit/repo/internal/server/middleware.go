package server

import (
	"net/http"
	"runtime/debug"
	"strings"
)

// statusRecorder remembers the status a handler wrote, for the access log.
type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(status int) {
	if r.status == 0 {
		r.status = status
	}
	r.ResponseWriter.WriteHeader(status)
}

func (r *statusRecorder) Write(data []byte) (int, error) {
	if r.status == 0 {
		r.status = http.StatusOK
	}
	return r.ResponseWriter.Write(data)
}

// logging writes a debug line per request: method, path, status and how long it took by the service's clock.
func (s *Server) logging(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		began := s.clock.Now()
		recorder := &statusRecorder{ResponseWriter: w}
		next.ServeHTTP(recorder, r)
		status := recorder.status
		if status == 0 {
			status = http.StatusOK
		}
		s.log.Debug("request", "method", r.Method, "path", r.URL.Path, "status", status,
			"took", s.clock.Now().Sub(began))
	})
}

// recovering turns a panic in a handler into a 500 and a log line with the stack, instead of a dropped
// connection.
func (s *Server) recovering(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if failure := recover(); failure != nil {
				if failure == http.ErrAbortHandler {
					panic(failure)
				}
				stack := strings.ReplaceAll(strings.TrimSpace(string(debug.Stack())), "\n", " | ")
				s.log.Error("panic", "method", r.Method, "path", r.URL.Path, "panic", failure, "stack", stack)
				s.writeJSON(w, http.StatusInternalServerError,
					map[string]string{"error": "internal", "message": "something went wrong on our side"})
			}
		}()
		next.ServeHTTP(w, r)
	})
}
