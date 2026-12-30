//! Every line in TheGuard. Two parts, and neither allocates after `new`:
//! a steady swing (three standing waves), and touch (a real plucked string). Below them, `Field` draws a set of lines and remembers how each is moving.
use eframe::egui::{pos2, vec2, Color32, Painter, Pos2, Rect, Shape, Stroke, Vec2};
use std::{collections::HashMap, sync::Arc};

pub const POINTS: usize = 33;            // 32 segments; the ends never move
const MODES: usize = 3;
const STEP: f32 = 0.004;                 // seconds. Stable while STEP * sqrt(TENSION) < 1; here it is 0.74
const TENSION: f32 = 34_000.0;
const DRAG: f32 = 2.4;
const STIFF: f32 = 10.0; // rubs on the bend, so the small quick waves die first, as in a real string

pub struct Lines {
    shape: [[f32; POINTS]; MODES],       // sin(kπs), worked out once
    u: Vec<[f32; POINTS]>,               // where each point is
    v: Vec<[f32; POINTS]>,               // how fast it is going
    seed: Vec<f32>,
    awake: Vec<u32>,                     // only lines someone has touched
    is_awake: Vec<bool>,
    held: Vec<Held>,                     // caught by the pointer: few, and usually none
}
/// Where a caught line is pulled to, and whether it has got there.
struct Held { line: usize, at: f32, pull: f32, there: bool }

impl Lines {
    pub fn new(n: usize) -> Self {
        let mut shape = [[0.0; POINTS]; MODES];
        for (k, row) in shape.iter_mut().enumerate() {
            for (i, x) in row.iter_mut().enumerate().take(POINTS - 1).skip(1) {
                *x = ((k + 1) as f32 * std::f32::consts::PI * i as f32 / (POINTS - 1) as f32).sin();
            }
        }
        Self { shape, u: vec![[0.0; POINTS]; n], v: vec![[0.0; POINTS]; n],
               seed: (0..n).map(|i| (i as f32 * 0.618_034).fract()).collect(),
               awake: Vec::with_capacity(n), is_awake: vec![false; n], held: Vec::with_capacity(8) }
    }

    /// The pointer crossed line `i` at `at` (0 to 1), pulling it `pull` points aside.
    pub fn pluck(&mut self, i: usize, at: f32, pull: f32) {
        let p = at.clamp(0.06, 0.94) * (POINTS - 1) as f32;
        for (j, u) in self.u[i].iter_mut().enumerate().take(POINTS - 1).skip(1) {
            let x = j as f32;
            *u += pull * if x < p { x / p } else { ((POINTS - 1) as f32 - x) / ((POINTS - 1) as f32 - p) };
        }
        self.wake(i);
    }
    fn wake(&mut self, i: usize) { if !self.is_awake[i] { self.is_awake[i] = true; self.awake.push(i as u32); } }
    /// The pointer has caught line `i` and stretches it to `pull`. It follows until `let_go`, and then rings from there.
    pub fn hold(&mut self, i: usize, at: f32, pull: f32) { let h = Held { line: i, at: at.clamp(0.06, 0.94), pull, there: false }; match self.held.iter_mut().find(|h| h.line == i) { Some(x) => *x = h, None => self.held.push(h) } self.wake(i); }
    pub fn let_go(&mut self, i: usize) { self.held.retain(|h| h.line != i); }

    /// Moves touched lines on by `dt` seconds, and lets the quiet ones sleep. Costs nothing when none are awake.
    pub fn step(&mut self, dt: f32) {
        let n = ((dt / STEP).round() as usize).clamp(1, 10);
        let (u, v, is_awake, held) = (&mut self.u, &mut self.v, &mut self.is_awake, &mut self.held);
        self.awake.retain(|&i| {
            let (u, v) = (&mut u[i as usize], &mut v[i as usize]);
            // A caught line goes to the shape the pointer gives it, smoothly and without ringing.
            if let Some(h) = held.iter_mut().find(|h| h.line == i as usize) {
                let p = h.at * (POINTS - 1) as f32; let mut far = 0f32;
                for (j, u) in u.iter_mut().enumerate().take(POINTS - 1).skip(1) { let x = j as f32; let to = h.pull * if x < p { x / p } else { ((POINTS - 1) as f32 - x) / ((POINTS - 1) as f32 - p) }; *u += (to - *u) * (1.0 - 0.7f32.powi(n as i32)); far = far.max((to - *u).abs()); }
                v.fill(0.0); h.there = far < 0.02; return true;
            }
            for _ in 0..n {
                let mut before = 0.0;
                for j in 1..POINTS - 1 { let rub = before - 2.0 * v[j] + v[j + 1]; before = v[j]; v[j] += (TENSION * (u[j - 1] - 2.0 * u[j] + u[j + 1]) + STIFF * rub - DRAG * v[j]) * STEP; }
                for j in 1..POINTS - 1 { u[j] += v[j] * STEP; }
            }
            let stays = u.iter().zip(v.iter()).any(|(u, v)| u.abs() > 0.04 || v.abs() > 8.0);
            if !stays { u.fill(0.0); v.fill(0.0); is_awake[i as usize] = false; }
            stays
        });
    }

