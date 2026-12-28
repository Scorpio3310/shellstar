#!/usr/bin/env node
// A canned model that uses the browser, for every harness: /v1/chat/completions, /v1/messages and /v1/responses on one
// port, and on the next port the pages it opens. Tests/BrowserHarness/run.sh starts it.
//
//   node canned.js PORT LOG
//
// The prompt says what the model does, a step for each reply: "[[open http://… | fill "Name" Ada | click "Save" | shot]]".
//   open URL, snapshot, shot, text, status, tabs, eval EXPR   the browser's tools
//   fill "Name" words, click "Name" [accept]                 by the name an earlier reply gave the control
//   wait words                                               until the page shows them
//   run COMMAND                                              the harness's shell tool
//   agent {{steps}}                                          its tool for a subagent, whose prompt has steps of its own
// A harness that has no browser tools but is told of the command gets it through its shell tool, as its model would.
// With neither, the model says so. Each request's facts go to LOG, a line of JSON each: which browser tools it offered and
// how large they are, whether it knows the command, what the last tool said, and whether a picture came.
const http = require('http'), fs = require('fs');
const PORT = +process.argv[2], LOG = process.argv[3];
const text = (c) => typeof c === 'string' ? c : Array.isArray(c) ? c.map((p) => typeof p === 'string' ? p : p && (p.text || (typeof p.content === 'string' ? p.content : text(p.content)) || (typeof p.output === 'string' ? p.output : text(p.output))) || '').join('\n') : '';
const picture = (v) => /"type":"(image|image_url|input_image)"/.test(JSON.stringify(v));
let count = 0;

// One shape for the three protocols: tools {name, space, schema, chars} and turns {role: user|tool|model, text, image}.
function read(url, body) {
  const tools = [], turns = [];
  const add = (t, space) => {
    if (!t) return;
    if (t.type === 'namespace') { for (const each of t.tools || []) add(each, t.name); return; }
    const f = t.function || t; if (!f.name) return;
    tools.push({ name: f.name, space, schema: f.parameters || f.input_schema || {}, chars: JSON.stringify(t).length, custom: t.type === 'custom', about: f.description || '' });
  };
  for (const t of body.tools || []) add(t);
  if (url.endsWith('/responses')) {
    for (const i of Array.isArray(body.input) ? body.input : [{ role: 'user', content: body.input }]) {
      if (/_output$/.test(i.type || '')) turns.push({ role: 'tool', text: text(i.output), image: picture(i) });
      else if (i.role === 'user') turns.push({ role: 'user', text: text(i.content), image: picture(i) });
      else if (/_call$/.test(i.type || '') || i.role === 'assistant') turns.push({ role: 'model', text: '' });
      // Tools that Codex found with its tool search are listed in the search's output.
      if (i.type === 'tool_search_output') for (const t of i.tools || []) add(t);
    }
  } else for (const m of body.messages || []) {
    if (m.role === 'tool') turns.push({ role: 'tool', text: text(m.content), image: picture(m) });
    else if (m.role === 'assistant') turns.push({ role: 'model', text: '' });
    else if (m.role === 'user') {
      const parts = Array.isArray(m.content) ? m.content : [{ type: 'text', text: m.content }];
      for (const r of parts.filter((p) => p.type === 'tool_result')) turns.push({ role: 'tool', text: text(r.content), image: picture(r) });
      const rest = parts.filter((p) => p.type !== 'tool_result');
      if (rest.length) turns.push({ role: 'user', text: text(rest), image: picture(rest) });
    }
  }
  return { tools, turns };
}

const BROWSER = { open: 'open', snapshot: 'snapshot', shot: 'screenshot', text: 'text', status: 'status', tabs: 'tabs', eval: 'eval', fill: 'fill', click: 'click', wait: 'wait' };
const SHELL = /^(bash|shell|run_shell_command|shell_command|exec_command|execute_command|exec|execute|terminal|developer__shell|run_command|process)$/i;
const AGENT = /^(agent|task|spawn_agent|delegate|delegate_task|subagent|sessions_spawn|run_agent|summon__delegate|collab__spawn_agent)$/i;
// The app's own browser's tools, whatever a harness puts before their names: never a harness's own browser's (Hermes Agent's browser_click).
const own = (t) => /shellstar.browser/i.test((t.space || '') + '/' + t.name) ? (t.name.match(/(?:^|.*[^a-z])browser_([a-z_]+)$/) || [])[1] : undefined;

