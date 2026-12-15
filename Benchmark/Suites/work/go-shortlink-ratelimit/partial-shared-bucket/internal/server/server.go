// Package server is the service's HTTP API and its redirects. docs/api.md says what each route promises.
//
//	GET    /{code}                    redirect (302), or 404, or 410 for a disabled or expired link
//	GET    /healthz                   {"status": "ok", ...}
//	POST   /api/links                 make a link                      (API key)
//	POST   /api/links/bulk            make up to 100 links             (API key)
//	GET    /api/links                 the key's links, newest first   (API key)
//	GET    /api/links/{code}          one link                         (API key)
//	PATCH  /api/links/{code}          change its url, note or disabled (API key)
//	DELETE /api/links/{code}          delete it                        (API key)
//	GET    /api/links/{code}/stats    its clicks                       (API key)
//
// Requests with an API key are rate limited per key when the config says so ([ratelimit]): see ratelimit.go.
package server

import (
	"net/http"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/config"
	"example.com/shortlink/internal/links"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/ratelimit"
	"example.com/shortlink/internal/store"
	"example.com/shortlink/internal/version"
)

// Server answers the service's HTTP requests. It is an http.Handler; the command wraps it in an http.Server, and
// the tests call ServeHTTP with an httptest.ResponseRecorder.
type Server struct {
	cfg     *config.Config
	store   store.Store
	clock   clock.Clock
	log     *logx.Logger
	codes   *links.Generator
	limiter *ratelimit.Limiter
	loc     *time.Location
	handler http.Handler
}

// New builds the service from its settings, its store and its clock. log may be nil.
func New(cfg *config.Config, st store.Store, clk clock.Clock, log *logx.Logger) *Server {
	s := &Server{
		cfg:     cfg,
		store:   st,
		clock:   clk,
		log:     log,
		codes:   links.NewGenerator(cfg.Links.CodeLength),
		limiter: ratelimit.New(clk, map[string]ratelimit.Limit{"*": {Rate: cfg.RateLimit.Rate, Burst: cfg.RateLimit.Burst}}),
		loc:     cfg.Server.Location,
	}
	if s.loc == nil {
		s.loc = time.UTC
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.health)
	mux.Handle("POST /api/links", s.authenticated(s.createLink))
	mux.Handle("POST /api/links/bulk", s.authenticated(s.bulkCreate))
	mux.Handle("GET /api/links", s.authenticated(s.listLinks))
	mux.Handle("GET /api/links/{code}", s.authenticated(s.getLink))
	mux.Handle("PATCH /api/links/{code}", s.authenticated(s.updateLink))
	mux.Handle("DELETE /api/links/{code}", s.authenticated(s.deleteLink))
	mux.Handle("GET /api/links/{code}/stats", s.authenticated(s.linkStats))
	mux.HandleFunc("GET /{code}", s.redirect) // GET patterns answer HEAD too
	s.handler = s.recovering(s.logging(mux))
	return s
}

// ServeHTTP answers one request.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.handler.ServeHTTP(w, r)
}

// health says the service is up, its version, how many links it holds and what time it thinks it is.
func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	s.writeJSON(w, http.StatusOK, map[string]any{
		"status":  "ok",
		"version": version.Version,
		"links":   s.store.Len(),
		"time":    s.format(s.clock.Now()),
	})
}

// format writes a time as the API does: RFC 3339 in the service's time zone.
func (s *Server) format(t time.Time) string {
	return t.In(s.loc).Format(time.RFC3339)
}
