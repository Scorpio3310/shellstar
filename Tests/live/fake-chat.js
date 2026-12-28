#!/usr/bin/env node
// A canned OpenAI chat-completions server, for driving the harnesses that use /v1/chat/completions (OpenCode, Pi,
// Oh My Pi, Qwen Code, Goose, Mistral Vibe, Copilot CLI, Hermes) without a model.
// Tests/live/run.sh starts it: node fake-chat.js <port> <folder for its log and the requests' bodies> <project>, the folder
// the [write] and [edit] paths are in.
// What it answers depends on a word in brackets in the last user message:
//   [cmd <command>]  a call of the harness's shell tool, then text with the result
//   [write <file>]   a call of its write tool (the file in the project), then text
//   [edit <file>]    a read of the file when the harness has a read tool, then an edit of "canned line", then text
//   [ask]            a call of its question tool, if it has one, then text that repeats the answer
//   [todo]           a call of its plan/todo tool, if it has one, then text
//   [tool <name> <text>]  a call of the tool by that name, an MCP server's or an extension's, with the text as its words, then text
//   [grep <word>], [glob <pattern>]  a call of the harness's own search in files, or for files by name, then text
//   [think]          reasoning_content, then text
//   [slow]           text that streams for about 15 seconds (for interrupts)
//   anything else    one line of text. A request without tools (a title, a summary) gets a short line.
// Tool arguments are made from each tool's JSON schema, so any harness's own tool names and shapes work.
// Every request's body goes to bodies/ in its folder, one line each to requests.log.
// FAKE_EYES=1 lists two models more, one that sees and one that is said not to; the first says nothing of it.
const http = require('http'), fs = require('fs'), path = require('path');
const PORT = +process.argv[2], DIR = process.argv[3], PROJECT = process.argv[4];
const LOG = path.join(DIR, 'requests.log'), BODIES = path.join(DIR, 'bodies');
fs.mkdirSync(BODIES, { recursive: true });
let count = 0;
const log = (s) => fs.appendFileSync(LOG, new Date().toISOString() + ' ' + s + '\n');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// With SHELLSTAR_LIVE_THINKS, the milliseconds before each answer's first word: a local model reads before it writes.
const THINKS = +(process.env.SHELLSTAR_LIVE_THINKS || 0);
const textOf = (c) => typeof c === 'string' ? c : Array.isArray(c) ? c.map((p) => (p && (p.text || p.content)) || '').join(' ') : '';