    /// How far each point of line `i` sits from rest at time `t`. Three cosines a line, however many points it has.
    #[inline]
    #[cfg(test)] pub fn offsets(&self, i: usize, t: f32, swing: f32, out: &mut [f32; POINTS]) { self.offsets_as(i, self.seed[i], 0.0, t, swing, out) }
    /// The same with a seed and a lag of its own, so the lines of one app sway together.
    #[inline]
    pub fn offsets_as(&self, i: usize, z: f32, lag: f32, t: f32, swing: f32, out: &mut [f32; POINTS]) {
        let a = [0.62 * swing * (t * (9.0 + z * 4.0) + z * 9.0 + lag).cos(),
                 0.34 * swing * (t * (15.0 + z * 5.0) + z * 30.0 + lag).cos(),
                 0.20 * swing * (t * (24.0 + z * 6.0) + z * 50.0 + lag).cos()];
        let [s0, s1, s2] = &self.shape;
        for j in 0..POINTS { out[j] = self.u[i][j] + a[0] * s0[j] + a[1] * s1[j] + a[2] * s2[j]; }
    }
    /// Stops a line at once, for felt.
    pub fn still(&mut self, i: usize) { self.let_go(i); self.u[i] = [0.0; POINTS]; self.v[i] = [0.0; POINTS]; }
    pub fn awake(&self, i: usize) -> bool { self.is_awake[i] }
    /// Nothing left to move: all asleep, or caught and already where the pointer has them.
    pub fn resting(&self) -> bool { self.awake.iter().all(|i| self.held.iter().any(|h| h.line == *i as usize && h.there)) }
}

// ---- what a line means

/// Thickness is memory. Past 62% of the computer's memory it grows faster, so a runaway is unmistakable.
pub fn width(gb: f32, total: f32) -> f32 { 0.5 + 0.95 * gb.max(0.0).powf(0.75) + (gb / total.max(1.0) - 0.62).max(0.0) * 18.0 }
/// Movement is work: the larger of processor and graphics, 0 to 100. An idle app moves by about a tenth of a point.
pub fn swing(load: f32) -> f32 { (0.12 + 0.68 * load.max(0.0).sqrt()).min(4.6) }

// ---- drawing

#[derive(Clone, Copy, PartialEq)] pub struct Felt { pub at: f32, pub size: Vec2, pub color: Color32 }
/// One line to draw. `id` must stay the same from frame to frame, so felt and touch carry on.
#[derive(Clone)]
pub struct Line {
    pub id: u64, pub a: Pos2, pub b: Pos2, pub width: f32, pub color: Color32, pub swing: f32,
    pub felt: Option<Felt>, pub held: bool,              // where felt goes, and whether it is on
    pub bead: Option<Color32>, pub trend: Option<Arc<[f32]>>, pub height: f32,      // 0 to 1 each; the line rises into this chart
    pub strands: usize, pub twist: bool,                 // several apps: twisted into a cord, or lying side by side
    pub from: Option<f32>,                               // the height it starts from when it first appears, for a cord that parts
    pub seed: Option<f32>, pub lag: f32, pub plain: bool,        // a bundle: no echo behind it, and few points
}
impl Default for Line { fn default() -> Self { Line { id: 0, a: Pos2::ZERO, b: Pos2::ZERO, width: 1.0, color: Color32::WHITE, swing: 0.0, felt: None, held: false, bead: None, trend: None, height: 0.0, strands: 1, twist: true, from: None, seed: None, lag: 0.0, plain: false } } }
pub fn id(s: &str) -> u64 { s.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| (h ^ b as u64).wrapping_mul(0x100_0000_01b3)) }
pub fn seed(s: &str) -> f32 { (id(s) % 1000) as f32 / 1000.0 }

