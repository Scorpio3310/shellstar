//! Choosing among versions: what a range matches, the highest or lowest of it, and versions in order.
//!
//! Everything here orders versions the way `Version`'s `Ord` does: by precedence, with build metadata breaking
//! ties.

use crate::range::Range;
use crate::version::Version;

/// The highest version the range matches, if any. This is what a resolver picks for a dependency.
pub fn max_satisfying<'a, I>(versions: I, range: &Range) -> Option<&'a Version>
where
    I: IntoIterator<Item = &'a Version>,
{
    versions.into_iter().filter(|version| range.matches(version)).max()
}

/// The lowest version the range matches, if any. `--minimal-versions` builds use this.
pub fn min_satisfying<'a, I>(versions: I, range: &Range) -> Option<&'a Version>
where
    I: IntoIterator<Item = &'a Version>,
{
    versions.into_iter().filter(|version| range.matches(version)).min()
}

/// The versions the range matches, in the order given.
pub fn satisfying<'a, I>(versions: I, range: &Range) -> Vec<&'a Version>
where
    I: IntoIterator<Item = &'a Version>,
{
    versions.into_iter().filter(|version| range.matches(version)).collect()
}

/// Sorts versions lowest first.
pub fn sort(versions: &mut [Version]) {
    versions.sort();
}

/// Sorts versions highest first, as a registry lists them.
pub fn sort_descending(versions: &mut [Version]) {
    versions.sort_by(|a, b| b.cmp(a));
}

/// The highest version: of the releases only, or of every version when `prereleases` is true.
pub fn latest<'a, I>(versions: I, prereleases: bool) -> Option<&'a Version>
where
    I: IntoIterator<Item = &'a Version>,
{
    versions.into_iter().filter(|version| prereleases || !version.is_prerelease()).max()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn versions(texts: &[&str]) -> Vec<Version> {
        texts.iter().map(|text| Version::parse(text).unwrap()).collect()
    }

    #[test]
    fn highest_and_lowest() {
        let list = versions(&["1.0.0", "1.4.2", "2.0.0", "1.3.9"]);
        let range = Range::parse("^1.1").unwrap();
        assert_eq!(max_satisfying(&list, &range).map(Version::to_string).as_deref(), Some("1.4.2"));
        assert_eq!(min_satisfying(&list, &range).map(Version::to_string).as_deref(), Some("1.3.9"));
        assert_eq!(max_satisfying(&list, &Range::parse(">3").unwrap()), None);
    }

    #[test]
    fn latest_release() {
        let list = versions(&["1.0.0", "2.0.0-rc.1", "1.9.0"]);
        assert_eq!(latest(&list, false).map(Version::to_string).as_deref(), Some("1.9.0"));
        assert_eq!(latest(&list, true).map(Version::to_string).as_deref(), Some("2.0.0-rc.1"));
    }
}
