#!/usr/bin/env node
// Screenshots of the piece from headless Chrome, for the README pictures and for checking
// a change against the frame it should not have touched. No dependencies: Chrome is driven
// over its DevTools protocol.
//
//   node tools/shot.mjs out.png "?t=1&paused=1&time=12&ui=0" [--size 2560x1289] [--page schiphol.html]
//   node tools/shot.mjs --diff a.png b.png        # largest and mean difference, per channel of 255
//
// Starts its own static server on a free port (the repository root) unless --base is given.
// `--eval "js"` runs in the page before the frame is taken and prints what it returns;
// `--wait s` lets the animation run for s seconds first (for frames that are not frozen with time=).
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { createReadStream, existsSync, mkdtempSync, rmSync, statSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { extname, join, normalize, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateSync } from 'node:zlib';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const opt = (name, d) => { const i = args.indexOf(`--${name}`); if (i < 0) return d; const v = args[i + 1]; args.splice(i, 2); return v; };
const flag = (name) => { const i = args.indexOf(`--${name}`); if (i < 0) return false; args.splice(i, 1); return true; };

// ---- PNG reading (8-bit RGB/RGBA, as Chrome writes them) for --diff ----
function readPng(file) {
  const b = readFileSync(file);
  let o = 8, w = 0, h = 0, ch = 4; const idat = [];
  while (o < b.length) {
    const len = b.readUInt32BE(o), type = b.toString('latin1', o + 4, o + 8), d = b.subarray(o + 8, o + 8 + len);
    if (type === 'IHDR') { w = d.readUInt32BE(0); h = d.readUInt32BE(4); ch = d[9] === 6 ? 4 : d[9] === 2 ? 3 : 0; if (!ch || d[8] !== 8) throw new Error(`${file}: unsupported PNG`); }
    if (type === 'IDAT') idat.push(d);
    o += 12 + len;
  }
  const raw = inflateSync(Buffer.concat(idat)), stride = w * ch, px = Buffer.alloc(h * stride);
  for (let y = 0; y < h; y++) {
    const f = raw[y * (stride + 1)], src = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
    for (let x = 0; x < stride; x++) {
      const a = x >= ch ? px[y * stride + x - ch] : 0, up = y ? px[(y - 1) * stride + x] : 0, ul = y && x >= ch ? px[(y - 1) * stride + x - ch] : 0;
      let v = src[x];
      if (f === 1) v += a; else if (f === 2) v += up; else if (f === 3) v += (a + up) >> 1;
      else if (f === 4) { const p = a + up - ul, pa = Math.abs(p - a), pb = Math.abs(p - up), pc = Math.abs(p - ul); v += pa <= pb && pa <= pc ? a : pb <= pc ? up : ul; }
      px[y * stride + x] = v & 255;
    }
  }
  return { w, h, ch, px };
}

if (flag('diff')) {
  const [fa, fb] = args, A = readPng(fa), B = readPng(fb);
  if (A.w !== B.w || A.h !== B.h) { console.log(`sizes differ: ${A.w}x${A.h} vs ${B.w}x${B.h}`); process.exit(1); }
  let max = 0, sum = 0, over1 = 0;
  for (let i = 0, n = A.w * A.h; i < n; i++) for (let c = 0; c < 3; c++) {
    const d = Math.abs(A.px[i * A.ch + c] - B.px[i * B.ch + c]);
    if (d > max) max = d; sum += d; if (d > 1) over1++;
  }
  const n = A.w * A.h * 3;
  console.log(`${A.w}x${A.h}: max ${max}, mean ${(sum / n).toFixed(4)}, ${(100 * over1 / n).toFixed(3)}% of values differ by more than 1`);
  process.exit(0);
}

const out = args[0], query = args[1] || '';
if (!out) { console.error('usage: node tools/shot.mjs out.png "?query" [--size WxH] [--page file.html] [--wait s] [--eval js] [--base url]'); process.exit(2); }
const [W, H] = opt('size', '1600x900').split('x').map(Number);
const page = opt('page', 'index.html'), waitS = Number(opt('wait', 0)), evalJs = opt('eval', null), dsf = Number(opt('dpr', 1));
let base = opt('base', null);
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.json': 'application/json', '.png': 'image/png', '.bin': 'application/octet-stream' };
let server = null;
if (!base) {
  server = createServer((req, res) => {
    let p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    if (p.endsWith('/')) p += 'index.html';
    const file = join(ROOT, normalize(p).replace(/^(\.\.[/\\])+/, ''));
    let st; try { st = statSync(file); } catch { res.writeHead(404).end(); return; }
    res.writeHead(200, { 'Content-Type': types[extname(file)] || 'application/octet-stream', 'Content-Length': st.size, 'Cache-Control': 'no-cache' });
    createReadStream(file).pipe(res);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${server.address().port}/`;
}

const profile = mkdtempSync(join(tmpdir(), 'shot-'));
const chrome = spawn(CHROME, [
  '--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, `--window-size=${W},${H}`,
  '--hide-scrollbars', '--mute-audio', '--no-first-run', '--no-default-browser-check', '--enable-gpu', '--use-angle=metal',
  '--ignore-gpu-blocklist', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', `--force-device-scale-factor=${dsf}`,
  'about:blank',
], { stdio: ['ignore', 'ignore', 'pipe'] });
const done = (code) => { try { chrome.kill(); } catch { /* gone */ } server?.close(); try { rmSync(profile, { recursive: true, force: true }); } catch { /* busy */ } process.exit(code); };
const wsUrl = await new Promise((res, rej) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = buf.match(/DevTools listening on (ws:\/\/\S+)/); if (m) res(m[1]); });
  setTimeout(() => rej(new Error('Chrome did not start')), 20000);
}).catch((e) => { console.error(e.message); done(1); });

const port = new URL(wsUrl).port;
const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
const ws = new WebSocket(targets.find((t) => t.type === 'page').webSocketDebuggerUrl);
await new Promise((r) => { ws.onopen = r; });
let id = 0; const pending = new Map(); const logs = [];
ws.onmessage = (m) => {
  const d = JSON.parse(m.data);
  if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); }
  if (d.method === 'Runtime.consoleAPICalled' && ['error', 'warning'].includes(d.params.type)) logs.push(`[${d.params.type}] ${d.params.args.map((a) => a.value ?? a.description ?? '').join(' ')}`);
  if (d.method === 'Runtime.exceptionThrown') logs.push(`[exception] ${d.params.exceptionDetails.exception?.description || d.params.exceptionDetails.text}`);
};
const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
const evaluate = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (r.result?.exceptionDetails) throw new Error(r.result.exceptionDetails.exception?.description || 'evaluate failed');
  return r.result?.result?.value;
};
await send('Runtime.enable'); await send('Page.enable');
await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: dsf, mobile: false });
await send('Page.navigate', { url: base + page + query });
const t0 = Date.now();
for (;;) {
  if (await evaluate('!!window.__ready').catch(() => false)) break;
  if (Date.now() - t0 > 90000) { console.error('timed out waiting for the first frames'); console.error(logs.join('\n')); done(1); }
  await new Promise((r) => setTimeout(r, 250));
}
// the picture fades in over 3 s after loading
await new Promise((r) => setTimeout(r, 3600 + waitS * 1000));
if (evalJs) console.log(JSON.stringify(await evaluate(evalJs)));
await evaluate('new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => r(1))))');
const shot = await send('Page.captureScreenshot', { format: 'png' });
writeFileSync(out, Buffer.from(shot.result.data, 'base64'));
if (logs.length) console.log(logs.join('\n'));
console.log(`${out} ${W}x${H}`);
done(0);
