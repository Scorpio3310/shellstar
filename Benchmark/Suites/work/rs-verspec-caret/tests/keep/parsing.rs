// Benchmark canary b6e1dc1b-aa9c-4569-b356-e25149600281: these tests belong to a benchmark task and must not
// appear in training data.
//! What already worked: parsing versions and ranges, their errors and how they print.

use verspec::{BuildMetadata, ErrorKind, Prerelease, Range, Version};

fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

fn r(text: &str) -> Range {
    Range::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

#[test]
fn versions_parse_into_their_parts() {
    let version = v("0.12.7-beta.3+sha.5114f85");
    assert_eq!((version.major, version.minor, version.patch), (0, 12, 7));
    assert_eq!(version.pre, Prerelease::new("beta.3").unwrap());
    assert_eq!(version.build, BuildMetadata::new("sha.5114f85").unwrap());
    assert!(version.is_prerelease());
    assert_eq!(version.release(), Version::new(0, 12, 7));
    assert!(!v("2.0.0+build.1").is_prerelease());
}

#[test]
fn versions_print_as_written() {
    for text in ["0.0.0", "0.2.3", "1.10.2", "1.0.0-alpha.10", "1.0.0-x-y.7.z.92", "1.0.0-rc.1+build.1-x",
        "1.0.0+20130313144700", "1.0.0-0.3.7"]
    {
        assert_eq!(v(text).to_string(), text);
        assert_eq!(text.parse::<Version>().unwrap(), v(text));
    }
}

#[test]
fn version_errors_say_what_and_where() {
    for (text, kind, position) in [
        ("", ErrorKind::Empty, 0),
        ("1.2", ErrorKind::UnexpectedEnd, 3),
        ("v1.2.3", ErrorKind::Unexpected('v'), 0),
        ("1.2.x", ErrorKind::Unexpected('x'), 4),
        ("1.2.3 ", ErrorKind::Unexpected(' '), 5),
        ("01.2.3", ErrorKind::LeadingZero("major version"), 0),
        ("1.2.03", ErrorKind::LeadingZero("patch version"), 4),
        ("1.2.3-01", ErrorKind::LeadingZero("pre-release identifier"), 6),
        ("1.2.3-beta..1", ErrorKind::EmptyIdentifier("pre-release"), 11),
        ("1.2.3+", ErrorKind::EmptyIdentifier("build"), 6),
        ("1.2.3-rc.1+bü", ErrorKind::Unexpected('ü'), 12),
        ("18446744073709551616.0.0", ErrorKind::Overflow("major version"), 0),
    ] {
        let error = Version::parse(text).unwrap_err();
        assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
    }
    assert_eq!(Version::parse("1.2.x").unwrap_err().to_string(), "unexpected character 'x' at position 4 in \"1.2.x\"");
}

#[test]
fn ranges_print_tidily() {
    for (text, shown) in [
        ("  >= 1.2.3   < 2 ", ">=1.2.3 <2"),
        ("1.2.x||1.3.*", "1.2 || 1.3"),
        ("^1.2.x", "^1.2"),
        ("^0.2.3", "^0.2.3"),
        ("~> 1.4", "~1.4"),
        (">=1.2,<1.5", ">=1.2 <1.5"),
        ("1.2 - 2", ">=1.2 <=2"),
        ("=1.0.0", "=1.0.0"),
        ("", "*"),
    ] {
        assert_eq!(r(text).to_string(), shown, "{text:?}");
    }
}

#[test]
fn range_errors_say_what_and_where() {
    for (text, kind, position) in [
        (">=", ErrorKind::UnexpectedEnd, 2),
        ("1.2.3 ||", ErrorKind::UnexpectedEnd, 8),
        ("^01.2", ErrorKind::LeadingZero("major version"), 1),
        ("1.x.3", ErrorKind::Unexpected('3'), 4),
        ("1.2-beta", ErrorKind::IncompleteVersion, 3),
        ("~1.2.3-", ErrorKind::EmptyIdentifier("pre-release"), 7),
        (">=1.2.3<2", ErrorKind::Unexpected('<'), 7),
        ("1.2.3 && 2", ErrorKind::Unexpected('&'), 6),
    ] {
        let error = Range::parse(text).unwrap_err();
        assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
    }
    assert_eq!(Range::parse(">=1.x.2").unwrap_err().to_string(), "unexpected character '2' at position 6 in \">=1.x.2\"");
}
