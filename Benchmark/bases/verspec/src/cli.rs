//! The `verspec` command, as a function: the binary calls it with its arguments and streams, the tests with
//! buffers.

use std::io::{self, Write};

use crate::error::ParseError;
use crate::range::Range;
use crate::select;
use crate::version::Version;

/// What `verspec help` prints.
pub const USAGE: &str = "\
usage: verspec <command> [arguments]

commands:
  check VERSION...          say whether each is a valid version
  sort [--reverse] VERSION...
                            print the versions lowest first (highest first with --reverse)
  match RANGE VERSION...    print the versions the range matches, in the order given
  max RANGE VERSION...      print the highest version the range matches
  min RANGE VERSION...      print the lowest version the range matches
  explain RANGE             print the range as primitive bounds
  help                      print this
";

/// Runs one command. The exit status is 0 when the command did what it was asked; 1 when no version matched
/// (`match`, `max`, `min`) or one was not valid (`check`); 2 for a usage error or a version or range that does
/// not parse, with one line on `err` that says why.
pub fn run(args: &[String], out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    match dispatch(args, out) {
        Ok(status) => status,
        Err(Failure::Usage(message)) => {
            let _ = writeln!(err, "verspec: {message}");
            let _ = writeln!(err, "(see `verspec help`)");
            2
        }
        Err(Failure::Parse(error)) => {
            let _ = writeln!(err, "verspec: {error}");
            2
        }
        Err(Failure::Io(error)) => {
            let _ = writeln!(err, "verspec: {error}");
            1
        }
    }
}

enum Failure {
    Usage(String),
    Parse(ParseError),
    Io(io::Error),
}

impl From<ParseError> for Failure {
    fn from(error: ParseError) -> Failure {
        Failure::Parse(error)
    }
}

impl From<io::Error> for Failure {
    fn from(error: io::Error) -> Failure {
        Failure::Io(error)
    }
}

fn usage(message: &str) -> Failure {
    Failure::Usage(message.to_string())
}

fn dispatch(args: &[String], out: &mut dyn Write) -> Result<i32, Failure> {
    let (command, rest) = match args.split_first() {
        Some((command, rest)) => (command.as_str(), rest),
        None => return Err(usage("no command given")),
    };
    match command {
        "help" | "-h" | "--help" => {
            out.write_all(USAGE.as_bytes())?;
            Ok(0)
        }
        "check" => check(rest, out),
        "sort" => sort(rest, out),
        "match" => matching(rest, out),
        "max" => pick(rest, out, Pick::Highest),
        "min" => pick(rest, out, Pick::Lowest),
        "explain" => explain(rest, out),
        other => Err(Failure::Usage(format!("unknown command: {other}"))),
    }
}

/// `verspec check 1.2.3 1.2` prints `1.2.3: ok` and `1.2: unexpected end at position 3`.
fn check(args: &[String], out: &mut dyn Write) -> Result<i32, Failure> {
    if args.is_empty() {
        return Err(usage("check needs at least one version"));
    }
    let mut status = 0;
    for text in args {
        match Version::parse(text) {
            Ok(_) => writeln!(out, "{text}: ok")?,
            Err(error) => {
                writeln!(out, "{text}: {} at position {}", error.kind(), error.position())?;
                status = 1;
            }
        }
    }
    Ok(status)
}

fn versions(texts: &[String]) -> Result<Vec<Version>, Failure> {
    texts.iter().map(|text| Version::parse(text).map_err(Failure::from)).collect()
}

fn sort(args: &[String], out: &mut dyn Write) -> Result<i32, Failure> {
    let reverse = args.iter().any(|arg| arg == "--reverse" || arg == "-r");
    let texts: Vec<String> = args.iter().filter(|arg| !arg.starts_with('-')).cloned().collect();
    if let Some(flag) = args.iter().find(|arg| arg.starts_with('-') && *arg != "--reverse" && *arg != "-r") {
        return Err(Failure::Usage(format!("sort takes --reverse, not {flag}")));
    }
    if texts.is_empty() {
        return Err(usage("sort needs at least one version"));
    }
    let mut list = versions(&texts)?;
    if reverse {
        select::sort_descending(&mut list);
    } else {
        select::sort(&mut list);
    }
    for version in &list {
        writeln!(out, "{version}")?;
    }
    Ok(0)
}

/// The range and the versions of `match`, `max` and `min`.
fn range_and_versions(args: &[String], command: &str) -> Result<(Range, Vec<Version>), Failure> {
    match args.split_first() {
        Some((range, texts)) if !texts.is_empty() => Ok((Range::parse(range)?, versions(texts)?)),
        _ => Err(Failure::Usage(format!("{command} needs a range and at least one version"))),
    }
}

fn matching(args: &[String], out: &mut dyn Write) -> Result<i32, Failure> {
    let (range, list) = range_and_versions(args, "match")?;
    let found = select::satisfying(&list, &range);
    for version in &found {
        writeln!(out, "{version}")?;
    }
    Ok(if found.is_empty() { 1 } else { 0 })
}

enum Pick {
    Highest,
    Lowest,
}

fn pick(args: &[String], out: &mut dyn Write, which: Pick) -> Result<i32, Failure> {
    let (range, list) = range_and_versions(args, if matches!(which, Pick::Highest) { "max" } else { "min" })?;
    let found = match which {
        Pick::Highest => select::max_satisfying(&list, &range),
        Pick::Lowest => select::min_satisfying(&list, &range),
    };
    match found {
        Some(version) => {
            writeln!(out, "{version}")?;
            Ok(0)
        }
        None => Ok(1),
    }
}

fn explain(args: &[String], out: &mut dyn Write) -> Result<i32, Failure> {
    match args {
        [range] => {
            writeln!(out, "{}", Range::parse(range)?.explain())?;
            Ok(0)
        }
        _ => Err(usage("explain needs one range")),
    }
}
