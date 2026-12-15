//! verspec: versions and version ranges for the Crate Yard package manager.
//!
//! [`Version`] is a [Semantic Versioning 2.0.0](https://semver.org) version. [`Range`] is what a dependency
//! accepts, in the syntax npm and Cargo share: `^1.2.3`, `~1.2`, `>=1.0.0, <2.0.0`, `1.x || 2.0.0 - 2.3`.
//!
//! ```
//! use verspec::{max_satisfying, Range, Version};
//!
//! let range = Range::parse("^1.2.3").unwrap();
//! assert!(range.matches(&Version::parse("1.9.0").unwrap()));
//! assert!(!range.matches(&Version::parse("2.0.0").unwrap()));
//!
//! let published: Vec<Version> = ["1.2.0", "1.4.1", "2.0.0"].iter().map(|v| v.parse().unwrap()).collect();
//! assert_eq!(max_satisfying(&published, &range).unwrap().to_string(), "1.4.1");
//! ```
//!
//! Parsing is strict about versions (`Version::parse("v1.2")` is an error that says where) and forgiving about
//! ranges (spaces, a `v`, `=`, commas). Every range turns into primitive bounds when it is parsed
//! ([`Range::explain`] shows them); docs/ranges.md lists what each form turns into.

#![forbid(unsafe_code)]
#![warn(missing_docs)]

mod bound;
pub mod cli;
mod comparator;
mod desugar;
mod dialect;
mod error;
mod identifier;
mod interval;
mod metadata;
mod partial;
mod prerelease;
mod range;
mod requirement;
mod resolve;
mod scanner;
mod select;
mod version;

pub use bound::{Bound, BoundOp};
pub use comparator::{Comparator, Op};
pub use dialect::Dialect;
pub use error::{ErrorKind, ParseError};
pub use identifier::Identifier;
pub use metadata::BuildMetadata;
pub use partial::Partial;
pub use prerelease::Prerelease;
pub use range::{ComparatorSet, Range};
pub use requirement::{Requirement, RequirementError};
pub use resolve::{resolve, Problem, Published, Unresolved};
pub use select::{latest, max_satisfying, min_satisfying, satisfying, sort, sort_descending};
pub use version::Version;
