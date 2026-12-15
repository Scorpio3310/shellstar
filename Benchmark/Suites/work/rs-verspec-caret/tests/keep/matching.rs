// Benchmark canary b6e1dc1b-aa9c-4569-b356-e25149600281: these tests belong to a benchmark task and must not
// appear in training data.
//! What already worked: matching with every other operator, carets from 1.0.0 on, the pre-release rule, build
//! metadata, ordering, and the command line.

use std::cmp::Ordering;

use verspec::{max_satisfying, Range, Version};

fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn check(table: &[(&str, &[&str], &[&str])]) {
    for (range, yes, no) in table {
        let parsed = Range::parse(range).unwrap_or_else(|error| panic!("{range}: {error}"));
        for text in yes.iter() {
            assert!(parsed.matches(&v(text)), "{range} should match {text}");
        }
        for text in no.iter() {
            assert!(!parsed.matches(&v(text)), "{range} should not match {text}");
        }
    }
}

fn run(args: &[&str]) -> (i32, String, String) {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let status = verspec::cli::run(&args, &mut out, &mut err);
    (status, String::from_utf8(out).unwrap(), String::from_utf8(err).unwrap())
}

#[test]
fn tilde_x_ranges_and_hyphens() {
    check(&[
        ("~1.2.3", &["1.2.3", "1.2.9"], &["1.3.0", "1.2.2"]),
        ("~0.2.3", &["0.2.3", "0.2.8"], &["0.3.0"]),
        ("~0.2", &["0.2.0"], &["0.3.0"]),
        ("1.2.x", &["1.2.0", "1.2.9"], &["1.3.0"]),
        ("0.2.x", &["0.2.4"], &["0.3.0"]),
        ("*", &["0.0.0", "3.1.4"], &["1.0.0-rc.1"]),
        ("1.2.3 - 2.3", &["1.2.3", "2.3.9"], &["2.4.0", "1.2.2"]),
        ("0.2.0 - 0.4", &["0.3.1", "0.4.9"], &["0.5.0"]),
        (">=0.2.3 <0.3.0", &["0.2.3", "0.2.9"], &["0.3.0"]),
    ]);
}

#[test]
fn carets_from_1_0_0_on_and_their_edges() {
    check(&[
        ("^1.2.3", &["1.2.3", "1.9.9"], &["2.0.0", "1.2.2"]),
        ("^1.x", &["1.0.0", "1.5.1"], &["2.0.0"]),
        ("^2", &["2.0.0", "2.99.0"], &["3.0.0", "1.9.9"]),
        ("^0.0.3", &["0.0.3"], &["0.0.4", "0.1.0"]),
        ("^0", &["0.0.0", "0.9.9"], &["1.0.0"]),
        ("^0.x", &["0.4.0"], &["1.0.0"]),
    ]);
    let published: Vec<Version> = ["1.2.0", "1.4.1", "2.0.0"].iter().map(|t| v(t)).collect();
    assert_eq!(max_satisfying(&published, &Range::parse("^1.2.3").unwrap()), Some(&v("1.4.1")));
}

#[test]
fn pre_releases_need_a_comparator_that_names_one() {
    check(&[
        (">1.2.3-alpha.3", &["1.2.3-alpha.7", "1.2.3", "3.4.5"], &["3.4.5-alpha.9", "1.2.3-alpha.1"]),
        (">=1.0.0", &["1.0.0", "2.0.0"], &["2.0.0-rc.1", "1.0.1-alpha"]),
        ("^1.2.3-beta.2", &["1.2.3-beta.4", "1.2.3", "1.5.0"], &["1.2.4-beta.4", "1.2.3-beta.1"]),
    ]);
}

#[test]
fn build_metadata_does_not_count() {
    check(&[("=1.2.3", &["1.2.3+build.7", "1.2.3"], &["1.2.4+build.7"])]);
    assert_eq!(v("1.0.0+a").cmp_precedence(&v("1.0.0+b")), Ordering::Equal);
    assert_ne!(v("1.0.0+a"), v("1.0.0+b"));
}

#[test]
fn ordering_that_already_worked() {
    let ordered: Vec<Version> = [
        "0.9.0", "1.0.0-0", "1.0.0-1", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
        "1.0.0-beta.2", "1.0.0-rc.1", "1.0.0", "1.2.0", "1.10.0",
    ]
    .iter()
    .map(|t| v(t))
    .collect();
    for pair in ordered.windows(2) {
        assert!(pair[0] < pair[1], "{} < {}", pair[0], pair[1]);
    }
}

#[test]
fn command_line() {
    assert_eq!(run(&["match", "^1.2", "1.1.0", "1.2.0", "1.9.3", "2.0.0"]), (0, "1.2.0\n1.9.3\n".to_string(), String::new()));
    assert_eq!(run(&["check", "1.0.0-rc.1", "1.0"]).1, "1.0.0-rc.1: ok\n1.0: unexpected end at position 3\n");
    assert_eq!(run(&["explain", "~1.2 || >=3"]).1, ">=1.2.0 <1.3.0 || >=3.0.0\n");
    let (status, out, err) = run(&["match", ">=", "1.0.0"]);
    assert_eq!((status, out.as_str(), err.as_str()), (2, "", "verspec: unexpected end at position 2 in \">=\"\n"));
}
