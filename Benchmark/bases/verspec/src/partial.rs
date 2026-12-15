//! Partial versions, as ranges write them: `1`, `1.2`, `1.2.x`, `*`, or a whole version.

use std::fmt;
use std::str::FromStr;

use crate::error::{ErrorKind, ParseError};
use crate::metadata::BuildMetadata;
use crate::prerelease::Prerelease;
use crate::scanner::Scanner;
use crate::version::Version;

/// A version with parts left open. A part is `None` when it was not written or was a wildcard (`x`, `X` or `*`),
/// so `1.2` and `1.2.x` are the same partial version, and `*` is one with every part open. Once a part is open,
/// the parts after it are too. Only a whole version takes a pre-release or build metadata.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Partial {
    /// The major version, unless open.
    pub major: Option<u64>,
    /// The minor version, unless open.
    pub minor: Option<u64>,
    /// The patch version, unless open.
    pub patch: Option<u64>,
    /// The pre-release; empty unless the version is whole.
    pub pre: Prerelease,
    /// Build metadata; empty unless the version is whole.
    pub build: BuildMetadata,
}

const PARTS: [&str; 3] = ["major version", "minor version", "patch version"];

impl Partial {
    /// The partial version that leaves everything open: `*`.
    pub const ANY: Partial =
        Partial { major: None, minor: None, patch: None, pre: Prerelease::EMPTY, build: BuildMetadata::EMPTY };

    /// Parses a partial version on its own: `Partial::parse("1.2.x")`.
    pub fn parse(text: &str) -> Result<Partial, ParseError> {
        let mut scanner = Scanner::new(text);
        let partial = Partial::parse_from(&mut scanner)?;
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(partial)
    }

    pub(crate) fn parse_from(scanner: &mut Scanner<'_>) -> Result<Partial, ParseError> {
        let mut parts: [Option<u64>; 3] = [None; 3];
        let mut open = false;
        for (index, name) in PARTS.iter().enumerate() {
            // `1` and `1.2` stop early: a part needs the dot before it.
            if index > 0 && !scanner.eat('.') {
                break;
            }
            let start = scanner.pos();
            let first = scanner.peek().unwrap_or('0');
            match part(scanner, name)? {
                // `1.x.3`: after an open part, only open parts may follow.
                Some(_) if open => return Err(scanner.error_at(ErrorKind::Unexpected(first), start)),
                Some(number) => parts[index] = Some(number),
                None => open = true,
            }
        }
        let whole = parts[2].is_some();
        let pre = if scanner.peek() == Some('-') {
            if !whole {
                return Err(scanner.error(ErrorKind::IncompleteVersion));
            }
            scanner.bump();
            Prerelease::parse(scanner)?
        } else {
            Prerelease::EMPTY
        };
        let build = if scanner.peek() == Some('+') {
            if !whole {
                return Err(scanner.error(ErrorKind::IncompleteVersion));
            }
            scanner.bump();
            BuildMetadata::parse(scanner)?
        } else {
            BuildMetadata::EMPTY
        };
        Ok(Partial { major: parts[0], minor: parts[1], patch: parts[2], pre, build })
    }

    /// A partial version that leaves nothing open.
    pub fn from_version(version: &Version) -> Partial {
        Partial {
            major: Some(version.major),
            minor: Some(version.minor),
            patch: Some(version.patch),
            pre: version.pre.clone(),
            build: version.build.clone(),
        }
    }

    /// Whether every part is open: `*`.
    pub fn is_any(&self) -> bool {
        self.major.is_none()
    }

    /// Whether no part is open: a whole version.
    pub fn is_whole(&self) -> bool {
        self.patch.is_some()
    }

    /// The whole version, when nothing is open.
    pub fn to_version(&self) -> Option<Version> {
        match (self.major, self.minor, self.patch) {
            (Some(major), Some(minor), Some(patch)) => {
                Some(Version { major, minor, patch, pre: self.pre.clone(), build: self.build.clone() })
            }
            _ => None,
        }
    }

