// Benchmark canary b6e1dc1b-aa9c-4569-b356-e25149600281: these tests belong to a benchmark task and must not
// appear in training data.
//! Carets on 0.x versions: the minor version is the one that may break, below 0.1.0 the patch.

use verspec::{max_satisfying, min_satisfying, resolve, Dialect, Published, Range, Requirement, Version};

fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn r(text: &str) -> Range {
    Range::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn check(table: &[(&str, &[&str], &[&str])]) {
    for (range, yes, no) in table {
        let parsed = r(range);
        for text in yes.iter() {
            assert!(parsed.matches(&v(text)), "{range} should match {text}");
        }
        for text in no.iter() {
            assert!(!parsed.matches(&v(text)), "{range} should not match {text}");
        }
    }
}

#[test]
fn caret_on_0_minor_with_a_whole_version() {
    check(&[
        ("^0.2.3", &["0.2.3", "0.2.4", "0.2.9", "0.2.10"], &["0.3.0", "0.4.1", "1.0.0", "0.2.2", "0.1.9"]),
        ("^0.1.0", &["0.1.0", "0.1.5"], &["0.2.0", "0.0.9"]),
        ("^0.10.4", &["0.10.4", "0.10.99"], &["0.11.0", "0.10.3"]),
        ("^v0.7.1", &["0.7.1", "0.7.8"], &["0.8.0"]),
    ]);
}

#[test]
fn caret_on_0_minor_with_the_patch_left_open() {
    check(&[
        ("^0.2", &["0.2.0", "0.2.7"], &["0.3.0", "0.1.9", "1.0.0"]),
        ("^0.2.x", &["0.2.0", "0.2.7"], &["0.3.0"]),
        ("^0.2.*", &["0.2.4"], &["0.3.0"]),
        ("^0.1", &["0.1.0", "0.1.12"], &["0.2.0"]),
        ("^0.15", &["0.15.3"], &["0.16.0"]),
    ]);
}

#[test]
fn caret_below_0_1_0() {
    check(&[
        ("^0.0", &["0.0.0", "0.0.1", "0.0.9"], &["0.1.0", "0.2.0", "1.0.0"]),
        ("^0.0.x", &["0.0.0", "0.0.5"], &["0.1.0"]),
        ("^0.0.3", &["0.0.3"], &["0.0.4", "0.0.2", "0.1.0"]),
        ("^0.0.0", &["0.0.0"], &["0.0.1"]),
        ("^0", &["0.0.0", "0.9.9"], &["1.0.0"]),
    ]);
}

#[test]
fn caret_bounds_on_0_x() {
    for (range, bounds) in [
        ("^0.2.3", ">=0.2.3 <0.3.0"),
        ("^0.2", ">=0.2.0 <0.3.0"),
        ("^0.2.x", ">=0.2.0 <0.3.0"),
        ("^0.0", ">=0.0.0 <0.1.0"),
        ("^0.0.x", ">=0.0.0 <0.1.0"),
        ("^0.0.3", ">=0.0.3 <0.0.4"),
        ("^0", ">=0.0.0 <1.0.0"),
        ("^0.2.3-beta.1", ">=0.2.3-beta.1 <0.3.0"),
        ("^0.2.3 || ^1.4", ">=0.2.3 <0.3.0 || >=1.4.0 <2.0.0"),
    ] {
        assert_eq!(r(range).explain(), bounds, "{range}");
    }
}

#[test]
fn caret_on_0_x_pre_release() {
    check(&[(
        "^0.2.3-beta.2",
        &["0.2.3-beta.2", "0.2.3-beta.4", "0.2.3", "0.2.8"],
        &["0.3.0", "0.3.1", "0.2.3-beta.1", "0.2.4-beta.1"],
    )]);
}

#[test]
fn caret_on_0_x_in_sets_and_alternatives() {
    check(&[
        ("^0.2.3 || ^0.4", &["0.2.5", "0.4.0", "0.4.7"], &["0.3.0", "0.5.0", "0.2.1"]),
        (">=0.2.5 ^0.2", &["0.2.5", "0.2.9"], &["0.2.4", "0.3.1"]),
        ("^0.2.3, <0.2.7", &["0.2.6"], &["0.2.7", "0.3.0"]),
    ]);
    assert!(!r("^0.2.3").intersects(&r(">=0.3.0")));
    assert!(r("^0.2.3").intersects(&r(">=0.2.8")));
}

#[test]
fn picking_versions_with_a_0_x_caret() {
    let published: Vec<Version> = ["0.2.3", "0.2.9", "0.3.0", "0.3.4", "1.0.0"].iter().map(|t| v(t)).collect();
    assert_eq!(max_satisfying(&published, &r("^0.2.3")), Some(&v("0.2.9")));
    assert_eq!(max_satisfying(&published, &r("^0.3")), Some(&v("0.3.4")));
    assert_eq!(min_satisfying(&published, &r("^0.3")), Some(&v("0.3.0")));
    assert_eq!(max_satisfying(&published, &r("^0.0")), None);

    let args: Vec<String> = ["match", "^0.2.3", "0.2.3", "0.2.9", "0.3.0", "1.0.0"].iter().map(|a| a.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    assert_eq!(verspec::cli::run(&args, &mut out, &mut err), 0);
    assert_eq!(String::from_utf8(out).unwrap(), "0.2.3\n0.2.9\n");
}

#[test]
fn manifest_requirements_on_0_x() {
    assert_eq!(Range::parse_with("0.2.3", Dialect::Cargo).unwrap().explain(), ">=0.2.3 <0.3.0");
    assert_eq!(Range::parse_with("0.8", Dialect::Cargo).unwrap().explain(), ">=0.8.0 <0.9.0");
    let rand = Requirement::parse("rand@0.8").unwrap();
    assert!(rand.matches(&v("0.8.5")));
    assert!(!rand.matches(&v("0.9.2")));

    let mut published = Published::new();
    for version in ["0.7.3", "0.8.5", "0.9.2"] {
        published.publish("rand", v(version));
    }
    let chosen = resolve(&[rand], &published).unwrap();
    assert_eq!(chosen, [("rand".to_string(), v("0.8.5"))]);
}
