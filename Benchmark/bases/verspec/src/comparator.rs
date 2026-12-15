//! Comparators: an operator and a partial version, such as `>=1.2.0`, `~1.4` or `^0.4.2`.

use std::fmt;
use std::str::FromStr;

use crate::bound::Bound;
use crate::desugar;
use crate::error::ParseError;
use crate::partial::Partial;
use crate::range;
use crate::scanner::Scanner;
use crate::version::Version;

/// The operator of a comparator.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Op {
    /// `=1.2.3`, or a version with no operator. With a partial version it is an x-range: `1.2` is `1.2.x`.
    Exact,
    /// `>1.2.3`
    Greater,
    /// `>=1.2.3`
    GreaterEq,
    /// `<1.2.3`
    Less,
    /// `<=1.2.3`
    LessEq,
    /// `~1.2.3`: patch updates, `>=1.2.3 <1.3.0`. `~1` allows minor updates too.
    Tilde,
    /// `^1.2.3`: the updates that keep the left-most part that is not zero, `>=1.2.3 <2.0.0`.
    Caret,
}

impl Op {
    /// The operator as ranges write it.
    pub fn symbol(self) -> &'static str {
        match self {
            Op::Exact => "=",
            Op::Greater => ">",
            Op::GreaterEq => ">=",
            Op::Less => "<",
            Op::LessEq => "<=",
            Op::Tilde => "~",
            Op::Caret => "^",
        }
    }

    /// Reads an operator at the cursor; no operator is `Exact`.
    fn parse(scanner: &mut Scanner<'_>) -> Op {
        if scanner.eat_str(">=") {
            Op::GreaterEq
        } else if scanner.eat('>') {
            Op::Greater
        } else if scanner.eat_str("<=") {
            Op::LessEq
        } else if scanner.eat('<') {
            Op::Less
        } else if scanner.eat('~') {
            // `~>` is how Ruby writes it; some manifests still do.
            scanner.eat('>');
            Op::Tilde
        } else if scanner.eat('^') {
            Op::Caret
        } else {
            scanner.eat('=');
            Op::Exact
        }
    }
}

/// One condition on versions.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Comparator {
    /// The operator.
    pub op: Op,
    /// The version it applies to, perhaps partial.
    pub version: Partial,
}

impl Comparator {
    /// A comparator from its parts.
    pub fn new(op: Op, version: Partial) -> Comparator {
        Comparator { op, version }
    }

    /// Parses one comparator: `Comparator::parse(">=1.2")`. Spaces around it are allowed.
    pub fn parse(text: &str) -> Result<Comparator, ParseError> {
        let mut scanner = Scanner::new(text);
        scanner.skip_spaces();
        let comparator = Comparator::parse_from(&mut scanner)?;
        scanner.skip_spaces();
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(comparator)
    }

    /// Reads a comparator at the cursor: an operator, spaces if any, a `v` if any, and a partial version.
    pub(crate) fn parse_from(scanner: &mut Scanner<'_>) -> Result<Comparator, ParseError> {
        let op = Op::parse(scanner);
        scanner.skip_spaces();
        scanner.eat('v');
        let version = Partial::parse_from(scanner)?;
        Ok(Comparator { op, version })
    }

    /// The comparator as primitive bounds on whole versions, which is what matching uses: `^1.2.3` is `>=1.2.3`
    /// and `<2.0.0`. docs/ranges.md has the whole table.
    pub fn bounds(&self) -> Vec<Bound> {
        desugar::bounds(self)
    }

    /// Whether a version meets this comparator, as a range of this comparator alone would match it.
    pub fn matches(&self, version: &Version) -> bool {
        range::admits(&self.bounds(), version)
    }
}

impl fmt::Display for Comparator {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.op == Op::Exact && !self.version.is_whole() {
            // An x-range reads best without the `=`: `1.2`, `*`.
            return write!(f, "{}", self.version);
        }
        write!(f, "{}{}", self.op.symbol(), self.version)
    }
}

impl FromStr for Comparator {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<Comparator, ParseError> {
        Comparator::parse(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn operators() {
        for (text, op, shown) in [
            ("1.2.3", Op::Exact, "=1.2.3"),
            ("=1.2.3", Op::Exact, "=1.2.3"),
            (">1.2.3", Op::Greater, ">1.2.3"),
            (">= 1.2", Op::GreaterEq, ">=1.2"),
            ("<v2", Op::Less, "<2"),
            ("<=2.0.0-rc.1", Op::LessEq, "<=2.0.0-rc.1"),
            ("~1.4", Op::Tilde, "~1.4"),
            ("~>1.4", Op::Tilde, "~1.4"),
            ("^1.2.x", Op::Caret, "^1.2"),
            ("1.x", Op::Exact, "1"),
            ("*", Op::Exact, "*"),
        ] {
            let comparator = Comparator::parse(text).unwrap();
            assert_eq!(comparator.op, op, "{text}");
            assert_eq!(comparator.to_string(), shown, "{text}");
        }
    }

    #[test]
    fn matches_alone() {
        let comparator = Comparator::parse("~1.4.2").unwrap();
        assert!(comparator.matches(&Version::parse("1.4.9").unwrap()));
        assert!(!comparator.matches(&Version::parse("1.5.0").unwrap()));
        assert!(!comparator.matches(&Version::parse("1.4.3-rc.1").unwrap()));
    }
}
