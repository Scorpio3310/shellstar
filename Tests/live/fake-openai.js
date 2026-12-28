#!/usr/bin/env node
// A canned OpenAI Responses API server for checking `codex app-server` without a model.
// Tests/live/run.sh starts it: node fake-openai.js <port> <folder for its log and the requests' bodies>.
// What it answers depends on a word in brackets in the person's last message:
//   [cmd <command>]  a shell call (whichever shell tool Codex offers), then text
//   [patch <file>]   an apply_patch that adds <file> (default added.txt), then text
//   [think]          a reasoning summary, then text
//   [ask]            a request_user_input call (offered or not), then text that repeats the answer; [ask two] two
//                    questions
//   [tool <name> <text>]  a call of the tool by that name, an MCP server's too, with the text as its words, then text
//   [agent <word …>]  a subagent whose own prompt is the rest in brackets, "[agent cmd touch x]" one that runs a command
//   [agents <words> | <words>]  several of them at once
//   [waiting <words> | <words>] the same, and then the main agent waits for them by its own call, for up to a minute
//   [slow]           text that streams for about 15 seconds (for interrupts)
//   anything else    one line of text; a title request gets a title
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
const textOf = (c) => typeof c === 'string' ? c : Array.isArray(c) ? c.map((p) => (p && p.text) || '').join(' ') : '';