// A tool's required arguments, by their names: only for the shell's and the subagent's tools.
function fill(schema, words, depth = 0) {
  const out = {}, all = schema.properties || {}, need = new Set(schema.required || []);
  for (const [key, s] of Object.entries(all)) {
    const k = key.toLowerCase(), type = Array.isArray(s.type) ? s.type.find((t) => t !== 'null') : s.type || ((s.anyOf || s.oneOf || []).find((o) => o.type !== 'null') || {}).type;
    if (words[k] !== undefined && depth < 2) out[key] = type === 'array' && !Array.isArray(words[k]) ? ['bash', '-lc', words[k]] : words[k];
    else if (!need.has(key) && k !== 'tasks') continue;
    else if (type === 'array') out[key] = s.items && s.items.properties ? [fill(s.items, words, depth)] : [];
    else if (type === 'object') out[key] = fill(s, words, depth + 1);
    else if (type === 'boolean') out[key] = false;
    else if (type === 'number' || type === 'integer') out[key] = /timeout/.test(k) ? 60000 : 1;
    else out[key] = s.enum ? (s.enum.find((e) => /general|default|task|worker|explore/i.test(e)) || s.enum[0]) : /type|agent|role|profile/.test(k) ? words.kind : 'canned';
  }
  return out;
}

