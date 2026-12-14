#!/bin/sh
":" //; [ -f "$SHELLSTAR_BROWSER_HELPER" ] && [ -x "$SHELLSTAR_BROWSER_HELPER" ] && exec "$SHELLSTAR_BROWSER_HELPER" --browser "$1"; exec /usr/bin/open "$1"

// BROWSER for the programs in a chat in Shellstar. It is a shell script, as Python's webbrowser and gh run `$BROWSER <url>`,
// and a Node script, as Vite and Create React App run a BROWSER that ends in .js with `node <script> <url>`. The shell
// runs the line above and never reads further; Node takes that line for a string and a comment. Either way the page
// goes to shellstar-browser, which opens a page on this Mac beside the chat and anything else in the person's browser.
const { spawnSync } = require("child_process");
const fs = require("fs");

// Vite and Create React App put their own words first: the address is the last one.
const address = process.argv.length > 2 ? process.argv[process.argv.length - 1] : "";
const helper = process.env.SHELLSTAR_BROWSER_HELPER || "";
let runnable;
try {
    runnable = fs.statSync(helper).isFile();
    fs.accessSync(helper, fs.constants.X_OK);
} catch {
    runnable = false;
}
const [program, words] = runnable ? [helper, ["--browser", address]] : ["/usr/bin/open", [address]];
// No shell: the address stays one word, whatever it holds.
const result = spawnSync(program, words, { stdio: "inherit" });
if (result.error) {
    console.error(`shellstar-open: ${program} does not start: ${result.error.message}`);
    process.exit(127);
}
process.exit(result.status ?? 1);
