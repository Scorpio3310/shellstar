// front.js PORT CANNED REAL: an oMLX whose replies are canned. What a model would write comes from canned.js, all else (the list
// of models, what `omlx-cli launch` asks) from the real oMLX of this check's own.
const http = require('http'); const [port, canned, real] = process.argv.slice(2).map(Number);
http.createServer((q, s) => {
  const to = /\/(chat\/completions|messages|responses)$/.test(q.url.split('?')[0]) ? canned : real;
  const p = http.request({ host: '127.0.0.1', port: to, path: q.url, method: q.method, headers: q.headers }, (r) => { s.writeHead(r.statusCode, r.headers); r.pipe(s); });
  p.on('error', () => { s.writeHead(502); s.end(); }); s.on('close', () => p.destroy()); q.pipe(p);
}).listen(port, '127.0.0.1');