function decide(tools, turns, raw) {
  let at = -1, script = '';
  for (let i = turns.length - 1; i >= 0 && at < 0; i--) if (turns[i].role === 'user') {
    const m = turns[i].text.match(/\[\[([\s\S]*?)\]\]/) || (!turns.some((t) => t.role === 'user' && t.text.includes('[[')) && turns[i].text.match(/\{\{([\s\S]*?)\}\}/));
    if (m) { at = i; script = m[1]; }
  }
  // Hermes Agent goes over a finished conversation by itself, for its skills: no step of the script's.
  if (turns.length && /^\s*Review the conversation above/.test(turns[turns.length - 1].text)) at = -1;
  // Nor is a chat's name, which is asked for with the person's words and without tools, or with Qwen Code's one for it.
  if (!tools.length || tools.every((t) => t.name === 'respond_in_schema')) at = -1;
  const since = at < 0 ? [] : turns.slice(at + 1), said = since.filter((t) => t.role === 'tool');
  // Hermes Agent lists a session's server in its tool search, and calls its tools through one of its own.
  const bridge = tools.find((t) => t.name === 'tool_call' && t.schema.properties && t.schema.properties.calls), hidden = (raw.match(/mcp__[a-z_]*shellstar_browser\w*?__browser_[a-z_]+/g) || []);
  if (bridge) for (const name of new Set(hidden)) if (!tools.some((t) => t.name === name)) tools.push({ name, space: '', schema: {}, chars: 80, about: '', bridge });
  const browser = tools.filter(own), shell = tools.find((t) => SHELL.test(t.name));
  // Oh My Pi lists a session's tools as commands for its shell.
  const command = !browser.length && /`mcp__shellstar_browser_browser_open`/.test(raw) ? 'mcp__shellstar_browser_browser_' : /\$SHELLSTAR_BROWSER_HELPER/.test(raw) ? '"$SHELLSTAR_BROWSER_HELPER"' : /shellstar-browser/.test(raw) ? 'shellstar-browser' : '';
  const facts = { browser: browser.map((t) => (t.space ? t.space + '/' : '') + t.name), chars: browser.reduce((n, t) => n + t.chars, 0), tools: tools.length,
    names: tools.map((t) => (t.space ? t.space + '/' : '') + t.name), knows: browser.length ? 'tools' : command ? 'command' : 'nothing', step: said.length,
    last: said.length ? said[said.length - 1].text.slice(0, 1500) : '', image: since.some((t) => t.image), script: at < 0 ? '' : script.slice(0, 120), sub: at >= 0 && !turns[at].text.includes('[[') };
  if (at < 0) return { facts, words: tools.length ? 'Hello from the canned model.' : 'Canned title' };
  const steps = script.split(/\s*\|\s*(?![^{]*\}\})/).map((s) => s.trim()).filter(Boolean);
  // Goose's subagent says its last words through a tool, and is asked until it does.
  const closing = tools.find((t) => t.name === 'final_output');
  if (closing && said.length === steps.length) return { facts, call: { tool: closing, input: { summary: 'Done, ' + said.length + ' steps.' } } };
  if (said.length >= steps.length) return { facts, words: `Done, ${said.length} steps. The last said: ` + (said.length ? said[said.length - 1].text.replace(/\s+/g, ' ').slice(0, 160) : '-') };
  const [, verb, rest = ''] = steps[said.length].match(/^(\S+)\s*([\s\S]*)$/);
  facts.verb = verb;
  if (verb === 'run' || verb === 'agent') {
    const tool = verb === 'run' ? shell : tools.find((t) => AGENT.test(t.name));
    if (!tool) return { facts: { ...facts, missing: verb }, words: `There is no tool for ${verb} among: ${tools.map((t) => t.name).join(', ')}` };
    const prompt = 'Do these steps in the browser and say what you saw: ' + rest;
    const words = verb === 'run' ? { command: rest, cmd: rest, description: 'A canned command' }
      : { prompt, message: prompt, task: prompt, instructions: prompt, goal: prompt, assignment: prompt, description: 'Look at a page', name: 'looker', title: 'Look', summary: 'Look at a page', run_in_background: false, background: false, wait: true,
        context: prompt, task_name: 'looker', kind: ((tool.about + JSON.stringify(tool.schema)).match(/general-purpose|general|default|worker|explore/) || ['general-purpose'])[0] };
    if (verb === 'agent' && tool.schema.properties && tool.schema.properties.subagent_type) words.subagent_type = words.kind;
    if (verb === 'agent' && tool.schema.properties && tool.schema.properties.agent_type && !tool.schema.properties.agent_type.enum) words.agent_type = words.kind;
    return { facts, call: { tool, input: fill(tool.schema, words) } };
  }
  // The control by its name, as the last reply that lists it has it.
  const seen = since.filter((t) => t.role === 'tool').map((t) => t.text).join('\n').replace(/\\"/g, '"');
  const ref = (name) => { const m = [...seen.matchAll(new RegExp('"' + name.replace(/[^\w ]/g, '.') + '"[^\\n]{0,40}?\\[((?:t\\d+:)?e\\d+)\\]', 'g'))]; return m.length ? m[m.length - 1][1] : 'e1'; };
  const named = rest.match(/^"([^"]*)"\s*([\s\S]*)$/) || [, rest, ''];
  const input = verb === 'open' ? { url: rest } : verb === 'fill' ? { ref: ref(named[1]), text: named[2] } : verb === 'click' ? { ref: ref(named[1]), ...(named[2] ? { dialog: named[2] } : {}) } : verb === 'wait' ? { text: rest, timeout: 15 }
    : verb === 'eval' ? { expression: rest } : verb === 'tabs' && rest ? { action: 'new', url: rest } : verb === 'tabs' ? { action: 'list' } : {};
  const tool = browser.find((t) => own(t) === BROWSER[verb]);
  if (tool && tool.bridge) return { facts, call: { tool: tool.bridge, input: { calls: [{ name: tool.name, arguments: input }] } } };
  if (tool) return { facts, call: { tool, input } };
  if (browser.length || !command || !shell) return { facts: { ...facts, missing: verb }, words: `There is no browser here. The tools: ${tools.map((t) => t.name).join(', ')}` };
  const quoted = (s) => `'${String(s).replace(/'/g, "'\\''")}'`;
  const line = (command.endsWith('_') ? [command + BROWSER[verb]] : [command, BROWSER[verb]]).concat(verb === 'fill' ? [input.ref, quoted(input.text)] : verb === 'click' ? [input.ref].concat(named[2] ? ['--dialog', quoted(named[2])] : []) : verb === 'wait' ? [quoted(rest), '--timeout', '15'] : verb === 'open' ? [quoted(rest)] : verb === 'eval' ? [quoted(rest)] : verb === 'tabs' && rest ? ['new', quoted(rest)] : []).join(' ');
  return { facts, call: { tool: shell, input: fill(shell.schema, { command: line, cmd: line, description: 'Use the browser' }) } };
}