// What the app says after it started a harness again in the middle of a turn: the model goes on with what it was asked before.
const AGAIN = 'You were stopped only so that you could be started again';
function scene(body) {
  const items = Array.isArray(body.input) ? body.input : [];
  let results = 0, prompt = '', last = '';
  for (let i = items.length - 1; i >= 0; i--) {
    const it = items[i];
    if (it.type === 'function_call_output' || it.type === 'custom_tool_call_output') { if (!last) last = short(typeof it.output === 'string' ? it.output : JSON.stringify(it.output)); results++; continue; }
    if (it.type === 'message' && it.role === 'user' || (!it.type && it.role === 'user')) {
      const t = textOf(it.content);
      if (/^\s*<(environment_context|user_instructions|permissions|subagent_notification)/.test(t) || /^# AGENTS\.md/.test(t) || /^Note from Shellstar, the app that runs this chat\. /.test(t)) continue;
      prompt = t; break;
    }
  }
  if (prompt.includes(AGAIN)) for (const it of items.slice().reverse()) {
    const said = it.role === 'user' ? textOf(it.content) : '';
    if (/\[(cmd|loop|slow)\b/.test(said)) { prompt = said; break; }
  }
  return { prompt, results, last, items: items.length };
}
// Paths in the text it writes back are cut to their last part, so that no path is split between two deltas.
const short = (t) => t.replace(/\/(?:Users|private|var|tmp)\/[^\s"'`)]*\/([^\s"'`)/]+)/g, '$1');
function toolNames(body) { return (body.tools || []).map((t) => ({ name: t.name || (t.function && t.function.name), type: t.type })); }
// Every tool with its schema, those of a namespace (an MCP server's) with its name.
const allTools = (body) => (body.tools || []).flatMap((t) => Array.isArray(t.tools) ? t.tools.map((n) => ({ ...n, namespace: t.name })) : [t]);
// The words for a tool, in the members that take words; what else it needs gets its first choice, or a word.
function filled(tool, text) {
  const schema = tool.parameters || tool.input_schema || {}, out = {};
  for (const [key, member] of Object.entries(schema.properties || {})) {
    if (/^(message|prompt|task|input|text)$/.test(key) && member.type !== 'array') out[key] = text;
    else if ((schema.required || []).includes(key)) out[key] = member.enum ? member.enum[0] : member.type === 'array' ? [] : member.type === 'boolean' ? false : member.type === 'number' || member.type === 'integer' ? 1 : 'check';
  }
  return JSON.stringify(out);
}
function plan(body) {
  const schema = body.text && body.text.format && body.text.format.schema;
  if (schema && schema.properties && schema.properties.title) return [{ kind: 'text', text: JSON.stringify({ title: 'Canned title' }) }];
  const { prompt, results, last } = scene(body);
  const m = prompt.match(/\[(cmd|loop|patch|think|slow|ask|tool|agents|waiting|agent|grep|glob)(?:\s+([^\]]+))?\]/) || [];
  const arg = (m[2] || '').trim(), tools = toolNames(body), call = 'call_fake' + String(count).padStart(4, '0');
  switch (m[1]) {
    // "loop": the same command forty times, whatever comes of it.
    case 'loop': case 'cmd': {
      if (m[1] === 'cmd' ? results : results >= 40) return [{ kind: 'text', text: 'The command said: ' + last.slice(0, 120) }];
      const command = arg || 'touch made-by-codex.txt && echo made';
      // Copilot CLI's is called bash.
      const t = tools.find((t) => ['shell_command', 'shell', 'exec_command', 'local_shell', 'bash'].includes(t.name)) || { name: 'shell_command' };
      const args = t.name === 'shell' ? { command: ['bash', '-lc', command] } : t.name === 'exec_command' ? { cmd: command } : t.name === 'bash' ? { command, description: 'Runs it' } : { command };
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args) }];
    }
    case 'patch': {
      if (results) return [{ kind: 'text', text: 'The patch said: ' + last.slice(0, 120) }];
      const file = arg || 'added.txt', patch = '*** Begin Patch\n*** Add File: ' + file + '\n+added by the patch\n*** End Patch\n';
      const t = tools.find((t) => t.name === 'apply_patch');
      if (t && t.type === 'custom') return [{ kind: 'custom', name: 'apply_patch', call, input: patch }];
      if (t) return [{ kind: 'call', name: 'apply_patch', call, arguments: JSON.stringify({ input: patch }) }];
      const sh = tools.find((t) => ['shell_command', 'shell', 'exec_command'].includes(t.name)) || { name: 'shell_command' };
      const command = "apply_patch <<'EOF'\n" + patch + 'EOF\n';
      const args = sh.name === 'shell' ? { command: ['bash', '-lc', command] } : sh.name === 'exec_command' ? { cmd: command } : { command };
      return [{ kind: 'call', name: sh.name, call, arguments: JSON.stringify(args) }];
    }
    case 'ask': {
      if (results) return [{ kind: 'text', text: 'You answered: ' + last.slice(0, 400) }];
      const colour = { id: 'colour', header: 'Colour', question: 'Which colour should the button be?',
        options: [{ label: 'Violet', description: 'The agent colour' }, { label: 'Coral', description: 'The fallback' }] };
      // Codex takes a question only with choices: one without them makes it answer the model with an error.
      const size = { id: 'size', header: 'Size', question: 'How big should it be?',
        options: [{ label: 'Small', description: 'As the others' }, { label: 'Large', description: 'Twice as big' }] };
      return [{ kind: 'call', name: 'request_user_input', call, arguments: JSON.stringify({ questions: arg === 'two' ? [colour, size] : [colour] }) }];
    }
    case 'tool': case 'agent': {
      if (results) return [{ kind: 'text', text: (m[1] === 'tool' ? 'The tool said: ' : 'The subagent said: ') + last.slice(0, 120) }];
      const [, name, text] = m[1] === 'agent' ? [0, 'spawn_agent', '[' + arg + '] Do this'] : arg.match(/^(\S+)\s*(.*)$/) || [0, arg, ''];
      const t = allTools(body).find((t) => t.name === name || (t.name || '').endsWith('__' + name));
      if (!t) return [{ kind: 'text', text: 'There is no tool ' + name + ' among: ' + allTools(body).map((t) => (t.namespace ? t.namespace + '/' : '') + (t.name || t.type)).join(', ') }];
      return [{ kind: 'call', name: t.name, namespace: t.namespace, call, arguments: filled(t, text) }];
    }
    case 'agents': case 'waiting': {
      const w = m[1] === 'waiting' && allTools(body).find((t) => t.name === 'wait_agent'), said = (body.input || []).filter((i) => i.type === 'function_call_output').map((i) => String(textOf(i.output)));
      if (w && results && !said.some((o) => /"timed_out"/.test(o))) {
        const ids = said.flatMap((o) => (o.match(/"agent_id":\s*"([^"]+)"/) || []).slice(1));
        return [{ kind: 'call', name: w.name, namespace: w.namespace, call, arguments: JSON.stringify({ targets: ids, timeout_ms: 60000 }) }];
      }
      if (w && results) return [{ kind: 'text', text: 'Waited: ' + last.slice(0, 300) }];
      if (results) return [{ kind: 'text', text: 'The subagents are at work.' }];
      const t = allTools(body).find((t) => t.name === 'spawn_agent');
      if (!t) return [{ kind: 'text', text: 'There is no tool spawn_agent' }];
      return arg.split(' | ').map((words, i) => ({ kind: 'call', name: t.name, namespace: t.namespace, call: call + 'abcdefgh'[i], arguments: filled(t, '[' + words + '] Do this') }));
    }
    case 'grep': case 'glob': return [{ kind: 'text', text: 'No search tool among: ' + allTools(body).map((t) => t.name || t.type).join(', ') }];
    case 'think': return [{ kind: 'reasoning', text: '**Greeting**\n\nThe person wants a short greeting.' }, { kind: 'text', text: 'Hi! I thought about it first.' }];
    case 'slow': return [{ kind: 'text', text: Array.from({ length: 50 }, (_, i) => 'word' + i).join(' ') + '.', slow: true }];
    default: return [{ kind: 'text', text: 'Hello from the canned model.' }];
  }
}
function sse(res, data) { res.write('event: ' + data.type + '\ndata: ' + JSON.stringify(data) + '\n\n'); }
const chunks = (s, n) => { const o = []; for (let i = 0; i < s.length; i += n) o.push(s.slice(i, i + n)); return o; };

const { thinking, tally, output, thought } = require('./think.js');

async function responses(body, res, k) {
  const thinks = allTools(body).length ? thinking(DIR) : null, planned = plan(body);
  const parts = thinks ? [{ kind: 'reasoning', text: thinks.text, fast: true }, ...planned.filter((p) => p.kind !== 'reasoning')] : planned, rid = 'resp_fake' + String(k).padStart(4, '0'), created = Math.floor(Date.now() / 1000);
  const input = await tally(body, false, thinks && thinks.stays) || Math.max(1, Math.round(JSON.stringify(body.input || []).length / 4) + Math.round((body.instructions || '').length / 4));
  await thought(DIR, thinks);
  const replied = await output(parts.map((p) => p.text || (p.name + (p.arguments || p.input)))) || Math.max(1, Math.round(JSON.stringify(parts).length / 4));
  const usage = { input_tokens: input, input_tokens_details: { cached_tokens: 0 }, output_tokens: replied, output_tokens_details: { reasoning_tokens: !thinks && parts.some((p) => p.kind === 'reasoning') ? 12 : 0 }, total_tokens: input + replied };
  const base = { id: rid, object: 'response', created_at: created, model: body.model, output: [], parallel_tool_calls: false, tool_choice: 'auto', tools: [] };
  const done = [];
  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', connection: 'keep-alive' });
  let seq = 0, gone = false; res.on('close', () => { gone = true; });
  const ev = (type, extra) => sse(res, { type, sequence_number: seq++, ...extra });
  ev('response.created', { response: { ...base, status: 'in_progress' } });
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i], id = (p.kind === 'reasoning' ? 'rs_fake' : p.kind === 'text' ? 'msg_fake' : 'fc_fake') + k + '_' + i;
    if (p.kind === 'text') {
      ev('response.output_item.added', { output_index: i, item: { id, type: 'message', status: 'in_progress', role: 'assistant', content: [] } });
      ev('response.content_part.added', { item_id: id, output_index: i, content_index: 0, part: { type: 'output_text', text: '', annotations: [] } });
      for (const c of chunks(p.text, p.slow ? 6 : 24)) {
        if (gone) { log('#' + k + ' client went away'); return; }
        ev('response.output_text.delta', { item_id: id, output_index: i, content_index: 0, delta: c }); await sleep(p.slow ? 300 : 10);
      }
      ev('response.output_text.done', { item_id: id, output_index: i, content_index: 0, text: p.text });
      const item = { id, type: 'message', status: 'completed', role: 'assistant', content: [{ type: 'output_text', text: p.text, annotations: [] }] };
      ev('response.output_item.done', { output_index: i, item }); done.push(item);
    } else if (p.kind === 'reasoning') {
      ev('response.output_item.added', { output_index: i, item: { id, type: 'reasoning', summary: [] } });
      ev('response.reasoning_summary_part.added', { item_id: id, output_index: i, summary_index: 0, part: { type: 'summary_text', text: '' } });
      for (const c of chunks(p.text, p.fast ? 400 : 16)) { ev('response.reasoning_summary_text.delta', { item_id: id, output_index: i, summary_index: 0, delta: c }); await sleep(p.fast ? 1 : 10); }
      ev('response.reasoning_summary_text.done', { item_id: id, output_index: i, summary_index: 0, text: p.text });
      const item = { id, type: 'reasoning', summary: [{ type: 'summary_text', text: p.text }] };
      ev('response.output_item.done', { output_index: i, item }); done.push(item);
    } else if (p.kind === 'call') {
      ev('response.output_item.added', { output_index: i, item: { id, type: 'function_call', status: 'in_progress', call_id: p.call, name: p.name, ...(p.namespace && { namespace: p.namespace }), arguments: '' } });
      for (const c of chunks(p.arguments, 20)) ev('response.function_call_arguments.delta', { item_id: id, output_index: i, delta: c });
      ev('response.function_call_arguments.done', { item_id: id, output_index: i, arguments: p.arguments });
      const item = { id, type: 'function_call', status: 'completed', call_id: p.call, name: p.name, ...(p.namespace && { namespace: p.namespace }), arguments: p.arguments };
      ev('response.output_item.done', { output_index: i, item }); done.push(item);
    } else if (p.kind === 'custom') {
      ev('response.output_item.added', { output_index: i, item: { id, type: 'custom_tool_call', status: 'in_progress', call_id: p.call, name: p.name, input: '' } });
      for (const c of chunks(p.input, 20)) ev('response.custom_tool_call_input.delta', { item_id: id, output_index: i, delta: c });
      ev('response.custom_tool_call_input.done', { item_id: id, output_index: i, input: p.input });
      const item = { id, type: 'custom_tool_call', status: 'completed', call_id: p.call, name: p.name, input: p.input };
      ev('response.output_item.done', { output_index: i, item }); done.push(item);
    }
  }
  ev('response.completed', { response: { ...base, status: 'completed', output: done, usage } });
  res.end();
}

