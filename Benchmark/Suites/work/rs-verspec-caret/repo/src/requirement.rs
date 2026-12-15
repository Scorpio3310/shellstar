//! Requirements: a package name and the range of its versions a manifest accepts, written `name@range`.

use std::fmt;
use std::str::FromStr;

use crate::dialect::Dialect;
use crate::error::ParseError;
use crate::range::Range;
use crate::version::Version;

/// The longest package name the registry takes.
pub const MAX_NAME_LENGTH: usize = 64;

/// One dependency of a manifest: `serde@1.0`, `tokio@>=1.28, <2`, `left-pad` (any version).
///
/// Manifests read ranges in the Cargo dialect, so the range of `serde@1.0.4` is `^1.0.4`; write `serde@=1.0.4`
/// for exactly that version.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Requirement {
    /// The package: ASCII lower-case letters, digits, `-` and `_`, starting with a letter.
    pub name: String,
    /// The versions accepted.
    pub range: Range,
}

/// Why a requirement does not parse.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RequirementError {
    /// No name before the `@`, or nothing at all.
    MissingName,
    /// A character a package name cannot have, at a position in characters.
    BadName {
        /// The character.
        found: char,
        /// Where it is.
        position: usize,
    },
    /// A name longer than `MAX_NAME_LENGTH`.
    NameTooLong(usize),
    /// The range after the `@` does not parse. Its position counts from the start of the requirement.
    Range {
        /// The package the range is for.
        name: String,
        /// Where the range starts.
        offset: usize,
        /// What is wrong with it, with a position counted from the start of the range.
        error: ParseError,
    },
}

impl RequirementError {
    /// Where the problem is, in characters from the start of the requirement.
    pub fn position(&self) -> usize {
        match self {
            RequirementError::MissingName | RequirementError::NameTooLong(_) => 0,
            RequirementError::BadName { position, .. } => *position,
            RequirementError::Range { offset, error, .. } => offset + error.position(),
        }
    }
}

impl fmt::Display for RequirementError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            RequirementError::MissingName => write!(f, "a requirement needs a package name"),
            RequirementError::BadName { found, position } => {
                write!(f, "a package name cannot have {found:?} (at position {position})")
            }
            RequirementError::NameTooLong(length) => {
                write!(f, "the package name is {length} characters long, more than {MAX_NAME_LENGTH}")
            }
            RequirementError::Range { name, error, .. } => write!(f, "the range of {name}: {error}"),
        }
    }
}

impl std::error::Error for RequirementError {}

impl Requirement {
    /// A requirement on any version of the package that meets the range.
    pub fn new(name: &str, range: Range) -> Requirement {
        Requirement { name: name.to_string(), range }
    }

    /// Parses `name@range`, or a name alone for any version. Spaces around the `@` are allowed; the range is read
    /// in the Cargo dialect.
    pub fn parse(text: &str) -> Result<Requirement, RequirementError> {
        Requirement::parse_with(text, Dialect::Cargo)
    }

    /// Parses `name@range`, reading the range in a dialect.
    pub fn parse_with(text: &str, dialect: Dialect) -> Result<Requirement, RequirementError> {
        let (name_part, range_part) = match text.find('@') {
            Some(at) => (&text[..at], Some(&text[at + 1..])),
            None => (text, None),
        };
        let leading = name_part.chars().take_while(|c| c.is_whitespace()).count();
        let name = name_part.trim();
        check_name(name, leading)?;
        let range = match range_part {
            None => Range::any(),
            Some(range_text) => {
                let offset = name_part.chars().count() + 1;
                Range::parse_with(range_text, dialect).map_err(|error| RequirementError::Range {
                    name: name.to_string(),
                    offset,
                    error,
                })?
            }
        };
        Ok(Requirement::new(name, range))
    }

    /// Whether the version is one this requirement accepts.
    pub fn matches(&self, version: &Version) -> bool {
        self.range.matches(version)
    }
}

/// Checks a package name; `offset` is where it starts in the requirement.
fn check_name(name: &str, offset: usize) -> Result<(), RequirementError> {
    let mut chars = name.chars().enumerate();
    match chars.next() {
        None => return Err(RequirementError::MissingName),
        Some((_, first)) if !first.is_ascii_lowercase() => {
            return Err(RequirementError::BadName { found: first, position: offset })
        }
        Some(_) => {}
    }
    for (index, c) in chars {
        if !(c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_') {
            return Err(RequirementError::BadName { found: c, position: offset + index });
        }
    }
    let length = name.chars().count();
    if length > MAX_NAME_LENGTH {
        return Err(RequirementError::NameTooLong(length));
    }
    Ok(())
}

impl fmt::Display for Requirement {
    /// `name@range`, the range as `Range` prints it; a requirement on any version prints its name alone.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let range = self.range.to_string();
        if range == "*" {
            write!(f, "{}", self.name)
        } else {
            write!(f, "{}@{range}", self.name)
        }
    }
}

impl FromStr for Requirement {
    type Err = RequirementError;

    fn from_str(text: &str) -> Result<Requirement, RequirementError> {
        Requirement::parse(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert_eq!(Requirement::parse("left-pad").unwrap(), Requirement::new("left-pad", Range::any()));
        assert_eq!(Requirement::parse("  serde_json @ 1.0").unwrap().name, "serde_json");
        assert_eq!(Requirement::parse("").unwrap_err(), RequirementError::MissingName);
        assert_eq!(Requirement::parse("@1.0").unwrap_err(), RequirementError::MissingName);
        assert_eq!(Requirement::parse("Serde").unwrap_err(), RequirementError::BadName { found: 'S', position: 0 });
        assert_eq!(Requirement::parse(" a.b@1").unwrap_err(), RequirementError::BadName { found: '.', position: 2 });
        assert_eq!(Requirement::parse(&"a".repeat(65)).unwrap_err(), RequirementError::NameTooLong(65));
    }

    #[test]
    fn range_errors_count_from_the_start() {
        let error = Requirement::parse("tokio@>=1.x.2").unwrap_err();
        assert_eq!(error.position(), 12);
        assert_eq!(error.to_string(), "the range of tokio: unexpected character '2' at position 6 in \">=1.x.2\"");
    }

    #[test]
    fn display() {
        assert_eq!(Requirement::parse("tokio@1.28").unwrap().to_string(), "tokio@^1.28");
        assert_eq!(Requirement::parse("tokio@ >=1.28 , <2").unwrap().to_string(), "tokio@>=1.28 <2");
        assert_eq!(Requirement::parse("tokio").unwrap().to_string(), "tokio");
    }
}
