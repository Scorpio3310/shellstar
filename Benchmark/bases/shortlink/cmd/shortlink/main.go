// Command shortlink runs the URL shortener.
//
//	shortlink -config shortlink.conf            serve
//	shortlink -config shortlink.conf -check     read the config, say whether it is valid, and stop
//	shortlink -config shortlink.conf export [-owner NAME] [-out FILE]
//	shortlink -config shortlink.conf import [-owner NAME] [-dry-run] FILE
//	shortlink -version
//
// export and import work on the data file ([store] path) as CSV; see docs/operations.md. Stop the service
// before an import: it does not see changes made to its file while it runs, and would write over them.
//
// It stops cleanly on SIGINT or SIGTERM: it finishes the requests in flight, stops the sweeper and writes the
// store's file one last time.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/config"
	"example.com/shortlink/internal/logx"
	"example.com/shortlink/internal/server"
	"example.com/shortlink/internal/store"
	"example.com/shortlink/internal/sweeper"
	"example.com/shortlink/internal/version"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

// flusher is a store that writes itself out: the file store.
type flusher interface {
	Flush() error
}

func run(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("shortlink", flag.ContinueOnError)
	flags.SetOutput(stderr)
	configPath := flags.String("config", "shortlink.conf", "the config file")
	addr := flags.String("addr", "", "listen here instead of [server] addr")
	check := flags.Bool("check", false, "check the config file and stop")
	showVersion := flags.Bool("version", false, "print the version and stop")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *showVersion {
		fmt.Fprintf(stdout, "shortlink %s\n", version.Version)
		return 0
	}
	cfg, err := config.Load(*configPath)
	if err != nil {
		fmt.Fprintf(stderr, "shortlink: %v\n", err)
		return 2
	}
	if *check {
		fmt.Fprintf(stdout, "%s: OK (%d API keys, time zone %s)\n", cfg.Source, len(cfg.Keys), cfg.Server.Location)
		return 0
	}
	if rest := flags.Args(); len(rest) > 0 {
		switch rest[0] {
		case "export":
			return exportLinks(cfg, rest[1:], stdout, stderr)
		case "import":
			return importLinks(cfg, rest[1:], stdout, stderr)
		default:
			fmt.Fprintf(stderr, "shortlink: unknown command %q (export or import, or none to serve)\n", rest[0])
			return 2
		}
	}
	if *addr != "" {
		cfg.Server.Addr = *addr
	}

	clk := clock.NewReal(cfg.Server.Location)
	log := logx.New(stderr, clk)
	log.SetLevel(cfg.Log.Level)
	if len(cfg.Keys) == 0 {
		log.Warn("no API keys: links can be visited but not made")
	}

	var st store.Store
	if cfg.Store.Path == "" {
		st = store.NewMemory()
		log.Warn("no [store] path: links live in memory and are lost when the service stops")
	} else {
		file, err := store.OpenFile(cfg.Store.Path)
		if err != nil {
			log.Error("opening the store", "err", err)
			return 1
		}
		st = file
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	sw := &sweeper.Sweeper{Store: st, Clock: clk, Interval: cfg.Sweeper.Interval, Batch: cfg.Sweeper.Batch, Log: log}
	background := make(chan struct{})
	go func() {
		defer close(background)
		sw.Run(ctx)
	}()
	if file, ok := st.(flusher); ok && cfg.Store.FlushInterval > 0 {
		go flushEvery(ctx, file, clk, cfg.Store.FlushInterval, log)
	}

	httpServer := &http.Server{
		Addr:              cfg.Server.Addr,
		Handler:           server.New(cfg, st, clk, log),
		ReadTimeout:       cfg.Server.ReadTimeout,
		ReadHeaderTimeout: cfg.Server.ReadTimeout,
		WriteTimeout:      cfg.Server.WriteTimeout,
		IdleTimeout:       time.Minute,
	}
	failed := make(chan error, 1)
	go func() {
		log.Info("listening", "addr", cfg.Server.Addr, "version", version.Version, "links", st.Len(),
			"timezone", cfg.Server.Location)
		if err := httpServer.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
			failed <- err
		}
	}()

	status := 0
	select {
	case <-ctx.Done():
		log.Info("stopping")
	case err := <-failed:
		log.Error("serving", "err", err)
		status = 1
		stop()
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := httpServer.Shutdown(shutdown); err != nil {
		log.Warn("shutting down", "err", err)
	}
	<-background
	if file, ok := st.(flusher); ok {
		if err := file.Flush(); err != nil {
			log.Error("writing the store", "err", err)
			status = 1
		}
	}
	return status
}

// flushEvery writes the store's file every interval, so that clicks are not lost to a crash for long.
func flushEvery(ctx context.Context, file flusher, clk clock.Clock, interval time.Duration, log *logx.Logger) {
	ticker := clk.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C():
			if err := file.Flush(); err != nil {
				log.Error("writing the store", "err", err)
			}
		}
	}
}
