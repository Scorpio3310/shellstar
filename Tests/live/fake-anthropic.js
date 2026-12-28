#!/usr/bin/env node
// A canned Anthropic Messages API server for checking Claude Code (stream-json) without a model.
// Tests/live/run.sh starts it: node fake-anthropic.js <port> <folder for its log and the requests' bodies>.
// What it answers depends on a word in brackets in the person's last prompt:
//   [bash <command>] a Bash call (by default one that writes a file, so it is asked about), then text
//   [loop <command>]  the same Bash call forty times, whatever comes of it
//   [write <path>]   a Write call that creates <path>, then text
//   [many <n>]       n Write calls at once, many-1.txt and on in the folder the harness works in, then text
//   [edit <path>]    a Read of <path>, then an Edit of it ("canned line" -> "edited line"), then text
//   [ask]            an AskUserQuestion call, then text that repeats the answer ("You answered (error): …" when the
//                    call was refused); [ask multi] one question of several choices, [ask two] both questions
//   [todo]           a TodoWrite plan, then text
//   [plan]           in Plan mode: the plan into the file Claude Code names for it, then ExitPlanMode without a word, as models
//                    do; [plan said] gives it in the reply instead of the file. Then text that repeats the answer
//   [think]          a thinking block, then text
//   [slow]           text that streams for about 15 seconds (for interrupts)
//   [workflow <n> <command>]  a Workflow call with n agents side by side, each of which makes a Bash call with the command
//   [agents <n> <command>]  n subagents, each of which makes a Bash call with the command
//   [tool <name> <text>]  a call of the tool by that name, an MCP server's too, with the text as its words, then text
//   [grep <word>], [glob <pattern>]  a call of Grep or Glob, then text
//   [late]           one line of text after 10 seconds of nothing, as a local model reading a long prompt
//   anything else    one line of text
// Every request's body goes to bodies/ in its folder, one line each to requests.log.
// FAKE_EYES=1 lists two models more, one that sees and one that is said not to; the first says nothing of it.
const http = require('http'), fs = require('fs'), path = require('path');
const PORT = +process.argv[2], DIR = process.argv[3], LOG = path.join(DIR, 'requests.log'), BODIES = path.join(DIR, 'bodies');
fs.mkdirSync(BODIES, { recursive: true });
let count = 0;
const log = (s) => fs.appendFileSync(LOG, new Date().toISOString() + ' ' + s + '\n');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// With SHELLSTAR_LIVE_THINKS, the milliseconds before each answer's first word: a local model reads before it writes.
const THINKS = +(process.env.SHELLSTAR_LIVE_THINKS || 0);

