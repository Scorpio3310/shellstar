// Benchmark canary b6e1dc1b-aa9c-4569-b356-e25149600281: these tests belong to a benchmark task and must not
// appear in training data.
//! Numeric pre-release identifiers compare as numbers, of any size.

use std::cmp::Ordering;

use verspec::{latest, max_satisfying, min_satisfying, sort, sort_descending, Prerelease, Range, Version};

fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn r(text: &str) -> Range {
    Range::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn versions(texts: &[&str]) -> Vec<Version> {
    texts.iter().map(|text| v(text)).collect()
}

fn shown(list: &[Version]) -> Vec<String> {
    list.iter().map(Version::to_string).collect()
}

fn run(args: &[&str]) -> String {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    assert_eq!(verspec::cli::run(&args, &mut out, &mut err), 0, "{args:?}");
    String::from_utf8(out).unwrap()
}

#[test]
fn numeric_identifiers_compare_as_numbers() {
    for (lower, higher) in [
        ("1.0.0-alpha.2", "1.0.0-alpha.10"),
        ("1.0.0-alpha.9", "1.0.0-alpha.10"),
        ("1.0.0-beta.2", "1.0.0-beta.11"),
        ("1.0.0-rc.1", "1.0.0-rc.100"),
        ("1.0.0-2", "1.0.0-10"),
        ("1.0.0-99", "1.0.0-100"),
        ("1.0.0-alpha.1.9", "1.0.0-alpha.1.10"),
        ("2.0.0-9.beta", "2.0.0-10.alpha"),
    ] {
        assert!(v(lower) < v(higher), "{lower} < {higher}");
        assert_eq!(v(higher).cmp_precedence(&v(lower)), Ordering::Greater, "{higher} > {lower}");
    }
    let (two, ten) = (Prerelease::new("alpha.2").unwrap(), Prerelease::new("alpha.10").unwrap());
    assert!(two < ten);
}

#[test]
fn the_specifications_example() {
    let ordered = versions(&[
        "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11",
        "1.0.0-rc.1", "1.0.0",
    ]);
    for pair in ordered.windows(2) {
        assert!(pair[0] < pair[1], "{} < {}", pair[0], pair[1]);
    }
}

#[test]
fn numbers_of_any_size() {
    for (lower, higher) in [
        ("1.0.0-9", "1.0.0-20260912093000123"),
        ("1.0.0-18446744073709551615", "1.0.0-18446744073709551616"),
        ("1.0.0-99999999999999999999", "1.0.0-100000000000000000000"),
        ("1.0.0-340282366920938463463374607431768211455", "1.0.0-99999999999999999999999999999999999999999"),
        ("1.0.0-123456789012345678901234567890123456789012", "1.0.0-123456789012345678901234567890123456789013"),
        ("1.0.0-99999999999999999999999999999999999999999", "1.0.0-nightly"),
    ] {
        assert!(v(lower) < v(higher), "{lower} < {higher}");
    }
}

#[test]
fn sorting_numbered_pre_releases() {
    let mut list = versions(&[
        "1.0.0-alpha.10", "1.0.0-alpha.2", "1.0.0", "1.0.0-alpha.9", "1.0.0-beta.11", "1.0.0-alpha.1", "1.0.0-beta.2",
    ]);
    sort(&mut list);
    let ascending = ["1.0.0-alpha.1", "1.0.0-alpha.2", "1.0.0-alpha.9", "1.0.0-alpha.10", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0"];
    assert_eq!(shown(&list), ascending);
    sort_descending(&mut list);
    let descending: Vec<&str> = ascending.iter().rev().copied().collect();
    assert_eq!(shown(&list), descending);
    assert_eq!(run(&["sort", "1.0.0-alpha.2", "1.0.0-alpha.10", "1.0.0-alpha.9"]), "1.0.0-alpha.2\n1.0.0-alpha.9\n1.0.0-alpha.10\n");
}

#[test]
fn ranges_over_numbered_pre_releases() {
    for (range, yes, no) in [
        (">=1.0.0-alpha.2", &["1.0.0-alpha.2", "1.0.0-alpha.10", "1.0.0"][..], &["1.0.0-alpha.1"][..]),
        ("<1.0.0-rc.10", &["1.0.0-rc.9", "1.0.0-rc.2", "0.9.0"][..], &["1.0.0-rc.10", "1.0.0-rc.11", "1.0.0"][..]),
        ("^2.0.0-beta.3", &["2.0.0-beta.3", "2.0.0-beta.12", "2.0.0"][..], &["2.0.0-beta.2"][..]),
        (">1.0.0-alpha.9 <1.0.0-alpha.20", &["1.0.0-alpha.10", "1.0.0-alpha.19"][..], &["1.0.0-alpha.9", "1.0.0-alpha.3"][..]),
    ] {
        let parsed = r(range);
        for text in yes {
            assert!(parsed.matches(&v(text)), "{range} should match {text}");
        }
        for text in no {
            assert!(!parsed.matches(&v(text)), "{range} should not match {text}");
        }
    }
}

#[test]
fn picking_among_numbered_pre_releases() {
    let published = versions(&["1.0.0-alpha.2", "1.0.0-alpha.10", "1.0.0-alpha.9"]);
    let any_alpha = r(">=1.0.0-alpha.0");
    assert_eq!(max_satisfying(&published, &any_alpha), Some(&v("1.0.0-alpha.10")));
    assert_eq!(min_satisfying(&published, &any_alpha), Some(&v("1.0.0-alpha.2")));
    assert_eq!(latest(&published, true), Some(&v("1.0.0-alpha.10")));
    assert_eq!(run(&["max", ">=1.0.0-alpha.0", "1.0.0-alpha.2", "1.0.0-alpha.10", "1.0.0-alpha.9"]), "1.0.0-alpha.10\n");
}
