// Minimal static file server: `npm start` → http://localhost:8022
import { createServer } from 'node:http';
import { createReadStream, statSync } from 'node:fs';
import { extname, join, normalize, resolve } from 'node:path';

const root = resolve(process.argv[2] || '.');
const port = Number(process.env.PORT) || 8022;
const types = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json', '.bin': 'application/octet-stream', '.png': 'image/png', '.css': 'text/css', '.svg': 'image/svg+xml',
};

createServer((req, res) => {
  let p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (p.endsWith('/')) p += 'index.html';
  let st, file = join(root, normalize(p).replace(/^(\.\.[/\\])+/, ''));
  if (!file.startsWith(root)) { res.writeHead(403).end(); return; }
  try { st = statSync(file); } catch {
    // /schiphol → schiphol.html, as the deployed site serves it
    try { if (extname(file)) throw 0; file += '.html'; st = statSync(file); } catch { res.writeHead(404).end('not found'); return; }
  }
  if (st.isDirectory()) { res.writeHead(302, { Location: p + '/' }).end(); return; }
  res.writeHead(200, { 'Content-Type': types[extname(file)] || (extname(file) ? 'application/octet-stream' : 'text/plain; charset=utf-8'), 'Content-Length': st.size, 'Cache-Control': 'no-cache' });
  createReadStream(file).pipe(res);
}).listen(port, () => console.log(`Case Study House Nº 22 → http://localhost:${port}/\nSchiphol Tower         → http://localhost:${port}/schiphol`));
