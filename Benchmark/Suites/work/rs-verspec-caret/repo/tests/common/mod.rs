//! Helpers the integration tests share.
#![allow(dead_code)]

use verspec::{Range, Version};

/// A version that must parse.
pub fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

/// A range that must parse.
pub fn r(text: &str) -> Range {
    Range::parse(text).unwrap_or_else(|error| panic!("{text}: {error}"))
}

/// Versions that must parse, in the order given.
pub fn versions(texts: &[&str]) -> Vec<Version> {
    texts.iter().map(|text| v(text)).collect()
}

/// Checks which versions a range matches and which it does not, naming the range and version that fail.
pub fn assert_matches(range: &str, yes: &[&str], no: &[&str]) {
    let parsed = r(range);
    for text in yes {
        assert!(parsed.matches(&v(text)), "{range} should match {text}");
    }
    for text in no {
        assert!(!parsed.matches(&v(text)), "{range} should not match {text}");
    }
}

/// Runs the command line and returns its status, standard output and standard error.
pub fn run(args: &[&str]) -> (i32, String, String) {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let status = verspec::cli::run(&args, &mut out, &mut err);
    (status, String::from_utf8(out).unwrap(), String::from_utf8(err).unwrap())
}