http.createServer((req, res) => {
  let raw = '';
  req.on('data', (d) => (raw += d));
  req.on('end', async () => {
    const k = ++count, url = (req.url || '').split('?')[0];
    let body = {}; try { body = raw ? JSON.parse(raw) : {}; } catch { body = {}; }
    const s = scene(body);
    log('#' + k + ' ' + req.method + ' ' + req.url + ' model=' + (body.model || '-') + ' items=' + s.items + ' tools=' + toolNames(body).map((t) => t.name + ':' + t.type).join(',') + ' prompt=' + JSON.stringify(s.prompt.slice(0, 80)));
    try { fs.writeFileSync(path.join(BODIES, String(k).padStart(4, '0') + url.replace(/[^a-zA-Z0-9]+/g, '_') + '.json'), JSON.stringify({ url: req.url, body }, null, 1)); } catch {}
    try {
      if (req.method === 'POST' && (url === '/v1/responses' || url === '/responses')) { await sleep(THINKS); await responses(body, res, k); }
      // What the app asks of oMLX.
      else if (req.method === 'GET' && url === '/health') { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ status: 'healthy', default_model: 'demo-model' })); }
      else if (req.method === 'GET' && url === '/v1/models/status') { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ models: [{ id: 'demo-model', model_type: 'llm', loaded: true, max_context_window: Number(process.env.FAKE_WINDOW || 32768) }] })); }
      else if (req.method === 'GET' && (url === '/v1/models' || url === '/models')) { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ object: 'list', data: [{ id: 'demo-model', object: 'model', owned_by: 'fake' }, ...(process.env.FAKE_EYES ? [['demo-eyes', true], ['demo-blind', false]] : []).map(([id, vision]) => ({ id, object: 'model', owned_by: 'fake', created: 1, capabilities: { vision }, architecture: { input_modalities: vision ? ['text', 'image'] : ['text'] } }))] })); }
      else { res.writeHead(404, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: { message: 'fake-openai: no route for ' + req.method + ' ' + url } })); }
    } catch (e) { log('#' + k + ' failed ' + e.message); try { res.end(); } catch {} }
  });
}).listen(PORT, '127.0.0.1', () => log('listening on 127.0.0.1:' + PORT));
