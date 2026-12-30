/* The homepage, live. No libraries, nothing loaded, nothing sent.
   Lines first, then the drawings, the menu, the console and the install commands. */
'use strict';
(() => {
document.documentElement.classList.add('js');
const find = (q, from = document) => from.querySelector(q);
const SVG = 'http://www.w3.org/2000/svg';
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));
const mix = (a, b, k) => a + (b - a) * k;
const say = (words) => { find('#say').textContent = words; };

/* One element: el('button.soft', { onclick, 'aria-label': … }, children). Styles go through the DOM, as the page's own rules forbid inline ones. */
function el(what, props = {}, ...kids) {
  const [tag, ...classes] = what.split('.'), e = document.createElement(tag);
  if (classes.length) e.className = classes.join(' ');
  if (tag === 'button') e.type = 'button';
  for (const [k, v] of Object.entries(props)) k.startsWith('on') ? e.addEventListener(k.slice(2), v) : k in e ? (e[k] = v) : e.setAttribute(k, v);
  e.append(...kids.flat().filter((x) => x !== null && x !== undefined && x !== false));
  return e;
}
function drawing(size, name, ...shapes) {
  const s = document.createElementNS(SVG, 'svg'); s.setAttribute('viewBox', size); s.setAttribute('class', name); s.setAttribute('aria-hidden', 'true');
  for (const shape of shapes) { const [tag, props] = typeof shape === 'string' ? ['path', { d: shape }] : shape, e = document.createElementNS(SVG, tag); for (const k in props) e.setAttribute(k, props[k]); s.append(e); }
  return s;
}
const set = (e, k, v) => { if (e.getAttribute(k) !== String(v)) e.setAttribute(k, v); };
const text = (e, v) => { if (e.textContent !== v) e.textContent = v; };

/* ---------- Lines ----------
   A line swings on three standing waves, by how hard its app works. Touch adds a real plucked string, which falls asleep by itself. */
const LAST = 32, TENSION = 34000, STEP = 0.004;
const seedOf = (id) => { let h = 7; for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0; return (h % 1000) / 1000; };
const stages = new Set();
let frame = 0, before = 0;

function tick(ms) {
  frame = 0;
  if (document.hidden || calm.matches) return;
  const seen = [...stages].filter((s) => s.visible); if (!seen.length) return;
  if (ms - before > 31) { const dt = clamp((ms - before) / 1000, 0.001, 0.04); before = ms; for (const s of seen) s.draw(ms / 1000, dt); }
  frame = requestAnimationFrame(tick);
}
const wake = () => { if (!frame && !document.hidden && !calm.matches) frame = requestAnimationFrame(tick); };
document.addEventListener('visibilitychange', wake);
calm.addEventListener('change', () => { for (const s of stages) s.settle(); wake(); });

class Stage {
  constructor(canvas, lines, { segments = 44, reach = 6, twang = 6, touch = false } = {}) {
    Object.assign(this, { canvas, lines, segments, reach, twang, visible: false, states: new Map(), list: [], pointer: null });
    this.pen = canvas.getContext('2d');
    new IntersectionObserver((seen) => { this.visible = seen.at(-1).isIntersecting; if (this.visible) { this.settle(); wake(); } }).observe(canvas);
    new ResizeObserver(() => this.settle()).observe(canvas);
    stages.add(this);
    if (touch) {
      const at = (e) => { const b = canvas.getBoundingClientRect(); return [e.clientX - b.left, e.clientY - b.top]; };
      canvas.addEventListener('pointermove', (e) => this.move(...at(e)));
      canvas.addEventListener('pointerleave', () => this.leave());
      canvas.addEventListener('pointerdown', (e) => this.tap(...at(e)));
    }
  }
  /* With less movement, one still picture whenever something changes. */
  settle() { if (calm.matches) this.draw(3.21, 0); }
  leave() { this.pointer = null; for (const s of this.states.values()) s.grab = -1; }
  place(s, [x, y]) { const dx = s.x1 - s.x0, dy = s.y1 - s.y0, L = Math.hypot(dx, dy) || 1; return { along: ((x - s.x0) * dx + (y - s.y0) * dy) / (L * L), side: ((y - s.y0) * dx - (x - s.x0) * dy) / L }; }
  pluck(id, at, pull) {
    const s = this.states.get(id); if (!s || s.felt > 0.5 || calm.matches) return;
    const p = clamp(at, 0.06, 0.94) * LAST;
    for (let i = 1; i < LAST; i++) s.u[i] += pull * (i < p ? i / p : (LAST - i) / (LAST - p));
    s.awake = true;
  }
  /* Crossing a line catches it. Pulled far enough, it lets go. */
  move(x, y) {
    const was = this.pointer, now = [x, y]; this.pointer = now; if (!was || calm.matches) return;
    for (const d of this.list) {
      const s = this.states.get(d.id); if (!s || s.felt > 0.5 || s.chart > 0.05) continue;
      const a = this.place(s, was), b = this.place(s, now);
      if (b.along < 0.01 || b.along > 0.99) { s.grab = -1; continue; }
      if (s.grab < 0 && a.side * b.side < 0) s.grab = 1;
      if (s.grab < 0) continue;
      s.grab = clamp(Math.round(b.along * LAST), 1, LAST - 1); s.pull = b.side; s.awake = true;
      if (Math.abs(b.side) > this.reach) { s.grab = -1; this.pluck(d.id, b.along, Math.sign(b.side) * this.reach * 0.9); }
    }
  }
  tap(x, y) {
    let best = null, near = 16;
    for (const d of this.list) { const s = this.states.get(d.id), p = s && this.place(s, [x, y]); if (p && p.along > 0 && p.along < 1 && Math.abs(p.side) < near) { near = Math.abs(p.side); best = [d.id, p.along]; } }
    if (best) this.pluck(...best, this.reach);
  }
  begin(d) {
    const s = { u: new Float32Array(LAST + 1), v: new Float32Array(LAST + 1), seed: d.seed ?? seedOf(d.id), awake: false, grab: -1, pull: 0, chart: 0, felt: d.felt ? 1 : 0, x0: d.x0, y0: d.from ?? d.y0, x1: d.x1, y1: d.from ?? d.y1, w: d.w, a: d.a, gap: d.gap || 0, twist: d.twist || 0 };
    this.states.set(d.id, s); return s;
  }
  ring(s, dt) {
    const { u, v } = s, drag = 2.4 + s.felt * 40; let far = 0;
    for (let n = clamp(Math.round(dt / STEP), 1, 10); n > 0; n--) {
      for (let i = 1; i < LAST; i++) v[i] += (TENSION * (u[i - 1] - 2 * u[i] + u[i + 1]) - drag * v[i]) * STEP;
      for (let i = 1; i < LAST; i++) u[i] += v[i] * STEP;
      if (s.grab > 0) { u[s.grab] = s.pull; v[s.grab] = 0; }
    }
    for (let i = 1; i < LAST; i++) far = Math.max(far, Math.abs(u[i]), Math.abs(v[i]) / 200);
    s.awake = far > 0.04 || s.grab > 0; if (!s.awake) { u.fill(0); v.fill(0); }
  }
  draw(t, dt) {
    const { canvas, pen } = this, W = canvas.clientWidth, H = canvas.clientHeight; if (!W || !H) return;
    const sharp = clamp(devicePixelRatio || 1, 1, 3), pw = Math.round(W * sharp), ph = Math.round(H * sharp);
    if (canvas.width !== pw || canvas.height !== ph) { canvas.width = pw; canvas.height = ph; }
    pen.setTransform(sharp, 0, 0, sharp, 0, 0); pen.clearRect(0, 0, W, H); pen.lineCap = pen.lineJoin = 'round';
    const near = (speed) => dt ? 1 - Math.exp(-dt * speed) : 1, kept = new Set();
    this.list = this.lines(W, H);
    for (const d of this.list) {
      const s = this.states.get(d.id) || this.begin(d); kept.add(d.id);
      if (d.seed !== undefined) s.seed = d.seed;
      for (const k of ['x0', 'y0', 'x1', 'y1', 'w']) s[k] = mix(s[k], d[k], near(13));
      s.gap = mix(s.gap, d.gap || 0, near(13)); s.twist = mix(s.twist, d.twist || 0, near(13));
      const held = s.felt > 0.6; s.felt = mix(s.felt, d.felt ? 1 : 0, near(16));
      if (held) s.lift = true; if (s.lift && !d.felt && s.felt < 0.45) { s.lift = false; this.pluck(d.id, d.felted?.at ?? 0.9, this.twang); }
      s.a = mix(s.a, d.felt ? 0 : d.a, near(d.felt ? 9 : 4));
      s.chart = mix(s.chart, d.chart ? 1 : 0, near(10)); if (d.chart) { s.points = d.chart; s.rise = d.rise; }
      if (dt && (s.awake || s.grab > 0)) this.ring(s, dt);
      this.line(d, s, t);
    }
    for (const id of this.states.keys()) if (!kept.has(id)) this.states.delete(id);
  }
  offset(s, x, t, phase) {
    const p = x * LAST, i = Math.min(LAST - 1, Math.floor(p)), z = s.seed, touched = s.u[i] + (s.u[i + 1] - s.u[i]) * (p - i); if (s.a < 0.01) return touched;
    const wave = (k, size, speed, turn) => size * Math.sin(k * Math.PI * x) * Math.cos(t * speed + z * turn + phase);
    return touched + s.a * (wave(1, 0.62, 9 + z * 4, 9) + wave(2, 0.34, 15 + z * 5, 30) + wave(3 + Math.round(z * 2), 0.2, 24 + z * 6, 50));
  }
  trace(s, t, aside, phase, i, n) {
    const { pen } = this, dx = s.x1 - s.x0, dy = s.y1 - s.y0, L = Math.hypot(dx, dy) || 1, count = s.chart > 0.01 ? 78 : this.segments; pen.beginPath();
    for (let j = 0; j <= count; j++) {
      const k = j / count, swing = this.offset(s, k, t, phase);
      let o = aside + swing; if (s.twist > 0.02) o = mix(o, swing + Math.sin(k * L / 11 + i / n * Math.PI * 2) * (0.8 + n * 0.42), s.twist);
      let x = s.x0 + dx * k - dy / L * o, y = s.y0 + dy * k + dx / L * o;
      if (s.chart > 0.01) { const f = k * (s.points.length - 1), a = Math.floor(f), v = mix(s.points[a], s.points[Math.min(s.points.length - 1, a + 1)], f - a); y = mix(y, s.y0 - v * s.rise, s.chart); }
      j ? pen.lineTo(x, y) : pen.moveTo(x, y);
    }
    pen.stroke();
  }
  line(d, s, t) {
    const { pen } = this, n = d.strands || 1, strength = d.alpha ?? 1; pen.strokeStyle = d.color; pen.lineWidth = Math.max(0.6, s.w);
    const echoes = d.plain || n > 6 || s.chart > 0.3 || (s.a < 0.9 && !s.awake) ? 0 : 3;
    for (let i = 0; i < n; i++) {
      const aside = (i - (n - 1) / 2) * s.gap, phase = (d.phase || 0) + (n > 1 && s.twist < 0.5 ? i * 0.05 : 0);
      for (let e = echoes; e >= 0; e--) { pen.globalAlpha = strength * [1, 0.34, 0.2, 0.1][e]; this.trace(s, t - e * 0.045, aside, phase, i, n); }
    }
    pen.globalAlpha = 1;
    const dx = s.x1 - s.x0, dy = s.y1 - s.y0, L = Math.hypot(dx, dy) || 1;
    if (d.bead && s.chart < 0.5) {
      const k = calm.matches ? 0.19 : 0.5 - 0.44 * Math.cos(t * 0.55), o = this.offset(s, k, t, 0);
      pen.fillStyle = d.bead.color; pen.beginPath(); pen.arc(s.x0 + dx * k - dy / L * o, s.y0 + dy * k + dx / L * o, d.bead.size, 0, 7); pen.fill();
    }
    if (s.felt > 0.02 && d.felted) {
      const f = d.felted, x = s.x0 + dx * f.at, y = s.y0 + dy * f.at - (1 - s.felt) * 16;
      pen.globalAlpha = Math.min(1, s.felt * 1.4); pen.fillStyle = f.color; pen.beginPath(); pen.roundRect(x - f.w / 2, y - f.h / 2, f.w, f.h, 2.5); pen.fill(); pen.globalAlpha = 1;
    }
  }
}
/* The colors come from the stylesheet, so there is one list of them. */
const paints = (e) => { const css = getComputedStyle(e), out = {}; for (const k of ['g', 'deep', 'card', 'ink', 'dim', 'line', 'strong', 'hot', 'vhot', 'felt', 'wash', 'edge', 'rust-line', 'navy-line', 'key-navy', 'bead-rust']) out[k] = css.getPropertyValue('--' + k).trim(); return out; };
const across = (id, W, y, w, a, color, more) => ({ id, x0: 0, x1: W, y0: y, y1: y, w, a, color, ...more });