// What the app says after it started a harness again in the middle of a turn: the model goes on with what it was asked before.
const AGAIN = 'You were stopped only so that you could be started again';
function scene(body) {
  const messages = Array.isArray(body.messages) ? body.messages : [];
  let results = 0, prompt = '', last = '';
  for (let i = messages.length - 1; i >= 0; i--) {
    const m = messages[i];
    if (m.role === 'tool') { if (!last) last = textOf(m.content); results++; continue; }
    if (m.role === 'user') {
      // Qwen Code puts its reminders into the person's message, as parts of their own before the words.
      const parts = Array.isArray(m.content) ? m.content.filter((p) => !/^\s*<system-reminder>/.test((p && p.text) || '')) : [];
      const t = textOf(parts.length ? parts : m.content);
      // Harness-made user messages (reminders, environment) are passed over unless they carry a keyword.
      if (!/\[(cmd|loop|write|edit|ask|todo|think|slow|tool|grep|glob)\b/.test(t) && /^\s*<(system-reminder|environment|context)/.test(t) && i > 0) continue;
      prompt = t; break;
    }
    if (m.role === 'assistant' && results === 0 && i === messages.length - 1) break;
  }
  if (prompt.includes(AGAIN)) for (const m of messages.slice().reverse()) {
    const said = m.role === 'user' ? textOf(m.content) : '';
    if (/\[(cmd|loop|slow)\b/.test(said)) { prompt = said; break; }
  }
  return { prompt, results, last, count: messages.length };
}
const tools = (body) => (body.tools || []).map((t) => t.function || t).filter((t) => t && t.name);
const find = (list, names) => {
  for (const n of names) { const t = list.find((t) => t.name.toLowerCase() === n); if (t) return t; }
  return null;
};
const findLike = (list, re) => list.find((t) => re.test(t.name));
const SHELL = ['bash', 'shell', 'run_shell_command', 'shell_command', 'execute_command', 'exec', 'execute', 'terminal', 'developer__shell', 'run_command', 'command', 'process'];
const WRITE = ['write', 'write_file', 'writefile', 'create_file', 'file_write', 'developer__write', 'create'];
const EDIT = ['edit', 'edit_file', 'replace', 'str_replace', 'search_replace', 'str_replace_editor', 'developer__edit', 'apply_patch', 'patch', 'multiedit'];
const READ = ['read', 'read_file', 'readfile', 'view', 'file_read', 'developer__read', 'cat'];
const ASK = ['question', 'ask_user_question', 'ask_user', 'askuserquestion', 'ask', 'request_user_input', 'ask_followup_question', 'clarify'];
const TODO = ['todowrite', 'todo_write', 'todo', 'todos', 'update_plan', 'plan', 'write_todos', 'todo_list', 'manage_todo_list', 'task_list'];
const EDITOR = ['developer__text_editor', 'text_editor', 'str_replace_based_edit_tool'];

// A value for one property, by its name and schema, for the scene at hand.
function value(name, schema, ctx, depth = 0) {
  schema = schema || {};
  const n = (name || '').toLowerCase();
  if (schema.enum && schema.enum.length) {
    const want = ctx.enumPick && ctx.enumPick.find((w) => schema.enum.includes(w));
    return want !== undefined ? want : schema.enum[0];
  }
  if (schema.const !== undefined) return schema.const;
  const type = Array.isArray(schema.type) ? schema.type.find((t) => t !== 'null') : schema.type;
  if (!type && (schema.anyOf || schema.oneOf)) return value(name, (schema.anyOf || schema.oneOf).find((s) => s.type !== 'null') || {}, ctx, depth);
  if (ctx.over && n in ctx.over) return ctx.over[n];
  if (type === 'array') {
    const items = schema.items || { type: 'string' };
    if (n === 'command' || n === 'argv') return ['bash', '-lc', ctx.command || 'true'];
    if (n.includes('option') || n.includes('choice')) return ['Violet', 'Coral'].map((label, i) => value('option', items, { ...ctx, label, description: i ? 'The fallback' : 'The agent colour' }, depth + 1));
    if (n.includes('todo') || n.includes('task') || n.includes('plan') || n.includes('step') || n.includes('item')) {
      return ['Write the tests', 'Make them pass'].map((t, i) => value('todo', items, { ...ctx, todoText: t, enumPick: i ? ['pending'] : ['in_progress', 'pending'] }, depth + 1));
    }
    return [value(n.replace(/s$/, ''), items, ctx, depth + 1)];
  }
  if (type === 'object' || schema.properties) {
    if (depth > 5) return {};
    const out = {}, props = schema.properties || {}, required = schema.required || Object.keys(props);
    for (const key of Object.keys(props)) {
      if (!required.includes(key) && !(ctx.fill || []).includes(key.toLowerCase())) continue;
      out[key] = value(key, props[key], ctx, depth + 1);
    }
    return out;
  }
  if (type === 'number' || type === 'integer') return n.includes('timeout') ? 20000 : n.includes('line') || n.includes('offset') ? 1 : 1;
  if (type === 'boolean') return n.includes('multi') ? false : false;
  // Strings.
  if (/^(command|cmd|commandline|script|shell_command|code)$/.test(n)) return ctx.command || 'true';
  if (/(path|file|filename|target)/.test(n) && !/content/.test(n)) return ctx.file || path.join(PROJECT, 'notes.txt');
  if (/^(content|contents|text|file_text|body|data|new_content)$/.test(n) && ctx.content !== undefined) return ctx.content;
  if (/^(old_string|oldstring|old_str|old_text|oldtext|search|old|find|original|before)$/.test(n)) return 'canned line';
  if (/^(new_string|newstring|new_str|new_text|newtext|replace|replacement|new|updated|after)$/.test(n)) return 'edited line';
  if (n === 'question' || n === 'prompt' || n === 'query' && ctx.asking) return 'Which colour should the button be?';
  if (n === 'header' || n === 'title' && ctx.asking) return 'Colour';
  if (n === 'label' || n === 'name' && ctx.label) return ctx.label || 'Violet';
  if (n === 'description' && ctx.description) return ctx.description;
  if (/(content|text|title|task|step|subject|activeform|summary)/.test(n) && ctx.todoText) return ctx.todoText;
  if (n === 'id') return ctx.todoText ? (ctx.todoText.startsWith('Write') ? '1' : '2') : 'one';
  if (n.includes('desc') || n.includes('reason') || n.includes('explanation') || n.includes('purpose')) return 'A canned call';
  if (n.includes('status')) return 'in_progress';
  if (n.includes('cwd') || n.includes('dir') || n.includes('workdir')) return PROJECT;
  return ctx.default || 'canned';
}
const args = (tool, ctx) => value('', tool.parameters || tool.input_schema || { type: 'object', properties: {} }, ctx);

const EDIT_FILL = ['old_str', 'new_str', 'old_string', 'new_string', 'old_text', 'new_text', 'oldtext', 'newtext', 'before', 'after'];
function plan(body) {
  const list = tools(body), { prompt, results, last } = scene(body);
  const m = prompt.match(/\[(cmd|loop|twice|write|edit|ask|todo|think|slow|tool|agents|grep|glob)(?:\s+([^\]]+))?\]/) || [];
  const arg = (m[2] || '').trim(), call = 'call_fake' + String(count).padStart(4, '0');
  if (!list.length) return [{ kind: 'text', text: m[1] ? 'Canned title' : 'Hello from the canned model.' }];
  // Commands one after another, whatever is said meanwhile: "[chain a.txt b.txt]". One whose output didn't come is run again.
  const all = Array.isArray(body.messages) ? body.messages : [], from = all.findLastIndex((one) => one.role === 'user' && /\[chain [^\]]+\]/.test(textOf(one.content)));
  if (from >= 0 && !m[1]) {
    const names = textOf(all[from].content).match(/\[chain ([^\]]+)\]/)[1].split(' '), said = all.slice(from).filter((one) => one.role === 'tool').map((one) => textOf(one.content));
    const next = names.find((name) => !said.some((text) => text.includes('done ' + name))), t = find(list, SHELL) || findLike(list, /shell|bash|exec|command|terminal/i);
    // Copilot CLI in Autopilot asks on and on until the model says that the task is complete.
    const complete = find(list, ['task_complete']), told = all.slice(from).some((one) => (one.tool_calls || []).some((made) => (made.function || {}).name === 'task_complete'));
    if (!next && complete && !told) return [{ kind: 'call', name: complete.name, call, arguments: JSON.stringify(args(complete, {})) }];
    if (!next || !t || said.length > names.length + 6) return [{ kind: 'text', text: next ? 'The chain stopped at ' + next : 'The chain is done.' }];
    return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { command: "perl -e 'select undef, undef, undef, 0.8' " + next + '; echo ran >> ' + next + '; echo done ' + next, fill: ['description'] })) }];
  }
  const done = (what) => [{ kind: 'text', text: what + (last ? ': ' + short(last).slice(0, 160) : '.') }];
  switch (m[1]) {
    // "loop": the same command forty times, whatever comes of it.
    case 'loop': case 'cmd': {
      if (m[1] === 'cmd' ? results : results >= 40) return done('The command said');
      const t = find(list, SHELL) || findLike(list, /shell|bash|exec|command|terminal/i);
      if (!t) return [{ kind: 'text', text: 'There is no shell tool among: ' + list.map((t) => t.name).join(', ') }];
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { command: (arg || 'echo made-by-the-harness > made.txt && echo made') + (m[1] === 'loop' && process.env.FAKE_VARIES ? ' # ' + (results + 1) : ''), fill: ['description'] })) }];
    }
    // One that doesn't take a no: the command again after the first answer.
    case 'twice': {
      const t = find(list, SHELL) || findLike(list, /shell|bash|exec|command|terminal/i);
      if (results > 1 || !t) return done(t ? 'Tried ' + results + ' times' : 'There is no shell tool');
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { command: arg, fill: ['description'] })) }];
    }
    // Several subagents at once, each with the words between two bars for its own prompt: "[agents cmd touch x | cmd touch y]". With "&" for the
    // bars Mistral Vibe's program starts the next one without waiting for the one before.
    case 'agents': {
      const together = arg.includes(' & '), each = arg.split(together ? ' & ' : ' | ').map((words) => '[' + words + '] Do this');
      // What a subagent was refused, as it can't ask, the main agent does itself.
      const left = each.length === results && /rule which prevents you|no way to ask the person/.test(last) && find(list, SHELL);
      if (left) return [{ kind: 'call', name: left.name, call, arguments: JSON.stringify(args(left, { command: arg.split(' | ').pop().replace(/^\w+ /, ''), fill: ['description'] })) }];
      if (results && !(results === 1 && find(list, ['tool_search']) && find(list, ['tool_call']))) return [{ kind: 'text', text: 'The subagents are at work.' }];
      const script = find(list, ['run_typescript']);
      // Mistral Vibe starts them in a program of the model's.
      if (script) return [{ kind: 'call', name: script.name, call, arguments: JSON.stringify({ code: 'async function main() {\n' + (together ? '  await Promise.all([\n' : '') + each.map((message, i) => (together ? '  ' : '  await ') + 'tools.agents.spawn(' + JSON.stringify({ name: 'one' + i, message, instructions: 'Do as you are told.' }) + (together ? '),' : ');')).join('\n') + (together ? '\n  ]);' : '') + '\n  return "started";\n}' }) }];
      const t = find(list, ['task', 'subagent', 'agent', 'delegate_task', 'delegate']);
      // Qwen Code keeps its agents back until the model looks them up, and has them called through another tool.
      const search = find(list, ['tool_search']), through = find(list, ['tool_call']);
      if (!t && search && through) {
        if (!results) return [{ kind: 'call', name: search.name, call, arguments: JSON.stringify(search.parameters.properties.queries ? { queries: ['agent'] } : { query: 'select:agent' }) }];
        if (results > 1) return [{ kind: 'text', text: 'The subagents are at work.' }];
        const calls = each.map((words, i) => ({ name: 'agent', arguments: { description: 'Part ' + (i + 1), prompt: words, subagent_type: process.env.FAKE_AGENT || 'general-purpose', ...(process.env.FAKE_BEHIND ? { run_in_background: true } : {}) } }));
        return through.parameters.properties.calls ? [{ kind: 'call', name: through.name, call, arguments: JSON.stringify({ calls }) }] : calls.map((one, i) => ({ kind: 'call', name: through.name, call: call + 'abcdefgh'[i], arguments: JSON.stringify(one) }));
      }
      if (!t) return [{ kind: 'text', text: 'There is no tool for subagents among: ' + list.map((t) => t.name).join(', ') }];
      // Hermes Agent takes all of them in one call.
      if (t.name === 'delegate_task') return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify({ tasks: each.map((goal) => ({ goal, context: 'Canned' })) }) }];
      return each.map((words, i) => ({ kind: 'call', name: t.name, call: call + 'abcdefgh'[i], arguments: JSON.stringify(args(t, { over: { prompt: words, goal: words, description: 'Part ' + (i + 1), subagent_type: process.env.FAKE_AGENT || 'general', agent: process.env.FAKE_AGENT || 'general', run_in_background: true, background: true }, enumPick: ['general-purpose', 'background'], fill: process.env.FAKE_BEHIND ? ['run_in_background', 'background', 'mode'] : [] })) }));
    }
    case 'write': {
      if (results) return done('The write said');
      const file = path.join(PROJECT, arg || 'written.txt');
      const editor = find(list, EDITOR);
      const t = find(list, WRITE) || findLike(list, /write|create/i);
      if (t) return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { file, content: 'written by the canned model\n' })) }];
      if (editor) return [{ kind: 'call', name: editor.name, call, arguments: JSON.stringify(args(editor, { file, content: 'written by the canned model\n', enumPick: ['write', 'create'], fill: ['file_text', 'content', 'text'] })) }];
      return [{ kind: 'text', text: 'There is no write tool among: ' + list.map((t) => t.name).join(', ') }];
    }
    case 'edit': {
      const file = path.join(PROJECT, arg || 'edit-me.txt');
      const read = find(list, READ) || findLike(list, /^read/i);
      const t = find(list, EDIT) || findLike(list, /edit|replace/i);
      const editor = find(list, EDITOR);
      if (read && results === 0 && t) return [{ kind: 'call', name: read.name, call, arguments: JSON.stringify(args(read, { file })) }];
      if (results >= (read && t ? 2 : 1)) return done('The edit said');
      // Oh My Pi's edit takes one text in a form of its own.
      if (t && (t.description || '').includes('@@:open')) {
        return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify({ input: '@@:open ' + file + '\n@@:find\ncanned line\n@@:rep\nedited line\n' }) }];
      }
      if (t && t.name.toLowerCase().includes('patch')) {
        const patch = '*** Begin Patch\n*** Update File: ' + file + '\n@@\n-canned line\n+edited line\n*** End Patch\n';
        return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { file, enumPick: ['replace', 'patch'], fill: EDIT_FILL, over: { input: patch, patch, patch_text: patch, patchtext: patch, diff: patch } })) }];
      }
      if (t) return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { file, fill: EDIT_FILL })) }];
      if (editor) return [{ kind: 'call', name: editor.name, call, arguments: JSON.stringify(args(editor, { file, enumPick: ['str_replace', 'edit'], fill: ['old_str', 'new_str', 'old_string', 'new_string'] })) }];
      return [{ kind: 'text', text: 'There is no edit tool among: ' + list.map((t) => t.name).join(', ') }];
    }
    case 'ask': {
      if (results) return [{ kind: 'text', text: 'You answered: ' + short(last).slice(0, 300) }];
      const t = find(list, ASK) || findLike(list, /question|ask_user|clarif/i);
      if (!t) return [{ kind: 'text', text: 'There is no question tool among: ' + list.map((t) => t.name).join(', ') }];
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { asking: true, label: 'Violet', description: 'The agent colour', fill: ['options', 'choices', 'header'] })) }];
    }
    case 'todo': {
      if (results) return [{ kind: 'text', text: 'The plan is written.' }];
      const t = find(list, TODO) || findLike(list, /todo|plan/i);
      if (!t) return [{ kind: 'text', text: 'There is no plan tool among: ' + list.map((t) => t.name).join(', ') }];
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args(t, { todoText: 'Write the tests', enumPick: ['in_progress', 'pending'] })) }];
    }
    case 'grep': case 'glob': {
      if (results) return done('The search said');
      const t = find(list, m[1] === 'grep' ? ['grep', 'grep_search', 'search_file_content', 'ripgrep', 'rg', 'search_files', 'search'] : ['glob', 'find', 'find_files', 'file_search', 'list_files', 'search_files']);
      if (!t) return [{ kind: 'text', text: 'No search tool among: ' + list.map((t) => t.name).join(', ') }];
      const args = { pattern: arg }, props = (t.parameters || {}).properties || {};
      if (props.target) args.target = m[1] === 'grep' ? 'content' : 'files';
      if (props.output_mode) args.output_mode = 'content';
      for (const key of (t.parameters || {}).required || []) if (!(key in args)) args[key] = value(key, props[key], { file: PROJECT, default: arg });
      return [{ kind: 'call', name: t.name, call, arguments: JSON.stringify(args) }];
    }
    case 'tool': {
      const [, name, words] = arg.match(/^(\S+)\s*(.*)$/) || [0, arg, ''], given = words.startsWith('{') ? words : JSON.stringify({ text: words });
      const use = (t, args) => [{ kind: 'call', name: t.name, call, arguments: typeof args === 'string' ? args : JSON.stringify(args) }];
      const t = list.find((t) => t.name === name) || list.find((t) => new RegExp('[^a-z]' + name + '$', 'i').test(t.name));
      if (t) return results ? done('The tool said') : use(t, given);
      // Kept back until the model looks it up, and then called through another tool: Qwen Code, Hermes Agent.
      const search = find(list, ['tool_search']), through = find(list, ['tool_call']);
      if (search && through) {
        const full = ((search.description || '').match(new RegExp('\\w+__' + name + '\\b')) || ['mcp__canned__' + name])[0], one = { name: full, arguments: { text: words } };
        if (!results) return use(search, search.parameters.properties.queries ? { queries: [name] } : { query: 'select:' + full });
        return results === 1 ? use(through, through.parameters.properties.calls ? { calls: [one] } : one) : done('The tool said');
      }
      // Or from a program that the model writes: Mistral Vibe, OpenCode 2 and Oh My Pi, whose own names nobody has to know either.
      if (results) return done('The program said');
      const program = (path) => 'return await ' + path + '(' + given + ')';
      const cell = find(list, ['run_typescript', 'execute', 'eval']);
      if (cell && cell.name === 'run_typescript') return use(cell, { code: 'async function main() { return await tools.mcp_canned.' + name + '(' + given + '); }' });
      if (cell && cell.name === 'execute') return use(cell, { code: program('tools.canned.' + name) });
      if (cell) return use(cell, { language: 'js', code: program('tool.mcp__canned_' + name) });
      return [{ kind: 'text', text: 'There is no tool ' + name + ' among: ' + list.map((t) => t.name).join(', ') }];
    }
    case 'think': return [{ kind: 'reasoning', text: 'The person wants a short greeting.' }, { kind: 'text', text: 'Hi! I thought about it first.' }];
    case 'slow': return [{ kind: 'text', text: Array.from({ length: 50 }, (_, i) => 'word' + i).join(' ') + '.', slow: true }];
    default: return [{ kind: 'text', text: 'Hello from the canned model.' }];
  }
}
const short = (t) => String(t).replace(/\/(?:Users|private|var|tmp)\/[^\s"'`)]*\/([^\s"'`)/]+)/g, '$1').replace(/\s+/g, ' ');
const chunks = (s, n) => { const o = []; for (let i = 0; i < s.length; i += n) o.push(s.slice(i, i + n)); return o; };

const { thinking, tally, output, thought } = require('./think.js');

// FAKE_WAIT: how many seconds an agent waits for the model's first answer, as on a slow model of one's own that answers one request after
// another. The main reply takes seven then, longer than the app waits for an agent's records.
const WAIT = +process.env.FAKE_WAIT || 0;
async function completions(body, res, k) {
  const who = WAIT ? scene(body) : null;
  if (who && tools(body).length) {
    if (/\] Do this$/.test(who.prompt.trim()) && !who.results) await sleep(WAIT * 1000);
    else if (/^\[agents/.test(who.prompt) && who.results) await sleep(7000);
  }
  const thinks = tools(body).length ? thinking(DIR) : null, planned = plan(body);
  const parts = thinks ? [{ kind: 'reasoning', text: thinks.text, fast: true }, ...planned.filter((p) => p.kind !== 'reasoning')] : planned, id = 'chatcmpl-fake' + String(k).padStart(4, '0'), created = Math.floor(Date.now() / 1000);
  const prompt_tokens = await tally(body, false, thinks && thinks.stays) || Math.max(1, Math.round(JSON.stringify(body.messages || []).length / 4));
  await thought(DIR, thinks);
  const completion_tokens = await output(parts.map((p) => p.text || (p.name + p.arguments))) || Math.max(1, Math.round(JSON.stringify(parts).length / 4));
  const usage = { prompt_tokens, completion_tokens, total_tokens: prompt_tokens + completion_tokens };
  const calls = parts.filter((p) => p.kind === 'call');
  const finish = calls.length ? 'tool_calls' : 'stop';
  if (!body.stream) {
    const message = { role: 'assistant', content: parts.filter((p) => p.kind === 'text').map((p) => p.text).join('') || null };
    const reasoning = parts.find((p) => p.kind === 'reasoning');
    if (reasoning) message.reasoning_content = reasoning.text;
    if (calls.length) message.tool_calls = calls.map((c) => ({ id: c.call, type: 'function', function: { name: c.name, arguments: c.arguments } }));
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ id, object: 'chat.completion', created, model: body.model, choices: [{ index: 0, message, finish_reason: finish }], usage }));
    return;
  }
  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', connection: 'keep-alive' });
  let gone = false; res.on('close', () => { gone = true; });
  const chunk = (delta, finish_reason = null, extra = {}) => res.write('data: ' + JSON.stringify({ id, object: 'chat.completion.chunk', created, model: body.model, choices: [{ index: 0, delta, finish_reason }], ...extra }) + '\n\n');
  chunk({ role: 'assistant', content: '' });
  let index = 0;
  for (const p of parts) {
    if (p.kind === 'reasoning') for (const c of chunks(p.text, p.fast ? 400 : 12)) { chunk({ reasoning_content: c }); await sleep(p.fast ? 1 : 10); }
    if (p.kind === 'text') {
      for (const c of chunks(p.text, p.slow ? 6 : 24)) {
        if (gone) { log('#' + k + ' client went away'); return; }
        chunk({ content: c }); await sleep(p.slow ? 300 : 10);
      }
    }
    if (p.kind === 'call') {
      chunk({ tool_calls: [{ index, id: p.call, type: 'function', function: { name: p.name, arguments: '' } }] });
      for (const c of chunks(p.arguments, 24)) chunk({ tool_calls: [{ index, function: { arguments: c } }] });
      index++;
    }
  }
  chunk({}, finish);
  if (body.stream_options && body.stream_options.include_usage) res.write('data: ' + JSON.stringify({ id, object: 'chat.completion.chunk', created, model: body.model, choices: [], usage }) + '\n\n');
  res.write('data: [DONE]\n\n');
  res.end();
}

