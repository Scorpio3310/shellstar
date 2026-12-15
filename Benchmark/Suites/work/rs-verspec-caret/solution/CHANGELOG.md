# Changelog

## Unreleased

- Fixed: a caret on a 0.x version allowed every 0.x version up to 1.0.0. `^0.2.3` and `^0.2` go up to 0.3.0
  again, and `^0.0` and `^0.0.x` up to 0.1.0.
- Fixed: numeric pre-release identifiers compared as text since 0.9.0, so `1.0.0-alpha.10` ranked below
  `1.0.0-alpha.2`. They compare as numbers again, of any size.

## 0.9.1 (2026-10-02)

- `Range::is_satisfiable` and `Range::intersects`, so that `resolve` reports two requirements that can never
  hold together as a conflict instead of "no published version".
- `verspec explain RANGE` prints a range as the primitive bounds it stands for.
- Hyphen ranges take partial versions on both ends: `1.2 - 2` is `>=1.2.0 <3.0.0`.
- `verspec sort --reverse`.

## 0.9.0 (2026-09-12)

- Ranges are matched as intervals: each comparator turns into one or two primitive bounds when the range is
  parsed, instead of being interpreted on every match. `Comparator::bounds` and `Range::explain` show them.
  Resolving a large lock file is about four times faster.
- Pre-release and build identifiers are kept as written. Numeric pre-release identifiers may be of any size
  (they were limited to 64 bits, and `1.0.0-20260912093000123` failed to parse).
- Comma-separated comparators, as Cargo writes them: `>=1.2, <1.5`.
- `~>` is accepted as `~`.

## 0.8.3 (2026-08-14)

- `Requirement`, `Published` and `resolve`: the direct dependencies of a manifest, and the problems that stop one
  from resolving, every package at once.
- `Dialect::Cargo`, in which a bare version is a caret requirement; requirements use it.

## 0.8.2 (2026-07-30)

- `Version::parse` reports the position of the first wrong character, counted in characters, not bytes.

## 0.8.0 (2026-06-01)

- `min_satisfying` and `latest`.
- `ParseError::kind()` returns an `ErrorKind` to match on, instead of a message to compare.

## 0.7.0 (2026-03-18)

- The pre-release rule, as npm and Cargo apply it: a pre-release only matches a range with a comparator that
  names a pre-release of the same major.minor.patch.
- `verspec check`.

## 0.6.0 (2025-12-02)

- Hyphen ranges and `||`.
- The `verspec` command line: `match`, `max`, `sort`.
