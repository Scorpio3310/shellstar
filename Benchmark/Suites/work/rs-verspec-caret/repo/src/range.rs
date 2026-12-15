//! Ranges: what a dependency accepts.
//!
//! Comparators side by side must all hold: `>=1.2.0 <2.0.0`, or with commas as Cargo writes them,
//! `>=1.2.0, <2.0.0`. `||` separates alternatives, any of which may hold. `1.2.3 - 2.0` is a hyphen range, from
//! the first version up to and with the second. An empty range is `*`.

use std::fmt;
use std::str::FromStr;

use crate::bound::Bound;
use crate::comparator::{Comparator, Op};
use crate::dialect::Dialect;
use crate::error::ParseError;
use crate::interval::Interval;
use crate::partial::Partial;
use crate::scanner::Scanner;
use crate::version::Version;

/// A version range: alternatives, each a set of comparators that must all hold.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Range {
    sets: Vec<ComparatorSet>,
}

/// Comparators that must all hold, and the primitive bounds they come down to.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct ComparatorSet {
    comparators: Vec<Comparator>,
    bounds: Vec<Bound>,
}

impl ComparatorSet {
    fn new(comparators: Vec<Comparator>) -> ComparatorSet {
        let bounds = comparators.iter().flat_map(Comparator::bounds).collect();
        ComparatorSet { comparators, bounds }
    }

    /// The comparators, as written. A hyphen range is here as its two ends: `1.2 - 2` as `>=1.2` and `<=2`.
    pub fn comparators(&self) -> &[Comparator] {
        &self.comparators
    }

    /// The primitive bounds the comparators stand for.
    pub fn bounds(&self) -> &[Bound] {
        &self.bounds
    }

    /// Whether a version meets every comparator of the set, with the pre-release rule (see `Range::matches`).
    pub fn matches(&self, version: &Version) -> bool {
        admits(&self.bounds, version)
    }
}

/// Whether a version meets every bound, with the pre-release rule: a pre-release is only admitted by bounds of
/// which one names a pre-release of the same major.minor.patch. So `>=1.0.0` does not admit 2.0.0-rc.1, but
/// `>=2.0.0-rc.0` does, and admits 2.0.0 and up as well.
pub(crate) fn admits(bounds: &[Bound], version: &Version) -> bool {
    if !bounds.iter().all(|bound| bound.admits(version)) {
        return false;
    }
    !version.is_prerelease()
        || bounds.iter().any(|bound| bound.version.is_prerelease() && bound.version.same_release(version))
}

impl Range {
    /// Parses a range, reading a bare version as npm does: `1.2.3` is exactly 1.2.3. Spaces around comparators
    /// and operators are allowed, so are a `v` before a version and an `=` with no other operator.
    pub fn parse(text: &str) -> Result<Range, ParseError> {
        Range::parse_with(text, Dialect::Npm)
    }

    /// Parses a range in a dialect: with `Dialect::Cargo`, a bare `1.2.3` is `^1.2.3`.
    pub fn parse_with(text: &str, dialect: Dialect) -> Result<Range, ParseError> {
        let mut scanner = Scanner::new(text);
        scanner.skip_spaces();
        if scanner.at_end() {
            return Ok(Range::any());
        }
        let mut sets = vec![parse_set(&mut scanner, dialect)?];
        while scanner.eat_str("||") {
            sets.push(parse_set(&mut scanner, dialect)?);
        }
        if !scanner.at_end() {
            return Err(scanner.unexpected());
        }
        Ok(Range { sets })
    }

    /// The range every release meets: `*`.
    pub fn any() -> Range {
        Range { sets: vec![ComparatorSet::new(vec![Comparator::new(Op::Exact, Partial::ANY)])] }
    }

    /// The range only this version meets: `=1.2.3`.
    pub fn exactly(version: &Version) -> Range {
        Range { sets: vec![ComparatorSet::new(vec![Comparator::new(Op::Exact, Partial::from_version(version))])] }
    }

    /// Whether the version is in the range: it meets every comparator of at least one alternative.
    ///
    /// A pre-release is only in the range when a comparator of that alternative names a pre-release of the same
    /// major.minor.patch, so that asking for `^1.2.0` never brings in 1.3.0-beta.1, while `>=1.3.0-beta.1` asks
    /// for the betas of 1.3.0 (and 1.3.0 and up), not for those of 1.4.0.
    pub fn matches(&self, version: &Version) -> bool {
        self.sets.iter().any(|set| set.matches(version))
    }

    /// The alternatives.
    pub fn sets(&self) -> &[ComparatorSet] {
        &self.sets
    }

    /// Whether any version at all meets the bounds of one of the alternatives. `>=2 <1` and `>*` cannot be met.
    pub fn is_satisfiable(&self) -> bool {
        self.sets.iter().any(|set| !Interval::of(&set.bounds).is_empty())
    }

    /// Whether some version meets the bounds of both ranges: whether two requirements on one package can hold
    /// together. `^1.2` and `>=1.9` can; `^1.2` and `>=2` cannot. Like `is_satisfiable`, this counts every version
    /// the bounds allow, pre-releases too: the pre-release rule of `matches` does not apply.
    pub fn intersects(&self, other: &Range) -> bool {
        self.sets.iter().any(|mine| {
            let interval = Interval::of(&mine.bounds);
            other.sets.iter().any(|theirs| !interval.meet(&Interval::of(&theirs.bounds)).is_empty())
        })
    }