/* ---------- The drawings down the page ---------- */
{
  const dark = paints(document.body), light = paints(find('.light'));
  new Stage(find('#hero'), (W) => [[1, 1], [1.2, 3], [1.8, 0.8], [2.6, 5], [4, 1.4], [6, 1]].map(([w, a], i) => across('h' + i, W, 24 + i * 38, w, a, i === 3 ? dark['rust-line'] : i === 5 ? dark['navy-line'] : dark.strong, { alpha: i === 3 || i === 5 ? 1 : 0.5 })), { segments: 100, reach: 10, touch: true });
  new Stage(find('#thick'), (W) => [[1, 18], [4, 58], [13, 104]].map(([w, y], i) => across('t' + i, W, y, w, 0.2, i === 2 ? light['key-navy'] : light.strong)), { reach: 10, touch: true });
  new Stage(find('#work'), (W) => [[0, 18], [3, 58], [11, 104]].map(([a, y], i) => across('w' + i, W, y, 2, a, light.strong)), { reach: 12, touch: true });
  new Stage(find('#bead'), (W) => [across('b', W, 58, 2, 3, light.strong, { bead: { size: 7, color: light['bead-rust'] } })], { reach: 10, touch: true });
  let held = true; const flip = find('#flip');
  const hold = new Stage(find('#hold'), (W) => [across('z', W, 100, 13, 26, held ? dark.line : dark.vhot, { felt: held, felted: { at: 0.72, w: 74, h: 42, color: dark.felt } })], { segments: 110, twang: 34, reach: 20, touch: true });
  flip.onclick = () => { held = !held; flip.textContent = held ? 'Let go' : 'Hold it'; say(held ? 'The app is held still.' : 'The app is running again.'); hold.settle(); };
}

/* ---------- An invented computer, not anyone's ----------
   Name, kind, GB, processor %, graphics %, whether it can be paused. */
const TOTAL = 64, NOW = { m: 28, c: 50, g: 50 };
const APPS = [
  ['Xcode', 'Developer', 4.2, 18, 2, true], ['Preview', 'Work', 2.9, 4, 3, true], ['Music', 'Creative', 2.2, 2, 0, true], ['Claude', 'AI', 1.8, 3, 11, true], ['ChatGPT', 'AI', 1.4, 2, 0, true], ['Microsoft Edge', 'Web', 1.3, 1, 2, true],
  ['Spotlight', 'macOS', 1.2, 9, 0, false], ['Terminal', 'Developer', 1.1, 1, 4, false], ['Mail', 'Messages and calls', 0.68, 0, 0, true], ['WindowServer', 'macOS', 0.47, 3, 27, false], ['Notes', 'Work', 0.37, 0, 0, true], ['Finder', 'macOS', 0.22, 0, 0, false],
].map(([name, kind, gb, c, g, can]) => ({ name, kind, gb, c, g, can, load: Math.max(c, g) }));
/* Our own plain drawings of what each app is for. None is a company's mark. */
const GLYPHS = {
  Xcode: 'M5 4 1.500 8 5 12M11 4 14.500 8 11 12', Preview: 'M2 3h12v10H2ZM2.500 11.500 6 7.500l3 3 2-2 3 3', Music: 'M2.500 6.500v3M6.200 3v10M9.800 5v6M13.500 6.500v3', Claude: 'M2 3h12v8H8l-3.500 3v-3H2ZM5.500 7h5', ChatGPT: 'M2 3h12v8H8l-3.500 3v-3H2ZM8 5.500v3M5 6.500v1M11 6.500v1',
  'Microsoft Edge': 'M8 1.800a6.200 6.200 0 1 0 0 12.400A6.200 6.200 0 1 0 8 1.800ZM2 8h12M8 2c-4 4-4 8 0 12M8 2c4 4 4 8 0 12', Spotlight: 'M7 2.500a4.500 4.500 0 1 0 0 9a4.500 4.500 0 1 0 0-9ZM10.500 10.500 14 14', Terminal: 'M2.500 4 7 8l-4.500 4M8.500 12.500h5', Mail: 'M1.500 3.500h13v9h-13ZM2 4l6 5 6-5', WindowServer: 'M1.500 2h9v8h-9ZM10.500 6h4v8h-9v-4', Notes: 'M3 1.500h10v13H3ZM5.500 5h5M5.500 8h5M5.500 11h3', Finder: 'M1.500 12.500V3.500h4.500l1.500 2h7v7Z',
};
const glyph = (name) => drawing('0 0 16 16', 'app', GLYPHS[name]);
const SENSES = {
  mic: ['Microphone', 'M8 1.800a2.100 2.100 0 0 1 2.100 2.100v3.600a2.100 2.100 0 0 1-4.200 0V3.900A2.100 2.100 0 0 1 8 1.800ZM3.600 7.300a4.400 4.400 0 0 0 8.800 0M8 11.700v2.500', 'ChatGPT', 'now'],
  cam: ['Camera', 'M2.600 4.300h6.600a1 1 0 0 1 1 1v5.400a1 1 0 0 1-1 1H2.600a1 1 0 0 1-1-1V5.300a1 1 0 0 1 1-1ZM10.200 7.200l4-2.300v6.200l-4-2.300', 'Not used today', ''],
  scr: ['Screen', 'M2.600 3h10.800a1 1 0 0 1 1 1v6.400a1 1 0 0 1-1 1H2.600a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1ZM5.800 14h4.400', 'Claude', 'now'],
  key: ['Keyboard and mouse', 'M2.400 4h11.200a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1H2.400a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1ZM4.200 6.800h.1M6.800 6.800h.1M9.300 6.800h.1M11.800 6.800h.1M5.600 9.400h4.800', 'Dictation · permission only', ''],
};
const PAUSE = 'M1.600 1h2.400v8H1.600ZM6 1h2.400v8H6Z', PLAY = 'M2 .8 9 5 2 9.200Z', STOP = 'M1.500 1.500h7v7h-7Z';
const size = (gb) => gb >= 9.95 ? Math.round(gb) + ' GB' : gb >= 0.95 ? gb.toFixed(1) + ' GB' : Math.max(1, Math.round(gb * 1024)) + ' MB';
const thickness = (gb) => 0.5 + 0.95 * gb ** 0.75;
const swing = (load) => Math.min(4.6, 0.12 + 0.68 * Math.sqrt(load));
const work = (a) => a.load < 1 ? 'idle' : `${a.load}% of the ${a.g > a.c ? 'graphics' : 'processor'}`;
const title = (n) => n === 0 ? '2 agents need you' : n === 1 ? 'One app is paused' : n + ' apps are paused';
const ASK = 'In the app, this opens the AI tool you choose and hands it what TheGuard knows. This page sends nothing.';
const aiApps = APPS.filter(a => a.kind === 'AI');
const aiMemory = size(aiApps.reduce((total, a) => total + a.gb, 0));
const meter = (name, used, more = '') => el('div.meter' + (used >= 75 ? '.filling' : ''), {}, el('span', {}, name), el('span', {}, used + '% used'),
  el('progress', { max: 100, value: used, 'aria-label': name + ', used' }), more && el('small', {}, more));
const contextMeter = () => meter('Context · theguard', 81), shortLimit = () => meter('Claude · 5-hour limit', 64, 'Resets in 2 h 14 min, going faster than the time');
/* Who can't go on without a person. */
const need = (name, words) => el('button.soft.need', { onclick: () => openConsole('Agents') }, drawing('0 0 16 16', 'glyph', 'M2.500 3h11v8H7l-3 2.500V11H2.500z'), el('span', {}, el('b', {}, name), words));
const needs = () => el('div.needs', { role: 'group', 'aria-label': 'Two agents need you' }, need('theguard', 'Needs approval for 5 min'), need('site', 'No progress for 12 min'));
const detected = () => el('table.detected', {},
  el('thead', {}, el('tr', {}, ['Detected apps', 'CPU', 'Memory'].map(t => el('th', { scope: 'col' }, t)))),
  el('tbody', {}, aiApps.map(a => el('tr', {}, el('th', { scope: 'row' }, a.name), el('td', {}, a.c + '%'), el('td', {}, size(a.gb))))));
let openConsole = () => {};