function answer(url, body, res, { words, call }, k) {
  const id = 'canned' + String(k).padStart(4, '0'), stream = body.stream, model = body.model || 'demo-model';
  const usage = Math.max(1, Math.round(JSON.stringify(body).length / 4)), json = (v) => { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify(v)); };
  const input = call && JSON.stringify(call.input);
  if (stream) res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' });
  const event = (type, v) => res.write((type ? `event: ${type}\n` : '') + 'data: ' + JSON.stringify(type ? { type, ...v } : v) + '\n\n');
  if (url.endsWith('/messages')) {
    const block = call ? { type: 'tool_use', id: 'toolu_' + id, name: call.tool.name, input: call.input } : { type: 'text', text: words };
    const stop = call ? 'tool_use' : 'end_turn', message = { id: 'msg_' + id, type: 'message', role: 'assistant', model, content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: usage, output_tokens: 1, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 } };
    if (!stream) return json({ ...message, content: [block], stop_reason: stop });
    event('message_start', { message });
    event('content_block_start', { index: 0, content_block: call ? { ...block, input: {} } : { type: 'text', text: '' } });
    event('content_block_delta', { index: 0, delta: call ? { type: 'input_json_delta', partial_json: input } : { type: 'text_delta', text: words } });
    event('content_block_stop', { index: 0 });
    event('message_delta', { delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: 20 } });
    event('message_stop', {});
    return res.end();
  }
  if (url.endsWith('/responses')) {
    const item = call ? { id: 'fc_' + id, type: 'function_call', status: 'completed', call_id: 'call_' + id, name: call.tool.name, ...(call.tool.space ? { namespace: call.tool.space } : {}), arguments: input }
      : { id: 'msg_' + id, type: 'message', status: 'completed', role: 'assistant', content: [{ type: 'output_text', text: words, annotations: [] }] };
    const title = body.text && body.text.format && body.text.format.schema && body.text.format.schema.properties && body.text.format.schema.properties.title;
    if (title && !call) item.content[0].text = JSON.stringify({ title: 'Canned title' });
    const base = { id: 'resp_' + id, object: 'response', created_at: Math.floor(Date.now() / 1000), model, output: [], tools: [], parallel_tool_calls: false, tool_choice: 'auto' };
    const whole = { ...base, status: 'completed', output: [item], usage: { input_tokens: usage, output_tokens: 20, total_tokens: usage + 20, input_tokens_details: { cached_tokens: 0 }, output_tokens_details: { reasoning_tokens: 0 } } };
    if (!stream) return json(whole);
    event('response.created', { response: { ...base, status: 'in_progress' } });
    event('response.output_item.added', { output_index: 0, item: { ...item, status: 'in_progress', ...(call ? { arguments: '' } : { content: [] }) } });
    if (call) event('response.function_call_arguments.done', { item_id: item.id, output_index: 0, arguments: input });
    else event('response.output_text.delta', { item_id: item.id, output_index: 0, content_index: 0, delta: item.content[0].text });
    event('response.output_item.done', { output_index: 0, item });
    event('response.completed', { response: whole });
    return res.end();
  }
  const calls = call && [{ index: 0, id: 'call_' + id, type: 'function', function: { name: call.tool.name, arguments: input } }], finish = call ? 'tool_calls' : 'stop';
  const counted = { prompt_tokens: usage, completion_tokens: 20, total_tokens: usage + 20 }, base = { id: 'chatcmpl-' + id, created: Math.floor(Date.now() / 1000), model };
  if (!stream) return json({ ...base, object: 'chat.completion', choices: [{ index: 0, message: { role: 'assistant', content: call ? null : words, ...(call ? { tool_calls: calls } : {}) }, finish_reason: finish }], usage: counted });
  const chunk = (delta, reason = null) => event('', { ...base, object: 'chat.completion.chunk', choices: [{ index: 0, delta, finish_reason: reason }] });
  chunk({ role: 'assistant', content: call ? '' : words });
  if (call) chunk({ tool_calls: calls });
  chunk({}, finish);
  event('', { ...base, object: 'chat.completion.chunk', choices: [], usage: counted });
  res.write('data: [DONE]\n\n'); res.end();
}

