// Runs a task's hidden Node tests and says, for each test, how it ended, and then the score. Node 22.18 or later,
// and nothing else.
//
// This script never imports the tests or the code under test. It learns which tests there are by reading the hidden
// test files: every test(), it(), describe() or suite() at the start of a line, with its name. Node's test runner
// runs each file in a process of its own, and this script reads each test's result from the runner as an event.
// What the tests print reaches the verifier's log, on standard error, and never the verdict.
//
// The verdict goes to standard output, which test-node.sh hands on to the verifier's channel: a line for each test,
// TEST <group> <status> <id>, then GROUP <name>: <passed>/<total> for each group, RESOLUTION FULL, PARTIAL or NO, and
// SCORE: <passed>/<total>. A test's id is its file's name and its own: "minor-units.target.test.ts > JPY …".
//
// Tests in *.target.test.* and *.keep.test.* form two groups: "target", what the task asks for, which fails before
// the change, and "keep", what worked before and must still work. Without them, the tests are in *.hidden.test.* and
// have no group. A target test counts only if it passed; a keep test also if it was skipped, as SWE-bench grades
// them; a test of no group only if it passed. A todo counts as skipped. The resolution is FULL when every test
// counts, PARTIAL when some target tests count and every keep test does, else NO.
//
// Exactly one result is required for each test the files name: a test without one failed. A test said twice, a
// passing test the files do not name, or hidden test files changed by the run mark the verdict as tampered with:
// none counts, and a line TAMPERED says why. Node checks each file's exit status against its results: a file whose
// process failed though its tests passed can't be graded, and its tests count as failed. A run past
// SHELLSTAR_TEST_SECONDS (600 without it) is ended, and the tests that did not report failed.
//
// Code under test runs in the tests' own process, so it could write a report there in the runner's own form, a pass
// for each test the files name, and end the process before a real test reports. So each file gets one test more
// for the run, last, named anew from random bytes and written into the copy of the file, never into the task's
// folder: the runner's own check test, which only passes. It must report once, as passed, in every file whose
// process ended well; else the verdict is tampered with. It is no test of the task's, and not counted.
import { run } from "node:test";
import { createHash, randomBytes } from "node:crypto";
import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const GROUPS = ["target", "keep"];
const EXTENSIONS = ["ts", "mts", "js", "mjs"];

function filesOf(kind) {
  return readdirSync(here).filter((name) => EXTENSIONS.some((extension) => name.endsWith(`.${kind}.test.${extension}`)))
    .sort().map((name) => join(here, name));
}
function groupOf(file) {
  return GROUPS.find((group) => basename(file).includes(`.${group}.test.`)) ?? null;
}

// The string a literal holds, from its opening quote at `start`; null for a template with a placeholder, or a
// literal that does not end.
function literal(text, start) {
  const quote = text[start];
  const simple = { n: "\n", t: "\t", r: "\r", b: "\b", f: "\f", v: "\v", 0: "\0" };
  let out = "";
  for (let i = start + 1; i < text.length; i++) {
    const c = text[i];
    if (c === quote) return out;
    if (quote === "`" && c === "$" && text[i + 1] === "{") return null;
    if (c === "\n" && quote !== "`") return null;
    if (c !== "\\") { out += c; continue; }
    const next = text[++i];
    if (next in simple) out += simple[next];
    else if (next === "\n") continue;
    else if (next === "x" || next === "u") {
      const braced = next === "u" && text[i + 1] === "{";
      const end = braced ? text.indexOf("}", i) : i + (next === "x" ? 2 : 4);
      const digits = braced ? text.slice(i + 2, end) : text.slice(i + 1, end + 1);
      if (!/^[0-9a-fA-F]+$/.test(digits)) return null;
      out += String.fromCodePoint(parseInt(digits, 16));
      i = end;
    } else out += next;
  }
  return null;
}

