//! The pre-release part of a version: `rc.1` in `1.0.0-rc.1`.

use std::cmp::Ordering;
use std::fmt;
use std::str::FromStr;

use crate::error::{ErrorKind, ParseError};
use crate::identifier::Identifier;
use crate::scanner::Scanner;

/// A pre-release: dot-separated identifiers, or none for a release.
///
/// A version with a pre-release ranks below the release it leads to (`1.0.0-rc.1 < 1.0.0`), and two pre-releases
/// of one version compare identifier by identifier.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash)]
pub struct Prerelease {
    identifiers: Vec<Identifier>,
}

impl Prerelease {
    /// No pre-release: the version is a release.
    pub const EMPTY: Prerelease = Prerelease { identifiers: Vec::new() };

    /// A pre-release from its text, without the hyphen before it: `Prerelease::new("rc.1")`.
    pub fn new(text: &str) -> Result<Prerelease, ParseError> {
        let mut scanner = Scanner::new(text);
        let found = Prerelease::parse(&mut scanner)?;
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(found)
    }

    /// Reads identifiers at the cursor: `rc.1` after the hyphen of `1.0.0-rc.1`.
    pub(crate) fn parse(scanner: &mut Scanner<'_>) -> Result<Prerelease, ParseError> {
        let mut identifiers = Vec::new();
        for (text, start) in scanner.identifiers("pre-release")? {
            if text.len() > 1 && text.starts_with('0') && text.bytes().all(|b| b.is_ascii_digit()) {
                return Err(scanner.error_at(ErrorKind::LeadingZero("pre-release identifier"), start));
            }
            identifiers.push(Identifier::new(text));
        }
        Ok(Prerelease { identifiers })
    }

    /// Whether there is no pre-release.
    pub fn is_empty(&self) -> bool {
        self.identifiers.is_empty()
    }

    /// The identifiers, in order.
    pub fn identifiers(&self) -> &[Identifier] {
        &self.identifiers
    }
}

impl Ord for Prerelease {
    fn cmp(&self, other: &Self) -> Ordering {
        match (self.is_empty(), other.is_empty()) {
            (true, true) => Ordering::Equal,
            // A release ranks above every pre-release of it.
            (true, false) => Ordering::Greater,
            (false, true) => Ordering::Less,
            // Identifier by identifier; a list that runs out first ranks lower: alpha < alpha.1.
            (false, false) => self.identifiers.iter().cmp(other.identifiers.iter()),
        }
    }
}

impl PartialOrd for Prerelease {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl fmt::Display for Prerelease {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for (index, identifier) in self.identifiers.iter().enumerate() {
            if index > 0 {
                f.write_str(".")?;
            }
            write!(f, "{identifier}")?;
        }
        Ok(())
    }
}

impl FromStr for Prerelease {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<Prerelease, ParseError> {
        Prerelease::new(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pre(text: &str) -> Prerelease {
        Prerelease::new(text).unwrap()
    }

    #[test]
    fn release_ranks_above_pre_release() {
        assert!(Prerelease::EMPTY > pre("rc.1"));
        assert!(pre("alpha") < Prerelease::EMPTY);
        assert_eq!(Prerelease::EMPTY.cmp(&Prerelease::default()), Ordering::Equal);
    }

    #[test]
    fn longer_list_ranks_higher() {
        assert!(pre("alpha") < pre("alpha.1"));
        assert!(pre("alpha.1") < pre("alpha.1.0"));
        assert!(pre("alpha.1") < pre("alpha.beta"));
    }

    #[test]
    fn round_trip() {
        assert_eq!(pre("rc.1.x-y").to_string(), "rc.1.x-y");
        assert_eq!(pre("rc.1").identifiers().len(), 2);
    }

    #[test]
    fn refuses_leading_zeros_and_empty_parts() {
        let error = Prerelease::new("rc.01").unwrap_err();
        assert_eq!((error.kind(), error.position()), (&ErrorKind::LeadingZero("pre-release identifier"), 3));
        assert!(Prerelease::new("0").is_ok());
        assert!(Prerelease::new("0a").is_ok());
        assert_eq!(Prerelease::new("rc.").unwrap_err().kind(), &ErrorKind::EmptyIdentifier("pre-release"));
        assert_eq!(Prerelease::new("").unwrap_err().kind(), &ErrorKind::EmptyIdentifier("pre-release"));
        assert_eq!(Prerelease::new("rc!").unwrap_err().kind(), &ErrorKind::Unexpected('!'));
    }
}