    /// The range as primitive bounds, alternatives apart: `^0.2.3 || 1.x` is `>=0.2.3 <0.3.0 || >=1.0.0 <2.0.0`.
    /// What `verspec explain` prints.
    pub fn explain(&self) -> String {
        self.sets
            .iter()
            .map(|set| set.bounds.iter().map(Bound::to_string).collect::<Vec<_>>().join(" "))
            .collect::<Vec<_>>()
            .join(" || ")
    }
}

/// One alternative: terms separated by spaces or commas, up to `||` or the end.
fn parse_set(scanner: &mut Scanner<'_>, dialect: Dialect) -> Result<ComparatorSet, ParseError> {
    let mut comparators = Vec::new();
    scanner.skip_spaces();
    parse_term(scanner, &mut comparators, dialect)?;
    loop {
        let spaced = scanner.skip_spaces() > 0;
        if scanner.eat(',') {
            scanner.skip_spaces();
        } else if scanner.at_end() || scanner.peek() == Some('|') {
            break;
        } else if !spaced {
            return Err(scanner.unexpected());
        }
        parse_term(scanner, &mut comparators, dialect)?;
    }
    Ok(ComparatorSet::new(comparators))
}

/// A comparator, or a hyphen range: two bare versions with a hyphen between them and spaces around the hyphen.
fn parse_term(scanner: &mut Scanner<'_>, comparators: &mut Vec<Comparator>, dialect: Dialect) -> Result<(), ParseError> {
    let bare = !matches!(scanner.peek(), Some('=' | '>' | '<' | '~' | '^'));
    let start = scanner.pos();
    let mut first = Comparator::parse_from(scanner)?;
    let written = scanner.slice(start, scanner.pos());
    if bare {
        let mark = scanner.pos();
        if scanner.skip_spaces() > 0
            && scanner.peek() == Some('-')
            && matches!(scanner.peek_at(1), Some(c) if c.is_whitespace())
        {
            scanner.bump();
            scanner.skip_spaces();
            scanner.eat('v');
            let upper = Partial::parse_from(scanner)?;
            comparators.push(Comparator::new(Op::GreaterEq, first.version));
            comparators.push(Comparator::new(Op::LessEq, upper));
            return Ok(());
        }
        scanner.reset(mark);
        if dialect == Dialect::Cargo && !wrote_wildcard(&written) {
            first.op = Op::Caret;
        }
    }
    comparators.push(first);
    Ok(())
}

/// Whether a version as written has a wildcard among its numbers: `1.2.*` has, `1.2` and `1.2.3-x.1` have not.
fn wrote_wildcard(written: &str) -> bool {
    let numbers = written.split(['-', '+']).next().unwrap_or("");
    numbers.contains(['x', 'X', '*'])
}

impl fmt::Display for Range {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for (index, set) in self.sets.iter().enumerate() {
            if index > 0 {
                f.write_str(" || ")?;
            }
            write!(f, "{set}")?;
        }
        Ok(())
    }
}

impl fmt::Display for ComparatorSet {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for (index, comparator) in self.comparators.iter().enumerate() {
            if index > 0 {
                f.write_str(" ")?;
            }
            write!(f, "{comparator}")?;
        }
        Ok(())
    }
}

impl FromStr for Range {
    type Err = ParseError;

    fn from_str(text: &str) -> Result<Range, ParseError> {
        Range::parse(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::ErrorKind;

    #[test]
    fn display_is_tidy() {
        assert_eq!(Range::parse("  >=1.2.3    <2  ").unwrap().to_string(), ">=1.2.3 <2");
        assert_eq!(Range::parse(">=1.2,<1.5").unwrap().to_string(), ">=1.2 <1.5");
        assert_eq!(Range::parse("1.x||^2.1").unwrap().to_string(), "1 || ^2.1");
        assert_eq!(Range::parse("1.2 - 2").unwrap().to_string(), ">=1.2 <=2");
        assert_eq!(Range::parse("").unwrap().to_string(), "*");
    }

    #[test]
    fn hyphen_needs_spaces() {
        assert!(Range::parse("1.2.3 - 2.0.0").is_ok());
        let error = Range::parse("1.2.3 -2.0.0").unwrap_err();
        assert_eq!((error.kind(), error.position()), (&ErrorKind::Unexpected('-'), 6));
        // Without spaces, the hyphen starts a pre-release.
        assert_eq!(Range::parse("1.2.3-2.0.0").unwrap().to_string(), "=1.2.3-2.0.0");
    }

    #[test]
    fn errors() {
        for (text, kind, position) in [
            (">=", ErrorKind::UnexpectedEnd, 2),
            ("1.2.3 ||", ErrorKind::UnexpectedEnd, 8),
            ("|| 1.2.3", ErrorKind::Unexpected('|'), 0),
            ("1.2.3 | 2", ErrorKind::Unexpected('|'), 6),
            (">=1.2.3<2", ErrorKind::Unexpected('<'), 7),
            ("1.2.3,", ErrorKind::UnexpectedEnd, 6),
            (">>1", ErrorKind::Unexpected('>'), 1),
            ("^1.2.3-", ErrorKind::EmptyIdentifier("pre-release"), 7),
        ] {
            let error = Range::parse(text).unwrap_err();
            assert_eq!((error.kind(), error.position()), (&kind, position), "{text:?}");
        }
    }
}
