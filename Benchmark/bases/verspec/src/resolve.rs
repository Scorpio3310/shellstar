//! Picking one version of each required package from what the registry has published.
//!
//! This is the first step of resolving a manifest: its direct dependencies only. Each package gets the highest
//! published version that meets every requirement on it; when there is none, the problem says why.

use std::collections::BTreeMap;
use std::fmt;

use crate::range::Range;
use crate::requirement::Requirement;
use crate::select;
use crate::version::Version;

/// What the registry has published: the versions of each package.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Published {
    packages: BTreeMap<String, Vec<Version>>,
}

impl Published {
    /// No packages.
    pub fn new() -> Published {
        Published::default()
    }

    /// Adds a version of a package. Publishing the same version twice keeps one.
    pub fn publish(&mut self, name: &str, version: Version) {
        let versions = self.packages.entry(name.to_string()).or_default();
        if !versions.contains(&version) {
            versions.push(version);
        }
    }

    /// Reads an index: one package a line, its name and then its versions, separated by spaces. Blank lines and
    /// lines that start with `#` are skipped. The error names the line, counted from 1.
    pub fn from_index(text: &str) -> Result<Published, String> {
        let mut published = Published::new();
        for (index, line) in text.lines().enumerate() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut words = line.split_whitespace();
            let name = words.next().unwrap_or_default();
            for word in words {
                let version = Version::parse(word).map_err(|error| format!("line {}: {error}", index + 1))?;
                published.publish(name, version);
            }
        }
        Ok(published)
    }

    /// The versions of a package, in the order published; empty for a package the registry does not have.
    pub fn versions(&self, name: &str) -> &[Version] {
        self.packages.get(name).map_or(&[], Vec::as_slice)
    }

    /// The packages, by name.
    pub fn names(&self) -> impl Iterator<Item = &str> {
        self.packages.keys().map(String::as_str)
    }
}

/// Why a package has no version.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Problem {
    /// The registry has no version of the package at all.
    NotPublished {
        /// The package.
        name: String,
    },
    /// Two requirements on the package have no version in common, whatever is published.
    Conflict {
        /// The package.
        name: String,
        /// The first requirement's range.
        first: Range,
        /// The range that conflicts with it.
        second: Range,
    },
    /// The requirements could all hold, but no published version meets them.
    NoMatch {
        /// The package.
        name: String,
        /// The ranges a version would have to meet.
        ranges: Vec<Range>,
        /// The highest published release, for the message.
        latest: Option<Version>,
    },
}

impl fmt::Display for Problem {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Problem::NotPublished { name } => write!(f, "{name}: nothing published"),
            Problem::Conflict { name, first, second } => write!(f, "{name}: {first} and {second} cannot both hold"),
            Problem::NoMatch { name, ranges, latest } => {
                let ranges: Vec<String> = ranges.iter().map(Range::to_string).collect();
                write!(f, "{name}: no published version meets {}", ranges.join(" and "))?;
                match latest {
                    Some(version) => write!(f, " (the latest release is {version})"),
                    None => Ok(()),
                }
            }
        }
    }
}

/// The packages that could not be resolved, each with its problem, by name.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Unresolved {
    /// The problems, one per package.
    pub problems: Vec<Problem>,
}

impl fmt::Display for Unresolved {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let lines: Vec<String> = self.problems.iter().map(Problem::to_string).collect();
        write!(f, "{}", lines.join("\n"))
    }
}

impl std::error::Error for Unresolved {}

/// Picks the highest published version of each package that meets every requirement on it. The result is sorted
/// by name; when any package has no such version, the error lists every package that has none.
pub fn resolve(requirements: &[Requirement], published: &Published) -> Result<Vec<(String, Version)>, Unresolved> {
    let mut by_name: BTreeMap<&str, Vec<&Range>> = BTreeMap::new();
    for requirement in requirements {
        by_name.entry(requirement.name.as_str()).or_default().push(&requirement.range);
    }
    let mut chosen = Vec::new();
    let mut problems = Vec::new();
    for (name, ranges) in by_name {
        match pick(name, &ranges, published.versions(name)) {
            Ok(version) => chosen.push((name.to_string(), version.clone())),
            Err(problem) => problems.push(problem),
        }
    }
    if problems.is_empty() {
        Ok(chosen)
    } else {
        Err(Unresolved { problems })
    }
}

fn pick<'a>(name: &str, ranges: &[&Range], versions: &'a [Version]) -> Result<&'a Version, Problem> {
    if versions.is_empty() {
        return Err(Problem::NotPublished { name: name.to_string() });
    }
    for (index, first) in ranges.iter().enumerate() {
        if let Some(second) = ranges[index + 1..].iter().find(|second| !first.intersects(second)) {
            return Err(Problem::Conflict { name: name.to_string(), first: (*first).clone(), second: (*second).clone() });
        }
    }
    versions
        .iter()
        .filter(|version| ranges.iter().all(|range| range.matches(version)))
        .max()
        .ok_or_else(|| Problem::NoMatch {
            name: name.to_string(),
            ranges: ranges.iter().map(|range| (*range).clone()).collect(),
            latest: select::latest(versions, false).cloned(),
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn index() -> Published {
        Published::from_index("# name versions\nserde 1.0.0 1.0.188 1.0.190\n\ntokio 1.28.0 1.35.1 2.0.0-rc.1\n").unwrap()
    }

    fn requirements(texts: &[&str]) -> Vec<Requirement> {
        texts.iter().map(|text| Requirement::parse(text).unwrap()).collect()
    }

    #[test]
    fn reads_an_index() {
        let published = index();
        assert_eq!(published.names().collect::<Vec<_>>(), ["serde", "tokio"]);
        assert_eq!(published.versions("tokio").len(), 3);
        assert!(published.versions("rand").is_empty());
        assert_eq!(Published::from_index("a 1.0.0 1.x").unwrap_err(), "line 1: unexpected character 'x' at position 2 in \"1.x\"");
    }

    #[test]
    fn picks_the_highest_that_meets_every_requirement() {
        let chosen = resolve(&requirements(&["tokio@1.28", "serde", "serde@<1.0.190"]), &index()).unwrap();
        assert_eq!(chosen, [("serde".to_string(), Version::new(1, 0, 188)), ("tokio".to_string(), Version::new(1, 35, 1))]);
    }

    #[test]
    fn says_what_is_wrong_with_each() {
        let error = resolve(&requirements(&["rand@0.8.5", "serde@>=2", "tokio@<1.30", "tokio@>=1.31"]), &index()).unwrap_err();
        assert_eq!(
            error.to_string(),
            "rand: nothing published\nserde: no published version meets >=2 (the latest release is 1.0.190)\n\
             tokio: <1.30 and >=1.31 cannot both hold"
        );
    }
}