#[derive(Clone)] pub(super) struct Ease { pub(super) slot: usize, pub(super) felt: f32, pub(super) rise: f32, pub(super) swing: f32, pub(super) drop: f32, pub(super) twist: f32, pub(super) lifting: bool, pub(super) trend: Option<Arc<[f32]>>, pub(super) seen: bool }
/// Keep one for each picture. It costs nothing between frames.
pub struct Field { lines: Lines, pub(super) ease: HashMap<u64, Ease>, free: Vec<usize>, last: Option<f64>, list: Vec<(u64, Pos2, Pos2, bool)>, caught: Vec<u64>, /** Lines move only when touched, so a bead waits in the middle. */ pub rest: bool }
const REACH: f32 = 6.0;                                  // how far a line bends before it slips away
pub const FRAME: f64 = 1.0 / 30.0;

impl Field {
    pub fn new(n: usize) -> Self { Field { lines: Lines::new(n), ease: HashMap::new(), free: (0..n).rev().collect(), last: None, list: vec![], caught: vec![], rest: false } }
    pub fn pluck(&mut self, id: u64, at: f32, pull: f32) { if let Some(e) = self.ease.get(&id) { if e.felt < 0.5 { self.lines.pluck(e.slot, at, pull); } } }
    /// The pointer went from one place to another. A line it crosses catches on it, stretches, and slips off at `REACH`. That is when it rings. True when one was let go.
    pub fn pointer(&mut self, was: Option<Pos2>, now: Option<Pos2>) -> bool {
        let Some(now) = now else { return self.release() }; let was = was.unwrap_or(now); let mut rang = false; let list = std::mem::take(&mut self.list);
        for &(id, a, b, felt) in &list {
            let mine = self.caught.iter().position(|c| *c == id); let Some(e) = self.ease.get(&id) else { continue }; let slot = e.slot;
            let d = b - a; let len = d.length().max(1.0); let n = vec2(-d.y, d.x) / len; let (off, before, along) = ((now - a).dot(n), (was - a).dot(n), (now - a).dot(d) / (len * len));
            // Exactly on the line counts as crossing it, or a pointer that stops there, or moves very slowly, would never catch it.
            if mine.is_none() && (was == now || before * off > 0.0) { continue }
            if felt || e.rise >= 0.05 || !(0.01..0.99).contains(&along) { if let Some(i) = mine { self.caught.swap_remove(i); self.lines.let_go(slot); rang = true } continue }
            if off.abs() <= REACH { if mine.is_none() { self.caught.push(id) } self.lines.hold(slot, along, off); continue }
            if let Some(i) = mine { self.caught.swap_remove(i); self.lines.still(slot); self.lines.pluck(slot, along, REACH * off.signum()) } else { self.lines.pluck(slot, along, REACH * 0.7 * off.signum()) } rang = true;
        }
        self.list = list; rang
    }
    fn release(&mut self) -> bool { let any = !self.caught.is_empty(); for id in self.caught.drain(..) { if let Some(e) = self.ease.get(&id) { self.lines.let_go(e.slot) } } any }

