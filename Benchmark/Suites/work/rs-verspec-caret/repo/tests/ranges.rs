//! Ranges: every operator, x-ranges, hyphen ranges, alternatives, the pre-release rule and errors.

mod common;

use common::{assert_matches, r, v};
use verspec::{Comparator, ErrorKind, Op, Range};

#[test]
fn exact_versions() {
    assert_matches("1.2.3", &["1.2.3", "1.2.3+build.7"], &["1.2.4", "1.2.2", "1.2.3-rc.1"]);
    assert_matches("=1.2.3", &["1.2.3"], &["1.3.0"]);
    assert_matches("v1.2.3", &["1.2.3"], &["1.2.4"]);
    assert_matches("=1.2.3-rc.1", &["1.2.3-rc.1"], &["1.2.3", "1.2.3-rc.2"]);
}

#[test]
fn inequalities() {
    assert_matches(">1.2.3", &["1.2.4", "2.0.0"], &["1.2.3", "1.0.0"]);
    assert_matches(">=1.2.3", &["1.2.3", "9.0.0"], &["1.2.2"]);
    assert_matches("<1.2.3", &["1.2.2", "0.0.1"], &["1.2.3"]);
    assert_matches("<=1.2.3", &["1.2.3", "0.5.0"], &["1.2.4"]);
    assert_matches(">= 1.2.3", &["1.2.3"], &["1.2.2"]);
}

#[test]
fn inequalities_with_partial_versions() {
    assert_matches(">1.2", &["1.3.0", "2.0.0"], &["1.2.9", "1.2.0"]);
    assert_matches(">=1.2", &["1.2.0"], &["1.1.9"]);
    assert_matches("<1.2", &["1.1.9"], &["1.2.0"]);
    assert_matches("<=1.2", &["1.2.9"], &["1.3.0"]);
    assert_matches(">1", &["2.0.0"], &["1.9.9"]);
    assert_matches("<=1", &["1.9.9"], &["2.0.0"]);
}

#[test]
fn x_ranges() {
    assert_matches("*", &["0.0.0", "1.2.3", "99.0.0"], &["1.0.0-rc.1"]);
    assert_matches("1.x", &["1.0.0", "1.9.9"], &["2.0.0", "0.9.9"]);
    assert_matches("1.2.x", &["1.2.0", "1.2.9"], &["1.3.0"]);
    assert_matches("1.2.*", &["1.2.5"], &["1.1.0"]);
    assert_matches("1.2", &["1.2.5"], &["1.3.0"]);
    assert_matches("1", &["1.5.0"], &["2.0.0"]);
    assert_matches("", &["1.0.0"], &["1.0.0-beta"]);
}

#[test]
fn tilde() {
    assert_matches("~1.2.3", &["1.2.3", "1.2.9"], &["1.3.0", "1.2.2"]);
    assert_matches("~1.2", &["1.2.0", "1.2.9"], &["1.3.0"]);
    assert_matches("~1", &["1.0.0", "1.9.0"], &["2.0.0"]);
    assert_matches("~0.2.3", &["0.2.3", "0.2.8"], &["0.3.0"]);
    assert_matches("~>1.2.3", &["1.2.9"], &["1.3.0"]);
}

#[test]
fn caret_keeps_the_major_version() {
    assert_matches("^1.2.3", &["1.2.3", "1.9.9", "1.2.4"], &["2.0.0", "1.2.2", "0.9.0"]);
    assert_matches("^1.2", &["1.2.0", "1.8.0"], &["2.0.0", "1.1.0"]);
    assert_matches("^1", &["1.0.0", "1.99.0"], &["2.0.0"]);
    assert_matches("^1.x", &["1.0.0", "1.5.1"], &["2.0.0"]);
    assert_matches("^2.0.0-rc.1", &["2.0.0-rc.1", "2.0.0", "2.4.0"], &["3.0.0", "2.0.0-beta.4", "2.1.0-rc.1"]);
}

#[test]
fn caret_on_0_0_z_allows_nothing_but_that_patch() {
    assert_matches("^0.0.3", &["0.0.3"], &["0.0.4", "0.0.2", "0.1.0"]);
    assert_matches("^0.0.1", &["0.0.1"], &["0.0.2"]);
}

#[test]
fn caret_on_0_alone() {
    assert_matches("^0", &["0.0.0", "0.9.9"], &["1.0.0"]);
    assert_matches("^0.x", &["0.5.0"], &["1.0.0"]);
}

#[test]
fn hyphen_ranges() {
    assert_matches("1.2.3 - 2.3.4", &["1.2.3", "2.0.0", "2.3.4"], &["1.2.2", "2.3.5"]);
    assert_matches("1.2 - 2.3.4", &["1.2.0"], &["1.1.9"]);
    assert_matches("1.2.3 - 2.3", &["2.3.9"], &["2.4.0"]);
    assert_matches("1.2.3 - 2", &["2.9.9"], &["3.0.0"]);
    assert_matches("v1.0.0 - v1.1.0", &["1.0.5"], &["1.1.1"]);
}

