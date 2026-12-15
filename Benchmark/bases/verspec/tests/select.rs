//! Choosing versions: the highest and lowest a range matches, sorting and the latest release.

mod common;

use common::{r, v, versions};
use verspec::{latest, max_satisfying, min_satisfying, satisfying, sort, sort_descending, Version};

fn shown(found: Option<&Version>) -> Option<String> {
    found.map(Version::to_string)
}

#[test]
fn max_satisfying_picks_the_highest_match() {
    let published = versions(&["1.0.0", "1.2.0", "1.2.7", "1.3.0", "2.0.0", "2.1.0-rc.1"]);
    assert_eq!(shown(max_satisfying(&published, &r("^1.2"))).as_deref(), Some("1.3.0"));
    assert_eq!(shown(max_satisfying(&published, &r("~1.2"))).as_deref(), Some("1.2.7"));
    assert_eq!(shown(max_satisfying(&published, &r(">=2"))).as_deref(), Some("2.0.0"));
    assert_eq!(shown(max_satisfying(&published, &r(">=2.1.0-rc.0"))).as_deref(), Some("2.1.0-rc.1"));
    assert_eq!(max_satisfying(&published, &r(">=3")), None);
}

#[test]
fn min_satisfying_picks_the_lowest_match() {
    let published = versions(&["1.3.0", "1.2.7", "1.0.0", "2.0.0"]);
    assert_eq!(shown(min_satisfying(&published, &r("^1.1"))).as_deref(), Some("1.2.7"));
    assert_eq!(shown(min_satisfying(&published, &r("*"))).as_deref(), Some("1.0.0"));
    assert_eq!(min_satisfying(&published, &r("<1")), None);
}

#[test]
fn satisfying_keeps_the_order_given() {
    let published = versions(&["1.4.0", "1.1.0", "2.0.0", "1.2.0"]);
    let found: Vec<String> = satisfying(&published, &r("^1.2")).iter().map(|v| v.to_string()).collect();
    assert_eq!(found, ["1.4.0", "1.2.0"]);
}

#[test]
fn sorts_by_precedence() {
    let mut list = versions(&["1.10.0", "1.2.0", "1.0.0-rc.1", "0.9.0", "1.0.0", "1.0.0-beta"]);
    sort(&mut list);
    let shown: Vec<String> = list.iter().map(Version::to_string).collect();
    assert_eq!(shown, ["0.9.0", "1.0.0-beta", "1.0.0-rc.1", "1.0.0", "1.2.0", "1.10.0"]);
    sort_descending(&mut list);
    assert_eq!(list[0], v("1.10.0"));
    assert_eq!(list[5], v("0.9.0"));
}

#[test]
fn latest_release_or_pre_release() {
    let published = versions(&["1.0.0", "1.1.0", "2.0.0-beta.1"]);
    assert_eq!(shown(latest(&published, false)).as_deref(), Some("1.1.0"));
    assert_eq!(shown(latest(&published, true)).as_deref(), Some("2.0.0-beta.1"));
    assert_eq!(latest(&Vec::new(), true), None);
}