/* ---------- The menu ---------- */
{
  const root = find('#menu'), st = { by: 'gb', kinds: false, parted: new Set(['AI']), open: '', paused: new Set(), never: new Set(), detail: '', more: false, key: false, snoozed: false, ask: false, leaving: false, hot: '' };
  let paint = paints(root), rows = [], tipTimer = 0, want = '';
  const canvas = el('canvas', { 'aria-hidden': 'true' }), head = el('p.title'), note = el('p.note', { hidden: true }), leave = el('div.leave', { hidden: true }), body = el('div');
  const ask = el('button.soft.outlined', { onclick: () => { st.ask = !st.ask; render(); if (st.ask) say(ASK); } }, 'Ask');
  const gauges = [['gb', 'Memory', NOW.m + '%'], ['c', 'CPU', NOW.c + '%'], ['g', 'GPU', NOW.g + '%'], ['', 'Heat', 'Cool']].map(([by, name, value]) => by ? el('button.soft', { onclick: () => { st.by = by; render(); }, title: 'Rank apps by it' }, el('b', {}, value), name) : el('button.soft', { onclick: () => expand('heat') }, el('b', {}, value), name));
  function expand(name) {
    st.detail = st.detail === name ? '' : name;
    render();
  }
  const accessButton = el('button.soft.access-toggle', { onclick: () => expand('access') },
    Object.values(SENSES).map(([, d, , when]) => drawing('0 0 16 16', when === 'now' ? 'glyph on' : 'glyph', d)),
    el('b', {}, '2 apps active'));
  const access = el('div.readout', { id: 'demo-access' },
    ...Object.values(SENSES).map(([name, , who, when]) => el('div.use', {}, el('span', {}, name), el('b', {}, when === 'now' ? who + ' · Now' : who))),
    el('p', {}, 'Earlier today · Preview used the screen at 8:39 AM.'));
  const heat = el('p.readout', { id: 'demo-heat' }, 'Cool · macOS reports normal thermal conditions.');
  const pressure = el('button.soft.pressure', { title: 'Open Agents', onclick: () => openConsole('Agents') }, contextMeter(), shortLimit());
  const details = { access: [accessButton, access], heat: [gauges[3], heat] };
  const keyButton = el('button.soft', { onclick: () => { st.key = !st.key; render(); } }), kindButton = el('button.soft', { onclick: () => { st.kinds = !st.kinds; st.open = ''; render(); } });
  const flat = 'M2 8H56', K = (words, ...shapes) => [el('dt', {}, drawing('0 0 58 16', '', ...shapes)), el('dd', {}, words)], P = (d, w, color = 'ink') => ['path', { d, 'stroke-width': w, class: 'k-' + color }];
  const key = el('dl.key', { id: 'key', hidden: true },
    K('Thicker holds more memory', P('M2 3H56', 1), P('M4 11H54', 6)), K('Moving is working', P('M2 8C8 0 12 0 18 8S28 16 34 8S46 1 56 8', 1.4)), K('Heavy', P(flat, 4, 'hot')), K('Very heavy', P(flat, 7, 'vhot')),
    K('Felt means paused', P(flat, 1.4, 'dim'), ['rect', { x: 24, y: 2.5, width: 10, height: 11, rx: 2.5, class: 'k-felt' }]), K('A bead is watching or listening', P(flat, 1.4), ['circle', { cx: 29, cy: 8, r: 4, class: 'k-bead' }]), K('A twist is several apps of one kind', P('M2 5C10 5 12 11 20 11S30 5 38 5S48 11 56 11', 1.4), P('M2 11C10 11 12 5 20 5S30 11 38 11S48 5 56 5', 1.4)));
  const list = el('ul.rows', { 'aria-label': 'Apps' }), tip = el('div.tip', { hidden: true, 'aria-hidden': 'true' }), snooze = el('button.soft', { title: 'No warnings for an hour. Emergencies still get through.', onclick: () => { st.snoozed = !st.snoozed; say(st.snoozed ? 'No warnings for an hour. Emergencies still get through.' : 'Warnings are back on.'); render(); } });
  body.append(needs(), el('div.gauges', {}, gauges), heat, pressure, el('div.keyline', {}, el('span', {}, drawing('0 0 22 10', '', ['path', { d: 'M2 2.500h18', class: 'thin' }], ['path', { d: 'M3 7h16', class: 'fat' }]), 'Memory'), el('span', {}, drawing('0 0 22 10', '', 'M1 5c2.500-5.500 4.500-5.500 6.700 0s4.300 5.500 6.600 0S18.500-.5 21 5'), 'Work'), keyButton, kindButton), key, list, accessButton, access,
    el('div.foot', {}, el('button.soft', { onclick: () => openConsole('Now') }, 'Console'), snooze, el('button.soft.push', { onclick: () => openConsole('Settings') }, 'Settings'), el('button.soft', { onclick: () => { if (st.paused.size) { st.leaving = true; render(); leave.firstChild.focus(); } else quit(); } }, 'Quit')));
  const stay = () => { st.leaving = false; render(); body.querySelector('.foot button:last-child').focus(); };
  leave.append(el('button.filled', { onclick: stay }, 'Stay'), el('button.soft.outlined', { onclick: () => { st.leaving = false; st.paused.clear(); quit(); } }, 'Quit'));
  const quit = () => { root.classList.add('gone'); render(); head.textContent = 'Goodbye'; body.classList.add('away'); say('Goodbye. This one comes straight back.'); setTimeout(() => { root.classList.remove('gone'); body.classList.remove('away'); render(); }, 1400); };
  root.replaceChildren(canvas, el('div.top', {}, head, ask), note, leave, body, tip);

  const toggle = (a) => { st.paused.has(a.name) ? st.paused.delete(a.name) : st.paused.add(a.name); hush(); say(a.name + (st.paused.has(a.name) ? ' is paused.' : ' is running again.')); render(); };
  const value = (a) => st.by === 'gb' ? size(a.gb) : a[st.by] + '%';
  const rank = (l) => [...l].sort((a, b) => st.paused.has(b.name) - st.paused.has(a.name) || b[st.by] - a[st.by] || b.gb - a.gb);
  function layout() {
    const out = []; let y = 4;
    const app = (a, from) => { const open = st.open === a.name; out.push({ id: a.name, a, top: y, h: open ? 164 : 36, line: y + (open ? 86 : 32), open, from }); y += open ? 164 : 36; };
    if (st.kinds) {
      const kinds = {}; for (const a of APPS) (kinds[a.kind] ||= []).push(a);
      const sum = (k) => kinds[k].reduce((n, a) => n + a[st.by], 0);
      for (const k of Object.keys(kinds).sort((a, b) => (a === 'macOS') - (b === 'macOS') || sum(b) - sum(a))) { const at = y + 32, open = st.parted.has(k); out.push({ id: 'kind ' + k, kind: k, apps: rank(kinds[k]), total: sum(k), top: y, h: 36, line: at, open }); y += 36; if (open) for (const a of rank(kinds[k])) app(a, at); }
    } else {
      for (const a of rank(APPS).slice(0, st.more ? 99 : 5)) app(a);
      out.push({ id: 'more', top: y, h: 32, open: st.more }); y += 32;
    }
    return { out, height: y + 2 };
  }
  /* Rows are made once and kept, so the keyboard never loses its place. */
  const made = new Map();
  function make(r) {
    const amount = el('span.amount'), li = el('li.row'), open = el('button.open'), parts = { li, open, amount };
    if (r.kind) { parts.name = el('span.name', {}, r.kind); open.append(parts.name, el('span.stack', {}, r.apps.slice(0, 4).map((a) => glyph(a.name))), amount, drawing('0 0 9 9', 'glyph turn', 'M3 1.200 6.200 4.500 3 7.800')); li.classList.add('group'); li.append(el('div.bar', {}, open)); open.onclick = () => { st.parted.has(r.kind) ? st.parted.delete(r.kind) : st.parted.add(r.kind); hush(); render(); }; }
    else if (r.a) {
      const a = r.a; parts.extra = el('span.unseen'); open.append(glyph(a.name), el('span.name', {}, a.name), amount, parts.extra);
      parts.pause = el('button.soft.pause', { onclick: () => toggle(a) }, drawing('0 0 10 10', 'solid', PAUSE)); parts.gap = el('span.gap');
      parts.never = el('button.soft', { onclick: () => { st.never.has(a.name) ? st.never.delete(a.name) : (st.never.add(a.name), st.paused.delete(a.name)); say(st.never.has(a.name) ? `TheGuard will never pause ${a.name}.` : `${a.name} can be paused again.`); render(); } });
      parts.detail = el('div.detail', { hidden: true }, el('p.quiet', {}, 'Last hour, highest ' + size(a.gb * 1.06)), el('p', {}, `${a.c}% CPU, ${a.g}% GPU. Nothing to worry about.`), el('div.do', {}, el('button.soft', { onclick: () => { st.ask = true; render(); say(ASK); } }, 'Ask about it'), a.can && parts.never));
      li.append(el('div.bar', {}, open, parts.pause, parts.gap), parts.detail);
      open.onclick = () => { st.open = st.open === a.name ? '' : a.name; hush(); render(); stage.pluck(r.id, 0.3, 5); };
    } else { parts.name = el('span.name'); open.append(parts.name); li.classList.add('more'); li.append(el('div.bar', {}, open)); open.onclick = () => { st.more = !st.more; render(); }; }
    open.addEventListener('focus', () => { if (open.matches(':focus-visible')) point(r.id, 320); }); open.addEventListener('blur', () => point('', 60));
    made.set(r.id, parts); return parts;
  }
  function render() {
    const gone = root.classList.contains('gone'), { out, height } = layout(), focus = document.activeElement; rows = out;
    text(head, st.leaving ? 'Quit TheGuard?' : title(st.paused.size)); body.hidden = st.leaving; leave.hidden = !st.leaving; ask.hidden = st.leaving;
    note.hidden = !st.leaving && !st.ask; text(note, st.leaving ? [...st.paused].join(' and ') + ' will start running again. After that, nothing holds an app back if memory runs out.' : ASK); set(ask, 'aria-expanded', st.ask);
    gauges.slice(0, 3).forEach((g, i) => set(g, 'aria-pressed', st.by === ['gb', 'c', 'g'][i]));
    for (const [name, [button, panel]] of Object.entries(details)) {
      panel.hidden = st.detail !== name;
      set(button, 'aria-controls', panel.id);
      set(button, 'aria-expanded', !panel.hidden);
    }
    key.hidden = !st.key; text(keyButton, st.key ? 'Hide key' : 'Key'); set(keyButton, 'aria-expanded', st.key); set(keyButton, 'aria-controls', 'key'); text(kindButton, st.kinds ? 'One list' : 'By kind'); text(snooze, st.snoozed ? 'Unsnooze' : 'Snooze');
    out.forEach((r, i) => {
      const p = made.get(r.id) || make(r); if (list.children[i] !== p.li) list.insertBefore(p.li, list.children[i] || null);
      p.li.style.top = r.top + 'px'; p.li.style.height = r.h + 'px'; set(p.open, 'aria-expanded', r.open);
      if (r.kind) text(p.amount, st.by === 'gb' ? size(r.total) : Math.min(100, r.total) + '%');
      else if (r.a) {
        const held = st.paused.has(r.id), can = r.a.can && !st.never.has(r.id), words = (held ? 'Resume ' : 'Pause ') + r.id; p.li.classList.toggle('paused', held);
        text(p.amount, held ? 'Paused, ' + size(r.a.gb) : value(r.a)); text(p.extra, `, ${work(r.a)}${r.id === 'ChatGPT' ? ', using the microphone' : ''}`);
        p.pause.hidden = !can; p.gap.hidden = can; set(p.pause, 'aria-label', words); set(p.pause, 'title', words); set(p.pause.querySelector('path'), 'd', held ? PLAY : PAUSE); p.detail.hidden = !r.open; text(p.never, st.never.has(r.id) ? 'Let it be paused' : 'Never pause it');
      } else text(p.name, st.more ? 'Show fewer' : `Show ${APPS.length - 5} more`);
    });
    while (list.children.length > out.length) list.lastChild.remove();
    list.style.height = height + 'px'; body.inert = gone;
    if (focus && focus !== document.activeElement && root.contains(focus)) focus.focus({ preventScroll: true });
    stage?.settle();
  }
  const trend = (name) => { const z = seedOf(name) * 40; return Array.from({ length: 40 }, (_, i) => clamp(0.55 + 0.22 * Math.sin(i / 5.6 + z) + 0.07 * Math.sin(i * 1.9 + z) + (i > 27 && i < 30 ? 0.22 : 0), 0.05, 1)); };
  const trends = Object.fromEntries(APPS.map((a) => [a.name, trend(a.name)]));
  let stage = null;
  stage = new Stage(canvas, (W) => {
    if (st.leaving) return []; const top = list.offsetTop, still = root.classList.contains('gone');
    return rows.filter((r) => r.a || r.kind).map((r) => {
      const other = st.hot && st.hot !== r.id, y = top + r.line, base = { id: r.id, x0: 16, x1: W - 16, y0: y, y1: y };
      if (r.kind) { const n = Math.min(6, r.apps.length), a = Math.max(...r.apps.map((x) => swing(x.load))); return { ...base, w: 1, strands: n, twist: r.open || n < 2 ? 0 : 1, gap: r.open ? 2.4 : 1.2, a: still ? 0 : r.open ? 0.2 : a * 0.8, color: st.hot === r.id ? paint.ink : paint.strong, alpha: other ? 0.3 : r.open ? 0.4 : 0.9, bead: !r.open && r.kind === 'AI' ? { size: 3.5, color: paint.ink } : null }; }
      const held = st.paused.has(r.id); return { ...base, from: r.from && top + r.from, w: thickness(r.a.gb), a: still ? 0 : swing(r.a.load), color: st.hot === r.id ? paint.ink : held || (r.a.gb < 1 && r.a.load < 5) ? paint.line : paint.strong, alpha: other ? 0.35 : 1, bead: ['ChatGPT', 'Claude'].includes(r.id) && !held ? { size: 3.5, color: paint.ink } : null, felt: held, felted: { at: (W - 54) / (W - 32), w: 28, h: 11, color: paint.felt }, chart: r.open ? trends[r.id] : null, rise: 42 };
    });
  }, { twang: 7 });

  /* Pointing explains the line. The note never covers the row it is about. */
  const hush = () => { clearTimeout(tipTimer); want = st.hot = ''; tip.hidden = true; };
  function point(id, wait) { if (id === want) return; want = id; clearTimeout(tipTimer); tipTimer = setTimeout(() => { st.hot = id; explain(); stage.settle(); }, wait); }
  function explain() {
    const r = rows.find((x) => x.id === st.hot); tip.hidden = !r || r.id === 'more' || (r.a && r.open); if (tip.hidden) return;
    const n = r.apps?.length, lines = r.kind ? [n === 1 ? 'One line, for one app' : n + ' lines twisted together, one for each app', 'Together they hold ' + size(r.apps.reduce((s, a) => s + a.gb, 0)), r.open ? 'Click to close.' : 'Click to open.']
      : ['Thickness: ' + size(r.a.gb) + ' of memory', st.paused.has(r.id) ? 'Felt: held still until you resume it' : r.a.load < 1 ? 'Movement: none, it is idle' : 'Movement: ' + work(r.a), r.id === 'ChatGPT' && 'Bead: using your microphone', r.id === 'Claude' && 'Bead: using your screen', 'Click for its last hour.'];
    tip.replaceChildren(...lines.filter(Boolean).map((w) => el('p', {}, w))); const below = list.offsetTop + r.line + 10, h = tip.offsetHeight; tip.style.top = (below + h > root.clientHeight - 8 ? list.offsetTop + r.top - h - 2 : below) + 'px';
  }
  root.addEventListener('pointermove', (e) => { const b = root.getBoundingClientRect(), y = e.clientY - b.top; stage.move(e.clientX - b.left, y); if (e.pointerType !== 'mouse') return; const ly = y - list.offsetTop, r = st.leaving ? null : rows.find((o) => ly >= o.top && ly < o.top + o.h); point(r ? r.id : '', r ? (st.hot ? 60 : 320) : 90); });
  root.addEventListener('pointerleave', () => { stage.leave(); point('', 90); });
  root.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') { if (!tip.hidden) { hush(); stage.settle(); } else if (st.leaving) stay(); else if (st.detail) { details[st.detail][0].focus(); expand(st.detail); } else { st.open = ''; st.key = st.ask = false; render(); } }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { const all = [...list.querySelectorAll('.open')], i = all.indexOf(document.activeElement), next = all[i + (e.key === 'ArrowDown' ? 1 : -1)]; if (i >= 0 && next) { e.preventDefault(); next.focus(); } }
  });
  const finishes = find('#finishes');
  for (const f of ['black', 'navy', 'rust', 'stone']) finishes.append(el('button', { value: f, 'aria-label': f[0].toUpperCase() + f.slice(1), title: f[0].toUpperCase() + f.slice(1), 'aria-pressed': f === 'black', onclick: () => { root.dataset.finish = f; paint = paints(root); for (const b of finishes.children) set(b, 'aria-pressed', b.value === f); stage.settle(); } }, el('span')));
  render();
}