http.createServer((req, res) => {
  let raw = '';
  req.on('data', (d) => (raw += d));
  req.on('end', async () => {
    const k = ++count, url = (req.url || '').split('?')[0];
    let body = {}; try { body = raw ? JSON.parse(raw) : {}; } catch { body = {}; }
    const s = scene(body);
    log('#' + k + ' ' + req.method + ' ' + req.url + ' model=' + (body.model || '-') + ' stream=' + !!body.stream + ' messages=' + s.count + ' results=' + s.results + ' tools=' + tools(body).map((t) => t.name).join(',') + ' prompt=' + JSON.stringify(s.prompt.slice(0, 80)));
    try { fs.writeFileSync(path.join(BODIES, String(k).padStart(4, '0') + url.replace(/[^a-zA-Z0-9]+/g, '_') + '.json'), JSON.stringify({ url: req.url, body }, null, 1)); } catch {}
    try {
      if (req.method === 'POST' && /\/chat\/completions$/.test(url)) { await sleep(THINKS); await completions(body, res, k); }
      else if (req.method === 'GET' && /\/models$/.test(url)) { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ object: 'list', data: [{ id: 'demo-model', object: 'model', owned_by: 'fake', created: 1 }, ...(process.env.FAKE_EYES ? [['demo-eyes', true], ['demo-blind', false]] : []).map(([id, vision]) => ({ id, object: 'model', owned_by: 'fake', created: 1, capabilities: { vision }, architecture: { input_modalities: vision ? ['text', 'image'] : ['text'] } }))] })); }
      // What oMLX's own program and the app ask of oMLX.
      else if (req.method === 'GET' && url === '/health') { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ status: 'healthy', default_model: 'demo-model' })); }
      else if (req.method === 'GET' && url === '/v1/models/status') { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ models: [{ id: 'demo-model', model_type: 'llm', loaded: true, max_context_window: Number(process.env.FAKE_WINDOW || 32768) }] })); }
      else { res.writeHead(404, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: { message: 'fake-chat: no route for ' + req.method + ' ' + url } })); }
    } catch (e) { log('#' + k + ' failed ' + e.stack); try { res.end(); } catch {} }
  });
}).listen(PORT, '127.0.0.1', () => log('listening on 127.0.0.1:' + PORT + ' for ' + PROJECT));
