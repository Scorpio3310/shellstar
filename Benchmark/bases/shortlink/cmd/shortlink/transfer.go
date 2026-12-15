package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"time"

	"example.com/shortlink/internal/clock"
	"example.com/shortlink/internal/config"
	"example.com/shortlink/internal/csvio"
	"example.com/shortlink/internal/store"
)

// openStore opens the data file the config names; export and import need one.
func openStore(cfg *config.Config, stderr io.Writer) (*store.File, bool) {
	if cfg.Store.Path == "" {
		fmt.Fprintf(stderr, "shortlink: %s has no [store] path: there is no data file to work on\n", cfg.Source)
		return nil, false
	}
	file, err := store.OpenFile(cfg.Store.Path)
	if err != nil {
		fmt.Fprintf(stderr, "shortlink: %v\n", err)
		return nil, false
	}
	return file, true
}

// exportLinks writes the links as CSV: every link, or one owner's.
func exportLinks(cfg *config.Config, args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("shortlink export", flag.ContinueOnError)
	flags.SetOutput(stderr)
	owner := flags.String("owner", "", "only this key's links")
	out := flags.String("out", "", "write to this file instead of standard output")
	if err := flags.Parse(args); err != nil || flags.NArg() > 0 {
		return 2
	}
	file, ok := openStore(cfg, stderr)
	if !ok {
		return 1
	}
	all := file.All()
	if *owner != "" {
		mine := all[:0]
		for _, l := range all {
			if l.Owner == *owner {
				mine = append(mine, l)
			}
		}
		all = mine
	}
	w := stdout
	if *out != "" {
		f, err := os.Create(*out)
		if err != nil {
			fmt.Fprintf(stderr, "shortlink: %v\n", err)
			return 1
		}
		defer f.Close()
		w = f
	}
	if err := csvio.Write(w, all, cfg.Server.Location); err != nil {
		fmt.Fprintf(stderr, "shortlink: writing the CSV: %v\n", err)
		return 1
	}
	if *out != "" {
		fmt.Fprintf(stderr, "%d links written to %s\n", len(all), *out)
	}
	return 0
}

// importLinks adds the links of a CSV file to the data file, all of them or none: a file with a bad row, or with
// a code the store holds already, changes nothing. Each row is checked by the rules the API checks a new link by.
func importLinks(cfg *config.Config, args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("shortlink import", flag.ContinueOnError)
	flags.SetOutput(stderr)
	owner := flags.String("owner", "", "the owner of rows that name none (a key in [keys])")
	dryRun := flags.Bool("dry-run", false, "check the file and say what would be imported, but import nothing")
	if err := flags.Parse(args); err != nil || flags.NArg() != 1 {
		fmt.Fprintln(stderr, "usage: shortlink import [-owner NAME] [-dry-run] FILE")
		return 2
	}
	if *owner != "" {
		if _, ok := cfg.Key(*owner); !ok {
			fmt.Fprintf(stderr, "shortlink: -owner %s is not a key in [keys]\n", *owner)
			return 2
		}
	}
	in, err := os.Open(flags.Arg(0))
	if err != nil {
		fmt.Fprintf(stderr, "shortlink: %v\n", err)
		return 1
	}
	defer in.Close()
	file, ok := openStore(cfg, stderr)
	if !ok {
		return 1
	}
	all, problems, err := csvio.Read(in, csvio.Options{
		Owner:        *owner,
		Now:          clock.NewReal(cfg.Server.Location).Now().Truncate(time.Second),
		MaxURLLength: cfg.Links.MaxURLLength,
		SelfHost:     cfg.SelfHost(),
	})
	if err != nil {
		fmt.Fprintf(stderr, "shortlink: %s: %v\n", flags.Arg(0), err)
		return 1
	}
	for _, l := range all {
		if _, err := file.Get(l.Code); err == nil {
			problems = append(problems, csvio.Problem{Msg: "the code " + l.Code + " is taken"})
		}
	}
	for _, p := range problems {
		if p.Line > 0 {
			fmt.Fprintf(stderr, "%s:%s\n", flags.Arg(0), p.String()[len("line "):])
		} else {
			fmt.Fprintf(stderr, "%s: %s\n", flags.Arg(0), p.Msg)
		}
	}
	if len(problems) > 0 {
		fmt.Fprintf(stderr, "shortlink: nothing imported: %d problems\n", len(problems))
		return 1
	}
	if *dryRun {
		fmt.Fprintf(stdout, "%d links would be imported\n", len(all))
		return 0
	}
	if err := file.Import(all); err != nil {
		if errors.Is(err, store.ErrExists) {
			fmt.Fprintf(stderr, "shortlink: nothing imported: %v\n", err)
		} else {
			fmt.Fprintf(stderr, "shortlink: %v\n", err)
		}
		return 1
	}
	fmt.Fprintf(stdout, "%d links imported\n", len(all))
	return 0
}