    /// The lowest version the partial version covers, with open parts at 0: 1.2.0 for `1.2`, 0.0.0 for `*`. A whole
    /// version is itself, without its build metadata.
    pub fn floor(&self) -> Version {
        Version {
            major: self.major.unwrap_or(0),
            minor: self.minor.unwrap_or(0),
            patch: self.patch.unwrap_or(0),
            pre: self.pre.clone(),
            build: BuildMetadata::EMPTY,
        }
    }

    /// The first release above everything the partial version covers: 2.0.0 for `1`, 1.3.0 for `1.2`. None for a
    /// whole version, and for `*`, which covers everything.
    pub fn ceiling(&self) -> Option<Version> {
        match (self.major, self.minor, self.patch) {
            (Some(major), None, _) => Some(Version::new(major.saturating_add(1), 0, 0)),
            (Some(major), Some(minor), None) => Some(Version::new(major, minor.saturating_add(1), 0)),
            _ => None,
        }
    }
}

/// One part: a number, or a wildcard (None).
fn part(scanner: &mut Scanner<'_>, name: &'static str) -> Result<Option<u64>, ParseError> {
    match scanner.peek() {
        Some('x' | 'X' | '*') => {
            scanner.bump();
            Ok(None)
        }
        _ => scanner.number(name).map(Some),
    }
}

impl fmt::Display for Partial {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match (self.major, self.minor, self.patch) {
            (None, _, _) => f.write_str("*"),
            (Some(major), None, _) => write!(f, "{major}"),
            (Some(major), Some(minor), None) => write!(f, "{major}.{minor}"),
            (Some(major), Some(minor), Some(patch)) => {
                write!(f, "{major}.{minor}.{patch}")?;
                if !self.pre.is_empty() {
                    write!(f, "-{}", self.pre)?;
                }
                if !self.build.is_empty() {
                    write!(f, "+{}", self.build)?;
                }
                Ok(())
            }
        }
    }
}

impl FromStr for Partial {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<Partial, ParseError> {
        Partial::parse(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wildcards_and_short_forms_are_the_same() {
        for text in ["1.2", "1.2.x", "1.2.X", "1.2.*"] {
            let partial = Partial::parse(text).unwrap();
            assert_eq!((partial.major, partial.minor, partial.patch), (Some(1), Some(2), None), "{text}");
            assert_eq!(partial.to_string(), "1.2");
        }
        for text in ["*", "x", "X", "x.x", "*.*.*"] {
            assert!(Partial::parse(text).unwrap().is_any(), "{text}");
        }
    }

    #[test]
    fn floor_and_ceiling() {
        let partial = Partial::parse("1.2").unwrap();
        assert_eq!(partial.floor(), Version::new(1, 2, 0));
        assert_eq!(partial.ceiling(), Some(Version::new(1, 3, 0)));
        assert_eq!(Partial::parse("3").unwrap().ceiling(), Some(Version::new(4, 0, 0)));
        assert_eq!(Partial::parse("1.2.3").unwrap().ceiling(), None);
        assert_eq!(Partial::ANY.ceiling(), None);
        assert_eq!(Partial::ANY.floor(), Version::new(0, 0, 0));
    }

    #[test]
    fn whole_versions_keep_pre_release_and_build() {
        let partial = Partial::parse("1.2.3-rc.1+b7").unwrap();
        assert!(partial.is_whole());
        assert_eq!(partial.to_string(), "1.2.3-rc.1+b7");
        assert_eq!(partial.to_version(), Some(Version::parse("1.2.3-rc.1+b7").unwrap()));
        assert_eq!(partial.floor().to_string(), "1.2.3-rc.1");
    }

    #[test]
    fn errors() {
        for (text, kind, position) in [
            ("", ErrorKind::UnexpectedEnd, 0),
            ("1.", ErrorKind::UnexpectedEnd, 2),
            ("1..2", ErrorKind::Unexpected('.'), 2),
            ("1.x.3", ErrorKind::Unexpected('3'), 4),
            ("1.2-beta", ErrorKind::IncompleteVersion, 3),
            ("1.x+b", ErrorKind::IncompleteVersion, 3),
            ("1.2.3.4", ErrorKind::Unexpected('.'), 5),
            ("01", ErrorKind::LeadingZero("major version"), 0),
        ] {
            let error = Partial::parse(text).unwrap_err();
            assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
        }
    }
}
