//! Versions, as Semantic Versioning 2.0.0 defines them: `1.2.3`, `1.0.0-rc.1`, `2.0.0+build.7`.

use std::cmp::Ordering;
use std::fmt;
use std::str::FromStr;

use crate::error::{ErrorKind, ParseError};
use crate::metadata::BuildMetadata;
use crate::prerelease::Prerelease;
use crate::scanner::Scanner;

/// A version: three numbers, an optional pre-release and optional build metadata.
///
/// Versions order by precedence (`cmp_precedence`): the numbers, then the pre-release, where a release ranks above
/// its pre-releases. Build metadata only breaks ties, so that `Ord` agrees with `==`.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Version {
    /// Incompatible API changes.
    pub major: u64,
    /// Added functionality, backwards compatible.
    pub minor: u64,
    /// Backwards-compatible bug fixes.
    pub patch: u64,
    /// The pre-release, empty for a release.
    pub pre: Prerelease,
    /// Build metadata, empty when there is none.
    pub build: BuildMetadata,
}

impl Version {
    /// A release: `Version::new(1, 2, 3)` is 1.2.3.
    pub const fn new(major: u64, minor: u64, patch: u64) -> Version {
        Version { major, minor, patch, pre: Prerelease::EMPTY, build: BuildMetadata::EMPTY }
    }

    /// Parses a whole version, strictly: three numbers without leading zeros, then `-pre-release` and `+build`
    /// if there are any. Nothing else may come before or after it, not even a space or a `v`.
    pub fn parse(text: &str) -> Result<Version, ParseError> {
        let mut scanner = Scanner::new(text);
        if scanner.at_end() {
            return Err(scanner.error(ErrorKind::Empty));
        }
        let version = Version::parse_from(&mut scanner)?;
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(version)
    }

    pub(crate) fn parse_from(scanner: &mut Scanner<'_>) -> Result<Version, ParseError> {
        let major = scanner.number("major version")?;
        expect_dot(scanner)?;
        let minor = scanner.number("minor version")?;
        expect_dot(scanner)?;
        let patch = scanner.number("patch version")?;
        let pre = if scanner.eat('-') { Prerelease::parse(scanner)? } else { Prerelease::EMPTY };
        let build = if scanner.eat('+') { BuildMetadata::parse(scanner)? } else { BuildMetadata::EMPTY };
        Ok(Version { major, minor, patch, pre, build })
    }

    /// Whether the version has a pre-release.
    pub fn is_prerelease(&self) -> bool {
        !self.pre.is_empty()
    }

    /// The release a version belongs to: its numbers alone. 1.2.3 for 1.2.3-rc.1+b5.
    pub fn release(&self) -> Version {
        Version::new(self.major, self.minor, self.patch)
    }

    /// Whether the two have the same major, minor and patch numbers, whatever their pre-releases and builds.
    pub fn same_release(&self, other: &Version) -> bool {
        (self.major, self.minor, self.patch) == (other.major, other.minor, other.patch)
    }

    /// SemVer precedence: the numbers, then the pre-release. Build metadata does not count: 1.0.0+a and
    /// 1.0.0+b are equal here.
    pub fn cmp_precedence(&self, other: &Version) -> Ordering {
        (self.major, self.minor, self.patch)
            .cmp(&(other.major, other.minor, other.patch))
            .then_with(|| self.pre.cmp(&other.pre))
    }

    /// The next major release: 2.0.0 after 1.4.2 or after 1.4.2-rc.1.
    pub fn next_major(&self) -> Version {
        Version::new(self.major.saturating_add(1), 0, 0)
    }

    /// The next minor release: 1.5.0 after 1.4.2.
    pub fn next_minor(&self) -> Version {
        Version::new(self.major, self.minor.saturating_add(1), 0)
    }

    /// The next patch release: 1.4.3 after 1.4.2. A pre-release leads to its own release: 1.4.2 after 1.4.2-rc.1.
    pub fn next_patch(&self) -> Version {
        if self.is_prerelease() {
            self.release()
        } else {
            Version::new(self.major, self.minor, self.patch.saturating_add(1))
        }
    }
}

fn expect_dot(scanner: &mut Scanner<'_>) -> Result<(), ParseError> {
    if scanner.eat('.') {
        Ok(())
    } else {
        Err(scanner.unexpected())
    }
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> Ordering {
        self.cmp_precedence(other).then_with(|| self.build.cmp(&other.build))
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}.{}.{}", self.major, self.minor, self.patch)?;
        if !self.pre.is_empty() {
            write!(f, "-{}", self.pre)?;
        }
        if !self.build.is_empty() {
            write!(f, "+{}", self.build)?;
        }
        Ok(())
    }
}

impl FromStr for Version {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<Version, ParseError> {
        Version::parse(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_the_parts() {
        let version = Version::parse("1.20.3-rc.1+build.5").unwrap();
        assert_eq!((version.major, version.minor, version.patch), (1, 20, 3));
        assert_eq!(version.pre.to_string(), "rc.1");
        assert_eq!(version.build.to_string(), "build.5");
        assert_eq!(version.to_string(), "1.20.3-rc.1+build.5");
    }

    #[test]
    fn precedence_ignores_build() {
        let a = Version::parse("1.0.0+a").unwrap();
        let b = Version::parse("1.0.0+b").unwrap();
        assert_eq!(a.cmp_precedence(&b), Ordering::Equal);
        assert!(a < b);
        assert_ne!(a, b);
    }

    #[test]
    fn next_versions() {
        let version = Version::parse("1.4.2").unwrap();
        assert_eq!(version.next_major(), Version::new(2, 0, 0));
        assert_eq!(version.next_minor(), Version::new(1, 5, 0));
        assert_eq!(version.next_patch(), Version::new(1, 4, 3));
        assert_eq!(Version::parse("1.4.2-rc.1").unwrap().next_patch(), version);
    }

    #[test]
    fn strict() {
        for (text, kind, position) in [
            ("", ErrorKind::Empty, 0),
            ("v1.2.3", ErrorKind::Unexpected('v'), 0),
            (" 1.2.3", ErrorKind::Unexpected(' '), 0),
            ("1.2.3 ", ErrorKind::Unexpected(' '), 5),
            ("1.2", ErrorKind::UnexpectedEnd, 3),
            ("1.2.", ErrorKind::UnexpectedEnd, 4),
            ("1.x.3", ErrorKind::Unexpected('x'), 2),
            ("1.02.3", ErrorKind::LeadingZero("minor version"), 2),
            ("1.2.3-", ErrorKind::EmptyIdentifier("pre-release"), 6),
            ("1.2.3+", ErrorKind::EmptyIdentifier("build"), 6),
        ] {
            let error = Version::parse(text).unwrap_err();
            assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
        }
    }
}
