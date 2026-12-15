//! Primitive bounds, what every range comes down to: `>=1.2.0`, `<2.0.0`, `=1.4.1`.

use std::cmp::Ordering;
use std::fmt;

use crate::prerelease::Prerelease;
use crate::version::Version;

/// The relation of a primitive bound.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum BoundOp {
    /// `=`: the same precedence.
    Eq,
    /// `>`
    Gt,
    /// `>=`
    Ge,
    /// `<`
    Lt,
    /// `<=`
    Le,
}

impl BoundOp {
    /// The operator as ranges write it.
    pub fn symbol(self) -> &'static str {
        match self {
            BoundOp::Eq => "=",
            BoundOp::Gt => ">",
            BoundOp::Ge => ">=",
            BoundOp::Lt => "<",
            BoundOp::Le => "<=",
        }
    }
}

/// A relation to one whole version. Bounds compare by precedence, so build metadata never matters.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Bound {
    /// The relation.
    pub op: BoundOp,
    /// The version it relates to.
    pub version: Version,
}

impl Bound {
    /// A bound: `Bound::new(BoundOp::Ge, Version::new(1, 2, 0))` is `>=1.2.0`.
    pub fn new(op: BoundOp, version: Version) -> Bound {
        Bound { op, version }
    }

    /// The bound every version meets: `>=0.0.0`. (Pre-releases still need a bound that names them.)
    pub fn any() -> Bound {
        Bound::new(BoundOp::Ge, Version::new(0, 0, 0))
    }

    /// A bound no version meets: `<0.0.0-0`, since 0.0.0-0 is the lowest version there is.
    pub fn none() -> Bound {
        let lowest = Version { pre: Prerelease::new("0").expect("0 is a pre-release"), ..Version::new(0, 0, 0) };
        Bound::new(BoundOp::Lt, lowest)
    }

    /// Whether a version meets this bound, by precedence alone. Ranges add the pre-release rule on top
    /// (`Range::matches`).
    pub fn admits(&self, version: &Version) -> bool {
        let order = version.cmp_precedence(&self.version);
        match self.op {
            BoundOp::Eq => order == Ordering::Equal,
            BoundOp::Gt => order == Ordering::Greater,
            BoundOp::Ge => order != Ordering::Less,
            BoundOp::Lt => order == Ordering::Less,
            BoundOp::Le => order != Ordering::Greater,
        }
    }
}

impl fmt::Display for Bound {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}{}", self.op.symbol(), self.version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(text: &str) -> Version {
        Version::parse(text).unwrap()
    }

    #[test]
    fn relations() {
        let at = v("1.2.0");
        assert!(Bound::new(BoundOp::Ge, at.clone()).admits(&v("1.2.0")));
        assert!(!Bound::new(BoundOp::Gt, at.clone()).admits(&v("1.2.0")));
        assert!(Bound::new(BoundOp::Lt, at.clone()).admits(&v("1.1.9")));
        assert!(Bound::new(BoundOp::Le, at.clone()).admits(&v("1.2.0+build")));
        assert!(Bound::new(BoundOp::Eq, at).admits(&v("1.2.0+build")));
    }

    #[test]
    fn none_admits_nothing() {
        for text in ["0.0.0", "0.0.0-0", "0.0.0-alpha", "1.0.0"] {
            assert!(!Bound::none().admits(&v(text)), "{text}");
        }
        assert_eq!(Bound::none().to_string(), "<0.0.0-0");
        assert_eq!(Bound::any().to_string(), ">=0.0.0");
    }
}
