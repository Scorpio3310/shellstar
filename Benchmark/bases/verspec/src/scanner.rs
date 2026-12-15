//! A cursor over the text being parsed. It knows where it is, so that every error can say where.

use crate::error::{ErrorKind, ParseError};

pub(crate) struct Scanner<'a> {
    input: &'a str,
    chars: Vec<char>,
    pos: usize,
}

impl<'a> Scanner<'a> {
    pub(crate) fn new(input: &'a str) -> Scanner<'a> {
        Scanner { input, chars: input.chars().collect(), pos: 0 }
    }

    /// Where the next character is, counted in characters from the start.
    pub(crate) fn pos(&self) -> usize {
        self.pos
    }

    /// Goes back to a position `pos()` gave earlier.
    pub(crate) fn reset(&mut self, pos: usize) {
        debug_assert!(pos <= self.chars.len());
        self.pos = pos;
    }

    /// The text between two positions.
    pub(crate) fn slice(&self, start: usize, end: usize) -> String {
        self.chars[start..end].iter().collect()
    }

    pub(crate) fn at_end(&self) -> bool {
        self.pos >= self.chars.len()
    }

    pub(crate) fn peek(&self) -> Option<char> {
        self.chars.get(self.pos).copied()
    }

    pub(crate) fn peek_at(&self, offset: usize) -> Option<char> {
        self.chars.get(self.pos + offset).copied()
    }

    /// Takes the next character.
    pub(crate) fn bump(&mut self) -> Option<char> {
        let next = self.peek();
        if next.is_some() {
            self.pos += 1;
        }
        next
    }

    /// Takes the next character if it is `expected`.
    pub(crate) fn eat(&mut self, expected: char) -> bool {
        if self.peek() == Some(expected) {
            self.pos += 1;
            true
        } else {
            false
        }
    }

    /// Takes the next characters if they are `expected`.
    pub(crate) fn eat_str(&mut self, expected: &str) -> bool {
        let wanted: Vec<char> = expected.chars().collect();
        if self.chars[self.pos..].starts_with(&wanted) {
            self.pos += wanted.len();
            true
        } else {
            false
        }
    }

    /// Skips whitespace and says how much there was.
    pub(crate) fn skip_spaces(&mut self) -> usize {
        let start = self.pos;
        while matches!(self.peek(), Some(c) if c.is_whitespace()) {
            self.pos += 1;
        }
        self.pos - start
    }

    pub(crate) fn error(&self, kind: ErrorKind) -> ParseError {
        self.error_at(kind, self.pos)
    }

    pub(crate) fn error_at(&self, kind: ErrorKind, pos: usize) -> ParseError {
        ParseError::new(kind, pos, self.input)
    }

    /// The error for whatever is at the cursor: a character that should not be there, or the end of the text.
    pub(crate) fn unexpected(&self) -> ParseError {
        match self.peek() {
            Some(c) => self.error(ErrorKind::Unexpected(c)),
            None => self.error(ErrorKind::UnexpectedEnd),
        }
    }

    /// A version number: ASCII digits without a leading zero, that fit 64 bits. `what` names it in errors.
    pub(crate) fn number(&mut self, what: &'static str) -> Result<u64, ParseError> {
        let start = self.pos;
        let mut value: u64 = 0;
        while let Some(digit) = self.peek().and_then(|c| c.to_digit(10)) {
            value = value
                .checked_mul(10)
                .and_then(|v| v.checked_add(u64::from(digit)))
                .ok_or_else(|| self.error_at(ErrorKind::Overflow(what), start))?;
            self.pos += 1;
        }
        if self.pos == start {
            return Err(self.unexpected());
        }
        if self.pos - start > 1 && self.chars[start] == '0' {
            return Err(self.error_at(ErrorKind::LeadingZero(what), start));
        }
        Ok(value)
    }

    /// Dot-separated identifiers of ASCII letters, digits and hyphens: at least one, none empty. Each comes with
    /// the position it starts at.
    pub(crate) fn identifiers(&mut self, what: &'static str) -> Result<Vec<(String, usize)>, ParseError> {
        let mut found = Vec::new();
        loop {
            let start = self.pos;
            while matches!(self.peek(), Some(c) if c.is_ascii_alphanumeric() || c == '-') {
                self.pos += 1;
            }
            if self.pos == start {
                return Err(self.error(ErrorKind::EmptyIdentifier(what)));
            }
            found.push((self.chars[start..self.pos].iter().collect(), start));
            if !self.eat('.') {
                return Ok(found);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers() {
        let mut scanner = Scanner::new("120.x");
        assert_eq!(scanner.number("major version"), Ok(120));
        assert_eq!(scanner.pos(), 3);
        assert!(scanner.eat('.'));
        assert_eq!(scanner.number("minor version").unwrap_err().kind(), &ErrorKind::Unexpected('x'));
    }

    #[test]
    fn leading_zeros_and_overflow() {
        let error = Scanner::new("012").number("major version").unwrap_err();
        assert_eq!((error.kind(), error.position()), (&ErrorKind::LeadingZero("major version"), 0));
        assert_eq!(Scanner::new("0").number("major version"), Ok(0));
        let error = Scanner::new("18446744073709551616").number("patch version").unwrap_err();
        assert_eq!(error.kind(), &ErrorKind::Overflow("patch version"));
        assert_eq!(Scanner::new("18446744073709551615").number("patch version"), Ok(u64::MAX));
    }

    #[test]
    fn identifiers() {
        let mut scanner = Scanner::new("alpha.1.x-y+b");
        let found = scanner.identifiers("pre-release").unwrap();
        let texts: Vec<&str> = found.iter().map(|(text, _)| text.as_str()).collect();
        assert_eq!(texts, ["alpha", "1", "x-y"]);
        assert_eq!(found[2].1, 8);
        assert_eq!(scanner.peek(), Some('+'));
        let error = Scanner::new("a..b").identifiers("pre-release").unwrap_err();
        assert_eq!((error.kind(), error.position()), (&ErrorKind::EmptyIdentifier("pre-release"), 2));
    }

    #[test]
    fn eat_str_and_reset() {
        let mut scanner = Scanner::new(">=1");
        let mark = scanner.pos();
        assert!(!scanner.eat_str("<="));
        assert!(scanner.eat_str(">="));
        assert_eq!(scanner.peek(), Some('1'));
        scanner.reset(mark);
        assert_eq!(scanner.peek_at(1), Some('='));
    }
}
