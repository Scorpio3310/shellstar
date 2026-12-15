# verspec

Versions and version ranges for the Crate Yard package manager: parsing, ordering and matching, as a Rust
library with no dependencies and a small command line.

- `Version`: a [Semantic Versioning 2.0.0](https://semver.org) version, `1.4.2`, `2.0.0-rc.1+build.7`.
- `Range`: what a dependency accepts, in the syntax npm and Cargo share: `^1.2.3`, `~1.2`, `>=1.0.0, <2.0.0`,
  `1.x || 2.0.0 - 2.3`.
- `max_satisfying`, `min_satisfying`, `satisfying`, `sort`, `latest`: choosing among published versions.
- `Requirement` and `resolve`: a manifest's dependencies (`tokio@1.28`) and the version of each that the
  registry's index allows.

## The library

```rust
use verspec::{max_satisfying, Range, Version};

let range = Range::parse("^1.2.3")?;
assert!(range.matches(&Version::parse("1.9.0")?));

let published: Vec<Version> = ["1.2.0", "1.4.1", "2.0.0"].iter().map(|v| v.parse()).collect::<Result<_, _>>()?;
assert_eq!(max_satisfying(&published, &range).unwrap().to_string(), "1.4.1");
```

Errors say what is wrong and where: `Version::parse("1.2.x")` fails with `unexpected character 'x' at
position 4 in "1.2.x"`; `ParseError::kind()` and `ParseError::position()` give the parts.

## Ranges in short

| Range | Means |
| --- | --- |
| `1.2.3`, `=1.2.3` | exactly 1.2.3 |
| `>1.2.3`, `>=1.2.3`, `<1.2.3`, `<=1.2.3` | what they say |
| `1.2.x`, `1.2.*`, `1.2` | `>=1.2.0 <1.3.0` |
| `*`, `x`, (empty) | any release |
| `~1.2.3` | `>=1.2.3 <1.3.0`: patch updates |
| `~1` | `>=1.0.0 <2.0.0` |
| `^1.2.3` | `>=1.2.3 <2.0.0`: updates that keep the left-most non-zero part |
| `^0.2.3` | `>=0.2.3 <0.3.0` |
| `^0.0.3` | `>=0.0.3 <0.0.4` |
| `1.2.3 - 2.3` | `>=1.2.3 <2.4.0` |
| `a b`, `a, b` | both |
| `a \|\| b` | either |

`Range::parse` reads a bare version as npm does, as that exact version; `Range::parse_with(text,
Dialect::Cargo)`, and requirements in manifests, read it as Cargo does, as a caret: `1.2.3` is `^1.2.3`.
`Range::intersects` says whether two ranges have a version in common.

A pre-release (`2.0.0-rc.1`) only matches a range that asks for pre-releases of that same version, such as
`>=2.0.0-rc.0`; `>=1.0.0` does not bring it in. [docs/ranges.md](docs/ranges.md) has every form and what it
turns into; [docs/precedence.md](docs/precedence.md) how versions order.

## The command line

```
$ verspec match '^1.2' 1.1.0 1.2.0 1.9.3 2.0.0
1.2.0
1.9.3
$ verspec max '~1.4' 1.4.0 1.4.7 1.5.0
1.4.7
$ verspec sort 1.10.0 1.2.0 1.0.0-rc.1 1.0.0
1.0.0-rc.1
1.0.0
1.2.0
1.10.0
$ verspec explain '^1.2.3 || 3.x'
>=1.2.3 <2.0.0 || >=3.0.0 <4.0.0
$ verspec check 1.2.3 1.2
1.2.3: ok
1.2: unexpected end at position 3
```

Exit status: 0 when the command did what it was asked, 1 when nothing matched or a version was not valid, 2
for a usage error or something that does not parse.

## Building

```
cargo build --release
cargo test --offline
```

No dependencies, no build script, no network. Rust 1.70 or later.
