//! Sets of bounds as intervals of versions, to tell whether ranges can be met at all and whether two overlap.
//!
//! Every primitive bound is a half-line of versions, or a single point for `=`, so the bounds of one set meet in
//! a single interval. Intervals ignore the pre-release rule: they say which versions the bounds allow, before
//! `Range::matches` narrows the pre-releases down.

use std::cmp::Ordering;

use crate::bound::{Bound, BoundOp};
use crate::prerelease::Prerelease;
use crate::version::Version;

/// One end of an interval.
#[derive(Debug, Clone, PartialEq, Eq)]
struct End {
    version: Version,
    inclusive: bool,
}

/// The versions from `lower` up to `upper`. An upper end that is None sets no limit; the lower end is never below
/// 0.0.0-0, the lowest version there is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Interval {
    lower: Option<End>,
    upper: Option<End>,
}

impl Interval {
    /// Every version.
    pub(crate) fn everything() -> Interval {
        let lowest = Version { pre: Prerelease::new("0").expect("0 is a pre-release"), ..Version::new(0, 0, 0) };
        Interval { lower: Some(End { version: lowest, inclusive: true }), upper: None }
    }

    /// The versions every bound allows.
    pub(crate) fn of(bounds: &[Bound]) -> Interval {
        let mut interval = Interval::everything();
        for bound in bounds {
            interval.narrow(bound);
        }
        interval
    }

    /// Narrows the interval to what one more bound allows.
    fn narrow(&mut self, bound: &Bound) {
        let at = |inclusive| End { version: bound.version.clone(), inclusive };
        match bound.op {
            BoundOp::Eq => {
                self.raise(at(true));
                self.cap(at(true));
            }
            BoundOp::Gt => self.raise(at(false)),
            BoundOp::Ge => self.raise(at(true)),
            BoundOp::Lt => self.cap(at(false)),
            BoundOp::Le => self.cap(at(true)),
        }
    }

    /// Moves the lower end up to `end`, unless it is already as high.
    fn raise(&mut self, end: End) {
        let higher = match &self.lower {
            None => true,
            Some(lower) => match end.version.cmp_precedence(&lower.version) {
                Ordering::Greater => true,
                // At the same version, an open end is the tighter one.
                Ordering::Equal => lower.inclusive && !end.inclusive,
                Ordering::Less => false,
            },
        };
        if higher {
            self.lower = Some(end);
        }
    }

    /// Moves the upper end down to `end`, unless it is already as low.
    fn cap(&mut self, end: End) {
        let lower = match &self.upper {
            None => true,
            Some(upper) => match end.version.cmp_precedence(&upper.version) {
                Ordering::Less => true,
                Ordering::Equal => upper.inclusive && !end.inclusive,
                Ordering::Greater => false,
            },
        };
        if lower {
            self.upper = Some(end);
        }
    }

    /// The versions both intervals allow.
    pub(crate) fn meet(&self, other: &Interval) -> Interval {
        let mut both = self.clone();
        if let Some(lower) = &other.lower {
            both.raise(lower.clone());
        }
        if let Some(upper) = &other.upper {
            both.cap(upper.clone());
        }
        both
    }

    /// Whether no version is in the interval: its lower end is above its upper end, or they are the same version
    /// and not both included.
    pub(crate) fn is_empty(&self) -> bool {
        match (&self.lower, &self.upper) {
            (Some(lower), Some(upper)) => match lower.version.cmp_precedence(&upper.version) {
                Ordering::Greater => true,
                Ordering::Equal => !(lower.inclusive && upper.inclusive),
                Ordering::Less => false,
            },
            _ => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn interval(text: &str) -> Interval {
        let range = crate::range::Range::parse(text).unwrap();
        Interval::of(range.sets()[0].bounds())
    }

    #[test]
    fn empty_or_not() {
        assert!(!interval(">=1.0.0 <2.0.0").is_empty());
        assert!(interval(">=2.0.0 <1.0.0").is_empty());
        assert!(interval(">1.0.0 <1.0.0").is_empty());
        assert!(interval(">=1.0.0 <1.0.0").is_empty());
        assert!(!interval(">=1.0.0 <=1.0.0").is_empty());
        assert!(interval("=1.0.0 >1.0.0").is_empty());
        assert!(interval(">*").is_empty());
        assert!(!interval("*").is_empty());
        assert!(!Interval::everything().is_empty());
        assert!(interval("<0.0.0-0").is_empty());
        assert!(!interval("<0.0.0").is_empty());
    }

    #[test]
    fn the_tighter_bound_wins() {
        assert_eq!(interval(">=1.0.0 >=1.2.0 <3.0.0 <2.0.0"), interval(">=1.2.0 <2.0.0"));
        assert_eq!(interval(">=1.2.0 >1.2.0"), interval(">1.2.0"));
        assert_eq!(interval("<=2.0.0 <2.0.0"), interval("<2.0.0"));
    }

    #[test]
    fn meet() {
        assert!(!interval("~1.2").meet(&interval(">=1.2.5")).is_empty());
        assert!(interval("~1.2").meet(&interval(">=1.3.0")).is_empty());
        assert!(!interval("<=1.3.0").meet(&interval(">=1.3.0")).is_empty());
    }
}
