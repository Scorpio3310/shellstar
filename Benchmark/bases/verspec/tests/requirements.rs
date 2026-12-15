//! Requirements, dialects, overlapping ranges and resolving a manifest's dependencies.

mod common;

use common::{r, v};
use verspec::{resolve, Dialect, Problem, Published, Range, Requirement, RequirementError, Version};

#[test]
fn the_cargo_dialect_reads_a_bare_version_as_a_caret() {
    let cargo = |text: &str| Range::parse_with(text, Dialect::Cargo).unwrap();
    assert_eq!(cargo("1.2.3").explain(), ">=1.2.3 <2.0.0");
    assert_eq!(cargo("1.2").explain(), ">=1.2.0 <2.0.0");
    assert_eq!(cargo("=1.2.3").explain(), "=1.2.3");
    assert_eq!(cargo("1.2.*").explain(), ">=1.2.0 <1.3.0");
    assert_eq!(cargo("*").explain(), ">=0.0.0");
    assert_eq!(cargo(">=1.4, 1.5").explain(), ">=1.4.0 >=1.5.0 <2.0.0");
    assert_eq!(cargo("1.0.0 - 1.4").explain(), ">=1.0.0 <1.5.0");
    assert_eq!(r("1.2.3").explain(), "=1.2.3");
}

#[test]
fn requirements_parse_and_print() {
    let requirement = Requirement::parse("tokio@1.28").unwrap();
    assert_eq!(requirement.name, "tokio");
    assert!(requirement.matches(&v("1.35.1")));
    assert!(!requirement.matches(&v("2.0.0")));
    assert_eq!(requirement.to_string(), "tokio@^1.28");
    let exact = Requirement::parse_with("tokio@1.28.0", Dialect::Npm).unwrap();
    assert!(!exact.matches(&v("1.28.1")));
    assert_eq!("serde".parse::<Requirement>().unwrap().range, Range::any());
}

#[test]
fn requirement_errors() {
    assert_eq!(Requirement::parse(" @1").unwrap_err(), RequirementError::MissingName);
    assert_eq!(Requirement::parse("9lives").unwrap_err(), RequirementError::BadName { found: '9', position: 0 });
    assert_eq!(Requirement::parse("my pkg@1").unwrap_err(), RequirementError::BadName { found: ' ', position: 2 });
    let error = Requirement::parse("serde@^1.0.x.1").unwrap_err();
    assert_eq!(error.position(), 12);
    assert!(matches!(error, RequirementError::Range { ref name, offset: 6, .. } if name == "serde"));
}

#[test]
fn satisfiable_or_not() {
    assert!(r("^1.2").is_satisfiable());
    assert!(r(">=2 <1 || 3.x").is_satisfiable());
    assert!(!r(">=2 <1").is_satisfiable());
    assert!(!r(">*").is_satisfiable());
    assert!(!r(">1.2.3 <=1.2.3").is_satisfiable());
    assert!(r(">=1.2.3 <=1.2.3").is_satisfiable());
}

#[test]
fn ranges_that_overlap() {
    for (a, b, overlap) in [
        ("^1.2", ">=1.9", true),
        ("^1.2", ">=2", false),
        ("~1.2", "~1.3", false),
        ("1.x", "1.4.2", true),
        ("<1.4.2", "1.4.2", false),
        ("<=1.4.2", "1.4.2", true),
        ("^1.2 || ^3", "3.1 - 3.2", true),
        (">=1.0.0 <1.0.0", "*", false),
        ("*", "^7.1.0", true),
    ] {
        assert_eq!(r(a).intersects(&r(b)), overlap, "{a} and {b}");
        assert_eq!(r(b).intersects(&r(a)), overlap, "{b} and {a}");
    }
}

fn registry() -> Published {
    let mut published = Published::new();
    for version in ["1.0.0", "1.4.0", "1.4.3", "2.0.0", "2.1.0-beta.1"] {
        published.publish("clap", v(version));
    }
    published.publish("clap", v("1.4.3"));
    for version in ["3.0.0", "3.2.1"] {
        published.publish("log", v(version));
    }
    published
}

#[test]
fn publishing() {
    let published = registry();
    assert_eq!(published.versions("clap").len(), 5);
    assert_eq!(published.names().collect::<Vec<_>>(), ["clap", "log"]);
    let read = Published::from_index("clap 1.0.0 1.4.0 1.4.3 2.0.0 2.1.0-beta.1 1.4.3\nlog 3.0.0 3.2.1\n").unwrap();
    assert_eq!(read, published);
}

#[test]
fn resolving_picks_the_highest_release_each_requirement_allows() {
    let manifest: Vec<Requirement> = ["log", "clap@1.2", "clap@<1.4.3"].iter().map(|t| t.parse().unwrap()).collect();
    let chosen = resolve(&manifest, &registry()).unwrap();
    assert_eq!(chosen, [("clap".to_string(), Version::new(1, 4, 0)), ("log".to_string(), Version::new(3, 2, 1))]);

    let manifest = [Requirement::parse("clap@>=2.1.0-beta.0").unwrap()];
    assert_eq!(resolve(&manifest, &registry()).unwrap()[0].1, v("2.1.0-beta.1"));
}

#[test]
fn resolving_names_every_problem() {
    let manifest: Vec<Requirement> =
        ["clap@^1", "clap@>=2", "log@4", "regex@1"].iter().map(|t| t.parse().unwrap()).collect();
    let problems = resolve(&manifest, &registry()).unwrap_err().problems;
    assert_eq!(problems.len(), 3);
    assert_eq!(problems[0], Problem::Conflict { name: "clap".into(), first: r("^1"), second: r(">=2") });
    assert!(matches!(&problems[1], Problem::NoMatch { name, latest: Some(latest), .. } if name == "log" && *latest == v("3.2.1")));
    assert_eq!(problems[2].to_string(), "regex: nothing published");
}