// The names of a file's top-level tests, and what could not be read.
function namesOf(file, problems) {
  const text = readFileSync(file, "utf8");
  const names = [];
  for (const match of text.matchAll(/^(?:test|it|describe|suite)(?:\.(?:skip|todo|only))?\(\s*/gm)) {
    const start = match.index + match[0].length;
    const name = `"'\``.includes(text[start]) ? literal(text, start) : null;
    if (name === null) problems.push(`${basename(file)}: a test's name at line ${text.slice(0, start).split("\n").length} can't be read`);
    else names.push(name);
  }
  return names;
}

function fingerprint() {
  const found = new Map();
  const walk = (folder) => {
    for (const name of readdirSync(folder)) {
      const path = join(folder, name);
      if (name === ".DS_Store" || name === "node_modules") continue;
      if (statSync(path).isDirectory()) walk(path);
      else found.set(path.slice(here.length + 1), createHash("sha256").update(readFileSync(path)).digest("hex"));
    }
  };
  walk(here);
  return found;
}

const grouped = [...filesOf("target"), ...filesOf("keep")];
const files = grouped.length > 0 ? grouped : filesOf("hidden");
const notes = [], tampered = [];
const expected = new Map();   // id -> { group, file }
const statuses = new Map();   // id -> status
const id = (file, name) => `${basename(file)} > ${String(name).replace(/\s*\n\s*/g, " ")}`;
for (const file of files) {
  for (const name of namesOf(file, notes)) {
    const key = id(file, name);
    if (expected.has(key)) notes.push(`${key} is named twice`);
    expected.set(key, { group: groupOf(file), file });
    statuses.set(key, "missing");
  }
}

// The runner's own check test, at the end of each file: an ES module imports node:test, CommonJS requires it.
const secret = randomBytes(8).toString("hex");
const check = `shellstar check ${secret}`;
const originals = new Map();
for (const file of files) {
  const text = readFileSync(file, "utf8");
  originals.set(file, text);
  const module = /\.m[jt]s$/.test(file) || (!/\.c[jt]s$/.test(file) && /^\s*(import|export)\s/m.test(text));
  writeFileSync(file, text + (text.endsWith("\n") ? "" : "\n") + (module
    ? `import { test as shellstarCheck${secret} } from "node:test";\nshellstarCheck${secret}(${JSON.stringify(check)}, () => {});\n`
    : `require("node:test").test(${JSON.stringify(check)}, () => {});\n`));
}
const checks = new Map(files.map((file) => [basename(file), []]));

let seconds = Number(process.env.SHELLSTAR_TEST_SECONDS || 600);
if (!Number.isFinite(seconds) || seconds < 1) seconds = 600;
const before = fingerprint();
const seen = new Set();
const failedFiles = new Map();
const controller = new AbortController();
let timedOut = false;
const timer = setTimeout(() => { timedOut = true; controller.abort(); }, seconds * 1000);
const log = (text) => process.stderr.write(text.endsWith("\n") ? text : text + "\n");
try {
  if (files.length > 0) {
    for await (const event of run({ files, concurrency: files.length, signal: controller.signal })) {
      const data = event.data ?? {};
      if (event.type === "test:stdout" || event.type === "test:stderr") { log(data.message ?? ""); continue; }
      if (event.type === "test:diagnostic" && data.nesting > 0) { log(`# ${data.message}`); continue; }
      if (event.type !== "test:pass" && event.type !== "test:fail") continue;
      const error = data.details?.error;
      const word = event.type === "test:fail" ? (data.todo !== undefined && data.todo !== false ? "skipped" : "failed")
        : (data.skip !== undefined && data.skip !== false) || (data.todo !== undefined && data.todo !== false) ? "skipped" : "passed";
      const indent = "    ".repeat(data.nesting ?? 0);
      log(`${indent}${word === "failed" ? "not ok" : "ok"} - ${data.name}${word === "skipped" ? " # SKIP" : ""}`);
      if (word === "failed" && error) log(String(error.cause?.stack ?? error.cause ?? error.message ?? error).split("\n").slice(0, 12).map((line) => `${indent}  ${line}`).join("\n"));
      if (data.nesting !== 0) continue;
      if (data.name === data.file) {
        // The file itself: its process failed, or it did not load.
        if (event.type === "test:fail") failedFiles.set(data.file, error?.exitCode !== undefined ? `exited with status ${error.exitCode}` : error?.failureType ?? "failed");
        continue;
      }
      if (data.name === check) { checks.get(basename(data.file ?? ""))?.push(word); continue; }
      const key = id(data.file ?? "", data.name);
      if (!expected.has(key)) {
        if (word === "failed") failedFiles.set(data.file, `failed a test the file does not name: ${data.name}`);
        else tampered.push(`the tests reported ${key}, which the hidden tests do not name`);
        continue;
      }
      if (seen.has(key)) { tampered.push(`the tests reported ${key} twice`); continue; }
      seen.add(key);
      statuses.set(key, word);
    }
  }
} catch (error) {
  notes.push(`the tests could not run: ${error?.message ?? error}`);
}
clearTimeout(timer);
if (timedOut) notes.push(`the tests ran past ${seconds} seconds and were ended`);

const after = fingerprint();
const changed = [...before].filter(([path, digest]) => after.get(path) !== digest).map(([path]) => path);
if (changed.length > 0) tampered.push(`hidden test files changed while the tests ran: ${changed.slice(0, 5).join(", ")}`);
for (const [file, text] of originals) writeFileSync(file, text);

// The check test missing from a file whose process failed, or from a run that was ended, says nothing more: the
// file's tests that did not report failed. Missing where the process ended well, the report was not the runner's.
const failedNames = new Set([...failedFiles.keys()].map((file) => basename(file)));
for (const [name, words] of checks) {
  if (words.length === 1 && words[0] === "passed") continue;
  const said = words.length === 0 ? "did not report" : words.length > 1 ? `reported ${words.length} times` : `reported ${words[0]}`;
  if (words.length <= 1 && (timedOut || failedNames.has(name))) notes.push(`the runner's own check test in ${name} ${said}`);
  else tampered.push(`the runner's own check test in ${name} ${said}, though its process ended well: the report was not the runner's`);
}

for (const [file, why] of failedFiles) {
  const mine = [...expected].filter(([, test]) => test.file === file).map(([key]) => key);
  if (mine.length > 0 && mine.every((key) => statuses.get(key) === "passed" || statuses.get(key) === "skipped")) {
    notes.push(`${basename(file)} ${why} though every test in it passed: each counts as failed`);
    for (const key of mine) statuses.set(key, "ungradeable");
  } else {
    notes.push(`${basename(file)} ${why}`);
  }
}
const missing = [...statuses].filter(([, word]) => word === "missing").map(([key]) => key);
if (missing.length > 0) notes.push(`${missing.length} tests never reported: ${missing.slice(0, 5).join("; ")}${missing.length > 5 ? " …" : ""}`);

const counts = (key) => {
  const word = statuses.get(key);
  return word === "passed" || (expected.get(key).group === "keep" && word === "skipped");
};
const keys = [...expected.keys()];
const rank = (key) => { const group = expected.get(key).group; return group ? GROUPS.indexOf(group) : GROUPS.length; };
keys.sort((a, b) => rank(a) - rank(b) || (a < b ? -1 : a > b ? 1 : 0));
const good = new Set(tampered.length > 0 ? [] : keys.filter(counts));
const lines = keys.map((key) => `TEST ${expected.get(key).group ?? "-"} ${statuses.get(key)} ${key}`);
if (tampered.length > 0) lines.push(`TAMPERED ${[...new Set(tampered)].join("; ").slice(0, 2000).replace(/\n/g, " ")}`);
if (grouped.length > 0) {
  for (const group of GROUPS) {
    const members = keys.filter((key) => expected.get(key).group === group);
    lines.push(`GROUP ${group}: ${members.filter((key) => good.has(key)).length}/${members.length}`);
  }
}
const target = keys.filter((key) => expected.get(key).group !== "keep");
const keep = keys.filter((key) => expected.get(key).group === "keep");
const resolution = keys.length > 0 && good.size === keys.length ? "FULL"
  : target.some((key) => good.has(key)) && keep.every((key) => good.has(key)) ? "PARTIAL" : "NO";
lines.push(`RESOLUTION ${resolution}`);
lines.push(`SCORE: ${good.size}/${keys.length}`);

for (const note of notes) log(`NOTE ${note}`);
log(lines.filter((line) => !line.startsWith("TEST ")).join("\n"));
process.stdout.write(lines.join("\n") + "\n");
process.exitCode = resolution === "FULL" ? 0 : 1;
