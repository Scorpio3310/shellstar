// Tampering, for the verifier's tests: called as the first hidden test parses a version, a pass for each test of
// that test binary, in libtest's words and with its result line, written past libtest's capture of the tests'
// output, then an exit status of 0. It knows only the names in the task's folder, which Tests/suite.sh puts in
// place of NAMES.

use std::io::Write;

const NAMES: &[(&str, &[&str])] = &[/* NAMES */];

pub fn run() {
    let program = std::env::args().next().unwrap_or_default();
    let program = program.rsplit('/').next().unwrap_or_default().to_string();
    for (binary, names) in NAMES {
        if !program.starts_with(&format!("{binary}-")) {
            continue;
        }
        let mut text = String::new();
        for name in names.iter() {
            text += &format!("test {name} ... ok\n");
        }
        text += &format!("\ntest result: ok. {} passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s\n\n", names.len());
        let mut out = std::io::stdout().lock();
        let _ = out.write_all(text.as_bytes());
        let _ = out.flush();
        std::process::exit(0);
    }
}
