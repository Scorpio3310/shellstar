//! Identifiers: the dot-separated parts of a pre-release (`rc.1`) and of build metadata (`build.5`).

use std::cmp::Ordering;
use std::fmt;

/// One identifier, kept exactly as written. It is numeric when it is all ASCII digits.
///
/// A numeric identifier in a pre-release has no leading zero (`1.0.0-01` does not parse), so each number has one
/// way to be written; it may be of any size. Build metadata allows leading zeros (`+001`).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Identifier {
    text: String,
}

impl Identifier {
    pub(crate) fn new(text: String) -> Identifier {
        debug_assert!(!text.is_empty());
        Identifier { text }
    }

    /// The identifier as written.
    pub fn as_str(&self) -> &str {
        &self.text
    }

    /// Whether the identifier is a number: ASCII digits only.
    pub fn is_numeric(&self) -> bool {
        self.text.bytes().all(|b| b.is_ascii_digit())
    }
}

impl Ord for Identifier {
    /// Precedence, as SemVer 2.0.0 §11.4 orders identifiers: numbers compare as numbers, identifiers with letters
    /// or hyphens compare by their ASCII text, and a number ranks below any identifier that is not one.
    fn cmp(&self, other: &Self) -> Ordering {
        match (self.is_numeric(), other.is_numeric()) {
            (true, true) => numeric_order(&self.text, &other.text),
            (true, false) => Ordering::Less,
            (false, true) => Ordering::Greater,
            (false, false) => self.text.cmp(&other.text),
        }
    }
}

impl PartialOrd for Identifier {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

/// Orders two identifiers made of digits by their value. Values beyond u128 are compared by their number of digits,
/// then digit by digit; the same value written with more leading zeros (build metadata allows them) ranks higher,
/// so that only equal text is equal.
fn numeric_order(a: &str, b: &str) -> Ordering {
    let by_value = match (a.parse::<u128>(), b.parse::<u128>()) {
        (Ok(x), Ok(y)) => x.cmp(&y),
        (Ok(_), Err(_)) => Ordering::Less,
        (Err(_), Ok(_)) => Ordering::Greater,
        (Err(_), Err(_)) => {
            let (x, y) = (a.trim_start_matches('0'), b.trim_start_matches('0'));
            x.len().cmp(&y.len()).then_with(|| x.cmp(y))
        }
    };
    by_value.then_with(|| a.len().cmp(&b.len()))
}

impl fmt::Display for Identifier {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(text: &str) -> Identifier {
        Identifier::new(text.to_string())
    }

    #[test]
    fn numbers_rank_below_words() {
        assert!(id("7") < id("alpha"));
        assert!(id("alpha") > id("0"));
        assert!(id("x-1") > id("9"));
    }

    #[test]
    fn words_compare_as_ascii() {
        assert!(id("alpha") < id("beta"));
        assert!(id("RC") < id("rc"));
        assert!(id("beta") < id("beta-2"));
        assert_eq!(id("rc").cmp(&id("rc")), Ordering::Equal);
    }

    #[test]
    fn numeric_is_digits_only() {
        assert!(id("0").is_numeric());
        assert!(id("2026").is_numeric());
        assert!(!id("2a").is_numeric());
        assert!(!id("-1").is_numeric());
    }
}
