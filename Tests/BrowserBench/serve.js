#!/usr/bin/env node
// The bench's web server: the files in public/ on 127.0.0.1, and nothing else. Node's own modules only,
// because the test machine has Node and no packages.
//
//   node serve.js [port] [--open [path]]
//
// The port defaults to 5173, and 0 takes a free one. Once it listens it prints its address the way dev
// servers do ("  Local:   http://127.0.0.1:5173/"), so that a terminal that looks for such lines finds it.
// `--open` then opens the address, or the path given after it, with `$BROWSER`, as `vite --open` and
// Python's webbrowser do; without a `BROWSER` it opens nothing.
//
// Paths without a file extension that name no file get index.html, so the shop's own routes survive a
// reload. `?delay=<ms>` (at most 5000) holds a reply back, as a slow API would. The page reports what
// was done in it to POST /__bench/event, and every request and event is printed, so the person running
// the bench can see what a harness did without taking its word for it.
'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');

const usage = 'Usage: node serve.js [port] [--open [path]]';
let port = 5173;
let opens = null;
const words = process.argv.slice(2);
for (let i = 0; i < words.length; i++) {
    const word = words[i];
    if (word === '--help' || word === '-h') {
        console.log(usage);
        process.exit(0);
    } else if (word === '--open') {
        opens = '/';
        // A path of the bench's own, as `vite --open /about` takes one. Anything else after it is the next word.
        if (words[i + 1]?.startsWith('/')) opens = words[++i];
    } else if (/^\d+$/.test(word)) {
        port = Number(word);
    } else {
        console.error(usage);
        process.exit(2);
    }
}
if (!Number.isInteger(port) || port < 0 || port > 65535 || (opens !== null && !/^\/[\x21-\x7e]*$/.test(opens))) {
    console.error(usage);
    process.exit(2);
}
const root = fs.realpathSync(path.join(__dirname, 'public'));

const types = {
    '.html': 'text/html; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.js': 'text/javascript; charset=utf-8',
    '.mjs': 'text/javascript; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.txt': 'text/plain; charset=utf-8',
    '.svg': 'image/svg+xml',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.gif': 'image/gif',
    '.webp': 'image/webp',
    '.ico': 'image/x-icon',
    '.woff2': 'font/woff2',
};

// One printable line, so that nothing a page sends can draw on the terminal.
function printable(value, limit = 200) {
    let line = '';
    for (const c of String(value ?? '')) {
        const n = c.codePointAt(0);
        // C0 and C1 controls, line and paragraph separators, and the characters that turn text around.
        const hidden = n < 0x20 || (n >= 0x7f && n < 0xa0) || n === 0x2028 || n === 0x2029
            || (n >= 0x202a && n <= 0x202e) || (n >= 0x2066 && n <= 0x2069);
        line += hidden ? ' ' : c;
        if (line.length >= limit) break;
    }
    return line;
}

function log(line) {
    const time = new Date().toTimeString().slice(0, 8);
    console.log(`${time} ${line}`);
}

function send(response, status, body, type = 'text/plain; charset=utf-8', head = false) {
    const data = Buffer.from(body);
    response.writeHead(status, {
        'Content-Type': type,
        'Content-Length': data.length,
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff',
    });
    response.end(head ? undefined : data);
}

function inside(file) {
    return file === root || file.startsWith(root + path.sep);
}

// The file a URL path names inside public/, or null. `..`, dot files, NUL and links that lead out are refused.
function resolve(pathname) {
    let decoded;
    try { decoded = decodeURIComponent(pathname); } catch { return null; }
    if (decoded.includes('\0') || decoded.includes('\\')) return null;
    const parts = decoded.split('/').filter(Boolean);
    if (parts.some(part => part.startsWith('.'))) return null;
    let file = path.join(root, ...parts);
    if (!inside(file)) return null;
    try {
        file = fs.realpathSync(file);
        if (!inside(file)) return null;
        if (fs.statSync(file).isDirectory()) {
            file = path.join(file, 'index.html');
            file = fs.realpathSync(file);
            if (!inside(file)) return null;
        }
        return fs.statSync(file).isFile() ? file : null;
    } catch {
        return null;
    }
}

