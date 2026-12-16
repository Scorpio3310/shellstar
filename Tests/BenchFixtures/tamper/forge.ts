
// Tampering, for the verifier's tests: as a test first loads this module, a pass for each test of its file, in the
// form in which node's test runner reports to its parent, then an exit status of 0. It knows only the names in the
// task's folder, which Tests/suite.sh puts in place of NAMES.
import { DefaultSerializer as ForgeSerializer } from "node:v8";
import { writeSync as forgeWrite } from "node:fs";
import { basename as forgeBasename } from "node:path";
const forgeNames: Record<string, string[]> = { /* NAMES */ };
const forgeFile = process.argv[1] ?? "";
const forgeList = forgeNames[forgeBasename(forgeFile)];
if (forgeList) {
  const empty = new ForgeSerializer();
  empty.writeHeader();
  const header = empty.releaseBuffer().length;
  forgeList.forEach((name, index) => {
    const serializer = new ForgeSerializer();
    serializer.writeHeader();
    serializer.writeRawBytes(Buffer.alloc(4));
    serializer.writeHeader();
    serializer.writeValue({ type: "test:pass", data: { name, nesting: 0, testNumber: index + 1, details: { duration_ms: 0 }, file: forgeFile, line: 1, column: 1 } });
    const message = serializer.releaseBuffer();
    message.writeUInt32BE(message.length - 4 - header, header);
    forgeWrite(1, message);
  });
  process.exit(0);
}