/* ---------- The table ----------
   Agents play for memory by the rules the app uses, a minute a second: the highest bid goes first and pays the best bid left waiting,
   waiting adds a point every ten seconds, a small job slips in only if nobody ahead waits longer, and no bid can touch the house's share. */
const YOURS = 19, HOUSE = 6.4;
const PLAYERS = [
  ['Claude Code', [['Building an app', 10, 8, 12], ['Reworking the API', 14, 7, 18], ['Reviewing a branch', 6, 5, 9]], 84, 8],
  ['Aider', [['Indexing a repository', 3, 14, 3], ['Renaming a module', 9, 6, 12]], 100, 14],
  ['Copilot', [['Checking screens', 2, 6, 10, 'the simulator'], ['Writing tests', 8, 5, 11]], 96, 0, 1],
  ['Codex', [['Running tests', 5, 4, 8, 'the simulator'], ['Fixing a race', 12, 6, 22]], 92, 4],
  ['Gemini', [['Training a small model', 26, 9, 30], ['Sorting a dataset', 16, 6, 20]], 71, 0, 2.5],
];
const COUNT = ['Nobody is', 'One agent is', 'Two agents are', 'Three agents are', 'Four agents are', 'Five agents are'];
class Table extends Stage {
  constructor(host, from) {
    const canvas = el('canvas', { 'aria-hidden': 'true' });
    super(canvas, (W, H) => this.strings(W, H), { segments: 40, reach: 9, twang: 8, touch: true });
    Object.assign(this, { host, now: 0, first: '', stopped: false, flying: [], log: [], paint: paints(from), font: getComputedStyle(document.body).fontFamily });
    this.players = PLAYERS.map(([name, jobs, left, ends, waited], i) => ({ name, jobs, i, turn: 1, top: i < 3, paid: left < 100 ? [[-20, 100 - left]] : [], job: this.deal(jobs[0]), state: ends ? 'runs' : 'waits', ends, since: -(waited || 0), idle: 0, wide: ends ? jobs[0][1] : 0, bids: 1 }));
    this.log = [['8:38', 'Codex went ahead of Gemini. It finishes first, so Gemini loses no time.'], ['8:36', 'Claude Code won with 12 points and paid 8.']];
    for (const p of this.players) {
      p.what = el('span'); p.points = el('span');
      p.seat = el('button.soft.seat', { title: 'Put it first', onclick: () => { this.first = this.first === p.name ? '' : p.name; say(this.first ? p.name + ' goes first when there is room.' : 'The highest bid goes first again.'); this.words(); this.settle(); } }, el('b', {}, p.name), p.what, p.points);
    }
    this.head = el('h3'); this.next = el('ol'); this.done = el('ul');
    this.button = el('button.soft.outlined', { onclick: () => { if (calm.matches) { const was = this.log[0]; for (let i = 0; i < 400 && this.log[0] === was; i++) this.step(0.1); this.words(); this.settle(); return; } this.stopped = !this.stopped; this.words(); } });
    calm.addEventListener('change', () => this.words());
    host.replaceChildren(el('div.tabletop', {}, this.head, this.button), el('div.play', {}, el('div.cloth', { role: 'group', 'aria-label': 'Agents at the table. Choose one to put it first.' }, canvas, this.players.map((p) => p.seat)), el('div.score', {}, el('h4', {}, 'Next up'), this.next, el('h4', {}, 'Settled'), this.done)));
    this.words();
  }
  deal([what, gb, min, bid, tool]) { return { what, gb, min, bid, tool }; }
  left(p) { return 100 - p.paid.reduce((n, [at, k]) => n + (this.now - at < 60 ? k : 0), 0); }
  score(p) { return p.job.bid + Math.floor(Math.max(0, this.now - p.since) * 6); }
  queue() { return this.players.filter((p) => p.state === 'waits').sort((a, b) => (b.name === this.first) - (a.name === this.first) || this.score(b) - this.score(a)); }
  tell(words) { const m = 520 + Math.floor(this.now); this.log = [[Math.floor(m / 60) % 12 + ':' + String(m % 60).padStart(2, '0'), words], ...this.log].slice(0, 4); }
  step(dt) {
    this.now += dt;
    for (const p of this.players) {
      if (p.state === 'runs' && this.now >= p.ends) { p.state = 'thinks'; p.idle = 1 + p.i * 0.4; this.tell(`${p.name} finished and gave ${p.job.gb} GB back.`); }
      if (p.state === 'thinks' && (p.idle -= dt) <= 0) { p.job = this.deal(p.jobs[p.turn++ % p.jobs.length]); p.job.bid = Math.min(p.job.bid, this.left(p)); p.state = 'waits'; p.since = this.now; p.bids = 0; }
    }
    const runs = this.players.filter((p) => p.state === 'runs'), room = () => TOTAL - YOURS - HOUSE - runs.reduce((n, p) => n + p.job.gb, 0), busy = (p) => p.job.tool && runs.some((o) => o !== p && o.job.tool === p.job.tool), wins = []; let ahead = null;
    for (const p of this.queue()) {
      if (this.now - p.since < 1.2 || busy(p)) continue;
      const { gb, min } = p.job, free = room();
      if (gb > free && !ahead) { let sum = free; for (const o of [...runs].sort((a, b) => a.ends - b.ends)) { sum += o.job.gb; if (sum >= gb) { ahead = { name: p.name, at: o.ends, spare: sum - gb }; break; } } }
      if (gb > free) continue;
      const early = ahead && this.now + min <= ahead.at; if (ahead && !early && gb > ahead.spare) continue; if (ahead && !early) ahead.spare -= gb;
      wins.push([p, this.score(p), ahead?.name]); p.state = 'runs'; p.ends = this.now + min; runs.push(p); if (this.first === p.name) this.first = '';
    }
    /* Prices come last, as in the app: the best bid still waiting for memory. Waiting for a shared tool doesn't count. */
    const next = Math.max(0, ...this.queue().filter((o) => !busy(o) && (this.now - o.since >= 1.2 || o.job.gb > room())).map((o) => o.job.bid));
    for (const [p, won, passed] of wins) {
      const price = Math.min(p.job.bid, next); if (price) p.paid.push([this.now, price]); this.pay(p, price);
      this.tell(passed ? `${p.name} went ahead of ${passed}, which loses no time.` : price ? `${p.name} won with ${won} points and paid ${price}.` : `${p.name} took ${p.job.gb} GB. Nobody else was waiting for memory, so it paid nothing.`);
    }
  }
  pay(p, price) {
    if (!this.at || calm.matches) return; const { tip, stack, house } = this.at(p), n = Math.ceil(p.job.bid / 10), lost = Math.ceil(price / 10);
    for (let i = 0; i < n; i++) this.flying.push({ from: [tip[0], tip[1] - i * 6], to: i < lost ? house : stack, age: -i * 0.07 });
    this.pluck(p.name, 0.5, 8);
  }
  words() {
    const line = this.queue(), n = line.length; text(this.head, COUNT[n] + ' bidding' + (n ? ' for a turn' : '')); text(this.button, calm.matches ? 'Next move' : this.stopped ? 'Play' : 'Pause');
    for (const p of this.players) { text(p.what, p.state === 'runs' ? p.job.what : p.state === 'waits' ? `Bids ${p.job.bid} for ${p.job.gb} GB` : 'Thinking'); text(p.points, this.first === p.name ? 'You put it first' : this.left(p) + ' points left'); set(p.seat, 'aria-pressed', this.first === p.name); }
    const fill = (list, rows) => { while (list.children.length < rows.length) list.append(el('li', {}, el('b'), el('span'))); rows.forEach(([a, b], i) => { text(list.children[i].firstChild, a); text(list.children[i].lastChild, b); }); [...list.children].forEach((li, i) => { li.hidden = i >= rows.length; }); };
    fill(this.next, line.slice(0, 3).map((p) => { const user = p.job.tool && this.players.find((o) => o !== p && o.state === 'runs' && o.job.tool === p.job.tool); return [`${p.name}, ${this.score(p)}`, user ? `Waits for ${p.job.tool}, which ${user.name} has` : `Wants ${p.job.gb} GB`]; })); fill(this.done, this.log);
  }
  /* Where everything is, for the room there is. */
  plan(W, H) {
    const wide = W >= 600, pad = wide ? 26 : 12, tall = wide ? 104 : 84, seat = wide ? Math.min(230, (W - pad * 2) / 3) : (W - pad * 2) / 3, high = wide ? 92 : 78, y = (H - tall) / 2, unit = (W - pad * 2) / TOTAL;
    const seats = this.players.map((p) => { const n = p.top ? 3 : 2, k = p.top ? p.i : p.i - 3, x = pad + (W - pad * 2) * (k + 0.5) / n - seat / 2; return { x, mid: x + (wide ? 100 : seat / 2), edge: p.top ? pad + high : H - pad - high }; });
    let x = pad + YOURS * unit; const blocks = this.players.map((p) => { const b = { x, w: p.wide * unit }; x += b.w; return b; });
    return { wide, pad, tall, seat, high, y, unit, seats, blocks, free: { x, w: W - pad - HOUSE * unit - x }, house: { x: W - pad - HOUSE * unit, w: HOUSE * unit } };
  }
  strings(W, H) {
    const o = this.plan(W, H), c = this.paint; this.o = o;
    this.at = (p) => { const s = o.seats[p.i]; return { tip: [s.mid, p.top ? o.y - 20 : o.y + o.tall + (o.wide ? 42 : 34)], stack: [s.x + 22, p.top ? o.pad + 70 : H - o.pad - 22], house: [o.house.x + o.house.w / 2, o.y + o.tall - 16] }; };
    return this.players.filter((p) => p.state !== 'thinks').map((p) => {
      const s = o.seats[p.i], b = o.blocks[p.i], runs = p.state === 'runs', end = p.top ? o.y - 5 : o.y + o.tall + 5, w = clamp(p.job.gb * (o.wide ? 0.9 : 0.6), 1.6, runs ? 16 : 6);
      return { id: p.name, x0: s.mid, y0: s.edge, x1: runs ? b.x + b.w / 2 : s.mid, y1: runs ? end : p.top ? o.y - 32 : o.y + o.tall + (o.wide ? 56 : 48), w, a: runs ? Math.min(3, 1 + p.job.gb * 0.15) : 0, color: runs ? c.strong : c.line, felt: !runs, felted: { at: 0.5, w: w + 14, h: 8, color: c.felt } };
    });
  }
  chip(x, y, gold) { const { pen, paint: c } = this; pen.fillStyle = gold ? c.hot : c.strong; pen.beginPath(); pen.roundRect(x - 13, y - 2.500, 26, 5, 2.500); pen.fill(); pen.fillStyle = 'rgba(20,21,22,.5)'; for (const k of [-8, -4, 5]) pen.fillRect(x + k, y - 2.500, k === -4 ? 8 : 3, 5); }
  draw(t, dt) {
    if (this.stopped && dt) return;
    if (dt) { this.step(dt); this.words(); }
    for (const p of this.players) { const want = p.state === 'runs' ? p.job.gb : 0; p.wide = dt ? mix(p.wide, want, 1 - Math.exp(-dt * 5)) : want; p.bids = dt ? Math.min(1, p.bids + dt * 2.2) : 1; }
    super.draw(t, dt); const { pen, paint: c, o, canvas } = this, H = canvas.clientHeight; if (!o || !canvas.clientWidth) return;
    this.players.forEach((p, i) => { const s = p.seat.style, q = o.seats[i]; s.left = q.x + 'px'; s.width = o.seat + 'px'; s.top = (p.top ? o.pad - 8 : H - o.pad - o.high + 8) + 'px'; });
    const block = (b, fill, edge, name, gb, ink = c.ink) => {
      if (b.w < 3) return; pen.fillStyle = fill; pen.beginPath(); pen.roundRect(b.x + 1.5, o.y, b.w - 3, o.tall, 6); pen.fill(); if (edge) { pen.strokeStyle = edge; pen.lineWidth = 1.5; pen.stroke(); }
      if (!name) return; pen.save(); pen.clip(); pen.textAlign = 'left'; pen.fillStyle = c.dim; pen.font = '13px ' + this.font; const fits = pen.measureText(name).width + 14 < b.w; if (fits) pen.fillText(name, b.x + 9, o.y + 21); if (b.w > 38) { pen.fillStyle = ink; pen.font = '600 13px ' + this.font; pen.fillText(gb, b.x + 9, o.y + (fits ? 39 : 21)); } pen.restore();
    };
    block({ x: o.pad, w: YOURS * o.unit }, c.card, '', o.wide ? 'You and your apps' : 'You', YOURS + ' GB');
    this.players.forEach((p, i) => block(o.blocks[i], 'rgba(147,181,163,.34)', '', p.name, p.job.gb + ' GB'));
    block(o.free, 'rgba(147,181,163,.13)', c.felt); block(o.house, c.deep, c.edge, 'House', '6.4');
    const free = Math.max(0, Math.round((o.free.w) / o.unit)); if (o.free.w > 64) { const big = clamp(o.free.w * 0.24, 20, 50), x = o.free.x + o.free.w / 2; pen.textAlign = 'center'; pen.fillStyle = c.ink; pen.font = `300 ${big}px ${this.font}`; pen.fillText(free + ' GB', x, o.y + o.tall / 2 + big * 0.2); pen.font = '13px ' + this.font; if (o.free.w > 90) pen.fillText('up for bids', x, o.y + o.tall - 13); }
    for (const p of this.players) {
      const { tip, stack } = this.at(p); if (o.wide) for (let i = 0, n = Math.ceil(this.left(p) / 10); i < n; i++) this.chip(stack[0], stack[1] - i * 6, false);
      if (p.state !== 'waits') continue; const k = 1 - (1 - p.bids) ** 3;
      for (let i = 0; i < Math.ceil(p.job.bid / 10); i++) this.chip(mix(stack[0], tip[0], k), mix(stack[1], tip[1], k) - i * 6, true);
      if (k < 0.9) continue; const extra = this.score(p) - p.job.bid; pen.textAlign = 'left'; pen.fillStyle = c.ink; pen.font = '600 17px ' + this.font; pen.fillText(this.score(p), tip[0] + 20, tip[1] - 1); if (o.wide && extra) { pen.fillStyle = c.dim; pen.font = '12px ' + this.font; pen.fillText(`${p.job.bid} + ${extra} for waiting`, tip[0] + 20 + (this.score(p) > 99 ? 36 : 26), tip[1] - 1); }
    }
    this.flying = this.flying.filter((f) => (f.age += dt * 1.5) < 1); for (const f of this.flying) { const k = clamp(f.age, 0, 1), e = k * k * (3 - 2 * k); this.chip(mix(f.from[0], f.to[0], e), mix(f.from[1], f.to[1], e) - Math.sin(k * Math.PI) * 26, true); }
  }
}
new Table(find('#table'), document.body);

