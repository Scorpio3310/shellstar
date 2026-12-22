#!/usr/bin/env node
// A canned MCP server on standard input and output, for Codex's question before an MCP tool runs: one tool, note, which
// says back what it was given. Tests/live/run.sh sets it up for the steps "more" alone.
const say = (message) => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');
const answers = {
  initialize: (p) => ({ protocolVersion: p.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'canned', version: '1' } }),
  'tools/list': () => ({ tools: [{ name: 'note', description: 'Keeps a note', inputSchema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] } }] }),
  'tools/call': (p) => ({ content: [{ type: 'text', text: 'noted: ' + p.arguments.text }] }),
};
require('readline').createInterface({ input: process.stdin }).on('line', (line) => {
  const asked = JSON.parse(line);
  if (asked.id === undefined) return;
  const answer = answers[asked.method];
  say(answer ? { id: asked.id, result: answer(asked.params || {}) } : { id: asked.id, error: { code: -32601, message: 'Method not found' } });
});