    /// Moves everything on to `now`, draws it, and says whether another frame is wanted. With `still`, every change is finished at once.
    pub fn draw(&mut self, p: &Painter, list: &[Line], now: f64, still: bool) -> bool {
        let dt = (now - self.last.unwrap_or(now)).clamp(0.0, 0.1) as f32; self.last = Some(now); let t = (now % 3600.0) as f32; let mut more = false;
        let toward = |x: &mut f32, to: f32, speed: f32| { *x += (to - *x) * (1.0 - (-dt * speed).exp()); if (to - *x).abs() < 0.01 { *x = to } *x != to };
        for e in self.ease.values_mut() { e.seen = false }
        for l in list {
            let (felt, rise, swing, twist) = (l.held as u8 as f32, l.trend.is_some() as u8 as f32, if l.held { 0.0 } else { l.swing }, l.twist as u8 as f32);
            let new = !self.ease.contains_key(&l.id);
            if new { let Some(slot) = self.free.pop() else { continue }; self.ease.insert(l.id, Ease { slot, felt, rise: 0.0, swing, drop: l.from.map_or(0.0, |f| f - l.a.y), twist, lifting: false, trend: None, seen: true }); }
            let e = self.ease.get_mut(&l.id).unwrap(); e.seen = true; if l.trend.is_some() { e.trend = l.trend.clone() }
            if still { (e.felt, e.rise, e.swing, e.drop, e.twist, e.lifting) = (felt, rise, 0.0, 0.0, twist, false); self.lines.still(e.slot); continue }
            if felt == 0.0 && e.felt > 0.6 { e.lifting = true }
            more |= toward(&mut e.felt, felt, 16.0) | toward(&mut e.rise, rise, 10.0) | toward(&mut e.drop, 0.0, 13.0) | toward(&mut e.twist, twist, 13.0) | toward(&mut e.swing, swing, if l.held { 9.0 } else { 4.0 });
            if e.lifting && e.felt < 0.45 { e.lifting = false; self.lines.pluck(e.slot, l.felt.map_or(0.9, |f| f.at), REACH) }      // felt lifts, and the line springs back
            if l.held { self.lines.still(e.slot) }
            more |= swing > 0.2 || l.bead.is_some() && !self.rest;
        }
        let (lines, free) = (&mut self.lines, &mut self.free); self.ease.retain(|_, e| { if !e.seen { lines.still(e.slot); free.push(e.slot) } e.seen });
        { let ease = &self.ease; self.caught.retain(|id| ease.contains_key(id)); } if still { self.release(); } else { self.lines.step(dt) }
        more |= !self.lines.resting();
        for l in list { let Some(e) = self.ease.get(&l.id) else { continue }; self.one(p, l, e, t, still) }
        self.list.clear(); self.list.extend(list.iter().map(|l| (l.id, l.a, l.b, l.held)));
        more && !still
    }
    fn one(&self, p: &Painter, l: &Line, e: &Ease, t: f32, still: bool) {
        let (a, b) = (l.a + vec2(0.0, e.drop), l.b + vec2(0.0, e.drop)); let d = b - a; let len = d.length().max(1.0); let n = vec2(-d.y, d.x) / len;
        let z = l.seed.unwrap_or(self.lines.seed[e.slot]); let mut u = [0.0; POINTS];
        let lively = e.swing > 0.9 || self.lines.awake(e.slot); let quiet = e.swing < 0.05 && !lively;
        let segs = if e.rise > 0.01 { 72 } else if l.strands > 1 { (len / 4.0) as usize } else if quiet { 1 } else if l.plain { 20 } else { 44 };
        let at = |u: &[f32; POINTS], s: f32| { let x = s * (POINTS - 1) as f32; let i = (x as usize).min(POINTS - 2); u[i] + (u[i + 1] - u[i]) * (x - i as f32) };
        let echoes: &[f32] = if l.plain || e.rise > 0.3 || !lively || still { &[0.0] } else { &[3.0, 2.0, 1.0, 0.0] };
        for strand in 0..l.strands.max(1) { let (k, of) = (strand as f32, l.strands.max(1) as f32); let side = (k - (of - 1.0) / 2.0) * 2.4;
            for &back in echoes {
                self.lines.offsets_as(e.slot, z, l.lag + if l.strands > 1 { k * 0.05 } else { 0.0 }, t - back * 0.045, e.swing, &mut u);
                let pts: Vec<Pos2> = (0..=segs).map(|j| { let s = j as f32 / segs as f32; let mut o = at(&u, s);
                    if l.strands > 1 { o += side * (1.0 - e.twist) + e.twist * (s * len / 11.0 + k / of * std::f32::consts::TAU).sin() * (0.8 + of * 0.42) }
                    let mut q = a + d * s + n * o;
                    if let (Some(v), true) = (&e.trend, e.rise > 0.01) { if v.len() > 1 { let x = s * (v.len() - 1) as f32; let i = (x as usize).min(v.len() - 2); let h = v[i] + (v[i + 1] - v[i]) * (x - i as f32); q.y += (a.y - h * l.height - q.y) * e.rise } } q }).collect();
                let c = if back == 0.0 { l.color } else { l.color.gamma_multiply([0.34, 0.2, 0.1][back as usize - 1]) }; stroke(p, pts, l.width.max(0.6), c);
            }
        }
        if let (Some(c), true) = (l.bead, e.rise < 0.5) { let s = if still || self.rest { 0.5 } else { 0.5 - 0.44 * (t * 0.55).cos() }; self.lines.offsets_as(e.slot, z, l.lag, t, e.swing, &mut u); p.circle_filled(a + d * s + n * at(&u, s), 3.5, c); }
        if let (Some(f), true) = (l.felt, e.felt > 0.02) {
            let flat = d.x.abs() >= d.y.abs(); let lift = (1.0 - e.felt) * 16.0; let c = a + d * f.at + if flat { vec2(0.0, -lift) } else { vec2(lift, 0.0) };
            p.rect_filled(Rect::from_center_size(c, f.size), 2.5, f.color.gamma_multiply((e.felt * 1.4).min(1.0)));
        }
    }
}
/// A line with round ends.
pub fn stroke(p: &Painter, pts: Vec<Pos2>, w: f32, c: Color32) {
    if w > 2.0 { for q in [pts.first(), pts.last()].into_iter().flatten() { p.circle_filled(*q, w / 2.0, c); } }
    p.add(Shape::line(pts, Stroke::new(w, c)));
}
/// What a day did to the week's line.
#[derive(Clone, Copy, Debug, PartialEq)] pub enum Day { Fine, App, Whole }
/// The week as one line. It breaks, and the ends curl back, only on a day the whole computer went down. An app crash is a dip in a line that holds. `age` is seconds since; all has settled by three.
pub fn week(p: &Painter, r: Rect, days: &[Day], age: f32, w: f32, steady: Color32, broken: Color32) {
    let (k, swing) = ((age * 5.0).min(1.0), (-age * 1.9).exp() * (age * 17.0).sin()); let (y, col) = (r.center().y, r.width() / days.len().max(1) as f32); let mut line = vec![];
    for (i, d) in days.iter().enumerate() {
        let (x, mid) = (r.left() + i as f32 * col, r.left() + (i as f32 + 0.5) * col);
        if *d == Day::Whole {
            if line.len() > 1 { p.add(Shape::line(std::mem::take(&mut line), Stroke::new(w, steady))); } line.clear();
            for (from, dir) in [(x, 1.0f32), (x + col, -1.0)] {
                let len = (col / 2.0 - 3.0).max(1.0); let tail = (len * 0.8).min(120.0); let (mut q, mut pts) = (pos2(from, y), vec![pos2(from, y)]);
                let mut was = 0.0; for j in 1..=90 { let d = if j <= 20 { (len - tail) * j as f32 / 20.0 } else { len - tail + tail * (j - 20) as f32 / 70.0 }; let u = ((d - (len - tail)) / tail).max(0.0); let th = u * u * (4.6 + swing * 3.0) * k + swing * 0.12 * (std::f32::consts::PI * d / len).sin(); q += vec2(dir * th.cos(), dir * th.sin()) * (d - was); was = d; pts.push(q); }      // most of the points go to the curl
                p.add(Shape::line(pts, Stroke::new(w, broken)));
            }
            continue
        }
        if line.is_empty() { line.push(pos2(x, y)) }
        if *d == Day::App { let deep = 11.0 * (k + swing * 0.6); for j in -20..=20 { let u = j as f32 / 20.0; line.push(pos2(mid + u * 20.0, y + deep * (u * std::f32::consts::FRAC_PI_2).cos().powi(2))) } }
        line.push(pos2(x + col, y));
    }
    if line.len() > 1 { p.add(Shape::line(line, Stroke::new(w, steady))); }
}

