//! Parse errors: what was wrong with a version or a range, and where.

use std::error::Error;
use std::fmt;

/// What a parser found wrong.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErrorKind {
    /// There was nothing to parse.
    Empty,
    /// A character that cannot come where it is.
    Unexpected(char),
    /// The text ended where more was needed, as in `1.2.`.
    UnexpectedEnd,
    /// A number written with a leading zero, as in `01.2.3`. Says which part.
    LeadingZero(&'static str),
    /// A number too large for 64 bits. Says which part.
    Overflow(&'static str),
    /// An empty identifier, as in `1.2.3-alpha..1` or `1.2.3+`. Says whether pre-release or build.
    EmptyIdentifier(&'static str),
    /// A pre-release or build on a version that is not whole, as in `1.2-beta`.
    IncompleteVersion,
}

impl fmt::Display for ErrorKind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ErrorKind::Empty => f.write_str("nothing to parse"),
            ErrorKind::Unexpected(c) => write!(f, "unexpected character {c:?}"),
            ErrorKind::UnexpectedEnd => f.write_str("unexpected end"),
            ErrorKind::LeadingZero(what) => write!(f, "the {what} has a leading zero"),
            ErrorKind::Overflow(what) => write!(f, "the {what} is too large"),
            ErrorKind::EmptyIdentifier(what) => write!(f, "empty {what} identifier"),
            ErrorKind::IncompleteVersion => f.write_str("a pre-release or build needs a whole version"),
        }
    }
}

/// A version or range that could not be parsed: the kind of mistake, where it is, and the text it is in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParseError {
    kind: ErrorKind,
    position: usize,
    input: String,
}

impl ParseError {
    pub(crate) fn new(kind: ErrorKind, position: usize, input: &str) -> ParseError {
        ParseError { kind, position, input: input.to_string() }
    }

    /// What was wrong.
    pub fn kind(&self) -> &ErrorKind {
        &self.kind
    }

    /// Where, in characters from the start of the input (0 is the first character). At the end of the input it
    /// is the input's length.
    pub fn position(&self) -> usize {
        self.position
    }

    /// The whole text that was being parsed.
    pub fn input(&self) -> &str {
        &self.input
    }
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.kind == ErrorKind::Empty {
            return write!(f, "{} in {:?}", self.kind, self.input);
        }
        write!(f, "{} at position {} in {:?}", self.kind, self.position, self.input)
    }
}

impl Error for ParseError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn says_what_and_where() {
        let error = ParseError::new(ErrorKind::Unexpected('x'), 4, "1.2.x3");
        assert_eq!(error.to_string(), "unexpected character 'x' at position 4 in \"1.2.x3\"");
        let error = ParseError::new(ErrorKind::LeadingZero("minor version"), 2, "1.02.3");
        assert_eq!(error.to_string(), "the minor version has a leading zero at position 2 in \"1.02.3\"");
    }

    #[test]
    fn empty_input_has_no_position() {
        let error = ParseError::new(ErrorKind::Empty, 0, "");
        assert_eq!(error.to_string(), "nothing to parse in \"\"");
    }
}
