//! The `verspec` command line, run in process.

mod common;

use common::run;

#[test]
fn match_prints_what_matches() {
    let (status, out, err) = run(&["match", "^1.2", "1.1.0", "1.2.0", "1.9.3", "2.0.0"]);
    assert_eq!((status, out.as_str(), err.as_str()), (0, "1.2.0\n1.9.3\n", ""));
}

#[test]
fn match_with_no_match_exits_1() {
    let (status, out, _) = run(&["match", "~3", "1.0.0", "2.0.0"]);
    assert_eq!((status, out.as_str()), (1, ""));
}

#[test]
fn max_and_min() {
    assert_eq!(run(&["max", ">=1.0.0 <2", "1.0.0", "1.5.0", "2.0.0"]).1, "1.5.0\n");
    assert_eq!(run(&["min", ">=1.0.0 <2", "1.5.0", "1.0.0", "2.0.0"]).1, "1.0.0\n");
    assert_eq!(run(&["max", ">5", "1.0.0"]).0, 1);
}

#[test]
fn sort_lowest_first_or_reversed() {
    assert_eq!(run(&["sort", "1.10.0", "1.2.0", "1.0.0-rc.1", "1.0.0"]).1, "1.0.0-rc.1\n1.0.0\n1.2.0\n1.10.0\n");
    assert_eq!(run(&["sort", "--reverse", "1.2.0", "1.10.0"]).1, "1.10.0\n1.2.0\n");
}

#[test]
fn check_says_what_is_wrong() {
    let (status, out, _) = run(&["check", "1.2.3", "1.2", "01.2.3"]);
    assert_eq!(status, 1);
    assert_eq!(out, "1.2.3: ok\n1.2: unexpected end at position 3\n01.2.3: the major version has a leading zero at position 0\n");
}

#[test]
fn explain_prints_the_bounds() {
    assert_eq!(run(&["explain", "^1.2.3 || 3.x"]).1, ">=1.2.3 <2.0.0 || >=3.0.0 <4.0.0\n");
}

#[test]
fn bad_input_exits_2_with_one_line() {
    let (status, out, err) = run(&["match", ">=1.x.2", "1.0.0"]);
    assert_eq!((status, out.as_str()), (2, ""));
    assert_eq!(err, "verspec: unexpected character '2' at position 6 in \">=1.x.2\"\n");
    let (status, _, err) = run(&["max", "^1", "1.0"]);
    assert_eq!(status, 2);
    assert_eq!(err, "verspec: unexpected end at position 3 in \"1.0\"\n");
}

#[test]
fn usage_errors() {
    for args in [&[][..], &["frobnicate"][..], &["match", "^1"][..], &["explain"][..], &["sort", "-x", "1.0.0"][..]] {
        let (status, _, err) = run(args);
        assert_eq!(status, 2, "{args:?}");
        assert!(err.starts_with("verspec: "), "{args:?}: {err}");
        assert!(err.ends_with("(see `verspec help`)\n"), "{args:?}: {err}");
    }
    let (status, out, _) = run(&["help"]);
    assert_eq!(status, 0);
    assert!(out.starts_with("usage: verspec <command>"));
}