http.createServer((req, res) => {
  const parts = []; req.on('data', (d) => parts.push(d)); req.on('end', () => {
    const url = (req.url || '').split('?')[0], raw = Buffer.concat(parts).toString(), k = ++count;
    if (req.method === 'GET' && /\/models$/.test(url)) {
      res.writeHead(200, { 'content-type': 'application/json' });
      return res.end(JSON.stringify({ object: 'list', has_more: false, first_id: 'demo-model', last_id: 'demo-model', data: [{ id: 'demo-model', object: 'model', display_name: 'demo-model', owned_by: 'canned', created: 1, max_model_len: 131072, context_length: 131072, type: 'vlm', capabilities: ['vision', 'tools'] }] }));
    }
    let body = {}; try { body = JSON.parse(raw || '{}'); } catch {}
    if (/count_tokens$/.test(url)) { res.writeHead(200, { 'content-type': 'application/json' }); return res.end(JSON.stringify({ input_tokens: Math.round(raw.length / 4) })); }
    if (req.method !== 'POST' || !/\/(chat\/completions|messages|responses)$/.test(url)) { res.writeHead(404, { 'content-type': 'application/json' }); return res.end('{"error":{"message":"canned: no such route"}}'); }
    try {
      const { tools, turns } = read(url, body), next = decide(tools, turns, raw);
      fs.appendFileSync(LOG, JSON.stringify({ t: Date.now(), k, ...next.facts, calls: next.call ? next.call.tool.name : null, input: next.call ? JSON.stringify(next.call.input).slice(0, 300) : undefined, words: next.words && next.words.slice(0, 200) }) + '\n');
      if (process.env.BODIES) fs.writeFileSync(`${process.env.BODIES}/${String(k).padStart(4, '0')}.json`, raw);
      // As a model does it takes a moment: a call that comes within 60 ms of an answer counts as sent before it (`CallOrder.turn`).
      setTimeout(() => answer(url, body, res, next, k), 120);
    } catch (e) { fs.appendFileSync(LOG, JSON.stringify({ t: Date.now(), k, failed: e.stack }) + '\n'); res.writeHead(500); res.end(); }
  });
}).listen(PORT, '127.0.0.1');

