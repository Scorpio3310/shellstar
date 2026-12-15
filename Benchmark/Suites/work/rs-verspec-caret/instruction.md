# `^0.2.3` matches 0.3.0, and `alpha.10` sorts before `alpha.2`

We moved our resolver to verspec 0.9.1 and two things broke that look like regressions in the library.

**Carets on 0.x versions are too loose.**

```
$ verspec match '^0.2.3' 0.2.3 0.2.9 0.3.0 1.0.0
0.2.3
0.2.9
0.3.0
$ verspec explain '^0.2.3'
>=0.2.3 <1.0.0
```

The README says `^0.2.3` is `>=0.2.3 <0.3.0`, which is what npm and Cargo do: below 1.0.0 the minor version is the one that breaks things. 0.3.0 must not match. Our manifests hit it too: the requirement `rand@0.8` resolved to rand 0.9.2.

**Numbered pre-releases come out in the wrong order.**

```
$ verspec sort 1.0.0-alpha.2 1.0.0-alpha.10 1.0.0-alpha.9
1.0.0-alpha.10
1.0.0-alpha.2
1.0.0-alpha.9
$ verspec max '>=1.0.0-alpha.0' 1.0.0-alpha.2 1.0.0-alpha.10 1.0.0-alpha.9
1.0.0-alpha.9
```

SemVer says identifiers made only of digits compare numerically, so alpha.10 is the newest of the three.

What we expect:

- A caret keeps the left-most part that is not zero, however the version is written: `^0.2.3`, `^0.2` and `^0.2.x` stay below 0.3.0; `^0.0.3` matches 0.0.3 only; `^0.0` and `^0.0.x` stay below 0.1.0; `^0` and `^0.x` stay below 1.0.0; `^1.2.3` stays below 2.0.0, as it does today.
- That holds everywhere a caret is used: with a pre-release (`^0.2.3-beta.2`), inside `||` alternatives and comma lists, in `explain`, `max` and `min`, and for a bare version in a manifest requirement, which means a caret (`rand@0.8` is `^0.8`).
- Numeric pre-release identifiers compare as numbers wherever versions are ordered or matched: sorting, `max`, `min`, the latest version, and ranges with pre-release bounds such as `>=1.0.0-alpha.2`. That includes numbers too large for 64 bits, which verspec accepts (`1.0.0-20260912093000123`). A number still ranks below an identifier with letters or hyphens.

Please fix both in the library without changing its public API, and add a changelog entry as the repository asks. Everything else must keep working exactly as it does now: parsing, error messages and their positions, how ranges print, the other operators, and the rule for when a pre-release matches. `cargo test` passes today and must still pass.
