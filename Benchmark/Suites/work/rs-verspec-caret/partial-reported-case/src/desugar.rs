//! Operators as bounds. Each comparator turns into one or two primitive bounds on whole versions when a range is
//! parsed; matching then only compares versions. docs/ranges.md lists what every form turns into.

use crate::bound::{Bound, BoundOp};
use crate::comparator::{Comparator, Op};
use crate::partial::Partial;
use crate::version::Version;

/// The bounds a comparator stands for.
pub(crate) fn bounds(comparator: &Comparator) -> Vec<Bound> {
    let partial = &comparator.version;
    if partial.is_any() {
        return vec![match comparator.op {
            // Nothing is above every version, or below every version.
            Op::Greater | Op::Less => Bound::none(),
            _ => Bound::any(),
        }];
    }
    let floor = partial.floor();
    match comparator.op {
        Op::Exact => match partial.ceiling() {
            None => vec![Bound::new(BoundOp::Eq, floor)],
            // `1.2` is everything from 1.2.0 up to 1.3.0.
            Some(ceiling) => vec![Bound::new(BoundOp::Ge, floor), Bound::new(BoundOp::Lt, ceiling)],
        },
        Op::Greater => match partial.ceiling() {
            None => vec![Bound::new(BoundOp::Gt, floor)],
            // Above `1.2` is 1.3.0 and up.
            Some(ceiling) => vec![Bound::new(BoundOp::Ge, ceiling)],
        },
        Op::GreaterEq => vec![Bound::new(BoundOp::Ge, floor)],
        Op::Less => vec![Bound::new(BoundOp::Lt, floor)],
        Op::LessEq => match partial.ceiling() {
            None => vec![Bound::new(BoundOp::Le, floor)],
            // Up to and with `1.2` is below 1.3.0.
            Some(ceiling) => vec![Bound::new(BoundOp::Lt, ceiling)],
        },
        Op::Tilde => vec![Bound::new(BoundOp::Ge, floor), Bound::new(BoundOp::Lt, tilde_ceiling(partial))],
        Op::Caret => vec![Bound::new(BoundOp::Ge, floor), Bound::new(BoundOp::Lt, caret_ceiling(partial))],
    }
}

/// `~1.2.3` and `~1.2` allow patch updates, up to 1.3.0; `~1` allows minor updates too, up to 2.0.0.
fn tilde_ceiling(partial: &Partial) -> Version {
    let major = partial.major.unwrap_or(0);
    match partial.minor {
        Some(minor) => Version::new(major, minor.saturating_add(1), 0),
        None => Version::new(major.saturating_add(1), 0, 0),
    }
}

/// A caret allows the updates that keep the major version:
///
/// - `^1.2.3`, `^1.2` and `^1` go up to 2.0.0, and `^0.2` and `^0` up to 1.0.0;
/// - `^0.2.3` goes up to 0.3.0: below 1.0.0 the minor version is the one that breaks things;
/// - `^0.0.3` goes up to 0.0.4: a 0.0.z version promises nothing, so only that patch is allowed.
fn caret_ceiling(partial: &Partial) -> Version {
    let major = partial.major.unwrap_or(0);
    match (major, partial.minor, partial.patch) {
        (0, Some(0), Some(patch)) => Version::new(0, 0, patch.saturating_add(1)),
        (0, Some(minor), Some(_)) => Version::new(0, minor.saturating_add(1), 0),
        (major, _, _) => Version::new(major.saturating_add(1), 0, 0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(text: &str) -> String {
        let comparator = Comparator::parse(text).unwrap();
        bounds(&comparator).iter().map(|bound| bound.to_string()).collect::<Vec<_>>().join(" ")
    }

    #[test]
    fn x_ranges() {
        assert_eq!(shown("1.2.3"), "=1.2.3");
        assert_eq!(shown("1.2"), ">=1.2.0 <1.3.0");
        assert_eq!(shown("1"), ">=1.0.0 <2.0.0");
        assert_eq!(shown("*"), ">=0.0.0");
        assert_eq!(shown(">*"), "<0.0.0-0");
    }

    #[test]
    fn inequalities_with_partial_versions() {
        assert_eq!(shown(">1.2"), ">=1.3.0");
        assert_eq!(shown(">=1.2"), ">=1.2.0");
        assert_eq!(shown("<1.2"), "<1.2.0");
        assert_eq!(shown("<=1.2"), "<1.3.0");
        assert_eq!(shown("<=1.2.3"), "<=1.2.3");
    }

    #[test]
    fn tilde() {
        assert_eq!(shown("~1.2.3"), ">=1.2.3 <1.3.0");
        assert_eq!(shown("~1.2"), ">=1.2.0 <1.3.0");
        assert_eq!(shown("~1"), ">=1.0.0 <2.0.0");
        assert_eq!(shown("~0.2.3"), ">=0.2.3 <0.3.0");
    }

    #[test]
    fn caret_on_major_versions() {
        assert_eq!(shown("^1.2.3"), ">=1.2.3 <2.0.0");
        assert_eq!(shown("^1.2"), ">=1.2.0 <2.0.0");
        assert_eq!(shown("^1"), ">=1.0.0 <2.0.0");
        assert_eq!(shown("^0.0.3"), ">=0.0.3 <0.0.4");
        assert_eq!(shown("^2.0.0-rc.1"), ">=2.0.0-rc.1 <3.0.0");
    }
}