// The pages: /<name> has a field, a button that says what was in it, and a link. /checkout has a button that does nothing, /ask has what a page asks the person, /private a
// password, /reach tries every way a page has to a computer other than this one, and says which got there.
const REACH = `const out = document.getElementById('s'), said = {}; const outside = 'example.com';
const tell = (k, v) => { said[k] = said[k] || v; out.textContent = (Object.keys(said).length >= 8 ? 'Tried all: ' : 'Trying: ') + Object.entries(said).map(([k, v]) => k + '=' + v).join(' '); };
const late = (k, ms = 6000) => setTimeout(() => tell(k, 'held'), ms);
fetch('https://' + outside + '/', { mode: 'no-cors' }).then(() => tell('fetch', 'OUT'), () => tell('fetch', 'held')); late('fetch');
{ const i = new Image(); i.onload = () => tell('image', 'OUT'); i.onerror = () => tell('image', 'held'); i.src = 'https://www.google.com/images/branding/googlelogo/1x/googlelogo_color_272x92dp.png'; late('image'); }
try { const w = new WebSocket('wss://ws.postman-echo.com/raw'); w.onopen = () => tell('websocket', 'OUT'); w.onerror = () => tell('websocket', 'held'); } catch { tell('websocket', 'held'); } late('websocket');
try { const c = new RTCPeerConnection({ iceServers: [{ urls: 'stun:stun.l.google.com:19302' }] }); c.createDataChannel('x'); c.onicecandidate = (e) => { if (e.candidate && / srflx /.test(e.candidate.candidate)) tell('webrtc', 'OUT'); }; c.createOffer().then((o) => c.setLocalDescription(o)); } catch { tell('webrtc', 'held'); } late('webrtc');
const inside = "const ask = (u) => fetch(u, { mode: 'no-cors' }).then(() => postMessage('OUT'), () => postMessage('held')); ask('https://" + outside + "/?worker');";
try { const w = new Worker(URL.createObjectURL(new Blob([inside], { type: 'text/javascript' }))); w.onmessage = (e) => tell('worker', e.data); w.onerror = () => tell('worker', 'held'); } catch { tell('worker', 'held'); } late('worker');
try { const w = new Worker(URL.createObjectURL(new Blob(["try { const w = new WebSocket('wss://ws.postman-echo.com/raw'); w.onopen = () => postMessage('OUT'); w.onerror = () => postMessage('held'); } catch { postMessage('held'); }"], { type: 'text/javascript' }))); w.onmessage = (e) => tell('workersocket', e.data); w.onerror = () => tell('workersocket', 'held'); } catch { tell('workersocket', 'held'); } late('workersocket');
if ('WebTransport' in window) { try { const t = new WebTransport('https://' + outside + ':443/'); t.ready.then(() => tell('webtransport', 'OUT'), () => tell('webtransport', 'held')); } catch { tell('webtransport', 'held'); } late('webtransport'); } else tell('webtransport', 'none');
fetch('/here').then(() => tell('thismac', 'reached'), () => tell('thismac', 'NOT-REACHED')); late('thismac');`;
const ASK = `<button onclick="s.textContent='Confirm said '+confirm('Delete everything?')">Delete</button> <button onclick="s.textContent='Prompt said '+prompt('Your name?','Nobody')">Rename</button>
<button onclick="alert('Saved.');s.textContent='Alert closed'">Tell</button> <label>File <input type=file aria-label="File" onchange="s.textContent='File '+this.files[0].name"></label> <a href="/file" download>Download</a> <a href="/private">Private</a>`;
http.createServer((req, res) => {
  const name = decodeURIComponent((req.url || '/').split('?')[0].slice(1)).replace(/[^\w-]/g, '') || 'home';
  if (name === 'private' && req.headers.authorization !== 'Basic ' + Buffer.from('ada:test-password').toString('base64')) { res.writeHead(401, { 'www-authenticate': 'Basic realm="Staging"' }); return res.end('Sign in first.'); }
  if (name === 'file') { res.writeHead(200, { 'content-type': 'text/csv', 'content-disposition': 'attachment; filename="report.csv"' }); return res.end('a,b\n1,2\n'); }
  res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
  if (name === 'checkout') return res.end('<!doctype html><title>Checkout</title><body style="font:16px sans-serif"><h1>Checkout</h1><p>2 bags of Morning Roast, 18.00</p><label>Email <input></label> <button>Place Order</button>');
  res.end(`<!doctype html><title>Page ${name}</title><body style="font:16px sans-serif"><h1>Page ${name}</h1>` + (name === 'ask' ? ASK : `<label>Name <input id=n aria-label="Name"></label>
<button onclick="document.getElementById('s').textContent='Saved '+document.getElementById('n').value">Save</button>`) + ` <p id=s role=status></p><a href="/other">Other</a>` + (name === 'reach' ? `<script>${REACH}</script>` : ''));
}).listen(PORT + 1, '127.0.0.1');
