// An airfield at work, in lights. Aircraft come down the glide path to the landing runways,
// roll out, leave by a real exit and taxi over the real taxiways to a stand; they stay a
// while, are pushed back, taxi out, wait their turn at the holding point, and go. No
// aircraft is drawn: only what it carries — navigation lights in their proper sectors,
// beacons, strobes, the landing and taxi lights and their patch on the pavement, the lit
// fin, the row of cabin windows — and, faintly, its pale shape where the floodlights of an
// apron fall on it.
//
// The traffic is invented but deterministic: a seeded simulation at a fixed step, run
// ahead at load so the field is busy when the piece opens. `time` is the animation clock.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, SKY, srgbHexToLinear } from './glsl.js';
import { LIGHTMAP, lightMapUniforms } from './lightmap.js';
import { createLightBank } from './aircraft.js';

const DT = 0.5;                       // s: simulation step
const CABIN = 8;                      // points in the row of cabin windows
const SLOTS = 15 + CABIN;             // light points per aircraft
const VEHICLE_SLOTS = 3;              // beacon, headlight, tail light
const MAX_AIRCRAFT = 150;
const APPROACH = 0, ROLLOUT = 1, TAXI_IN = 2, PARKED = 3, PUSH = 4, START = 5, TAXI_OUT = 6, LINEUP = 7, ROLL = 8, CLIMB = 9, GONE = 10;
const D2R = Math.PI / 180;

