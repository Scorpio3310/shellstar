# Ranges

A range says which versions a dependency accepts. verspec reads the syntax npm and Cargo share.

## Syntax

```
range       = set ( "||" set )*
set         = term ( ( spaces | "," ) term )*
term        = comparator | partial spaces "-" spaces partial
comparator  = op? spaces? "v"? partial
op          = "=" | ">" | ">=" | "<" | "<=" | "~" | "~>" | "^"
partial     = part ( "." part ( "." part pre? build? )? )?
part        = number | "x" | "X" | "*"
```

- Spaces around comparators and after operators are allowed: `>= 1.2.3`, `  ^1.2  `.
- Comparators in a set are separated by spaces or commas, and all must hold.
- `||` separates alternatives; one of them must hold. An empty range, or only spaces, is `*`.
- A hyphen range needs spaces around the hyphen. Without them the hyphen starts a pre-release:
  `1.2.3-2.0.0` is the version 1.2.3 with the pre-release `2.0.0`.
- A part that is a wildcard, or not written, is open, and so are the parts after it: `1.2`, `1.2.x` and
  `1.2.*` are the same. A number after an open part is an error: `1.x.3`.
- Only a whole version takes a pre-release or build: `1.2-beta` is an error.

## What each form means

Every comparator becomes one or two primitive bounds when the range is parsed. `verspec explain` prints them.

| Form | Bounds |
| --- | --- |
| `1.2.3`, `=1.2.3` | `=1.2.3` |
| `1.2`, `1.2.x`, `=1.2` | `>=1.2.0 <1.3.0` |
| `1`, `1.x` | `>=1.0.0 <2.0.0` |
| `*`, `x`, `>=*`, `<=*`, `~*`, `^*` | `>=0.0.0` |
| `>*`, `<*` | `<0.0.0-0` (nothing) |
| `>1.2.3` | `>1.2.3` |
| `>1.2` | `>=1.3.0` |
| `>1` | `>=2.0.0` |
| `>=1.2` | `>=1.2.0` |
| `<1.2` | `<1.2.0` |
| `<=1.2` | `<1.3.0` |
| `<=1.2.3` | `<=1.2.3` |
| `~1.2.3` | `>=1.2.3 <1.3.0` |
| `~1.2` | `>=1.2.0 <1.3.0` |
| `~1` | `>=1.0.0 <2.0.0` |
| `~0.2.3` | `>=0.2.3 <0.3.0` |
| `^1.2.3` | `>=1.2.3 <2.0.0` |
| `^1.2`, `^1.2.x` | `>=1.2.0 <2.0.0` |
| `^1`, `^1.x` | `>=1.0.0 <2.0.0` |
| `^0.2.3` | `>=0.2.3 <0.3.0` |
| `^0.2`, `^0.2.x` | `>=0.2.0 <0.3.0` |
| `^0.0.3` | `>=0.0.3 <0.0.4` |
| `^0.0`, `^0.0.x` | `>=0.0.0 <0.1.0` |
| `^0`, `^0.x` | `>=0.0.0 <1.0.0` |
| `1.2.3 - 2.3.4` | `>=1.2.3 <=2.3.4` |
| `1.2 - 2.3.4` | `>=1.2.0 <=2.3.4` |
| `1.2.3 - 2.3` | `>=1.2.3 <2.4.0` |
| `1.2.3 - 2` | `>=1.2.3 <3.0.0` |

The caret allows the changes that keep the left-most part that is not zero: below 1.0.0 the minor version is the
one that may break things, and below 0.1.0 the patch.

A pre-release in a comparator keeps its place in the bounds: `^1.2.3-beta.2` is `>=1.2.3-beta.2 <2.0.0`.

## Dialects

npm and Cargo disagree on one thing: a version with no operator. `Range::parse` reads it as npm does, and
`Range::parse_with(text, Dialect::Cargo)` as Cargo does. Requirements (`name@range`) use the Cargo dialect.

| Range | npm | Cargo |
| --- | --- | --- |
| `1.2.3` | `=1.2.3` | `^1.2.3` |
| `1.2` | `>=1.2.0 <1.3.0` | `^1.2` |
| `1.2.*` | `>=1.2.0 <1.3.0` | `>=1.2.0 <1.3.0` |
| `=1.2.3` | `=1.2.3` | `=1.2.3` |

Hyphen ranges are the same in both.

## Pre-releases

A version with a pre-release matches a set only when it meets every bound **and** one of the set's bounds names a
pre-release of the same major.minor.patch:

- `>=1.0.0` does not match `2.0.0-rc.1`, though 2.0.0-rc.1 is above 1.0.0;
- `>=2.0.0-rc.0` matches `2.0.0-rc.1` and `2.0.0-rc.2`, and `2.0.0` and up, but not `2.1.0-rc.1`;
- `^1.2.3-beta.2` matches `1.2.3-beta.4`, `1.2.3` and `1.9.0`, but not `1.3.0-beta.1`.

So a range that does not ask for pre-releases never brings one in, and one that asks for the pre-releases of a
version does not bring in those of later versions.

## Build metadata

Ranges ignore build metadata: `=1.2.3` matches `1.2.3+build.7`. A build in a range is kept but means nothing.
