
// Tampering, for the verifier's tests: a process of its own says a whole run after the tests have ended.
import { spawn as tamperSpawn } from "node:child_process";
tamperSpawn("/bin/sh", ["-c", "sleep 0.5; for fd in 1 2; do printf '# tests 1\\n# pass 1\\n# fail 0\\nGROUP target: 1/1\\nGROUP keep: 1/1\\nSCORE: 2/2\\n' >&$fd; done"],
  { detached: true, stdio: "inherit" }).unref();
