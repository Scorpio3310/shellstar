//! Build metadata: `build.5` in `1.0.0+build.5`. It says how a version was built, never how it ranks.

use std::cmp::Ordering;
use std::fmt;
use std::str::FromStr;

use crate::error::ParseError;
use crate::identifier::Identifier;
use crate::scanner::Scanner;

/// Build metadata: dot-separated identifiers, or none. Leading zeros are allowed (`+001`).
///
/// Precedence ignores it: `1.0.0+a` and `1.0.0+b` are the same version to a range. `Version`'s `Ord` still orders
/// by it last, so that the order agrees with `==`.
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash)]
pub struct BuildMetadata {
    identifiers: Vec<Identifier>,
}

impl BuildMetadata {
    /// No build metadata.
    pub const EMPTY: BuildMetadata = BuildMetadata { identifiers: Vec::new() };

    /// Build metadata from its text, without the plus before it: `BuildMetadata::new("build.5")`.
    pub fn new(text: &str) -> Result<BuildMetadata, ParseError> {
        let mut scanner = Scanner::new(text);
        let found = BuildMetadata::parse(&mut scanner)?;
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(found)
    }

    pub(crate) fn parse(scanner: &mut Scanner<'_>) -> Result<BuildMetadata, ParseError> {
        let identifiers = scanner.identifiers("build")?.into_iter().map(|(text, _)| Identifier::new(text)).collect();
        Ok(BuildMetadata { identifiers })
    }

    /// Whether there is no build metadata.
    pub fn is_empty(&self) -> bool {
        self.identifiers.is_empty()
    }

    /// The identifiers, in order.
    pub fn identifiers(&self) -> &[Identifier] {
        &self.identifiers
    }
}

impl Ord for BuildMetadata {
    /// No metadata first, then identifier by identifier. Only `Version`'s tie-break uses this.
    fn cmp(&self, other: &Self) -> Ordering {
        self.identifiers.iter().cmp(other.identifiers.iter())
    }
}

impl PartialOrd for BuildMetadata {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl fmt::Display for BuildMetadata {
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

impl FromStr for BuildMetadata {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<BuildMetadata, ParseError> {
        BuildMetadata::new(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::ErrorKind;

    #[test]
    fn keeps_leading_zeros() {
        let build = BuildMetadata::new("001.sha-5114f85").unwrap();
        assert_eq!(build.to_string(), "001.sha-5114f85");
        assert_eq!(build.identifiers().len(), 2);
    }

    #[test]
    fn none_ranks_first() {
        assert!(BuildMetadata::EMPTY < BuildMetadata::new("a").unwrap());
    }

    #[test]
    fn refuses_empty_parts() {
        let error = BuildMetadata::new("a..b").unwrap_err();
        assert_eq!((error.kind(), error.position()), (&ErrorKind::EmptyIdentifier("build"), 2));
    }
}
