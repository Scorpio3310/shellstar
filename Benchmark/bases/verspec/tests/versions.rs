//! Versions: parsing, printing and precedence.

mod common;

use std::cmp::Ordering;

use common::{v, versions};
use verspec::{BuildMetadata, ErrorKind, Prerelease, Version};

#[test]
fn parses_every_part() {
    let version = v("3.14.159-rc.2+build.2026-11-03");
    assert_eq!((version.major, version.minor, version.patch), (3, 14, 159));
    assert_eq!(version.pre, Prerelease::new("rc.2").unwrap());
    assert_eq!(version.build, BuildMetadata::new("build.2026-11-03").unwrap());
    assert!(version.is_prerelease());
    assert_eq!(version.release(), Version::new(3, 14, 159));
}

#[test]
fn prints_what_it_parsed() {
    for text in ["0.0.0", "1.2.3", "10.20.30", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-0.3.7", "1.0.0-x.7.z.92",
        "1.0.0+20130313144700", "1.0.0-beta+exp.sha.5114f85", "1.0.0+21AF26D3---117B344092BD"]
    {
        assert_eq!(v(text).to_string(), text);
        assert_eq!(text.parse::<Version>().unwrap(), v(text));
    }
}

#[test]
fn refuses_what_semver_refuses() {
    for (text, kind, position) in [
        ("1", ErrorKind::UnexpectedEnd, 1),
        ("1.2", ErrorKind::UnexpectedEnd, 3),
        ("1.2.3-0123", ErrorKind::LeadingZero("pre-release identifier"), 6),
        ("1.2.3-0123.0123", ErrorKind::LeadingZero("pre-release identifier"), 6),
        ("1.1.2+.123", ErrorKind::EmptyIdentifier("build"), 6),
        ("+invalid", ErrorKind::Unexpected('+'), 0),
        ("-invalid", ErrorKind::Unexpected('-'), 0),
        ("alpha", ErrorKind::Unexpected('a'), 0),
        ("1.2.3.DEV", ErrorKind::Unexpected('.'), 5),
        ("1.2-SNAPSHOT", ErrorKind::Unexpected('-'), 3),
        ("1.2.31.2.3----RC-SNAPSHOT.12.09.1--..12+788", ErrorKind::Unexpected('.'), 6),
        ("01.1.1", ErrorKind::LeadingZero("major version"), 0),
        ("1.01.1", ErrorKind::LeadingZero("minor version"), 2),
        ("1.1.01", ErrorKind::LeadingZero("patch version"), 4),
        ("1.2.3-beta!", ErrorKind::Unexpected('!'), 10),
        ("99999999999999999999.0.0", ErrorKind::Overflow("major version"), 0),
        ("", ErrorKind::Empty, 0),
    ] {
        let error = Version::parse(text).unwrap_err();
        assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
        assert_eq!(error.input(), text);
    }
}

#[test]
fn error_messages_say_where() {
    let error = Version::parse("1.2.x").unwrap_err();
    assert_eq!(error.to_string(), "unexpected character 'x' at position 4 in \"1.2.x\"");
}

#[test]
fn numbers_order_numerically() {
    let ordered = versions(&["0.9.0", "1.0.0", "1.2.0", "1.10.0", "1.10.2", "2.0.0", "10.0.0"]);
    for pair in ordered.windows(2) {
        assert!(pair[0] < pair[1], "{} < {}", pair[0], pair[1]);
    }
}

#[test]
fn pre_releases_rank_below_their_release() {
    assert!(v("1.0.0-rc.1") < v("1.0.0"));
    assert!(v("1.0.0") < v("1.0.1-alpha"));
    assert!(v("0.9.9") < v("1.0.0-alpha"));
}

#[test]
fn pre_release_identifiers() {
    let ordered = versions(&[
        "1.0.0-0", "1.0.0-1", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.1.1", "1.0.0-alpha.2", "1.0.0-alpha.b",
        "1.0.0-beta", "1.0.0-beta.3", "1.0.0-rc", "1.0.0",
    ]);
    for pair in ordered.windows(2) {
        assert!(pair[0] < pair[1], "{} < {}", pair[0], pair[1]);
    }
}

#[test]
fn build_metadata_does_not_count() {
    assert_eq!(v("1.0.0+a").cmp_precedence(&v("1.0.0+b")), Ordering::Equal);
    assert_eq!(v("1.0.0-rc.1+a").cmp_precedence(&v("1.0.0-rc.1")), Ordering::Equal);
    // Ord still tells them apart, so that it agrees with ==.
    assert_ne!(v("1.0.0+a"), v("1.0.0+b"));
    assert_eq!(v("1.0.0+a").cmp(&v("1.0.0+b")), Ordering::Less);
    assert_eq!(v("1.0.0").cmp(&v("1.0.0+a")), Ordering::Less);
}

#[test]
fn next_versions() {
    assert_eq!(v("1.4.2").next_major().to_string(), "2.0.0");
    assert_eq!(v("1.4.2").next_minor().to_string(), "1.5.0");
    assert_eq!(v("1.4.2").next_patch().to_string(), "1.4.3");
    assert_eq!(v("2.0.0-rc.1").next_patch().to_string(), "2.0.0");
}