#[test]
fn sets_and_alternatives() {
    assert_matches(">=1.2.7 <1.3.0", &["1.2.7", "1.2.8", "1.2.99"], &["1.2.6", "1.3.0", "1.1.0"]);
    assert_matches(">=1.2, <1.5", &["1.2.0", "1.4.9"], &["1.5.0"]);
    assert_matches(">=1.2,<1.5", &["1.3.0"], &["1.5.0"]);
    assert_matches("1.2.7 || >=1.2.9 <2.0.0", &["1.2.7", "1.2.9", "1.4.6"], &["1.2.8", "2.0.0"]);
    assert_matches("^1.2 || ~3.1", &["1.4.0", "3.1.7"], &["2.0.0", "3.2.0"]);
    assert_matches("<1 || >=3", &["0.5.0", "3.0.0"], &["1.0.0", "2.9.9"]);
}

#[test]
fn pre_releases_need_a_comparator_that_names_one() {
    assert_matches(">1.2.3-alpha.3", &["1.2.3-alpha.7", "3.4.5", "1.2.3"], &["3.4.5-alpha.9", "1.2.3-alpha.1"]);
    assert_matches(">=1.0.0", &["1.0.0", "2.0.0"], &["2.0.0-rc.1", "1.0.1-alpha"]);
    assert_matches(">=2.0.0-rc.0", &["2.0.0-rc.1", "2.0.0", "2.1.0"], &["2.1.0-rc.1"]);
    assert_matches("^1.2.3-beta.2", &["1.2.3-beta.4", "1.2.3", "1.5.0"], &["1.2.4-beta.4", "1.2.3-beta.1"]);
    assert_matches("1.2.3-beta.1 || 1.3.0-rc.1", &["1.2.3-beta.1", "1.3.0-rc.1"], &["1.3.0-rc.2"]);
}

#[test]
fn nothing_is_above_or_below_everything() {
    assert_matches(">*", &[], &["0.0.0", "1.0.0", "99.99.99"]);
    assert_matches("<*", &[], &["0.0.0", "1.0.0"]);
    assert_matches("<=*", &["0.0.0", "5.0.0"], &[]);
}

#[test]
fn explain_shows_the_bounds() {
    assert_eq!(r("^1.2.3").explain(), ">=1.2.3 <2.0.0");
    assert_eq!(r("~1.2").explain(), ">=1.2.0 <1.3.0");
    assert_eq!(r("1.x || >=3.1, <3.4").explain(), ">=1.0.0 <2.0.0 || >=3.1.0 <3.4.0");
    assert_eq!(r("1.2.3 - 2.3").explain(), ">=1.2.3 <2.4.0");
    assert_eq!(r("*").explain(), ">=0.0.0");
    assert_eq!(r("^0.0.7").explain(), ">=0.0.7 <0.0.8");
}

#[test]
fn display_is_tidy() {
    assert_eq!(r("  >= 1.2.3   < 2 ").to_string(), ">=1.2.3 <2");
    assert_eq!(r("1.2.x||1.3.*").to_string(), "1.2 || 1.3");
    assert_eq!(r("=1.0.0").to_string(), "=1.0.0");
}

#[test]
fn comparators() {
    let range = r("^1.4 <1.6.0-0");
    let comparators = range.sets()[0].comparators();
    assert_eq!(comparators.len(), 2);
    assert_eq!(comparators[0], Comparator::parse("^1.4").unwrap());
    assert_eq!(comparators[1].op, Op::Less);
    assert_eq!(range.sets()[0].bounds().len(), 3);
    assert!(Comparator::parse("~2.1").unwrap().matches(&v("2.1.5")));
}

#[test]
fn exactly_and_any() {
    assert!(Range::exactly(&v("1.2.3")).matches(&v("1.2.3")));
    assert!(!Range::exactly(&v("1.2.3")).matches(&v("1.2.4")));
    assert!(Range::any().matches(&v("7.0.0")));
}

#[test]
fn errors_say_where() {
    for (text, kind, position) in [
        (">=", ErrorKind::UnexpectedEnd, 2),
        ("^", ErrorKind::UnexpectedEnd, 1),
        (">=1.2.3 ||", ErrorKind::UnexpectedEnd, 10),
        ("1.2.3 - ", ErrorKind::UnexpectedEnd, 8),
        ("1.x.3", ErrorKind::Unexpected('3'), 4),
        ("1.2-beta", ErrorKind::IncompleteVersion, 3),
        ("~1.2.3-", ErrorKind::EmptyIdentifier("pre-release"), 7),
        ("^01.2", ErrorKind::LeadingZero("major version"), 1),
        ("1.2.3 |", ErrorKind::Unexpected('|'), 6),
        ("1.2.3 && 2", ErrorKind::Unexpected('&'), 6),
    ] {
        let error = Range::parse(text).unwrap_err();
        assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
    }
}
