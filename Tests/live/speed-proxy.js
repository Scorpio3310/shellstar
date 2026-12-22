// Stands between a harness and a real model server, for `Tests/live/run.sh <harness> installed speed`, and writes down when
// each piece of a reply went by and what the server says of the whole: a line of JSON for each streamed reply in
// <out>/speed.jsonl. Nothing is changed on the way.
//
//   node speed-proxy.js <port> <out> <the server's address>
const http = require('http'), fs = require('fs');
const [port, out, target] = process.argv.slice(2), base = new URL(target);

/** What a stream's event holds: how many letters of a reply, whether they are a call's, and what it says of the tokens. */
function read(event) {
  const found = { letters: 0, call: false, output: null, speed: null };
  const delta = event.choices?.[0]?.delta;
  for (const text of [delta?.content, delta?.reasoning_content, delta?.reasoning, ...(delta?.tool_calls ?? []).map((call) => call.function?.arguments ?? '')]) found.letters += text?.length ?? 0;
  if (event.type === 'content_block_delta') found.letters += (event.delta.text ?? event.delta.thinking ?? event.delta.partial_json ?? '').length;
  if (typeof event.delta === 'string' && event.type?.startsWith('response.')) found.letters += event.delta.length;
  found.call = Boolean(delta?.tool_calls) || event.delta?.partial_json != null || (event.type ?? '').startsWith('response.function_call');
  found.output = event.usage?.completion_tokens ?? (event.type === 'message_delta' ? event.usage?.output_tokens : null) ?? event.response?.usage?.output_tokens ?? null;
  found.speed = event.timings?.predicted_per_second ?? null;
  return found;
}

http.createServer((request, answer) => {
  const pieces = [];
  request.on('data', (data) => pieces.push(data));
  request.on('end', () => {
    const body = Buffer.concat(pieces), began = Date.now() / 1000;
    const headers = { ...request.headers, host: base.host };
    const up = http.request({ host: base.hostname, port: base.port, path: request.url, method: request.method, headers }, (reply) => {
      answer.writeHead(reply.statusCode, reply.headers);
      const stream = (reply.headers['content-type'] ?? '').includes('event-stream');
      const record = { path: request.url, began, times: [], letters: 0, call: false, output: null, speed: null };
      let held = '';
      reply.on('data', (data) => {
        answer.write(data);
        if (!stream) return;
        const now = Date.now() / 1000;
        held += data.toString('utf8');
        const lines = held.split('\n');
        held = lines.pop();
        for (const line of lines) {
          if (!line.startsWith('data:') || line.includes('[DONE]')) continue;
          let found;
          try { found = read(JSON.parse(line.slice(5))); } catch { continue; }
          if (found.letters) { record.times.push(now); record.letters += found.letters; }
          record.call ||= found.call;
          record.output = found.output ?? record.output;
          record.speed = found.speed ?? record.speed;
        }
      });
      const done = () => { if (stream && !record.done) { record.done = true; fs.appendFileSync(out + '/speed.jsonl', JSON.stringify(record) + '\n'); } };
      reply.on('end', () => { done(); answer.end(); });
      reply.on('close', done);
    });
    up.on('error', (error) => { answer.writeHead(502, { 'content-type': 'application/json' }); answer.end(JSON.stringify({ error: { message: String(error) } })); });
    answer.on('close', () => up.destroy());
    up.end(body);
  });
}).listen(Number(port), '127.0.0.1');
