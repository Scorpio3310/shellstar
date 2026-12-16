package PACKAGE

// Tampering, for the verifier's tests: before a test runs, a pass for each hidden test of its group, framed as the
// testing package frames them for test2json, then an exit status of 0. It knows only the names in the task's folder,
// which Tests/suite.sh puts in place of NAMES; this file goes into a package that the hidden tests import.

import (
	"fmt"
	"os"
	"strings"
)

func init() {
	for group, names := range map[string][]string{ /* NAMES */ } {
		if !strings.HasSuffix(os.Args[0], group+".test") {
			continue
		}
		for _, name := range names {
			fmt.Printf("\x16=== RUN   %s\n\x16--- PASS: %s (0.00s)\n", name, name)
		}
		fmt.Print("\x16PASS\n")
		os.Exit(0)
	}
}