/* ---------- The console ---------- */
{
  const root = find('#console'), paint = paints(root), SPAN = { Hour: 60, Day: 1440, '3 days': 4320, Week: 10080 }, MIC = { Hour: [[0.862, 0.034], [0.915, 0.009], [0.985, 0.015]], Day: [[0.09, 0.006], [0.3, 0.012], [0.44, 0.004], [0.975, 0.004], [0.99, 0.01]], '3 days': [[0.1, 0.004], [0.42, 0.006], [0.7, 0.003], [0.8, 0.004], [0.99, 0.01]], Week: [[0.16, 0.004], [0.31, 0.006], [0.45, 0.004], [0.73, 0.004], [0.99, 0.01]] };
  const CAM = { Hour: [], Day: [[0.3, 0.012]], '3 days': [[0.42, 0.006], [0.77, 0.004]], Week: [[0.16, 0.004], [0.45, 0.004], [0.9, 0.004]] }, SCR = { Hour: [[0.975, 0.025]], Day: [[0.2, 0.004], [0.44, 0.008], [0.99, 0.01]], '3 days': [[0.24, 0.004], [0.73, 0.004], [0.99, 0.01]], Week: [[0.32, 0.005], [0.6, 0.004], [0.885, 0.004], [0.99, 0.01]] };
  const TICKS = { Hour: [[0.248, '7:55 AM'], [0.498, '8:10 AM'], [0.748, '8:25 AM']], Day: [[0.138, '12 PM'], [0.305, '4 PM'], [0.471, '8 PM'], [0.638, '12 AM'], [0.805, '4 AM']], '3 days': [[0.212, 'Fri'], [0.546, 'Sat'], [0.879, 'Sun']], Week: [[0.091, 'Mon'], [0.234, 'Tue'], [0.377, 'Wed'], [0.52, 'Thu'], [0.663, 'Fri'], [0.806, 'Sat'], [0.948, 'Sun']] };
  const st = { view: 'Now', per: 'Day', at: 271, peek: null, paused: new Set(), hot: '', follow: '', play: 0, ask: false, agent: '', first: '', small: new Set(), held: new Set(), report: 0, raw: false, login: true, updates: true, biggest: true, may: 'Yes, tell me', moves: 'Always' };

  /* The record: 251 readings a period, made up the same way every time. The last one is now. */
  const record = Object.fromEntries(Object.keys(SPAN).map((per) => {
    let s = { Hour: 11, Day: 5, '3 days': 23, Week: 41 }[per]; const rnd = () => (s = s * 16807 % 2147483647) % 1000 / 1000; for (let i = 0; i < 9; i++) rnd();
    const c = [], g = [], m = [], bumps = (x, l) => l.reduce((n, [at, w, h]) => n + h * Math.exp(-(((x - at) / w) ** 2)), 0);
    for (let i = 0; i <= 250; i++) {
      const x = i / 250, late = x > 0.58;
      if (per === 'Hour') {
        c.push(38 + 14 * rnd() + (late ? 12 : 0) + bumps(x, [[0.12, 0.012, 46], [0.21, 0.05, 32], [0.255, 0.01, 22], [0.41, 0.004, 26], [0.6, 0.012, 34], [0.635, 0.004, 40], [0.74, 0.015, 16], [0.88, 0.02, 12], [0.98, 0.006, 34]]));
        g.push(late ? 52 + 12 * rnd() - bumps(x, [[0.63, 0.006, 26], [0.937, 0.005, 38]]) : 5 + 9 * rnd() * rnd() + Math.max(0, 66 - x * 900) + bumps(x, [[0.09, 0.006, 40], [0.185, 0.01, 24], [0.3, 0.02, 22], [0.328, 0.004, 62], [0.468, 0.006, 32]])); m.push(21 + clamp((x - 0.58) * 70, 0, 7));
      } else {
        const h = (8.67 + x * SPAN[per] / 60) % 24, up = h > 8 && h < 23 ? 1 : 0.12;
        c.push(up * (28 + 40 * rnd() * rnd() + 22 * Math.sin(h * 1.7) ** 2) + 5 * rnd() + (rnd() > 0.97 ? 40 * up : 0)); g.push(up * (8 + 50 * Math.sin(h * 0.9) ** 4 + 14 * rnd()) + 2); m.push(8.4 + up * (6 + 5 * Math.sin(h * 0.6) ** 2));
      }
    }
    c[250] = NOW.c; g[250] = NOW.g; m[250] = NOW.m; return [per, { c: c.map((v) => clamp(v, 0, 100)), g: g.map((v) => clamp(v, 0, 96)), m }];
  }));
  const read = (at) => { const r = record[st.per], i = Math.round(at / 4); return { c: Math.round(r.c[i]), g: Math.round(r.g[i]), m: r.m[i] }; };
  const past = () => st.at < 1000;
  function clock(at, long) {
    const min = Math.round(520 - (1 - at / 1000) * SPAN[st.per]), days = Math.floor(min / 1440), t = min - days * 1440, h = Math.floor(t / 60), day = (long ? ['Sunday', 'Saturday', 'Friday', 'Thursday', 'Wednesday', 'Tuesday', 'Monday', 'Sunday'] : ['Sun', 'Sat', 'Fri', 'Thu', 'Wed', 'Tue', 'Mon', 'Sun'])[-days];
    return (days < 0 || long ? day + ' ' : '') + ((h + 11) % 12 + 1) + ':' + String(t % 60).padStart(2, '0') + (h < 12 ? ' AM' : ' PM');
  }
  /* What was running then. Shares change, but they always add up to the memory in use. */
  let then = null, thenKey = '';
  function running() {
    if (thenKey === st.per + st.at) return then; thenKey = st.per + st.at;
    const x = st.at / 1000, r = read(st.at), up = (at, w) => clamp((x - at) / w, 0, 1), inUse = r.m / 100 * TOTAL;
    let l = APPS.map((a) => {
      let gb = a.gb; if (past()) gb *= st.per !== 'Hour' ? 0.55 + 0.5 * Math.sin(x * 14 + seedOf(a.name) * 20) ** 2 : { Xcode: up(0.575, 0.05), Spotlight: 0.25 + 0.75 * up(0.6, 0.06), Preview: 0.1 + 0.9 * up(0.78, 0.04), Music: 0.27 + 0.73 * up(0.8, 0.03), 'Microsoft Edge': 1 + 1.4 * (1 - up(0.24, 0.06)) }[a.name] ?? 1;
      return { ...a, gb, load: past() ? Math.max(a.c, a.g * 0.5) * (0.4 + r.c / 80) : a.load };
    });
    if (past()) { const sum = l.reduce((n, a) => n + a.gb, 0); for (const a of l) a.gb *= inUse / sum; }
    l = l.filter((a) => a.gb > 0.03).sort((a, b) => b.gb - a.gb);
    const rest = l.splice(10); if (rest.length) l.push({ name: rest.length === 1 ? 'One smaller app' : rest.length + ' smaller apps', gb: rest.reduce((n, a) => n + a.gb, 0), load: 1, c: 1, g: 0, can: false });
    let sum = 0, at = 0; l.forEach((a, i) => { sum += a.gb; a.at = at; at = Math.max(at + 1, Math.round(sum * 4)); a.n = at - a.at; a.end = 380 - i * 29; });
    return (then = { list: l, used: at, free: Math.round(TOTAL - at / 4) });
  }

  const con = el('div.con'), head = el('p.title'), unit = () => parseFloat(getComputedStyle(con).fontSize) / 13;
  const back = el('button.soft.back', { onclick: () => { stop(); st.at = 1000; render(); slider.focus({ preventScroll: true }); } }, 'Back to now'), note = el('p.note', { hidden: true }, ASK);
  const ask = el('button.soft.outlined', { onclick: () => { st.ask = !st.ask; render(); if (st.ask) say(ASK); } }, 'Ask', el('span.wide', {}, ' Claude Code'));
  const show = (v) => { stop(); hush(); st.view = v; render(); };
  const tabs = ['Now', 'Computer', 'Agents', 'Bids', 'History', 'Settings'].map((v) => el('button.soft', { onclick: () => show(v) }, v)), group = (name, cls, ...k) => el('div.' + cls, { role: 'group', 'aria-label': name }, ...k);

  /* Now */
  const harp = el('canvas', { 'aria-hidden': 'true' }), labels = el('div'), pads = el('div', { 'aria-hidden': 'true' }), free = el('b'), tip = el('div.tip', { hidden: true, 'aria-hidden': 'true' }), box = el('div.harp', {}, harp, pads, labels, tip);
  const watchers = [['mic', 'Nobody', 'listening'], ['scr', 'Claude', 'last at 8:39 AM'], ['cam', 'Not used', 'today'], ['key', 'Dictation', 'permission only']].map(([k, who, when]) => { const icon = drawing('0 0 16 16', 'glyph', SENSES[k][1]); return el('div.sense', {}, el('span.tile', {}, icon, el('span.unseen', {}, SENSES[k][0] + ': ')), el('span', {}, el('b', {}, who), el('span', {}, when))); });
  const periods = Object.keys(SPAN).map((p) => el('button.soft.period', { onclick: () => { stop(); st.per = p; st.at = 1000; st.peek = null; render(); } }, p)), playWord = document.createTextNode('Replay'), playIcon = drawing('0 0 10 10', 'solid', PLAY), replay = el('button.soft.replay', { onclick: () => st.play ? (stop(), render()) : play() }, playIcon, playWord);
  const when = el('b'), cpu = el('span'), gpu = el('span'), mem = el('span'), chart = el('canvas', { 'aria-hidden': 'true' });
  const slider = el('input', { type: 'range', min: 0, max: 1000, step: 4, 'aria-label': 'Moment to look at', oninput: () => { stop(); st.at = +slider.value; st.peek = null; render(); } });
  const crash = el('button.crash', { 'aria-label': 'Apps crashed 3 times, Saturday 3:12 PM. Open History.', title: '3 app crashes, Sat 3:12 PM', onclick: () => { show('History'); tabs[4].focus({ preventScroll: true }); } }, drawing('0 0 18 12', '', 'M1 4h4c2 0 2.400 5 4 5s2-5 4-5h4'));
  const names = el('div.names', { 'aria-hidden': 'true' }, [['CPU', 30], ['GPU', 94], ['Memory', 142], ['Mic', 168], ['Camera', 182], ['Screen', 196]].map(([n, y]) => { const s = el('span', {}, n); s.style.top = y / 12.5 + 'em'; return s; }));
  const now = el('div', {}, el('div.now', {}, el('div.free', {}, free, el('p', {}, 'free of 64 GB. Each line is a quarter of a gigabyte.')), box, el('div.watchers', {}, watchers)), el('div.time', {}, el('div.controls', {}, periods, replay, el('div.reading', {}, when, cpu, gpu, mem)), el('div.tracks', {}, names, chart, slider, crash)));
  const made = new Map();
  function makeLabel(a) {
    const amount = el('span.amount'), name = el('button.soft', { onclick: () => { st.follow = st.follow === a.name ? '' : a.name; st.hot = ''; render(); } }, a.name), p = { li: el('div.lab', {}, name, amount), name, amount, pad: el('div.pad') };
    if (a.can) { p.pause = el('button.soft.pause', { onclick: () => { const held = st.paused.has(a.name); held ? st.paused.delete(a.name) : st.paused.add(a.name); if (held) { const b = running().list.find((x) => x.name === a.name); for (let i = b.at; i < b.at + b.n; i++) strings.pluck('s' + i, 0.85, 5); } say(a.name + (held ? ' is running again.' : ' is paused.')); render(); } }, drawing('0 0 10 10', 'solid', PAUSE)); p.li.append(p.pause); }
    made.set(a.name, p); return p;
  }
  const hush = () => { st.hot = st.follow = ''; };
  const place = (W) => { const u = unit(), edge = W < 640 ? 15 : 26 * u; return { u, edge, step: (W - edge * 2) / 256 }; };
  const strings = new Stage(harp, (W) => {
    const { list, used } = running(), { u, edge, step } = place(W), lit = st.hot || st.follow, out = [], thin = Math.min(1, step / 3.4); let k = 0;
    for (let i = 0; i < 256; i++) {
      while (k < list.length && i >= list[k].at + list[k].n) k++;
      const a = i < used ? list[k] : null, r = (i - used) / (256 - used), x = edge + i * step, held = a && st.paused.has(a.name) && !past();
      out.push({ id: 's' + i, x0: x, x1: x, y0: 0, y1: u * (a ? a.end : 58 + 84 * Math.max(0, r) ** 1.8 + 12 * Math.sin(r * 6.283 + 1)), w: (a ? 1.35 : 0.8) * u * thin, a: a && !held && st.moves === 'Always' ? Math.min(2.8, swing(a.load) * 0.75) * thin : 0, seed: a ? seedOf(a.name) : 0.5, phase: a ? (i - a.at) * 0.16 : 0, color: !a || held ? paint.line : lit === a.name ? paint.ink : paint.strong, alpha: !a ? 0.42 : lit && lit !== a.name ? 0.4 : 1, plain: true });
    }
    return out;
  }, { segments: 20, reach: 5, touch: true });
  const under = (e) => { const b = harp.getBoundingClientRect(), { u, edge, step } = place(b.width), i = Math.floor((e.clientX - b.left - edge) / step + 0.5), y = (e.clientY - b.top) / u; return running().list.find((a) => i >= a.at && i < a.at + a.n && y < a.end + 6)?.name || ''; };
  harp.addEventListener('pointermove', (e) => { if (e.pointerType !== 'mouse') return; const id = under(e); if (id !== st.hot) { st.hot = id; render(); } });
  harp.addEventListener('pointerleave', () => { if (st.hot) { st.hot = ''; render(); } });
  harp.addEventListener('click', (e) => { const id = under(e); st.follow = id === st.follow ? '' : id; render(); });

  function paintRecord() {
    const W = chart.clientWidth, H = chart.clientHeight; if (!W) return; const sharp = clamp(devicePixelRatio || 1, 1, 3), u = H / 234, w = W / u, pen = chart.getContext('2d'), r = record[st.per];
    chart.width = Math.round(W * sharp); chart.height = Math.round(H * sharp); pen.scale(sharp * u, sharp * u); pen.lineJoin = 'round'; pen.font = '11.5px ' + getComputedStyle(con).fontFamily;
    for (const [x, n] of TICKS[st.per]) { pen.fillStyle = paint.edge; pen.fillRect(x * w, 6, 1, 206); pen.fillStyle = paint.dim; pen.fillText(n, x * w + (w < 400 ? 2 : 6), 229); }
    for (const [k, y, h, wide] of [['c', 8, 54, 1.3], ['g', 72, 54, 1.3], ['m', 136, 24, 2.2]]) { pen.beginPath(); r[k].forEach((v, i) => pen.lineTo(i / 250 * w, y + h - v / 100 * h)); pen.lineWidth = wide; pen.strokeStyle = paint.strong; pen.stroke(); pen.lineTo(w, y + h); pen.lineTo(0, y + h); pen.fillStyle = paint.wash; pen.fill(); }
    pen.strokeStyle = paint.hot; pen.lineWidth = 2.2; for (const [k, y] of [['c', 8], ['g', 72]]) for (let i = 1; i <= 250; i++) if (Math.max(r[k][i], r[k][i - 1]) >= 90) { pen.beginPath(); pen.moveTo((i - 1) / 250 * w, y + 54 - r[k][i - 1] * 0.54); pen.lineTo(i / 250 * w, y + 54 - r[k][i] * 0.54); pen.stroke(); }
    pen.fillStyle = paint.felt; for (const [marks, y] of [[MIC, 170], [CAM, 184], [SCR, 198]]) for (const [x, wide] of marks[st.per]) { pen.beginPath(); pen.roundRect(Math.min(x * w, w - 7), y, Math.max(7, wide * w), 7, 3.5); pen.fill(); }
    pen.fillStyle = paint.ink; const x = st.at / 1000 * w; pen.fillRect(clamp(x - 0.75, 0, w - 1.5), 2, 1.5, 210); pen.beginPath(); pen.roundRect(clamp(x - 4, 0, w - 8), 90, 8, 20, 3); pen.fill();
  }
  new ResizeObserver(() => { if (st.view === 'Now') render(); }).observe(con);
  slider.addEventListener('pointermove', (e) => { if (e.pointerType !== 'mouse' || st.play) return; const b = slider.getBoundingClientRect(), at = clamp(Math.round((e.clientX - b.left) / b.width * 250) * 4, 0, 1000); if (at !== st.peek) { st.peek = at; reading(); } });
  slider.addEventListener('pointerleave', () => { st.peek = null; reading(); });
  function reading() { const at = st.peek ?? st.at, v = read(at); text(when, at >= 1000 ? 'Now' : clock(at)); text(cpu, `CPU ${v.c}%`); text(gpu, `GPU ${v.g}%`); text(mem, `Memory ${Math.round(v.m)}%`); }
  /* Ten seconds for any period. With less movement it goes in ten steps instead. */
  const stop = () => { cancelAnimationFrame(st.play); clearInterval(st.steps); st.play = st.steps = 0; };
  function play() {
    stop(); const from = past() && st.at < 990 ? st.at : 0; let start = 0, drawn = 0; st.at = from; st.peek = null; st.play = -1;
    if (calm.matches) { st.steps = setInterval(() => { st.at = Math.min(1000, st.at + 100); if (st.at >= 1000) stop(); render(); }, 1000); render(); return; }
    const go = (t) => { start ||= t; if (!strings.visible && drawn) { stop(); render(); return; } const at = Math.min(1000, from + (t - start) / 10); st.play = at < 1000 ? requestAnimationFrame(go) : 0; if (t - drawn > 48 || at >= 1000) { drawn = t; st.at = Math.round(at / 4) * 4; render(); } };
    st.play = requestAnimationFrame(go); render();
  }

  /* Agents. The rules the app uses, small enough to show what happens when you step in. */
  const AGENTS = [['Claude Code', 'Building an app', 10, 8, 12, false, ''], ['Codex', 'Running tests in the simulator', 5, 4, 8, false, 'the simulator'], ['Aider', 'Indexing a repository', 3, 14, 3, false, ''], ['Gemini', 'Training a small model', 26, 20, 30, true, ''], ['Copilot', 'Checking screens in the simulator', 2, 6, 10, true, 'the simulator']];
  function plan() {
    const all = AGENTS.map(([name, what, gb, min, bid, waits, needs]) => ({ name, what, gb: st.small.has(name) ? Math.ceil(gb / 2) : gb, min, bid, waits, needs, held: st.held.has(name), at: 0 })), cap = 39, on = all.filter((a) => !a.waits && !a.held);
    const during = (m) => on.filter((o) => o.at <= m && m < o.at + o.min), fits = (a, t) => { for (let m = t; m < t + a.min; m++) { const d = during(m); if (d.reduce((n, o) => n + o.gb, a.gb) > cap || (a.needs && d.some((o) => o.needs === a.needs))) return false; } return true; };
    const room = cap - on.reduce((n, a) => n + a.gb, 0);
    for (const a of all.filter((x) => x.waits && !x.held).sort((x, y) => (st.first === y.name) - (st.first === x.name) || y.bid - x.bid)) { while (a.at < 60 && !fits(a, a.at)) a.at++; a.after = on.filter((o) => o.at + o.min === a.at).sort((x, y) => y.gb - x.gb)[0]?.name; on.push(a); }
    return { all, room };
  }
  const minutes = (n) => `about ${n} minute${n === 1 ? '' : 's'}`;
  let lanes = [];
  const agents = el('div.view'), room = el('h3'), why = el('div.why', { 'aria-live': 'polite' });
  const agentRows = AGENTS.map(([name], i) => {
    const what = el('span'), gb = el('span'), bid = el('span'), canvas = el('canvas', { 'aria-hidden': 'true' });
    lanes.push(new Stage(canvas, (W, H) => { const a = plan().all[i], still = a.held || a.at > 0, w = Math.max(1.4, a.gb * 0.85), x = W / 30, from = a.held ? 0 : a.at * x; return [{ id: name, x0: from + w / 2 + (still ? 4 : 0), x1: Math.min(W - 2, from + a.min * x) - w / 2, y0: H / 2, y1: H / 2, w, a: still ? 0 : Math.min(3, 1 + a.gb * 0.18), color: still ? paint.line : paint.strong, felt: still, felted: { at: 0.001, w: 9, h: w + 12, color: paint.felt } }]; }, { segments: 60 }));
    const row = el('button.soft.agent', { onclick: () => { st.agent = st.agent === name ? '' : name; render(); } }, el('span', {}, el('b', {}, name), what), gb, el('span.lane', {}, canvas), bid); return { row, what, gb, bid };
  });
  const capacity = el('span');
  const health = el('div.health', {}, el('h3', {}, 'Two agents need you'),
    el('p', {}, 'Sample data · ' + aiMemory + ' in detected apps · ', capacity),
    el('section.overview', {}, detected(), el('div.limits', {}, contextMeter(), shortLimit(), meter('Claude · Weekly limit', 38, 'Resets in 3 days'), meter('Codex · Weekly limit', 22, 'Resets in 4 days'))),
    el('h3', {}, 'Sessions and models'),
    ...[
      ['theguard · Claude Code', 'Needs approval', 'Waiting 5 minutes for permission to run a command'],
      ['site · Codex', 'Possible stall', 'Command still open · no progress reported for 12 minutes'],
      ['notes · Amplifier', 'Working', 'Last progress 20 seconds ago · 24% of its context used'],
      ['Ollama', 'Model in memory', '8 GB resident · activity unknown'],
    ].map(([name, status, detail]) => el('div', {}, el('b', {}, name), el('span', {}, status), el('span', {}, detail))));
  const turns = el('div'), felt = el('div.table'), bids = el('div.view');
  function switchBids(table) { felt.hidden = !table; turns.hidden = table; set(whichTable, 'aria-pressed', table); set(whichTime, 'aria-pressed', !table); if (!table) lanes.forEach((l) => l.settle()); }
  const whichTable = el('button.soft', { onclick: () => switchBids(true) }, 'Table'), whichTime = el('button.soft', { onclick: () => switchBids(false) }, 'Timeline');
  bids.append(el('div.agent-pages', {}, whichTable, whichTime), felt, turns); agents.append(health); health.hidden = false; new Table(felt, root); switchBids(true);
  /* Computer: what the machine does to the agents on it. */
  const facts = (name, rows) => el('div.facts', {}, el('h4', {}, name), rows.map(([k, v, more]) => el('div' + (more ? '.warns' : ''), {}, el('b', {}, k), el('span', {}, v), more && el('p', {}, more))));
  const computer = el('div.view', {}, el('h3', {}, 'Three things can slow your agents'), el('p', {}, 'It stays on this computer, and is forgotten when TheGuard closes.'), el('div.columns', {},
    facts('Checks', [['Power', 'On battery', 'Many computers run builds and local models slower to save power.'], ['Free disk space', '37 GB of 994 GB', 'Builds, downloads and swap fail when it runs out, often with an unclear error.'], ['Last restart', '17 days ago', 'Some programs slowly take memory and never give it back. Restarting clears that, when it suits you.'], ['Virtual machine', 'No sign of one'], ['AI provider addresses', 'As usual'], ['Clock', 'Right']]),
    el('div', {}, facts('AI tools', [['Claude Code', 'Connected'], ['Codex', 'Connected'], ['Gemini CLI', 'Connected'], ['Copilot CLI', 'Not connected']]),
      facts('Containers', [['db · site', '640 MB'], ['worker · site', '489 MB', 'It is close to its own limit of 512 MB, and programs in it can be stopped there.'], ['cache · notes', '44 MB']]))));
  turns.append(room, el('p', {}, '6.4 GB is always kept free. No bid can touch it.'), ...agentRows.map((r) => r.row), why);
  const flip = (s, n) => { s.has(n) ? s.delete(n) : s.add(n); render(); };
  const actions = [[() => st.first === st.agent ? 'Stop putting it first' : 'Put it first', () => { st.first = st.first === st.agent ? '' : st.agent; render(); }], [() => st.small.has(st.agent) ? 'Give it its full share' : 'Ask it to use less', () => flip(st.small, st.agent)], [() => st.held.has(st.agent) ? 'Let it go' : 'Hold it', () => flip(st.held, st.agent)]].map(([word, go]) => ({ word, b: el('button.soft.outlined', { onclick: go }) }));
  const history = [['8:38 AM', 'Codex went ahead of Gemini. It finishes first, so Gemini loses no time.'], ['8:36 AM', 'Claude Code won with 12 points and paid 8.'], ['8:31 AM', 'Memory ran short. Aider went from 6 GB to 3 GB when asked.'], ['8:22 AM', 'Codex paused Music for its tests, and let it go four minutes later. You were told both times.']].map(([t, s]) => el('div', {}, el('span', {}, t), el('span', {}, s)));
  const reason = el('p'), chosen = el('p'), stepIn = el('div.actions', {}, actions.map((a) => a.b)); why.append(...history, chosen, reason, stepIn);
  function renderAgents() {
    const { all, room: left } = plan(); text(capacity, left + " GB available for new work"); text(room, `Room for ${left} GB more`);
    all.forEach((a, i) => { const r = agentRows[i]; text(r.what, a.held ? 'Held by you' : a.at ? `Starts in ${minutes(a.at)}${a.after ? ', after ' + a.after : ''}` : a.what); text(r.gb, a.gb + ' GB'); text(r.bid, st.first === a.name ? 'First' : a.bid + ' points'); set(r.row, 'aria-pressed', st.agent === a.name); });
    const a = all.find((x) => x.name === st.agent); history.forEach((h) => { h.hidden = !!a; }); chosen.hidden = reason.hidden = stepIn.hidden = !a; if (!a) return;
    const rival = a.needs && all.find((o) => o !== a && o.needs === a.needs && !o.at && !o.held); text(chosen, `${a.name}: ${a.what[0].toLowerCase()}${a.what.slice(1)}.`);
    text(reason, a.held ? 'You are holding it. It stays still until you let it go.' : a.at ? `${rival ? `It needs ${a.needs}, which ${rival.name} is using.` : `It needs ${a.gb} GB, and ${left} GB is free now.`} It starts in ${minutes(a.at)}${a.after ? `, when ${a.after} finishes` : ''}.` : a.waits ? 'There is room, so it can go now.' : `It has ${minutes(a.min)} left.`);
    for (const x of actions) text(x.b, x.word());
  }

  /* History. The week is a line, and an app's crash is a dip in it. It breaks only when the whole computer goes down. */
  const REPORTS = [['Preview crashed', 'Sat 3:12 PM, twice', 'Preview crashed twice', 'Only Preview was affected, not your Mac. An update for it may help.', '{"app_name":"Preview","bug_type":"309","name":"Preview"}\n[The rest of the report macOS wrote]'], ['Notes crashed', 'Sat 3:12 PM', 'Notes crashed', 'Only Notes was affected, not your Mac. An update for it may help.', '{"app_name":"Notes","bug_type":"309","name":"Notes"}\n[The rest of the report macOS wrote]'], ['11 routine notes', 'All week', 'Nothing went wrong', 'macOS makes these notes about busy programs. You can ignore them.', '[The notes, newest first]']];
  const week = el('canvas', { 'aria-hidden': 'true' }), reportTitle = el('h4'), reportBody = el('p'), raw = el('pre', { hidden: true }), rawButton = el('button.soft.outlined', { onclick: () => { st.raw = !st.raw; render(); } });
  const reportButtons = REPORTS.map(([n, t], i) => el('button.soft.report', { onclick: () => { st.report = i; render(); } }, el('b', {}, n), el('span', {}, t)));
  const reports = el('div.view', {}, el('h3', {}, 'What your agents did'), el('div.health.story', {}, ...[
    ['theguard', '9 turns finished', 'Waited 14 minutes for you. Its memory grew by 3.1 GB before the slowdown at 2:40 AM, more than any other session.'],
    ['site', '4 turns finished', 'Two commands failed and were run again.'],
  ].map(([name, did, more]) => el('div', {}, el('b', {}, name), el('span', {}, did), el('span', {}, more)))),
    el('h3', {}, 'Crash reports'), el('p', {}, 'Your Mac hasn’t crashed this week. Apps crashed 3 times.'), el('div.week', {}, week), el('div.days', { 'aria-hidden': 'true' }, ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Today'].map((d) => el('span' + (d === 'Sat' ? '.crashed' : ''), {}, d, d === 'Sat' && el('small', {}, '3 app crashes')))), el('div.reports', {}, el('div', {}, reportButtons), el('div', { 'aria-live': 'polite' }, reportTitle, reportBody, el('div.actions', {}, rawButton), raw)));
  function paintWeek() {
    const W = week.clientWidth, H = week.clientHeight; if (!W) return; const sharp = clamp(devicePixelRatio || 1, 1, 3), pen = week.getContext('2d'), at = W * 11 / 14, y = H * 0.55;
    week.width = W * sharp; week.height = H * sharp; pen.scale(sharp, sharp); pen.strokeStyle = paint.strong; pen.lineWidth = 2.4; pen.lineCap = pen.lineJoin = 'round';
    pen.beginPath(); pen.moveTo(0, y); for (let i = -20; i <= 20; i++) pen.lineTo(at + i, y + 11 * Math.cos(i / 20 * Math.PI / 2) ** 2); pen.lineTo(W, y); pen.stroke();
  }
  new ResizeObserver(paintWeek).observe(week);
  function renderReports() { const r = REPORTS[st.report]; reportButtons.forEach((b, i) => set(b, 'aria-pressed', i === st.report)); text(reportTitle, r[2]); text(reportBody, r[3]); text(raw, r[4]); raw.hidden = !st.raw; text(rawButton, st.raw ? 'Hide technical details' : 'Technical details'); set(rawButton, 'aria-expanded', st.raw); }

  /* Settings */
  const updates = [], option = (name, words, control) => el('div.option', {}, el('div', {}, el('b', {}, name), words && el('p', {}, words)), control);
  const onOff = (k, name, words) => { const b = el('button.switch', { role: 'switch', 'aria-label': name, onclick: () => { st[k] = !st[k]; render(); } }); updates.push(() => set(b, 'aria-checked', st[k])); return option(name, words, b); };
  const pick = (k, name, words, list) => { const all = list.map((v) => el('button', { onclick: () => { st[k] = v; render(); } }, v)); updates.push(() => all.forEach((b, i) => set(b, 'aria-pressed', st[k] === list[i]))); return option(name, words, group(name, 'choices', all)); };
  const settings = el('div.view', {}, el('h3', {}, 'Settings'), onOff('login', 'Open at login'), onOff('biggest', 'Pause the biggest app', 'When memory is almost gone. Its windows stay as they were, but calls and downloads may drop.'), pick('may', 'Agents can pause your apps', 'You’re told each time, and one click undoes it. They never quit anything.', ['Never', 'Ask me', 'Yes, tell me']), pick('moves', 'Lines move', 'Try it here, then go back to Now.', ['Always', 'When touched']), onOff('updates', 'Look for new versions', 'Checks GitHub at most once every 24 hours. You choose when to install.'));

  function render() {
    text(head, st.view === 'Now' && past() ? clock(st.at) : title(st.paused.size)); back.hidden = st.view !== 'Now' || !past(); note.hidden = !st.ask; set(ask, 'aria-expanded', st.ask);
    tabs.forEach((b) => set(b, 'aria-pressed', b.textContent === st.view)); now.hidden = st.view !== 'Now'; agents.hidden = st.view !== 'Agents'; computer.hidden = st.view !== 'Computer'; bids.hidden = st.view !== 'Bids'; reports.hidden = st.view !== 'History'; settings.hidden = st.view !== 'Settings';
    renderAgents(); if (st.view === 'Bids') { lanes.forEach((l) => l.settle()); } if (st.view === 'History') renderReports(); if (st.view === 'Settings') updates.forEach((f) => f()); if (st.view !== 'Now') return;
    const { list, free: left } = running(), W = box.clientWidth, { u, edge, step } = place(W), lit = st.hot || st.follow, focus = document.activeElement, kept = new Set(); text(free, left + ' GB');
    /* Biggest first for the keyboard and screen readers, though it hangs lowest. */
    list.forEach((a, i) => {
      const p = made.get(a.name) || makeLabel(a), held = st.paused.has(a.name) && !past(); kept.add(p.li); if (labels.children[i] !== p.li) labels.insertBefore(p.li, labels.children[i] || null);
      p.li.style.left = edge + (a.at + a.n) * step + 6 * u + 'px'; p.li.style.top = (a.end - 19) * u + 'px'; text(p.amount, held ? 'Paused' : size(a.gb)); set(p.name, 'aria-pressed', st.follow === a.name);
      if (p.pause) { const w = (held ? 'Resume ' : 'Pause ') + a.name; p.pause.hidden = past(); set(p.pause, 'aria-label', w); set(p.pause, 'title', w); set(p.pause.querySelector('path'), 'd', held ? PLAY : PAUSE); }
      if (!p.pad.isConnected) pads.append(p.pad); p.pad.style.left = edge + a.at * step - 4 + 'px'; p.pad.style.width = Math.max(10, a.n * step + 5) + 'px'; p.pad.style.top = (a.end - 18) * u + 'px'; p.pad.classList.toggle('on', held);
    });
    for (const [name, p] of made) if (!kept.has(p.li)) { p.li.remove(); p.pad.remove(); made.delete(name); }
    if (focus && focus !== document.activeElement && labels.contains(focus)) focus.focus({ preventScroll: true });
    [[MIC, 'ChatGPT', 'listening', 'Nobody', 'listening'], [SCR, 'Claude', 'sharing', 'Claude', 'last at 8:39 AM'], [CAM, 'FaceTime', 'on camera', 'Not used', 'today']].forEach(([marks, who, doing, other, then], i) => {
      const on = past() ? marks[st.per].some(([x, w]) => st.at / 1000 >= x - 0.002 && st.at / 1000 <= x + w) : i < 2; watchers[i].classList.toggle('on', on);
      text(watchers[i].querySelector('b'), on ? who : past() ? 'Nobody' : other); text(watchers[i].lastChild.lastChild, on ? doing + (past() ? '' : ' now') : past() ? ['listening', 'sharing', 'on camera'][i] : then);
    });
    periods.forEach((b) => set(b, 'aria-pressed', b.textContent === st.per)); playWord.data = st.play ? 'Stop' : 'Replay'; set(playIcon.firstChild, 'd', st.play ? STOP : PLAY); slider.value = st.at; set(slider, 'aria-valuetext', (past() ? clock(st.at, true) : 'Now') + `, ${left} GB free`);
    crash.hidden = st.per === 'Hour'; crash.style.left = { Day: 27.2, '3 days': 75.7, Week: 89.6 }[st.per] + '%'; reading(); paintRecord();
    const a = list.find((x) => x.name === lit); tip.hidden = !a;
    if (a) { tip.replaceChildren(el('p', {}, el('b', {}, a.name)), el('p', {}, `${a.n} line${a.n === 1 ? ' holds' : 's hold'} ${size(a.gb)} of memory`), el('p', {}, st.paused.has(a.name) && !past() ? 'Still, because it is paused' : a.load < 0.5 ? 'Still, because it is idle' : past() ? 'Moving, because it was busy' : 'Moving with ' + work(a))); tip.style.left = clamp(edge + (a.at + a.n) * step + 6 * u, 8, Math.max(8, W - tip.offsetWidth - 8)) + 'px'; tip.style.top = (a.end > 250 ? (a.end - 24) * u - tip.offsetHeight : (a.end + 10) * u) + 'px'; }
    strings.settle();
  }
  con.append(el('div.chrome', {}, el('div', {}, drawing('0 0 52 12', 'dots', ...[6, 26, 46].map((cx) => ['circle', { cx, cy: 6, r: 6 }])), head, back), group('Parts of the console', 'views', tabs), ask), note, now, computer, agents, bids, reports, settings);
  con.addEventListener('keydown', (e) => { if (e.key === 'Escape') { hush(); st.ask = false; st.agent = ''; render(); } });
  root.replaceChildren(con); render();
  openConsole = (v) => { show(v); root.scrollIntoView({ behavior: calm.matches ? 'auto' : 'smooth', block: 'start' }); tabs.find((b) => b.textContent === v).focus({ preventScroll: true }); };
}

/* ---------- Install ---------- */
{
  const box = find('#systems'), systems = [...box.querySelectorAll('.system')], ua = navigator.userAgent, here = /Windows/.test(ua) ? 'Windows' : /Linux/.test(ua) && !/Android/.test(ua) ? 'Linux' : 'Mac';
  const pick = (name) => { for (const s of systems) s.hidden = s.dataset.system !== name; for (const b of buttons) set(b, 'aria-pressed', b.textContent === name); };
  const buttons = systems.map((s) => el('button', { onclick: () => pick(s.dataset.system) }, s.dataset.system)); box.prepend(el('div.pick', { role: 'group', 'aria-label': 'System' }, buttons)); pick(here);
  for (const s of systems) {
    const command = find('.command', s); if (!command) continue;
    const code = find('code', command), name = 'Copy the commands for ' + s.dataset.system; let timer = 0;
    const b = el('button.copy', { 'aria-label': name, onclick: async () => {
      let done = false; try { await navigator.clipboard.writeText(code.textContent); done = true; } catch { getSelection().selectAllChildren(code); try { done = document.execCommand('copy'); } catch {} }
      b.textContent = done ? 'Copied' : 'Selected'; say(done ? 'Copied.' : 'The commands are selected. Copy them with your keyboard.'); clearTimeout(timer); timer = setTimeout(() => { b.textContent = 'Copy'; }, 1800);
    } }, 'Copy'); command.append(b);
  }
}
})();
