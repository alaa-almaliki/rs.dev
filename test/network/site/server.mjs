import { createServer } from 'node:http';

const vite = `https://${process.env.PROBE_HOST}:30101`;
const page = `<!doctype html>
<html lang="en"><meta charset="utf-8"><title>rs.dev network probe</title>
<body style="font:20px system-ui;margin:3rem">
<h1>rs.dev network probe</h1>
<p>Live text: <strong id="version">not loaded, Vite failed</strong></p>
<p>Page opened at <strong id="opened"></strong>. This time must not change when the live text does.</p>
<script>document.querySelector('#opened').textContent = new Date().toLocaleTimeString();</script>
<script type="module" src="${vite}/@vite/client"></script>
<script type="module" src="${vite}/main.js"></script>
</body></html>`;

createServer((request, response) => {
    response.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    response.end(page);
}).listen(30100, '127.0.0.1');