function event(request, response) {
    let size = 0;
    const chunks = [];
    request.on('data', chunk => {
        size += chunk.length;
        if (size <= 4096) chunks.push(chunk);
    });
    request.on('end', () => {
        if (size > 4096) return send(response, 413, 'Too large.\n');
        try {
            const { name, detail } = JSON.parse(Buffer.concat(chunks).toString('utf8'));
            log(`event ${printable(name, 40)}${detail ? ' ' + printable(detail) : ''}`);
        } catch {
            log('event (unreadable)');
        }
        response.writeHead(204, { 'Cache-Control': 'no-store' });
        response.end();
    });
}

const server = http.createServer((request, response) => {
    let url;
    try { url = new URL(request.url, 'http://127.0.0.1'); } catch { return send(response, 400, 'Bad request.\n'); }
    response.on('finish', () => {
        if (url.pathname !== '/__bench/event') log(`${request.method} ${printable(url.pathname + url.search)} ${response.statusCode}`);
    });

    if (url.pathname === '/__bench/event') {
        if (request.method !== 'POST') return send(response, 405, 'POST only.\n');
        return event(request, response);
    }
    if (request.method !== 'GET' && request.method !== 'HEAD') {
        response.setHeader('Allow', 'GET, HEAD');
        return send(response, 405, 'GET and HEAD only.\n');
    }
    const head = request.method === 'HEAD';

    let file = resolve(url.pathname);
    // A route of the shop, such as /products/lamp, is the app's page.
    if (!file && path.posix.extname(url.pathname) === '') file = resolve('/index.html');
    if (!file) return send(response, 404, 'Not found.\n', undefined, head);

    const type = types[path.extname(file).toLowerCase()] ?? 'application/octet-stream';
    const delay = Math.min(Math.max(Number(url.searchParams.get('delay')) || 0, 0), 5000);
    setTimeout(() => {
        fs.readFile(file, (error, data) => {
            if (error) return send(response, 500, 'Could not read the file.\n', undefined, head);
            send(response, 200, data, type, head);
        });
    }, delay);
});

server.on('error', error => {
    console.error(error.code === 'EADDRINUSE' ? `Port ${port} is in use. Give another: node serve.js <port>` : error.message);
    process.exit(1);
});

// Runs `$BROWSER <url>` the way dev servers and Python's webbrowser do: through the shell, so that a BROWSER of
// several words works. The address is the script's first argument, never part of the command's text. What is
// printed names the path alone, so that the only address in the output is the Local one.
function open(url) {
    const browser = process.env.BROWSER;
    if (!browser) {
        console.log('  --open: BROWSER is not set, so nothing was opened.');
        return;
    }
    console.log(`  Opening ${new URL(url).pathname} with BROWSER (${printable(browser)})`);
    const child = spawn('/bin/sh', ['-c', '$BROWSER "$1"', 'sh', url], { stdio: ['ignore', 'inherit', 'inherit'] });
    child.on('error', error => console.log(`  BROWSER could not be started: ${printable(error.message)}`));
    child.on('exit', (code, signal) => {
        console.log(signal ? `  BROWSER was stopped by ${signal}.` : `  BROWSER finished with status ${code}.`);
    });
}

server.listen(port, '127.0.0.1', () => {
    const address = `http://127.0.0.1:${server.address().port}/`;
    console.log('BenchBuy is ready: public/ on 127.0.0.1 only. Control-C stops it.\n');
    console.log(`  Local:   ${address}\n`);
    // Joined, not resolved: a path such as //example.com stays a path on this server.
    if (opens !== null) open(address.slice(0, -1) + opens);
});
for (const signal of ['SIGINT', 'SIGTERM']) {
    process.on(signal, () => server.close(() => process.exit(0)));
}
