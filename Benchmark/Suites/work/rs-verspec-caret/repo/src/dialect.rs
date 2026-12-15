//! Dialects: npm and Cargo write ranges the same way but read a version without an operator differently.

/// How to read a range. Only a comparator with no operator and no wildcard differs:
///
/// | Range | `Npm` | `Cargo` |
/// | --- | --- | --- |
/// | `1.2.3` | `=1.2.3` | `^1.2.3` |
/// | `1.2` | `>=1.2.0 <1.3.0` | `^1.2` |
/// | `1.2.*` | `>=1.2.0 <1.3.0` | `>=1.2.0 <1.3.0` |
/// | `=1.2.3` | `=1.2.3` | `=1.2.3` |
///
/// Crate Yard manifests use `Cargo`; lock files and the command line use `Npm`, the default.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum Dialect {
    /// A bare version is that version, and a bare partial version an x-range.
    #[default]
    Npm,
    /// A bare version, whole or partial, is a caret requirement, unless it has a wildcard.
    Cargo,
}

impl Dialect {
    /// The dialect by name: `npm` or `cargo`.
    pub fn from_name(name: &str) -> Option<Dialect> {
        match name {
            "npm" => Some(Dialect::Npm),
            "cargo" => Some(Dialect::Cargo),
            _ => None,
        }
    }

    /// The dialect's name.
    pub fn name(self) -> &'static str {
        match self {
            Dialect::Npm => "npm",
            Dialect::Cargo => "cargo",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        for dialect in [Dialect::Npm, Dialect::Cargo] {
            assert_eq!(Dialect::from_name(dialect.name()), Some(dialect));
        }
        assert_eq!(Dialect::from_name("pip"), None);
        assert_eq!(Dialect::default(), Dialect::Npm);
    }
}
