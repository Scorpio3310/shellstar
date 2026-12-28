// What the canned model servers share: a model that thinks, and a count with a real tokenizer.
//
// The file "think" in the server's folder, or FAKE_THINK, has the model think before each reply to a request with tools: how
// many tokens, roughly, and what the model's chat template does with it afterwards, as templates differ: "drop" leaves it
// out of every later prompt, "loop" keeps it until the person's next message, "all" keeps all of it. "4000 loop".
//
// With SHELLSTAR_LIVE_COUNT, the address of a counter with a real tokenizer (count.py), a request takes what that says.
const fs = require('fs'), path = require('path');
// Prose that repeats nothing: harnesses stop a model that says the same again and again.
const prose = fs.readFileSync(path.join(__dirname, '../../docs/how-it-works.md'), 'utf8').replace(/[`*|#[\]]/g, ' ').split(/\s+/).filter(Boolean);
let at = 0;
const next = (count) => { const from = at; at = (at + count) % Math.max(1, prose.length - count); return prose.slice(from, from + count).join(' '); };
exports.thinking = (folder) => {
  let said = process.env.FAKE_THINK || '';
  try { said = fs.readFileSync(path.join(folder, 'think'), 'utf8'); } catch {}
  const [count, stays] = said.trim().split(/\s+/);
  return +count > 0 ? { text: next(Math.round(+count * 0.75)), stays: stays || 'drop' } : null;
};
exports.tally = async (body, quiet, stays) => {
  if (!process.env.SHELLSTAR_LIVE_COUNT) return 0;
  const answer = await fetch(process.env.SHELLSTAR_LIVE_COUNT + (quiet ? '/quiet' : '/'), { method: 'POST', headers: { 'x-stays': stays || 'drop' }, body: JSON.stringify(body) });
  return (await answer.json()).total;
};
// What a reply took, by its texts.
exports.output = (texts) => exports.tally({ messages: [{ role: 'assistant', content: texts.filter(Boolean).join(' ') }] }, true);
// How long the newest reply's thinking was, for the check to hold what the app says against: the file "thought".
exports.thought = async (folder, thinks) => { if (thinks) fs.writeFileSync(path.join(folder, 'thought'), String(await exports.output([thinks.text]))); };