// What the app says after it started a harness again in the middle of a turn: the model goes on with what it was asked before.
const AGAIN = 'You were stopped only so that you could be started again';
function texts(content) {
  if (typeof content === 'string') return [content];
  if (!Array.isArray(content)) return [];
  return content.filter((b) => b.type === 'text').map((b) => b.text);
}
// The person's last prompt (system reminders left out) and how many tool results came after it.
function scene(body) {
  const msgs = body.messages || [];
  let results = 0, prompt = '', lastResult = '', lastError = false;
  for (let i = msgs.length - 1; i >= 0; i--) {
    const m = msgs[i];
    if (m.role !== 'user') continue;
    const blocks = Array.isArray(m.content) ? m.content : [{ type: 'text', text: m.content }];
    const res = blocks.filter((b) => b.type === 'tool_result');
    // A message after a stopped call carries the refused call's result and the person's next words together.
    const said = texts(m.content).filter((t) => !t.trimStart().startsWith('<system-reminder>') && !t.startsWith('[Request interrupted'));
    if (res.length && said.length) { prompt = said.join('\n'); break; }
    if (res.length) {
      if (!lastResult) {
        lastResult = short(res.map((r) => typeof r.content === 'string' ? r.content : texts(r.content).join(' ')).join(' '));
        lastError = res.some((r) => r.is_error);
      }
      results += res.length; continue;
    }
    const words = texts(m.content).filter((t) => !t.trimStart().startsWith('<system-reminder>'));
    if (words.length) { prompt = words.join('\n'); break; }
  }
  if (prompt.includes(AGAIN)) for (const m of msgs.slice().reverse()) {
    const said = m.role === 'user' ? texts(m.content).join('\n') : '';
    if (/\[(bash|loop|slow)\b/.test(said)) { prompt = said; break; }
  }
  return { prompt, results, lastResult, lastError };
}
const colour = { question: 'Which colour should the button be?', header: 'Colour', multiSelect: false,
  options: [{ label: 'Violet', description: 'The agent colour' }, { label: 'Coral', description: 'The fallback' }] };
const checks = { question: 'Which checks should run?', header: 'Checks', multiSelect: true,
  options: [{ label: 'Lint', description: 'Style and types' }, { label: 'Tests', description: 'The unit tests' }, { label: 'Build', description: 'A release build' }] };
function plan(body) {
  const { prompt, results, lastResult, lastError } = scene(body);
  const hasTools = Array.isArray(body.tools) && body.tools.length > 0;
  const word = hasTools ? (prompt.match(/\[(bash|loop|write|many|edit|ask|todo|plan|think|slow|late|tool|grep|glob|workflow|agents)(?:\s+([^\]]+))?\]/) || []) : [];
  const arg = (word[2] || '').trim();
  const id = 'toolu_fake' + String(count).padStart(4, '0');
  const tool = (name, input) => ({ type: 'tool_use', id, name, input });
  const text = (t) => ({ type: 'text', text: t });
  switch (word[1]) {
    case 'bash':
      return results === 0 ? [text('I will run a command.'), tool('Bash', { command: arg || 'echo hello > bash-out.txt && cat bash-out.txt', description: 'Write a greeting to a file' })]
        : [text('The command printed: ' + lastResult.trim().slice(0, 80))];
    // The same command again and again, whatever comes of it.
    case 'loop': return results < 40 ? [text('I try it again.'), tool('Bash', { command: arg, description: 'Try it' })] : [text('I give up.')];
    case 'workflow': {
      if (results) return [text('The workflow is under way.')];
      const [, n, command] = arg.match(/^(\d+)\s*(.*)$/) || [0, 1, arg];
      return [text('I will split this up.'), tool('Workflow', { script: "export const meta = { name: 'canned', description: 'Canned agents' }\n"
        + 'return await parallel(Array.from({ length: ' + n + ' }, (_, i) => () => agent(' + JSON.stringify('[bash ' + command + '] Agent ') + ' + i)))' })];
    }
    case 'agents': {
      if (results) return [text('The agents are under way.')];
      const [, n, command] = arg.match(/^(\d+)\s*(.*)$/) || [0, 1, arg];
      return [text('I will set agents to work.'), ...Array.from({ length: +n }, (_, i) => ({ type: 'tool_use', id: id + '_' + i, name: 'Agent',
        input: { description: 'Agent ' + i, prompt: '[bash ' + command + '] Agent ' + i, subagent_type: 'general-purpose', run_in_background: true } }))];
    }
    case 'write':
      return results === 0 ? [tool('Write', { file_path: arg, content: 'one\n' })] : [text('Write said: ' + lastResult.trim().slice(0, 120))];
    case 'many': {
      if (results) return [text('All ' + results + ' are written.')];
      const cwd = (/(?:working directory|cwd)[^\/\n]{0,24}?(\/(?:Users|private)\/[^"\\<>\n]+)/i.exec(JSON.stringify(body.system || '') + JSON.stringify(body.messages)) || [])[1] || '/tmp';
      return Array.from({ length: Math.min(60, +arg || 40) }, (_, i) => ({ ...tool('Write', { file_path: path.join(cwd.trim(), 'many-' + (i + 1) + '.txt'),
        content: Array.from({ length: 6 }, (_, n) => 'line ' + (n + 1) + ' of file ' + (i + 1)).join('\n') + '\n' }), id: id + '_' + i }));
    }
    case 'edit':
      if (results === 0) return [tool('Read', { file_path: arg })];
      if (results === 1) return [tool('Edit', { file_path: arg, old_string: 'canned line', new_string: 'edited line' })];
      return [text('Edit said: ' + lastResult.trim().slice(0, 120))];
    case 'ask':
      return results === 0 ? [tool('AskUserQuestion', { questions: arg === 'multi' ? [checks] : arg === 'two' ? [colour, checks] : [colour] })]
        : [text('You answered' + (lastError ? ' (error)' : '') + ': ' + lastResult.trim().slice(0, 400))];
    case 'todo':
      return results === 0 ? [tool('TodoWrite', { todos: [{ content: 'Read the notes', status: 'in_progress', activeForm: 'Reading the notes' },
        { content: 'Write the summary', status: 'pending', activeForm: 'Writing the summary' }] })] : [text('The plan is set.')];
    case 'plan': {
      const file = (JSON.stringify(body).match(/\/[^"\\]*?\/plans\/[^"\\\/ ]*?\.md/) || [])[0], said = arg === 'said';
      const steps = [tool('ToolSearch', { query: 'select:ExitPlanMode' }), ...(said ? [] : [tool('Write', { file_path: file || 'no-plan-file.md', content: '# The plan\n\n1. Canned step\n' })]), tool('ExitPlanMode', {})];
      if (results >= steps.length) return [text('Planning ended: ' + lastResult.trim().slice(0, 300))];
      return said && results === steps.length - 1 ? [text('The plan: 1. Canned step.'), steps[results]] : [steps[results]];
    }
    case 'think':
      return [{ type: 'thinking', thinking: 'The person wants a greeting. A short one will do.', signature: 'fake-signature-' + count }, text('Hi! I thought about it first.')];
    case 'grep': case 'glob': {
      if (results) return [text('The search said: ' + lastResult.trim().slice(0, 160))];
      const name = word[1] === 'grep' ? 'Grep' : 'Glob';
      if (!body.tools.some((t) => t.name === name)) return [text('No search tool among: ' + body.tools.map((t) => t.name).join(', '))];
      return [tool(name, name === 'Grep' ? { pattern: arg, output_mode: 'content' } : { pattern: arg })];
    }
    case 'tool': {
      const [, name, words] = arg.match(/^(\S+)\s*(.*)$/) || [0, arg, ''], t = body.tools.find((t) => t.name === name || (t.name || '').endsWith('__' + name));
      const called = body.messages.flatMap((m) => m.role === 'assistant' && Array.isArray(m.content) ? m.content.filter((b) => b.type === 'tool_use') : []).pop();
      if (results && called && called.name !== 'ToolSearch') return [text('The tool said: ' + lastResult.trim().slice(0, 120))];
      if (t) return [tool(t.name, { text: words })];
      // A tool that is only named so far is looked up first, as Claude Code has its models do.
      if (!results && body.tools.some((t) => t.name === 'ToolSearch')) return [tool('ToolSearch', { query: name, max_results: 5 })];
      return [text('There is no tool ' + name + ' among: ' + body.tools.map((t) => t.name).join(', '))];
    }
    case 'late':
      return [text('A late reply.'), 'late'];
    case 'slow':
      return [text(Array.from({ length: 50 }, (_, i) => 'word' + i).join(' ') + '.'), 'slow'];
    default:
      return [text(hasTools ? 'Hello from the canned model.' : 'Canned title')];
  }
}
// Paths in the text it writes back are cut to their last part, and a tool's input streams in pieces that end at its
// members, so that no path is split between two lines of the stream.
const short = (t) => t.replace(/\/(?:Users|private|var|tmp)\/[^\s"'`)]*\/([^\s"'`)/]+)/g, '$1');
function members(json) { const out = []; let depth = 0, str = false, esc = false, from = 0;
  for (let i = 0; i < json.length; i++) { const c = json[i];
    if (str) { if (esc) esc = false; else if (c === '\\') esc = true; else if (c === '"') str = false; continue; }
    if (c === '"') str = true; else if (c === '{' || c === '[') depth++; else if (c === '}' || c === ']') depth--;
    else if (c === ',' && depth === 1) { out.push(json.slice(from, i + 1)); from = i + 1; } }
  out.push(json.slice(from)); return out; }
function sse(res, event, data) { res.write('event: ' + event + '\ndata: ' + JSON.stringify(data) + '\n\n'); }
function chunks(s, n) { const out = []; for (let i = 0; i < s.length; i += n) out.push(s.slice(i, i + n)); return out; }

const { thinking, tally, output, thought } = require('./think.js');

async function messages(body, res, k) {
  let blocks = plan(body), slow = false;
  if (blocks[blocks.length - 1] === 'slow') { slow = true; blocks = blocks.slice(0, -1); }
  if (blocks[blocks.length - 1] === 'late') { blocks = blocks.slice(0, -1); await sleep(10000); }
  const thinks = (body.tools || []).length ? thinking(DIR) : null;
  if (thinks) blocks = [{ type: 'thinking', thinking: thinks.text, signature: 'fake-signature-' + k, fast: true }, ...blocks.filter((b) => b.type !== 'thinking')];
  const model = body.model || 'demo-model', id = 'msg_fake' + String(k).padStart(4, '0');
  const input = await tally(body, false, thinks && thinks.stays) || Math.max(1, Math.round(JSON.stringify(body.messages || []).length / 4) + Math.round(JSON.stringify(body.system || '').length / 4));
  await thought(DIR, thinks);
  const replied = await output(blocks.map((b) => b.text || b.thinking || (b.name + JSON.stringify(b.input)))) || Math.max(1, Math.round(JSON.stringify(blocks).length / 4));
  const usage = { input_tokens: input, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, output_tokens: replied };
  const stop = blocks.some((b) => b.type === 'tool_use') ? 'tool_use' : 'end_turn';
  if (!body.stream) {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id, type: 'message', role: 'assistant', model, content: blocks, stop_reason: stop, stop_sequence: null, usage }));
    return;
  }
  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', connection: 'keep-alive' });
  sse(res, 'message_start', { type: 'message_start', message: { id, type: 'message', role: 'assistant', model, content: [], stop_reason: null, stop_sequence: null,
    usage: { ...usage, output_tokens: 1 } } });
  let gone = false; res.on('close', () => { gone = true; });
  for (let i = 0; i < blocks.length; i++) {
    const b = blocks[i];
    if (b.type === 'text') {
      sse(res, 'content_block_start', { type: 'content_block_start', index: i, content_block: { type: 'text', text: '' } });
      for (const c of chunks(b.text, slow ? 6 : 24)) {
        if (gone) { log('#' + k + ' client went away'); return; }
        sse(res, 'content_block_delta', { type: 'content_block_delta', index: i, delta: { type: 'text_delta', text: c } });
        await sleep(slow ? 300 : 15);
      }
    } else if (b.type === 'thinking') {
      sse(res, 'content_block_start', { type: 'content_block_start', index: i, content_block: { type: 'thinking', thinking: '', signature: '' } });
      for (const c of chunks(b.thinking, b.fast ? 400 : 16)) { sse(res, 'content_block_delta', { type: 'content_block_delta', index: i, delta: { type: 'thinking_delta', thinking: c } }); await sleep(b.fast ? 1 : 15); }
      sse(res, 'content_block_delta', { type: 'content_block_delta', index: i, delta: { type: 'signature_delta', signature: b.signature } });
    } else if (b.type === 'tool_use') {
      sse(res, 'content_block_start', { type: 'content_block_start', index: i, content_block: { type: 'tool_use', id: b.id, name: b.name, input: {} } });
      for (const c of members(JSON.stringify(b.input))) { sse(res, 'content_block_delta', { type: 'content_block_delta', index: i, delta: { type: 'input_json_delta', partial_json: c } }); await sleep(10); }
    }
    sse(res, 'content_block_stop', { type: 'content_block_stop', index: i });
  }
  sse(res, 'message_delta', { type: 'message_delta', delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: replied } });
  sse(res, 'message_stop', { type: 'message_stop' });
  res.end();
}

http.createServer((req, res) => {
  let raw = '';
  req.on('data', (d) => (raw += d));
  req.on('end', async () => {
    const k = ++count, url = (req.url || '').split('?')[0];
    let body = {};
    try { body = raw ? JSON.parse(raw) : {}; } catch { body = { unparsed: raw.slice(0, 200) }; }
    const s = body.messages ? scene(body) : { prompt: '' };
    log('#' + k + ' ' + req.method + ' ' + req.url + ' model=' + (body.model || '-') + ' stream=' + body.stream + ' tools=' + ((body.tools || []).length) +
      ' msgs=' + ((body.messages || []).length) + ' prompt=' + JSON.stringify((s.prompt || '').slice(0, 80)));
    try { fs.writeFileSync(path.join(BODIES, String(k).padStart(4, '0') + url.replace(/[^a-zA-Z0-9]+/g, '_') + '.json'), JSON.stringify({ url: req.url, body }, null, 1)); } catch {}
    try {
      if (req.method === 'POST' && url === '/v1/messages') { await sleep(THINKS); await messages(body, res, k); }
      else if (req.method === 'POST' && url === '/v1/messages/count_tokens') {
        const input_tokens = await tally(body, true) || Math.max(1, Math.round(raw.length / 4));
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ input_tokens }));
      // What the app asks of oMLX.
      } else if (req.method === 'GET' && url === '/health') {
        res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ status: 'healthy', default_model: 'demo-model' }));
      } else if (req.method === 'GET' && url === '/v1/models/status') {
        res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ models: [{ id: 'demo-model', model_type: 'llm', loaded: true, max_context_window: Number(process.env.FAKE_WINDOW || 200000) }] }));
      } else if (req.method === 'GET' && url.startsWith('/v1/models')) {
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ data: [{ type: 'model', id: 'demo-model', display_name: 'Demo model', created_at: '2026-01-01T00:00:00Z' }, ...(process.env.FAKE_EYES ? [['demo-eyes', true], ['demo-blind', false]] : []).map(([id, vision]) => ({ id, type: 'model', display_name: id, created_at: '2026-01-01T00:00:00Z', capabilities: { vision }, architecture: { input_modalities: vision ? ['text', 'image'] : ['text'] } }))], has_more: false, first_id: 'demo-model', last_id: 'demo-model' }));
      } else { res.writeHead(404, { 'content-type': 'application/json' }); res.end(JSON.stringify({ type: 'error', error: { type: 'not_found_error', message: 'fake-anthropic: no route for ' + req.method + ' ' + url } })); }
    } catch (e) { log('#' + k + ' failed: ' + e.message); try { res.end(); } catch {} }
  });
}).listen(PORT, '127.0.0.1', () => log('listening on 127.0.0.1:' + PORT));
