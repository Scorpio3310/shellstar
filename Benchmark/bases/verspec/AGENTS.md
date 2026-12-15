# Working on verspec

verspec is the version and range library of the Crate Yard package manager, with a small CLI (`verspec`).
Rust 2021, no dependencies. [README.md](README.md) says what it does; this file says how the code is put
together.

## Tests

```
cargo test --offline
```

from the repository root: unit tests in each module, integration tests in `tests/`, and the examples in the
docs. It builds and runs in seconds and must stay green. The tests never use the network, and neither may the
build: do not add dependencies. `cargo clippy --offline` should stay quiet.

To run one file of tests: `cargo test --offline --test ranges`. One test: `cargo test --offline caret`.

## Layout

```
src/
  lib.rs          the public API, re-exported from the modules below
  version.rs      Version: parsing, Display, precedence (Ord), next_major/minor/patch
  prerelease.rs   Prerelease: the identifiers after the hyphen, and how pre-releases rank
  metadata.rs     BuildMetadata: the identifiers after the plus; never affects precedence
  identifier.rs   Identifier: one dot-separated part of either, and how two of them compare
  partial.rs      Partial: a version with open parts, as ranges write it (1, 1.2, 1.2.x, *)
  comparator.rs   Op and Comparator: one condition, such as >=1.2 or ^0.4.2
  desugar.rs      what each comparator means as primitive bounds (the table in docs/ranges.md)
  bound.rs        Bound: a primitive relation to one whole version (=, >, >=, <, <=)
  range.rs        Range and ComparatorSet: parsing sets, ||, hyphen ranges; matching, the pre-release rule
  dialect.rs      Dialect: npm reads a bare 1.2.3 as =1.2.3, Cargo as ^1.2.3
  interval.rs     the bounds of a set as one interval: is_satisfiable, intersects
  select.rs       max_satisfying, min_satisfying, satisfying, sort, latest
  requirement.rs  Requirement: name@range, as a manifest lists dependencies (Cargo dialect)
  resolve.rs      Published (what the registry has) and resolve: a version for each direct dependency
  scanner.rs      the cursor the parsers share, which knows positions for errors
  error.rs        ParseError and ErrorKind
  cli.rs          the command line as a function (run), so tests can call it
  bin/verspec.rs  main: calls cli::run with the process's arguments and streams
tests/            integration tests, one file per area; common/mod.rs has the helpers
docs/             ranges.md (syntax and meaning), precedence.md (ordering)
```

A range is turned into bounds once, when it is parsed (`desugar.rs`); matching only compares versions with
bounds (`Bound::admits`) and applies the pre-release rule (`range::admits`). Everything that orders versions
goes through `Version`'s `Ord`, which uses `Prerelease`'s and `Identifier`'s.

## Conventions

- Stay on Rust 1.70 and edition 2021: no let-chains, no newer standard library APIs.
- Parse errors are `ParseError` with an `ErrorKind` and the position in characters; build them through the
  `Scanner` (`error`, `error_at`, `unexpected`) so positions stay right.
- No panics on user input: parsing returns errors, arithmetic on version numbers saturates.
- Public items have doc comments (`#![warn(missing_docs)]`).
- What a range form means is written once, in `desugar.rs`, and documented in docs/ranges.md; keep the two in
  step.

## Changes

Add a line to [CHANGELOG.md](CHANGELOG.md) under the unreleased version for anything a user would notice.