/// The same answer worked out the obvious way, to check against.
#[cfg(test)] pub fn plain(z: f32, t: f32, swing: f32, out: &mut [f32; POINTS]) {
    use std::f32::consts::PI;
    for (j, o) in out.iter_mut().enumerate() { let s = j as f32 / (POINTS - 1) as f32;
        *o = swing * (0.62 * (PI * s).sin() * (t * (9.0 + z * 4.0) + z * 9.0).cos() + 0.34 * (2.0 * PI * s).sin() * (t * (15.0 + z * 5.0) + z * 30.0).cos() + 0.20 * (3.0 * PI * s).sin() * (t * (24.0 + z * 6.0) + z * 50.0).cos()); }
}

#[cfg(test)]
mod tests { use super::*;
    #[test] fn same_as_the_plain_way() { let l = Lines::new(8); let (mut a, mut b) = ([0.0; POINTS], [0.0; POINTS]); for i in 0..8 { for f in 0..200 { let t = f as f32 / 30.0; l.offsets(i, t, 4.6, &mut a); plain(l.seed[i], t, 4.6, &mut b); for j in 0..POINTS { assert!((a[j] - b[j]).abs() < 1e-3); } } } }
    #[test] fn ends_never_move() { let mut l = Lines::new(1); l.pluck(0, 0.3, 12.0); let mut a = [0.0; POINTS]; for f in 0..300 { l.step(1.0 / 30.0); l.offsets(0, f as f32 / 30.0, 4.6, &mut a); assert_eq!(a[0], 0.0); assert_eq!(a[POINTS - 1], 0.0); } }
    #[test] fn a_pluck_never_grows_and_falls_asleep() { let mut l = Lines::new(1); l.pluck(0, 0.3, 12.0); let mut top = 0f32; let mut frames = 0; while !l.resting() { l.step(1.0 / 30.0); top = top.max(l.u[0].iter().fold(0.0, |m, x| m.max(x.abs()))); frames += 1; assert!(frames < 900); } assert!(top <= 14.0, "{top}"); eprintln!("asleep after {:.1} s, top {top:.1}", frames as f32 / 30.0); }
    #[test] fn thickness_is_memory_and_a_runaway_stands_out() { assert!((width(0.0, 64.0) - 0.5).abs() < 1e-6); let (a, b, c) = (width(1.0, 16.0), width(4.0, 16.0), width(9.9, 16.0)); assert!(a < b && b < c); assert!(width(13.0, 16.0) - width(10.0, 16.0) > 2.0 * (width(8.0, 16.0) - width(5.0, 16.0))); }
    #[test] fn movement_is_work() { assert!((swing(0.0) - 0.12).abs() < 1e-6); assert!(swing(4.0) < swing(40.0)); assert_eq!(swing(100.0), 4.6); }
    fn frames(f: &mut Field, l: &[Line], from: f64, secs: f64) -> bool { let ctx = eframe::egui::Context::default(); let mut more = true; let mut t = from; while t < from + secs { ctx.run_ui(Default::default(), |ui| more = f.draw(ui.painter(), l, t, false)).textures_delta.clear(); t += FRAME; } more }
    fn a_line(swing: f32, held: bool) -> Line { Line { id: 7, a: pos2(0.0, 50.0), b: pos2(300.0, 50.0), swing, held, felt: Some(Felt { at: 0.9, size: vec2(28.0, 11.0), color: Color32::WHITE }), ..Default::default() } }
    #[test] fn idle_asks_for_no_frames_and_work_does() { let mut f = Field::new(4); assert!(!frames(&mut f, &[a_line(0.12, false)], 0.0, 1.0)); assert!(frames(&mut f, &[a_line(3.0, false)], 2.0, 1.0)); }
    #[test] fn felt_stops_a_line_in_under_half_a_second_and_lifting_it_springs() {
        let mut f = Field::new(4); frames(&mut f, &[a_line(4.0, false)], 0.0, 1.0); frames(&mut f, &[a_line(4.0, true)], 1.0, 0.45);
        assert!(f.ease[&7].swing < 0.12, "{}", f.ease[&7].swing); assert!(f.ease[&7].felt > 0.95); assert!(!frames(&mut f, &[a_line(4.0, true)], 1.5, 1.0));
        frames(&mut f, &[a_line(4.0, false)], 3.0, 0.3); assert!(f.lines.awake(f.ease[&7].slot));
    }
    #[test] fn a_touch_bends_slips_and_rings() {
        let mut f = Field::new(4); let l = [a_line(0.0, false)]; frames(&mut f, &l, 0.0, 0.1); let s = f.ease[&7].slot; let peak = |f: &Field| f.lines.u[s].iter().fold(0f32, |m, x| m.max(x.abs()));
        assert!(!f.pointer(Some(pos2(150.0, 48.0)), Some(pos2(150.0, 53.0)))); frames(&mut f, &l, 0.2, 0.2); assert!((peak(&f) - 3.0).abs() < 0.3, "{}", peak(&f));      // held where the pointer is
        assert!(f.pointer(Some(pos2(150.0, 53.0)), Some(pos2(150.0, 58.0)))); assert!((peak(&f) - 6.0).abs() < 0.4);
        let mut t = 1.0; while frames(&mut f, &l, t, 0.1) { t += 0.1; assert!(t < 9.0) } assert!(t > 2.5, "rang for {:.1} s", t - 1.0);
    }
    /// Every way a pointer can come to a line, or stop on it, catches it once and rings it once.
    #[test] fn a_line_is_caught_once_however_slowly_it_is_crossed() {
        for (from, step) in [(-9.0f32, 0.05f32), (-9.0, 0.25), (-9.0, 1.0), (-8.0, 4.0), (-9.0, 3.0), (9.0, -0.05), (9.0, -1.0), (9.0, -3.0)] {
            let mut f = Field::new(4); let l = [a_line(0.0, false)]; frames(&mut f, &l, 0.0, 0.1); let (mut y, mut rang, mut caught, mut was) = (from, 0, 0, None); let mut held = false; let mut most = 0f32;
            while y.abs() <= 9.5 { let p = Some(pos2(150.0, 50.0 + y)); rang += f.pointer(was, p) as u32; if !held && !f.caught.is_empty() { caught += 1 } held = !f.caught.is_empty(); if held { most = most.max(y.abs()) } was = p; y += step; }
            assert_eq!((caught, rang), (1, 1), "from {from} by {step}"); assert!(most <= REACH && most >= REACH - step.abs() - 0.01, "stretched to {most}");
        }
        // Stopping exactly on it, waiting there, and then going on or back.
        for (stop, on, want) in [(-3.0, 8.0, 1), (3.0, -8.0, 1), (3.0, 8.0, 1), (-3.0, -8.0, 1)] { let mut f = Field::new(4); let l = [a_line(0.0, false)]; frames(&mut f, &l, 0.0, 0.1); let at = |y: f32| Some(pos2(150.0, 50.0 + y)); let mut n = f.pointer(at(stop), at(0.0)) as u32; for _ in 0..5 { n += f.pointer(at(0.0), at(0.0)) as u32; } assert_eq!(n, 0, "nothing rings while the pointer waits"); n += f.pointer(at(0.0), at(on / 2.0)) as u32; n += f.pointer(at(on / 2.0), at(on)) as u32; assert_eq!(n, want, "{stop} then {on}"); }
    }
    #[test] fn several_lines_catch_together_and_a_waiting_pointer_costs_nothing() {
        let mut f = Field::new(8); let l: Vec<Line> = (0..3).map(|i| Line { id: 10 + i, a: pos2(i as f32 * 4.0, 0.0), b: pos2(i as f32 * 4.0, 200.0), swing: 0.0, plain: true, ..Default::default() }).collect(); frames(&mut f, &l, 0.0, 0.1);
        assert!(!f.pointer(Some(pos2(-1.0, 90.0)), Some(pos2(5.0, 90.0)))); assert_eq!(f.caught.len(), 2); assert!(!frames(&mut f, &l, 0.2, 1.0), "stretched, and nothing left to move"); assert!(f.pointer(Some(pos2(5.0, 90.0)), None), "gone, so they are let go"); assert!(frames(&mut f, &l, 1.3, 0.3), "and ring");
        frames(&mut f, &l, 1.6, 12.0); f.pointer(Some(pos2(-1.0, 90.0)), Some(pos2(1.0, 90.0))); assert_eq!(f.caught.len(), 1); frames(&mut f, &l[1..], 14.0, 0.2); assert!(f.caught.is_empty() && f.lines.held.is_empty(), "a line that has gone holds nothing");
    }
    #[test] fn reduced_motion_finishes_at_once() { let mut f = Field::new(4); let ctx = eframe::egui::Context::default(); ctx.run_ui(Default::default(), |ui| { assert!(!f.draw(ui.painter(), &[a_line(4.0, true)], 1.0, true)); }).textures_delta.clear(); assert_eq!((f.ease[&7].felt, f.ease[&7].swing), (1.0, 0.0)); }
}