function mulberry32(a) {
  return () => { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

class Heap {
  constructor() { this.k = []; this.v = []; }
  get size() { return this.k.length; }
  push(key, val) {
    const k = this.k, v = this.v; let i = k.length; k.push(key); v.push(val);
    while (i > 0) { const p = (i - 1) >> 1; if (k[p] <= key) break; k[i] = k[p]; v[i] = v[p]; i = p; }
    k[i] = key; v[i] = val;
  }
  pop() {
    const k = this.k, v = this.v, top = v[0], key = k.pop(), val = v.pop(), n = k.length;
    if (n) {
      let i = 0;
      for (;;) { let c = 2 * i + 1; if (c >= n) break; if (c + 1 < n && k[c + 1] < k[c]) c++; if (k[c] >= key) break; k[i] = k[c]; v[i] = v[c]; i = c; }
      k[i] = key; v[i] = val;
    }
    return top;
  }
}

// A polyline to follow: points, the distance along it at each, the kind of each segment.
function makePath(pts, kinds, edges = null) {
  const n = pts.length, cum = new Float64Array(n);
  for (let i = 1; i < n; i++) cum[i] = cum[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]);
  return { pts, cum, kinds, edges, length: cum[n - 1], k: 0 };
}
// position and unit tangent at distance s (the path remembers its segment)
function pathAt(p, s, out) {
  const { pts, cum } = p; let k = p.k;
  const last = pts.length - 2;
  if (k > last) k = last;
  while (k < last && s > cum[k + 1]) k++;
  while (k > 0 && s < cum[k]) k--;
  p.k = k;
  const L = cum[k + 1] - cum[k] || 1, u = Math.min(1, Math.max(0, (s - cum[k]) / L));
  const a = pts[k], b = pts[k + 1];
  out.x = a[0] + (b[0] - a[0]) * u; out.y = a[1] + (b[1] - a[1]) * u;
  out.tx = (b[0] - a[0]) / L; out.ty = (b[1] - a[1]) / L;
  return out;
}

export function createAirport(data, startTime = 0) {
  const A = CONFIG.airport, P = CONFIG.palette;
  const rnd = mulberry32(1967);
  const pick = (a, b) => a + (b - a) * rnd();
  const nodes = data.nodes, NN = nodes.length;

  // ---- the taxi network ----
  const adj = Array.from({ length: NN }, () => []);
  data.edges.forEach(([a, b, kind], id) => {
    const len = Math.hypot(nodes[a][0] - nodes[b][0], nodes[a][1] - nodes[b][1]);
    adj[a].push({ to: b, len, kind, id, fwd: 0 }); adj[b].push({ to: a, len, kind, id, fwd: 1 });
  });
  // how many planned routes run along each edge in each direction: the next route avoids
  // meeting them head-on, so the traffic sorts itself into one-way streams
  const flow = new Int16Array(data.edges.length * 2);

  const runwayEnd = (des) => {
    for (const r of data.runways) for (let i = 0; i < 2; i++) if (r.ends[i].des === des) {
      const end = r.ends[i], other = r.ends[1 - i];
      let dx = other.thr[0] - end.thr[0], dy = other.thr[1] - end.thr[1];
      const L = Math.hypot(dx, dy); dx /= L; dy /= L;
      const exits = r.exits.map(([node]) => ({ node, along: (nodes[node][0] - end.thr[0]) * dx + (nodes[node][1] - end.thr[1]) * dy }))
        .sort((p, q) => p.along - q.along);
      return { des, thr: end.thr, dx, dy, length: L, exits, busy: null, lastClear: -1e9, queue: 0, nodes: new Set(r.nodes.map((q) => q[0])) };
    }
    throw new Error(`no runway ${des}`);
  };
  const landing = A.landing.map((l) => ({ ...l, rw: runwayEnd(l.runway), next: 0 }));
  const departing = A.departing.map((des) => {
    const rw = runwayEnd(des);
    // where the take-off run starts: the first taxiway that meets the centre line
    rw.start = rw.exits.find((e) => e.along > -80) || rw.exits[0];
    return rw;
  });
  const onActive = new Int8Array(NN);
  for (const rw of [...landing.map((l) => l.rw), ...departing]) for (const n of rw.nodes) onActive[n] = 1;

  const dist = new Float64Array(NN), prev = new Int32Array(NN), prevEdge = new Int32Array(NN);
  function route(src, dst) {
    dist.fill(Infinity); prev.fill(-1);
    const heap = new Heap();
    dist[src] = 0; heap.push(0, src);
    while (heap.size) {
      const u = heap.pop();
      if (u === dst) break;
      const du = dist[u];
      for (const e of adj[u]) {
        if (e.kind === 3) continue;                                   // not along a runway
        let c = e.len * (e.kind === 2 ? 7 : e.kind === 1 ? 1.5 : 1);  // not through other stands; taxiways rather than lanes
        c *= 1 + 5 * flow[e.id * 2 + (e.fwd ? 0 : 1)];                // against the stream
        if (onActive[e.to] && e.to !== dst) c += 900;                 // crossing a runway in use: only if there is no way round
        const d = du + c;
        if (d < dist[e.to]) { dist[e.to] = d; prev[e.to] = u; prevEdge[e.to] = e.id * 2 + (e.fwd ? 1 : 0); heap.push(d, e.to); }
      }
    }
    if (!isFinite(dist[dst])) return null;
    const ns = [], es = [];
    for (let n = dst; n !== -1; n = prev[n]) { ns.push(n); if (prev[n] !== -1) es.push(prevEdge[n]); }
    ns.reverse(); es.reverse();
    return { nodes: ns, edges: es, cost: dist[dst] };
  }
  const reserve = (edges, by) => { if (edges) for (const e of edges) flow[e] += by; };
  const kindsOf = (edges) => edges.map((e) => data.edges[e >> 1][2]);

  // ---- stands ----
  const stands = data.stands.filter((s) => s.path.length >= 2).map((s, i) => {
    const pts = s.path.map((n) => nodes[n]);
    return { i, ref: s.ref, entry: s.path[0], pts, nose: pts[pts.length - 1], taken: false, length: s.length, near: [] };
  });
  // Many positions have two or three lead-in lines (one wide-body, or two narrow ones):
  // a stand is free only if the aircraft would clear its neighbours.
  for (const a of stands) for (const b of stands) {
    if (a === b) continue;
    const d = Math.hypot(a.nose[0] - b.nose[0], a.nose[1] - b.nose[1]);
    if (d < 80) a.near.push([b, d]);
  }
  const fits = (s, type) => !s.taken && s.near.every(([o, d]) => !o.taken || d > (type.span + o.span) / 2 + 7);
  const freeStand = (type) => {
    const free = stands.filter((s) => fits(s, type));
    if (!free.length) return null;
    return free[Math.floor(rnd() * free.length)];
  };

  // ---- aircraft ----
  const TYPES = A.types.map(([name, length, span, tail, vApp, windows]) => ({ name, length, span, tail, vApp, windows }));
  const liv = A.liveries.map(([hex, w]) => [srgbHexToLinear(hex), w]);
  const livery = () => { let r = rnd() * liv.reduce((s, l) => s + l[1], 0); for (const [c, w] of liv) { if ((r -= w) <= 0) return c; } return liv[0][0]; };
  const typeBy = (share) => { let r = rnd(); for (let i = 0; i < share.length; i++) { if ((r -= share[i]) <= 0) return TYPES[i]; } return TYPES[0]; };
  const fleet = [];
  let serial = 0;
  const newAircraft = (type) => {
    const ac = {
      id: serial++, type, livery: livery(), seed: rnd(), state: GONE,
      x: 0, y: 0, alt: 0, hx: 0, hy: 1, v: 0, px: 0, py: 0, palt: 0, phx: 0, phy: 1,
      path: null, s: 0, stand: null, rw: null, d: 0, timer: 0, stuck: 0, ghost: -1, born: 0, fade: 1,
    };
    fleet.push(ac);
    return ac;
  };
  const turn = (ac, tx, ty, rate) => {
    // swing the heading toward (tx, ty) by at most `rate` rad
    const cr = ac.hx * ty - ac.hy * tx, dt = ac.hx * tx + ac.hy * ty;
    const ang = Math.atan2(cr, dt), a = Math.max(-rate, Math.min(rate, ang));
    const c = Math.cos(a), s = Math.sin(a);
    const hx = ac.hx * c - ac.hy * s, hy = ac.hx * s + ac.hy * c;
    ac.hx = hx; ac.hy = hy;
  };

  let T = 0; // simulation time (s)
  const tmp = { x: 0, y: 0, tx: 0, ty: 1 };

  function park(ac, stand, stay) {
    const n = stand.pts.length, a = stand.pts[n - 2], b = stand.pts[n - 1];
    const L = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
    ac.state = PARKED; ac.stand = stand; stand.taken = true; stand.span = ac.type.span;
    ac.x = b[0]; ac.y = b[1]; ac.hx = (b[0] - a[0]) / L; ac.hy = (b[1] - a[1]) / L; ac.v = 0; ac.alt = 0;
    ac.timer = T + stay; ac.arrived = T;
  }

  function spawnArrival(l) {
    const type = typeBy(l.share), rw = l.rw;
    const stand = freeStand(type);
    if (!stand) return;
    // the exit: the first one the aircraft has slowed down enough for, and that leads on forward
    const need = type.name === 'heavy' ? 1750 : type.name === 'regional' ? 1150 : 1400;
    let exit = null, plan = null;
    for (const e of rw.exits) {
      if (e.along < need) continue;
      const r = route(e.node, stand.entry);
      if (!r || r.nodes.length < 2) continue;
      const q = nodes[r.nodes[1]], p = nodes[e.node];
      const L = Math.hypot(q[0] - p[0], q[1] - p[1]) || 1;
      if (((q[0] - p[0]) * rw.dx + (q[1] - p[1]) * rw.dy) / L < -0.35) continue; // it would have to turn back on itself
      exit = e; plan = r; break;
    }
    if (!exit) return;
    stand.taken = true; stand.span = type.span;
    reserve(plan.edges, 1);
    const ac = newAircraft(type);
    ac.state = APPROACH; ac.rw = rw; ac.stand = stand; ac.exit = exit; ac.plan = plan;
    ac.d = A.finalLength; ac.v = type.vApp * 1.12; ac.born = T;
    ac.hx = rw.dx; ac.hy = rw.dy;
    ac.x = rw.thr[0] - rw.dx * ac.d; ac.y = rw.thr[1] - rw.dy * ac.d; ac.alt = ac.d * Math.tan(A.glide * D2R);
  }

  function startDeparture(ac) {
    // the runway with the shorter way to it, counting who is already going there
    let best = null;
    for (const rw of departing) {
      const r = route(ac.stand.entry, rw.start.node);
      if (!r) continue;
      const c = r.cost + 1600 * rw.queue;
      if (!best || c < best.c) best = { rw, r, c };
    }
    if (!best) { ac.timer = T + 120; return; }
    ac.rw = best.rw; ac.plan = best.r; best.rw.queue++;
    reserve(best.r.edges, 1);
    // Pushed back along the lead-in line and on, tail first, into the lane away from where
    // it is going, so that it ends up facing its way out.
    const back = ac.stand.pts.slice().reverse();
    const e = nodes[ac.stand.entry];
    const nx = best.r.nodes.length > 1 ? nodes[best.r.nodes[1]] : null;
    let tail = null;
    if (nx) {
      const fx = nx[0] - e[0], fy = nx[1] - e[1], fl = Math.hypot(fx, fy) || 1;
      let bestDot = -0.2;
      for (const ed of adj[ac.stand.entry]) {
        if (ed.kind === 2 || ed.kind === 3) continue;
        const q = nodes[ed.to], qx = q[0] - e[0], qy = q[1] - e[1], ql = Math.hypot(qx, qy) || 1;
        const dot = -(qx * fx + qy * fy) / (ql * fl);
        if (dot > bestDot) { bestDot = dot; const reach = Math.min(ql, ac.type.length * 0.9); tail = [e[0] + (qx / ql) * reach, e[1] + (qy / ql) * reach]; }
      }
    }
    if (tail) back.push(tail);
    ac.path = makePath(back, back.map(() => 2));
    ac.tailPoint = tail;
    ac.s = 0; ac.v = 0; ac.state = PUSH;
  }

  // how fast an aircraft on the ground may go, given who is in front of it
  function clearAhead(ac) {
    ac.blocker = null;
    if (T < ac.ghost) return 99;
    let vmax = 99;
    for (const o of fleet) {
      if (o === ac || o.state === PARKED || o.state === APPROACH || o.state >= ROLL) continue;
      if (o.state === ROLLOUT && o.d > -200) continue;
      if (ac.cleared && o.state === TAXI_OUT && !o.cleared && o.rw === ac.rw) continue;   // cleared onto the runway: past those still waiting for it
      const rx = o.x - ac.x, ry = o.y - ac.y;
      if (Math.abs(rx) > 260 || Math.abs(ry) > 260) continue;
      // its nose and its tail: the nearer one ahead counts
      for (let k = 0; k < 2; k++) {
        const qx = rx - (k ? o.hx * o.type.length : 0), qy = ry - (k ? o.hy * o.type.length : 0);
        const f = qx * ac.hx + qy * ac.hy, lat = Math.abs(qx * ac.hy - qy * ac.hx);
        if (f <= 4 || lat > 30 + 0.12 * f) continue;
        const gap = f - A.separation * (k ? 0.45 : 1);
        const v = gap <= 0 ? 0 : Math.sqrt(2 * 1.1 * gap);
        if (v < vmax) { vmax = v; ac.blocker = o; }
      }
    }
    return vmax;
  }

  // one step along a path; `stopAt` is where it has to come to rest
  function taxi(ac, stopAt) {
    const p = ac.path;
    pathAt(p, ac.s, tmp);
    const kind = p.kinds[Math.min(p.k, p.kinds.length - 1)];
    let vmax = kind === 0 ? A.taxiSpeed : A.laneSpeed;
    // slow down for the bend at the next node
    const k = p.k;
    if (k + 2 < p.pts.length) {
      const a = p.pts[k], b = p.pts[k + 1], c = p.pts[k + 2];
      const ux = b[0] - a[0], uy = b[1] - a[1], vx = c[0] - b[0], vy = c[1] - b[1];
      const bend = Math.abs(Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy));
      if (bend > 0.3) vmax = Math.min(vmax, Math.sqrt(A.turnSpeed * A.turnSpeed / Math.min(1, bend / 1.2) + 2 * 0.9 * Math.max(0, p.cum[k + 1] - ac.s - 8)));
    }
    const left = stopAt - ac.s;
    vmax = Math.min(vmax, Math.sqrt(2 * 0.9 * Math.max(0, left - 0.5)) + 0.4);
    const sep = clearAhead(ac);
    if (sep < 0.3 && ac.v < 0.3) {
      // Waiting behind someone is what taxiing is. But two aircraft nose to nose, or a ring of
      // them each waiting for the next, would wait for ever: then one is let through. So is
      // one that has waited long for a pushback to finish.
      ac.stuck += DT;
      let o = ac.blocker, ring = false, queue = false, last = o;
      for (let k = 0; k < 12 && o; k++) {
        if (o === ac) { ring = true; break; }
        last = o;
        if (o.holding || o.state === LINEUP) { queue = true; break; }   // the line for the runway
        o = o.v < 0.3 ? o.blocker : null;
      }
      const limit = ring ? 10 : ac.cleared ? 40 : queue ? 1e9 : last && (last.state === PUSH || last.state === START) ? 80 : 160;
      if (ac.stuck > limit) { ac.ghost = T + 45; ac.stuck = 0; }
    } else ac.stuck = 0;
    vmax = Math.min(vmax, sep);
    ac.v = vmax > ac.v ? Math.min(vmax, ac.v + 0.75 * DT) : Math.max(vmax, ac.v - 1.6 * DT);
    ac.s = Math.min(stopAt, ac.s + ac.v * DT);
    pathAt(p, ac.s, tmp);
    ac.x = tmp.x; ac.y = tmp.y;
    turn(ac, tmp.tx, tmp.ty, Math.max(ac.v, 2.5) / 20 * DT);
    return left < 0.6;
  }

  function step() {
    T += DT;
    for (const l of landing) {
      if (T >= l.next) { spawnArrival(l); l.next = T + l.every * pick(0.82, 1.25); }
    }
    for (const ac of fleet) {
      ac.px = ac.x; ac.py = ac.y; ac.palt = ac.alt; ac.phx = ac.hx; ac.phy = ac.hy;
      const rw = ac.rw;
      switch (ac.state) {
        case APPROACH: case ROLLOUT: {
          // d: distance to go to the threshold; beyond it, the distance run along the runway
          const along = -ac.d;
          if (ac.d > 0) {
            ac.v += (ac.type.vApp * (ac.d > 9000 ? 1.12 : 1) - ac.v) * 0.02;
          } else if (along > 320) {
            ac.state = ROLLOUT;
            const togo = Math.max(1, ac.exit.along - along);
            const dec = Math.min(2.4, Math.max(0.5, (ac.v * ac.v - 15 * 15) / (2 * togo)));
            ac.v = Math.max(ac.v - dec * DT, togo < 60 ? 9 : 15);
          }
          ac.d -= ac.v * DT;
          // down the glide path to 15 m over the threshold, and the flare from there
          ac.alt = ac.d > 0 ? ac.d * Math.tan(A.glide * D2R) + 15 * Math.min(1, ac.d / 420) : 15 * Math.pow(Math.max(0, 1 + ac.d / 320), 2);
          ac.x = rw.thr[0] - rw.dx * ac.d; ac.y = rw.thr[1] - rw.dy * ac.d;
          if (-ac.d >= ac.exit.along) {
            const e = nodes[ac.exit.node];
            const pts = [...ac.plan.nodes.map((n) => nodes[n]), ...ac.stand.pts.slice(1)];
            ac.path = makePath(pts, [...kindsOf(ac.plan.edges), ...ac.stand.pts.slice(1).map(() => 2)]);
            ac.s = 0; ac.x = e[0]; ac.y = e[1]; ac.alt = 0; ac.state = TAXI_IN;
          }
          break;
        }
        case TAXI_IN: {
          const p = ac.path, slow = p.length - ac.s < 45;
          if (slow) ac.v = Math.min(ac.v, 3.2);
          if (taxi(ac, p.length)) {
            reserve(ac.plan.edges, -1); ac.plan = null;
            const stay = rnd() < 0.18 ? 1e7 : pick(A.turnaround[0], A.turnaround[1]);
            park(ac, ac.stand, stay);
          }
          break;
        }
        case PARKED:
          if (T >= ac.timer) startDeparture(ac);
          break;
        case PUSH: {
          const p = ac.path;
          ac.v = Math.min(A.pushSpeed, ac.v + 0.3 * DT, Math.sqrt(2 * 0.3 * Math.max(0, p.length - ac.s)) + 0.15);
          ac.s = Math.min(p.length, ac.s + ac.v * DT);
          pathAt(p, ac.s, tmp);
          ac.x = tmp.x; ac.y = tmp.y;
          turn(ac, -tmp.tx, -tmp.ty, 0.045 * DT * Math.max(ac.v, 0.6));   // nose against the motion
          if (ac.s >= p.length - 0.05) { ac.state = START; ac.v = 0; ac.timer = T + pick(45, 80); }
          break;
        }
        case START:
          if (T >= ac.timer) {
            const pts = ac.plan.nodes.map((n) => nodes[n]), kinds = kindsOf(ac.plan.edges);
            if (ac.tailPoint) { pts.unshift(ac.tailPoint); kinds.unshift(1); }
            ac.path = makePath(pts, kinds);
            ac.s = 0; ac.state = TAXI_OUT; ac.cleared = false;
            ac.stand.taken = false; ac.stand = null;
          }
          break;
        case TAXI_OUT: {
          const p = ac.path, hold = Math.max(0, p.length - 105);
          if (!ac.cleared && ac.s > hold - 60 && !rw.busy && T - rw.lastClear > 72) { ac.cleared = true; rw.busy = ac; rw.lastClear = T; }
          const there = taxi(ac, ac.cleared ? p.length : hold);
          ac.holding = !ac.cleared && ac.s > hold - 140 && ac.v < 0.5;
          if (there && ac.cleared) {
            ac.holding = false;
            reserve(ac.plan.edges, -1); ac.plan = null; rw.queue--;
            ac.state = LINEUP; ac.timer = T + pick(14, 26); ac.v = 0;
            ac.ox = ac.x; ac.oy = ac.y; ac.d = 0;
          }
          break;
        }
        case LINEUP:
          turn(ac, rw.dx, rw.dy, 0.16 * DT);
          if (T >= ac.timer && ac.hx * rw.dx + ac.hy * rw.dy > 0.995) { ac.state = ROLL; ac.hx = rw.dx; ac.hy = rw.dy; }
          break;
        case ROLL: case CLIMB: {
          const vr = ac.type.vApp * 1.12;
          ac.v = Math.min(ac.v + (ac.state === ROLL ? 2.3 : 0.6) * DT, 118);
          ac.d += ac.v * DT;
          if (ac.state === ROLL && ac.v >= vr) { ac.state = CLIMB; ac.rot = ac.d; ac.turnTo = (rnd() < 0.5 ? -1 : 1) * pick(8, 42) * D2R; ac.turned = 0; }
          if (ac.state === CLIMB) {
            const x = ac.d - ac.rot;
            ac.alt = 0.135 * x * Math.min(1, x / 500);
            if (rw.busy === ac && x > 2600) rw.busy = null;
            if (x > 4500 && Math.abs(ac.turned) < Math.abs(ac.turnTo)) {
              const a = Math.sign(ac.turnTo) * 0.011 * DT;
              ac.turned += a;
              const c = Math.cos(a), s = Math.sin(a), hx = ac.hx * c + ac.hy * s, hy = -ac.hx * s + ac.hy * c;
              ac.hx = hx; ac.hy = hy;
            }
            if (Math.hypot(ac.x, ac.y) > 30000) { ac.state = GONE; if (rw.busy === ac) rw.busy = null; }
          }
          ac.x += ac.hx * ac.v * DT; ac.y += ac.hy * ac.v * DT;
          break;
        }
        default: break;
      }
    }
    // (the departed leave the list)
    for (let i = fleet.length - 1; i >= 0; i--) if (fleet[i].state === GONE) fleet.splice(i, 1);
  }

  // The night's guests: a share of the stands is taken when the simulation starts, and
  // most of those aircraft leave during the evening.
  for (const s of stands) {
    if (rnd() >= A.parked) continue;
    const type = typeBy([0.6, 0.22, 0.18]);
    if (!fits(s, type)) continue;
    const ac = newAircraft(type);
    park(ac, s, rnd() < 0.35 ? 1e7 : pick(30, A.warmup + 2400));
    ac.arrived = -pick(0, 3000);
  }
  landing.forEach((l, i) => { l.next = 5 + i * 40; });

  // ---- drawing: the lights ----
  // ---- the ground crews: tugs, buses and follow-me cars on the service roads of the aprons.
  // Each goes up and down its stretch of road, with a rest at either end: a closed form of
  // the clock, like the cars on the motorway.
  const vehicles = [];
  for (const flat of data.service || []) {
    const pts = [];
    for (let i = 0; i < flat.length; i += 2) pts.push([flat[i], flat[i + 1]]);
    const path = makePath(pts, []);
    const count = Math.min(5, Math.round(path.length / A.vehicles.every * pick(0.6, 1.4)));
    for (let k = 0; k < count; k++) {
      const v = pick(A.vehicles.speed[0], A.vehicles.speed[1]), rest = pick(8, 70);
      vehicles.push({ path: { ...path }, v, rest, period: 2 * (path.length / v + rest), phase: rnd(), seed: rnd(), amber: rnd() < 0.7 });
    }
  }
  const NV = vehicles.length;

  const bank = createLightBank(MAX_AIRCRAFT * SLOTS + NV * VEHICLE_SLOTS);
  const first = bank.alloc(MAX_AIRCRAFT * SLOTS);
  const firstVehicle = bank.alloc(NV * VEHICLE_SLOTS);
  const cAmber = srgbHexToLinear('#ffa20a');
  const cWhite = srgbHexToLinear(P.aircraftLanding), cRed = srgbHexToLinear(P.navRed), cGreen = srgbHexToLinear(P.navGreen), cStrobe = srgbHexToLinear(P.strobe);
  const cCabin = srgbHexToLinear('#ffe2b4'), cTaxi = srgbHexToLinear('#fff1dc');
  const sector = (ang, a0, a1) => Math.max(0, Math.min(1, (ang - a0) / 0.14)) * Math.max(0, Math.min(1, (a1 - ang) / 0.14));

  // ---- drawing: the bodies. A pale plan shape a few metres above the pavement, lit by
  // whatever lamps stand around it (the light map) and by the sky. From a tower one looks
  // down on aircraft; this is all of their form that the lights leave to see.
  const bodyGeo = new THREE.InstancedBufferGeometry();
  bodyGeo.setAttribute('position', new THREE.Float32BufferAttribute([-0.5, 0, 0, 0.5, 0, 0, 0.5, 0, 1, -0.5, 0, 0, 0.5, 0, 1, -0.5, 0, 1], 3));
  const iPos = new THREE.InstancedBufferAttribute(new Float32Array(MAX_AIRCRAFT * 4), 4);   // e, altitude, −n, length
  const iDir = new THREE.InstancedBufferAttribute(new Float32Array(MAX_AIRCRAFT * 4), 4);   // heading (x, z), span, tint
  const iLit = new THREE.InstancedBufferAttribute(new Float32Array(MAX_AIRCRAFT), 1);       // how much its own lights show of it
  iPos.setUsage(THREE.DynamicDrawUsage); iDir.setUsage(THREE.DynamicDrawUsage); iLit.setUsage(THREE.DynamicDrawUsage);
  bodyGeo.setAttribute('iPos', iPos); bodyGeo.setAttribute('iDir', iDir); bodyGeo.setAttribute('iLit', iLit);
  const bodies = new THREE.Mesh(bodyGeo, new THREE.ShaderMaterial({
    uniforms: { ...U, ...lightMapUniforms, uBody: { value: new THREE.Vector2(A.body, CONFIG.atmosphere.groundAlbedo) } },
    vertexShader: /* glsl */ `
      ${CURVE}
      attribute vec4 iPos, iDir;
      attribute float iLit;
      varying vec2 vUV; varying vec3 vWorld; varying float vTint, vAspect, vLit;
      void main() {
        vLit = iLit;
        // a quad as wide as the wings, as long as the fuselage; uv.y = 0 at the nose
        vec2 h = iDir.xy, r = vec2(-h.y, h.x);
        vec2 q = iPos.xz - h * (position.z * iPos.w) + r * (position.x * iDir.z);
        vec3 w = vec3(q.x, iPos.y, q.y);
        vUV = vec2(position.x, position.z); vWorld = w; vTint = iDir.w; vAspect = iDir.z / iPos.w;
        gl_Position = projectionMatrix * viewMatrix * vec4(earthCurve(w), 1.0);
      }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      ${SKY}
      ${LIGHTMAP}
      uniform vec3 uCamPos;
      uniform vec2 uBody;     // how much whiter than the ground; the ground's albedo
      uniform float uHazeLen, uLightsVis;
      varying vec2 vUV; varying vec3 vWorld; varying float vTint, vAspect, vLit;
      // signed distance (in fuselage lengths) to the plan of an airliner
      float plan(vec2 p) {
        p.x = abs(p.x) * vAspect;                       // across, in fuselage lengths
        float y = p.y;
        float fus = p.x - 0.052 * sqrt(clamp(min(y * 14.0, (1.0 - y) * 3.2), 0.0, 1.0));
        // the wing: swept back from the root at 0.36 to the tip at 0.62
        float span = 0.5 * vAspect;
        float t = clamp(p.x / span, 0.0, 1.0);
        float lead = mix(0.34, 0.60, t), chord = mix(0.20, 0.045, t);
        float wing = max(max(lead - y, y - lead - chord), p.x - span);
        float ts = 0.19 * vAspect, tt = clamp(p.x / ts, 0.0, 1.0);
        float tl = mix(0.86, 0.955, tt), tc = mix(0.10, 0.04, tt);
        float tail = max(max(tl - y, y - tl - tc), p.x - ts);
        // the engines: under the wing, ahead of it
        float et = 0.33;
        vec2 eq = (p - vec2(span * et, mix(0.34, 0.60, et) - 0.035)) / vec2(0.02, 0.055);
        float eng = (length(eq) - 1.0) * 0.02;
        return min(min(fus, eng), min(wing, tail));
      }
      void main() {
        float sd = plan(vUV);
        float aa = fwidth(sd) + 1e-5;
        float a = 1.0 - smoothstep(-aa, aa, sd);
        if (a < 0.01) discard;
        vec3 v = vWorld - uCamPos; float d = length(v); vec3 dir = v / d;
        vec3 lamps = lampLight(vWorld.xz) * uLightsVis;
        vec3 sky = uZenith * 0.9 + uHorizon * 0.35;
        vec3 paint = mix(vec3(1.0), vec3(0.86, 0.9, 1.0), vTint);
        // (a little light is everywhere on an airfield: the body never quite disappears)
        vec3 col = paint * uBody.x * (lamps * uLMGround + sky * uBody.y + vec3(0.0011, 0.001, 0.0009) * uLightsVis);
        // its own lights: the wing and engine lights on the wing roots and nacelles, the
        // glow of the cabin along the fuselage, the fin in its logo lights
        vec2 q = vec2(abs(vUV.x) * vAspect, vUV.y);
        float own = 0.9 * exp(-(q.x * q.x / 0.022 + (q.y - 0.42) * (q.y - 0.42) / 0.012))
                  + 0.35 * exp(-q.x * q.x / 0.004) * smoothstep(0.05, 0.2, q.y)
                  + 1.1 * exp(-(q.x * q.x / 0.003 + (q.y - 0.93) * (q.y - 0.93) / 0.004));
        col += paint * vec3(1.0, 0.92, 0.8) * 0.0085 * own * vLit;
        col *= 0.72 + 0.28 * smoothstep(0.0, -0.035, sd);  // the edges fall away
        col *= 1.0 + 0.35 * smoothstep(0.03, 0.0, abs(vUV.x) * vAspect);   // the crown of the fuselage
        float f = 1.0 - exp(-d / uHazeLen);
        vec3 hz = hazeColor(dir);
        col = mix(col, mix(hz * vec3(0.30, 0.33, 0.42), hz * 1.18, smoothstep(1500.0, 25000.0, d)), f);
        gl_FragColor = vec4(col, a);
      }`,
    transparent: true, depthWrite: false, side: THREE.DoubleSide,
  }));
  bodies.frustumCulled = false;
  bodies.renderOrder = 3;

  function draw(alpha, time, camera) {
    const cx = camera.position.x, cy = -camera.position.z;
    let n = 0;
    for (const ac of fleet) {
      if (n >= MAX_AIRCRAFT) break;
      const i0 = first + n * SLOTS;
      const x = ac.px + (ac.x - ac.px) * alpha, y = ac.py + (ac.y - ac.py) * alpha, alt = ac.palt + (ac.alt - ac.palt) * alpha;
      let hx = ac.phx + (ac.hx - ac.phx) * alpha, hy = ac.phy + (ac.hy - ac.phy) * alpha;
      const hl = Math.hypot(hx, hy) || 1; hx /= hl; hy /= hl;
      const lx = -hy, ly = hx;                           // to its left
      const ty = ac.type, Lf = ty.length, half = ty.span / 2;
      const st = ac.state;
      // where the viewer is, seen from the flight deck: 0 = dead ahead, positive = to the left
      const tx = cx - x, tyy = cy - y, td = Math.hypot(tx, tyy) || 1;
      const cosA = (hx * tx + hy * tyy) / td, ang = Math.atan2((lx * tx + ly * tyy) / td, cosA);
      const airborne = st === APPROACH || st === CLIMB, onRunway = st === ROLLOUT || st === ROLL || st === LINEUP;
      const moving = st !== PARKED;
      // an arrival comes out of the distance, a departure goes into it
      let fade = 1;
      if (st === APPROACH) fade = Math.min(1, (A.finalLength - ac.d) / 3000);
      if (st === CLIMB) fade = Math.min(1, Math.max(0, (30000 - Math.hypot(x, y)) / 5000));
      const at = (back, side, h) => [x - hx * back + lx * side, y - hy * back + ly * side, alt + h];
      const put = (slot, p, c, gain, size) => bank.set(i0 + slot, p[0], p[1], p[2], c, gain, size);
      const wing = 2.2 + Lf * 0.045;
      // landing lights: a narrow beam down the flight path
      const landOn = st === APPROACH || st === ROLL || st === CLIMB && ac.alt < 2500 || st === ROLLOUT && ac.d > -900 ? 1 : 0;
      put(0, at(Lf * 0.38, 0, wing), cWhite, A.landingGain * landOn * fade * (0.035 + 0.965 * Math.pow(Math.max(cosA, 0), 7)), 4);
      // taxi light on the nose gear: wider, weaker
      const taxiOn = st === TAXI_IN || st === TAXI_OUT || st === ROLLOUT || st === LINEUP ? 1 : 0;
      put(1, at(5, 0, 2.2), cTaxi, A.taxiGain * taxiOn * (0.06 + 0.94 * Math.pow(Math.max(cosA, 0), 2.5)), 2.2);
      // navigation lights, each in its sector: red on the left wing, green on the right, white astern
      const nav = moving || T - ac.arrived < 40 ? A.navGain * fade : 0;
      put(2, at(Lf * 0.58, half, wing), cRed, nav * sector(ang, -0.1, 1.95), 1.4);
      put(3, at(Lf * 0.58, -half, wing), cGreen, nav * sector(ang, -1.95, 0.1), 1.4);
      put(4, at(Lf, 0, 5.5), cWhite, nav * 0.8 * (1 - sector(ang, -1.9, 1.9)), 1.4);
      // strobes on the wingtips: a double flash, on the runway and in the air
      const sp = (time + ac.seed * 7) % 1.15;
      const strobe = (airborne || onRunway) && (sp < 0.045 || (sp > 0.15 && sp < 0.195)) ? A.strobeGain * fade : 0;
      put(5, at(Lf * 0.6, half, wing), cStrobe, strobe, 1.8);
      put(6, at(Lf * 0.6, -half, wing), cStrobe, strobe, 1.8);
      // the red beacons, above and below, while the engines run
      const engines = moving || ac.timer - T < 25;
      const bp = (time * 0.92 + ac.seed * 3) % 1;
      const flash = (q) => Math.pow(Math.max(0, 1 - Math.abs(q - 0.1) / 0.1), 1.5);
      put(7, at(Lf * 0.42, 0, 6.2 + Lf * 0.03), cRed, engines ? A.beaconGain * flash(bp) * fade : 0, 1.6);
      put(8, at(Lf * 0.48, 0, 1.4), cRed, engines ? A.beaconGain * 0.8 * flash((bp + 0.5) % 1) * fade : 0, 1.6);
      // the fin, lit from the tailplane: the airline's colour
      const logo = (moving ? (airborne && ac.alt > 2500 ? 0 : 1) : (ac.timer < 1e6 ? 0.8 : 0)) * A.logoGain * fade * (0.35 + 0.65 * Math.abs(Math.sin(ang)));
      put(9, at(Lf * 0.92, 0, ty.tail * 0.72), ac.livery, logo, 2.4);
      // the taxi light's patch on the pavement
      const pool = taxiOn ? A.pool.gain : landOn && ac.alt < 12 ? A.pool.gain * 2.2 : 0;
      put(10, [x + hx * A.pool.ahead, y + hy * A.pool.ahead, alt * 0 + 0.6], cTaxi, pool, A.pool.radius);
      // wing inspection light: a little of the wing root shows
      put(11, at(Lf * 0.3, 0, 4.5), cTaxi, st === PARKED && ac.timer < 1e6 ? A.cabinGain * 0.6 : 0, 2.6);
      // the cabin: a row of windows along the side the tower sees
      const sideSign = ang >= 0 ? 1 : -1;
      const cabin = (st === PARKED ? (ac.timer < 1e6 ? 1 : 0) : airborne && ac.alt > 300 ? 0.75 : 0.55) * A.cabinGain * fade * (0.25 + 0.75 * Math.abs(Math.sin(ang)));
      for (let k = 0; k < CABIN; k++) {
        const back = Lf * (0.14 + 0.62 * (k + 0.5) / CABIN);
        const gap = k === 3 && ac.seed < 0.5 ? 0.3 : 1;  // (a galley, a door)
        put(12 + k, at(back, sideSign * 1.9, 4.3), cCabin, cabin * gap, 1.5);
      }
      // the body
      iPos.setXYZW(n, x, alt + 3.6, -y, Lf);
      iDir.setXYZW(n, hx, -hy, ty.span, ac.seed);
      iLit.setX(n, (moving ? 1 : ac.timer < 1e6 ? 0.6 : 0) * fade);
      // around a landing light the air glows
      put(12 + CABIN, at(Lf * 0.38, 0, wing), cWhite, A.landingGain * 0.05 * landOn * fade * (0.02 + 0.98 * Math.pow(Math.max(cosA, 0), 5)), 16);
      // the people working on it: a tug at the nose when it is pushed back, loaders and a
      // fuel truck beside it while it is turned round — amber beacons, each at its own beat
      const crew = st === PUSH || st === START ? 1 : st === PARKED && ac.timer < 1e6 && T - ac.arrived > 30 ? 1 : 0;
      const beat = (k) => { const q = (time * (1.25 + 0.2 * k) + ac.seed * (5 + k)) % 1; return q < 0.09 || (q > 0.2 && q < 0.29) ? 1 : 0; };
      put(13 + CABIN, st === PUSH || st === START ? at(-5, 0, 2.6) : at(Lf * 0.25, -8, 2.4), cAmber, A.vehicles.beacon * crew * beat(0), 1.2);
      put(14 + CABIN, at(Lf * 0.7, -9, 2.4), cAmber, st === PARKED ? A.vehicles.beacon * crew * beat(1) * (ac.seed < 0.6 ? 1 : 0) : 0, 1.2);
      n++;
    }
    // the vehicles
    for (let k = 0; k < NV; k++) {
      const vh = vehicles[k], i0 = firstVehicle + k * VEHICLE_SLOTS, L = vh.path.length;
      const run = L / vh.v, ph = ((time / vh.period + vh.phase) % 1) * vh.period;
      // out, rest, back, rest
      let s, dir;
      if (ph < run) { s = ph * vh.v; dir = 1; } else if (ph < run + vh.rest) { s = L; dir = 1; }
      else if (ph < 2 * run + vh.rest) { s = L - (ph - run - vh.rest) * vh.v; dir = -1; } else { s = 0; dir = -1; }
      pathAt(vh.path, s, tmp);
      const hx = tmp.tx * dir, hy = tmp.ty * dir, x = tmp.x - hy * 2.2, y = tmp.y + hx * 2.2;  // keeping right
      const tx = cx - x, ty = cy - y, td = Math.hypot(tx, ty) || 1, cosA = (hx * tx + hy * ty) / td;
      const q = (time * 1.4 + vh.seed * 9) % 1;
      const flash = vh.amber && (q < 0.08 || (q > 0.18 && q < 0.26)) ? 1 : 0;
      bank.set(i0, x, y, 2.6, cAmber, A.vehicles.beacon * flash, 1.1);
      bank.set(i0 + 1, x + hx * 1.5, y + hy * 1.5, 0.9, cTaxi, A.vehicles.head * (0.08 + 0.92 * Math.pow(Math.max(cosA, 0), 2)), 1.0);
      bank.set(i0 + 2, x - hx * 1.5, y - hy * 1.5, 0.9, cRed, A.vehicles.tail * Math.max(-cosA, 0), 0.9);
    }
    for (let k = n; k < drawn; k++) bank.off(first + k * SLOTS, SLOTS);
    drawn = n;
    bodyGeo.instanceCount = n;
    iPos.needsUpdate = true; iDir.needsUpdate = true; iLit.needsUpdate = true;
  }
  let drawn = MAX_AIRCRAFT;

  const run = (until, maxSteps) => { let k = 0; while (T + DT <= until && k++ < maxSteps) step(); };
  run(A.warmup + startTime, 1e6);

  return {
    points: bank.points, bank, bodies,
    update(time, camera) {
      const target = A.warmup + time;
      run(target + DT, 600);
      if (T < target) run(target + DT, 1e6);              // a jump in time: catch up
      draw(Math.min(1, Math.max(0, (target - (T - DT)) / DT)), time, camera);
    },
    get fleet() { return fleet; },
    stats() {
      const names = ['approach', 'rollout', 'taxi in', 'parked', 'pushback', 'starting', 'taxi out', 'line-up', 'take-off', 'climb'];
      const out = {};
      for (const ac of fleet) out[names[ac.state]] = (out[names[ac.state]] || 0) + 1;
      return { time: T, ...out };
    },
  };
}
