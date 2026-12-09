#!/usr/bin/env node
// Keeps the web version (src/) and the native version (native/) saying the same thing.
//
//   node parity/parity.mjs                what is out of step? (exit 1 if anything is)
//   node parity/parity.mjs diff [id …]    what changed since the two sides last agreed
//   node parity/parity.mjs sync id … | --all     record: these now agree
//   node parity/parity.mjs list           the map: feature → web files ↔ native files
//
// parity/features.json maps every source file of both versions to a feature and holds, per
// file, the git blob hash it had when the two sides of that feature last agreed. A file whose
// hash differs has changed since; a source file that is in no feature is new. No dependencies:
// node and git.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const FILE = path.join(ROOT, 'parity/features.json');
const map = JSON.parse(fs.readFileSync(FILE, 'utf8'));
const SIDES = ['web', 'native'];

const read = (p) => { try { return fs.readFileSync(path.join(ROOT, p)); } catch { return null; } };
/** The hash git gives a file's content: usable with git show / git diff. */
const blob = (buf) => crypto.createHash('sha1').update(`blob ${buf.length}\0`).update(buf).digest('hex');
const git = (...args) => execFileSync('git', args, { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });

function walk(dir, keep, out = []) {
  for (const e of fs.readdirSync(path.join(ROOT, dir), { withFileTypes: true })) {
    const p = `${dir}/${e.name}`;
    if (e.isDirectory()) walk(p, keep, out); else if (keep(p)) out.push(p);
  }
  return out;
}
/** Every file that is part of what one of the versions does. */
function sources() {
  return [
    ...map.sources.web.flatMap((s) => (fs.statSync(path.join(ROOT, s)).isDirectory() ? walk(s, (p) => p.endsWith('.js')) : [s])),
    ...map.sources.native.flatMap((s) => walk(s, (p) => p.endsWith('.swift'))),
  ].sort();
}

/** One feature's state: which files of which side differ from what was recorded. */
function state(f) {
  const changed = { web: [], native: [] };
  for (const side of SIDES) {
    for (const p of f[side] ?? []) {
      const buf = read(p);
      const now = buf ? blob(buf) : null;
      const was = f.synced?.[p] ?? null;
      if (now !== was) changed[side].push({ path: p, was, now, missing: !buf });
    }
  }
  return changed;
}
const oneSided = (f) => !(f.web?.length && f.native?.length);

function advice(f, c) {
  if (c.web.some((x) => x.missing) || c.native.some((x) => x.missing)) return 'a listed file is gone: fix the lists in parity/features.json';
  if (oneSided(f)) return `exists on one side only (${f.only ?? 'no reason given'}): if that still holds, sync`;
  if (c.web.length && c.native.length) return 'both sides changed: check that they still agree, then sync';
  if (c.web.length) return `the web version changed: bring ${f.native.join(', ')} in line (and its tests), then sync`;
  return `the native version changed: bring ${f.web.join(', ')} in line, or sync if the change means nothing to the web`;
}

function check() {
  const mapped = new Set(map.features.flatMap((f) => SIDES.flatMap((s) => f[s] ?? [])));
  const unmapped = sources().filter((p) => !mapped.has(p));
  let open = 0;
  for (const f of map.features) {
    const c = state(f);
    if (!c.web.length && !c.native.length) continue;
    open++;
    console.log(`\n${f.id} — ${f.what}`);
    for (const side of SIDES) for (const x of c[side]) console.log(`  ${side.padEnd(6)} ${x.missing ? 'missing ' : x.was ? 'changed ' : 'new     '} ${x.path}`);
    console.log(`  → ${advice(f, c)}`);
  }
  if (unmapped.length) {
    console.log('\nin no feature — add each to one in parity/features.json (a new feature needs its counterpart on the other side, or an "only" with the reason):');
    for (const p of unmapped) console.log(`  ${p}`);
  }
  if (!open && !unmapped.length) { console.log(`web and native agree: ${map.features.length} features, ${mapped.size} files`); return 0; }
  console.log(`\n${open} feature(s) out of step, ${unmapped.length} unmapped file(s).  node parity/parity.mjs diff <id> shows the changes;  node parity/parity.mjs sync <id> records agreement.`);
  return 1;
}

function pick(ids) {
  if (!ids.length) return map.features;
  return ids.map((id) => { const f = map.features.find((x) => x.id === id); if (!f) { console.error(`no feature "${id}"`); process.exit(2); } return f; });
}

function diff(ids) {
  for (const f of pick(ids)) {
    const c = state(f);
    for (const side of SIDES) for (const x of c[side]) {
      console.log(`\n=== ${f.id} · ${side} · ${x.path}${x.was ? '' : ' (new: no recorded version)'}`);
      if (!x.was || x.missing) continue;
      try {
        const now = git('hash-object', '-w', '--', x.path).trim();
        process.stdout.write(git('diff', x.was, now));
      } catch { console.log(`(the recorded version ${x.was} is not in this clone's history)`); }
    }
  }
  return 0;
}

function sync(ids) {
  if (!ids.length) { console.error('sync what? give feature ids, or --all'); return 2; }
  const all = ids.includes('--all');
  for (const f of all ? map.features : pick(ids)) {
    f.synced = {};
    for (const side of SIDES) for (const p of f[side] ?? []) {
      const buf = read(p);
      if (!buf) { console.error(`${f.id}: ${p} does not exist`); return 2; }
      f.synced[p] = blob(buf);
    }
  }
  fs.writeFileSync(FILE, JSON.stringify(map, null, 2) + '\n');
  console.log(`recorded ${all ? 'all features' : ids.join(', ')}`);
  return 0;
}

function list() {
  for (const f of map.features) {
    console.log(`${f.id} — ${f.what}`);
    if (f.web?.length) console.log(`  web     ${f.web.join('  ')}`);
    if (f.native?.length) console.log(`  native  ${f.native.join('  ')}`);
    if (f.tests?.length) console.log(`  tests   ${f.tests.join('  ')}`);
    if (f.only) console.log(`  only    ${f.only}`);
    if (f.note) console.log(`  note    ${f.note}`);
  }
  return 0;
}

const [cmd = 'check', ...rest] = process.argv.slice(2);
const run = { check, diff: () => diff(rest), sync: () => sync(rest), list }[cmd];
if (!run) { console.error('usage: node parity/parity.mjs [check | diff [id …] | sync id … | sync --all | list]'); process.exit(2); }
process.exit(run());
