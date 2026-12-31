//! The console: how much is free, every quarter gigabyte as a line, the record of the last days, and what crashed.
use crate::{insight::{self, Ceiling, Slowdown, Story}, sessions::{self, Mark, Moment, Note}};
use super::{finish::{self, clock, light, medium, regular, size}, lines::{self, Felt, Line}, panel::load, *};

#[derive(Default)]
pub struct State { pub tab: Option<Tab>, pub period: usize, pub at: Option<u64>, pub playing: Option<(f64, u64)>, pub follow: Option<String>, pub report: usize, pub raw: bool, pub day: Option<usize>, pub snapped: Option<f64>, rec: Option<Rec>, /** Whether the sessions of the moment looked at are shown. */ pub sessions: bool, /** History shows the crash reports. */ pub crashes: bool, /** History has been open, and its time was chosen. */ pub visited: bool, kept: Option<((usize, u64), Vec<Moment>)>, told: Option<((usize, u64), Vec<Story>, Vec<Slowdown>, Vec<Ceiling>)> }
/// The chosen period in 251 steps, worked out once for each new reading.
struct Rec { key: (usize, u64), from: u64, to: u64, c: Vec<f32>, g: Vec<f32>, m: Vec<f32>, p: Vec<u64>, all: Vec<Sample> }
const SPAN: [u64; 4] = [3600, 86_400, 3 * 86_400, 7 * 86_400];
const STEPS: usize = 251;
/// How wide the part beside the lines is: who needs you, the contexts, the subscription and who is watching.
const SIDE: f32 = 272.0;
/// How tall the time record is.
const RECORD: f32 = 272.0;
pub const LINES: usize = 256;
/// One app's share of the lines.
#[derive(Clone, Debug, PartialEq)] pub struct Bundle { pub name: String, pub mb: u64, pub first: usize, pub n: usize, pub one: bool }
/// 256 lines for all the memory. Each app gets its true share, and never more altogether than is in use.
pub fn bundles(mut apps: Vec<(String, u64)>, used_mb: u64, total_mb: u64) -> (Vec<Bundle>, usize) {
    apps.sort_by_key(|a| std::cmp::Reverse(a.1)); let small = apps.split_off(apps.len().min(10)); let mut list: Vec<(String, u64, bool)> = apps.into_iter().filter(|a| a.1 > 30).map(|a| (a.0, a.1, true)).collect();
    if !small.is_empty() { list.push((finish::count(small.len(), "smaller app", "smaller apps"), small.iter().map(|a| a.1).sum(), false)) }
    let sum: u64 = list.iter().map(|a| a.1).sum(); if used_mb > sum + total_mb / 100 { list.push(("The system".into(), used_mb - sum, false)) }
    let line = total_mb.max(1) as f64 / LINES as f64; let lit = ((used_mb as f64 / line).round() as usize).min(LINES); let sum = sum.max(used_mb).max(1) as f64; let (mut out, mut mb) = (vec![], 0u64);
    for (name, m, one) in list { let first = (mb as f64 / sum * lit as f64).round() as usize; mb += m; let end = ((mb as f64 / sum * lit as f64).round() as usize).min(lit); if end > first { out.push(Bundle { name, mb: m, first, n: end - first, one }) } } (out, lit)
}

/// The rows of who watched or listened, and how far down each is.
const SENSES: [(Sense4, f32); 3] = [(Sense4::Mic, 110.0), (Sense4::Cam, 125.0), (Sense4::Screen, 140.0)];
/// Where a line takes a color: nearly all of it in use, by the same limits as the slowdowns in History.
fn strain(line: usize, v: f32, pressure: u64) -> Level { match line { 2 if pressure >= 4 => Level::Critical, 2 if v >= 85.0 || pressure >= 2 => Level::Strained, 0 | 1 if v >= 90.0 => Level::Strained, _ => Level::Fine } }

impl Ui {
    /// Why a row can't say who used it, or None when it can.
    pub(super) fn unseen(&self, s: Sense4) -> Option<&'static str> { if self.os == Os::Linux && s == Sense4::Screen { Some("Linux doesn\u{2019}t say") } else if self.v.privacy.is_none() && !(self.os == Os::Linux && s == Sense4::Cam) { Some("Can\u{2019}t tell on this system") } else { None } }
    /// "Camera: Zoom", for everyone who was there at a moment.
    fn watchers(&self, t: u64, within: u64) -> Vec<String> { SENSES.iter().filter_map(|(k, _)| { let mut l: Vec<&str> = self.v.stretches.iter().filter(|u| k.is(&u.uses) && u.from <= t + within && u.to + within >= t).map(|u| u.app.as_str()).chain(self.v.privacy.iter().flatten().filter(|u| k.is(&u.uses) && t + within >= self.v.time).map(|u| u.app.as_str())).collect(); l.sort(); l.dedup(); (!l.is_empty()).then(|| format!("{}: {}", k.name(), l.join(", "))) }).collect() }
    fn span(&self) -> (u64, u64) { (self.v.time.saturating_sub(SPAN[self.console.period]), self.v.time) }
    fn record(&mut self) {
        let (from, to) = self.span(); let key = (self.console.period, if self.console.period == 0 { to } else { to / 300 }); if self.console.rec.as_ref().is_some_and(|r| r.key == key) { return }
        let all: Vec<Sample> = if self.console.period >= 2 { self.act.history(from, to) } else { self.v.history.iter().filter(|s| s.t >= from).cloned().collect() }; let (mut c, mut g, mut m) = (vec![f32::NAN; STEPS], vec![f32::NAN; STEPS], vec![f32::NAN; STEPS]); let mut p = vec![0; STEPS];
        for s in &all { let i = ((s.t - from) as f64 / (to - from).max(1) as f64 * (STEPS - 1) as f64).round() as usize; let i = i.min(STEPS - 1); p[i] = s.p.max(p[i]); for (v, x) in [(&mut c, s.c), (&mut g, s.g), (&mut m, s.m)] { v[i] = if v[i].is_nan() { x as f32 } else { v[i].max(x as f32) } } }
        for v in [&mut c, &mut g, &mut m] { let gap = (STEPS / 40).max(180 * STEPS / SPAN[self.console.period] as usize + 1); let mut last: Option<usize> = None; for i in 0..STEPS { if v[i].is_nan() { continue } if let Some(l) = last { if i - l <= gap { for j in l + 1..i { v[j] = v[l] } } } last = Some(i) } }      // short gaps are the time between readings; long ones mean it wasn't running
        self.console.rec = Some(Rec { key, from, to, c, g, m, p, all });
    }
    pub(super) fn sample_at(&self, t: u64) -> Option<&Sample> { let r = self.console.rec.as_ref()?; let i = r.all.partition_point(|s| s.t <= t); r.all.get(i.saturating_sub(1)) }
    fn apps_at(&self, t: Option<u64>) -> (Vec<(String, u64)>, u64) {
        let total = self.v.now.total_mb; let Some(t) = t else { return (self.v.apps.iter().map(|a| (a.name.clone(), a.memory_mb)).collect(), self.v.now.used_mb) };
        let Some(s) = self.sample_at(t) else { return (vec![], 0) }; let r = self.console.rec.as_ref().unwrap(); let i = r.all.partition_point(|s| s.t <= t);
        (r.all[..i].iter().rev().take_while(|s| t - s.t <= 1800).find_map(|s| s.a.as_ref()).map(|a| a.iter().map(|(k, v)| (k.clone(), *v)).collect()).unwrap_or_default(), s.m * total / 100)
    }
    pub fn moment(&self, t: u64) -> String {
        let (apps, _) = self.apps_at(Some(t)); let s = self.sample_at(t).cloned().unwrap_or_default(); let mut a = apps; a.sort_by_key(|x| std::cmp::Reverse(x.1));
        format!("{} {}: processor {}%, graphics {}%, memory {}%. {}", finish::weekday(finish::day(t)), clock(t, self.os), s.c, s.g, s.m, a.iter().map(|x| format!("{} {}", x.0, size(x.1))).collect::<Vec<_>>().join(", "))
    }
    /// Plays the chosen period in ten seconds, or stops. From a given moment it goes at the same speed.
    pub fn replay(&mut self, from: Option<u64>) {
        if from.is_none() && self.console.playing.take().is_some() { return } let (a, _) = self.span(); let from = from.or(self.console.at).unwrap_or(a); self.console.at = Some(from); self.console.playing = if self.still { None } else { Some((self.now, from)) };
    }
    fn when(&self, t: u64) -> String { let (d, today) = (finish::day(t), finish::day(self.v.time)); if d == today { clock(t, self.os) } else if today - d > 6 { format!("{} {}", crate::keep::date((t as i64 + finish::offset(t)) as u64), clock(t, self.os)) } else { format!("{} {}", finish::weekday(d), clock(t, self.os)) } }

    pub fn console(&mut self, ui: &mut Egui, first: Tab) {
        let ctx = ui.ctx().clone(); let all = ui.max_rect(); let c = self.c; let p = ui.painter().clone(); let tab = *self.console.tab.get_or_insert(first);
        self.feedback_panel(ui, all); if let Some(w) = self.tell.take() { self.open_feedback(&w); ctx.request_repaint() }
        if self.menu.is_none() && self.question.is_none() && !self.feedback.open && ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) { if self.console.at.is_some() { self.console.at = None; self.console.playing = None } else { self.console.follow = None } }
        self.record(); let a = self.v.agents.clone(); self.table_news(&a); if let Some((began, from)) = self.console.playing { let (a, b) = self.span(); let t = from + ((self.now - began) / 10.0 * (b - a) as f64) as u64; if t >= b { self.console.at = None; self.console.playing = None } else { self.console.at = Some(t); ctx.request_repaint_after_secs(0.05) } }

        // the top: how it is, the tabs, and someone to ask
        let mid = all.top() + 28.0; let bar = Rect::from_min_size(all.min, vec2(all.width(), 56.0)); let ours = self.os == Os::Linux; let past = tab == Tab::Now && self.console.at.is_some();
        if ours { let d = ui.interact(bar, Id::unique("bar"), Sense::click_and_drag()); if d.drag_started() { ctx.send_viewport_cmd(egui::ViewportCommand::StartDrag) } if d.double_clicked() { let m = ctx.input(|i| i.viewport().maximized == Some(true)); ctx.send_viewport_cmd(egui::ViewportCommand::Maximized(!m)) } }
        let held = self.v.apps.iter().filter(|a| a.paused).count(); let title = if past { self.when(self.console.at.unwrap()) } else if held > 0 && self.v.level == Level::Fine { finish::count(held, "app is paused", "apps are paused") } else { self.headline() };
        let mut right = all.right() - 20.0; if ours { right = self.buttons(ui, pos2(all.right() - 12.0, mid)) - 12.0 }
        if self.helper().is_some() { let b = self.sized(ui, pos2(right, mid - 15.0), true, 30.0, &self.ask_name(), Look::Edge); if b.clicked() { self.run(&ctx, Do::Ask) } self.right(&b, |s| s.ask_items()); right = b.rect.left() - 8.0 }
        let b = self.sized(ui, pos2(right, mid - 15.0), true, 30.0, "Feedback", if self.feedback.open { Look::Full } else { Look::Edge }); let near = b.rect.left(); if b.clicked() { if self.feedback.open { self.feedback.close() } else { self.open_feedback("") } }
        let tabs = [(Tab::Now, "Now"), (Tab::Computer, "Computer"), (Tab::Agents, "Agents"), (Tab::Bids, "Bids"), (Tab::History, "History"), (Tab::Settings, "Settings")]; let ws: Vec<f32> = tabs.iter().map(|t| width(&p, t.1, medium(13.0)) + 28.0).collect(); let long = ws.iter().sum::<f32>() + 8.0; let mut x = (all.center().x - long / 2.0).min(near - 12.0 - long); let start = x;      // a small window has no room for them in the middle
        for (i, (t, name)) in tabs.into_iter().enumerate() { let r = Rect::from_min_size(pos2(x, mid - 15.0), vec2(ws[i], 30.0)); let on = t == tab; if on { p.rect_filled(r, 8.0, c.wash); } if self.hit(ui, r, ("tab", name), name, Role::Tab, Some(on), !on).clicked() { self.console.tab = Some(t); self.console.playing = None; self.console.snapped = None } p.text(r.center(), Align2::CENTER_CENTER, name, medium(13.0), if on { c.ink } else { c.quiet }); x += ws[i] + 2.0 }
        let w = fit(&p, all.left() + 24.0, mid, &title, medium(15.0), c.ink, (start - all.left() - 36.0).min(230.0)); if past && self.sized(ui, pos2(all.left() + 34.0 + w, mid - 14.0), false, 28.0, "Back to now", Look::Plain).clicked() { self.console.at = None; self.console.playing = None }
        let mut body = Rect::from_min_max(pos2(all.left(), all.top() + 56.0), all.max);
        if let Some(n) = self.v.notice.clone() { let r = Rect::from_min_size(body.min, vec2(body.width(), 44.0)); body.min.y = r.bottom(); p.rect_filled(r, 0.0, c.deep); let a = self.sized(ui, pos2(r.right() - 20.0, r.top() + 7.0), true, 30.0, "Keep the change", Look::Edge); let b = self.sized(ui, pos2(a.rect.left() - 8.0, r.top() + 7.0), true, 30.0, "Put it back", Look::Full); if a.clicked() || b.clicked() { self.run(&ctx, Do::Outside(a.clicked())) } fit(&p, r.left() + 24.0, r.center().y, &n, regular(13.0), c.ink, b.rect.left() - r.left() - 40.0); }
        match self.console.tab.unwrap_or(tab) { Tab::Now => self.now_view(ui, body), Tab::Computer => self.computer_view(ui, body), Tab::Agents => self.agents_view(ui, body), Tab::Bids => self.bids_view(ui, body), Tab::History => self.history_view(ui, body), Tab::Settings => self.settings_view(ui, body) }
        if let Some(Which::Console(t)) = self.next { self.console.tab = Some(t); self.next = None; ctx.request_repaint() }
        if ours { self.edges(ui, all) }
    }
    /// Linux desktops often leave this to the window. Smaller, larger, close.
    fn buttons(&mut self, ui: &Egui, right: Pos2) -> f32 {
        let (c, p, ctx) = (self.c, ui.painter(), ui.ctx().clone()); let st = Stroke::new(1.4, c.ink); let mut x = right.x - 26.0;
        for name in ["Close", "Make larger or smaller", "Minimize"] { let r = Rect::from_min_size(pos2(x, right.y - 13.0), vec2(26.0, 26.0)); p.circle_filled(r.center(), 12.0, c.wash); let b = self.hit(ui, r, ("bar", name), name, Role::Button, None, true); let m = r.center();
            match name { "Close" => { p.line_segment([m + vec2(-3.6, -3.6), m + vec2(3.6, 3.6)], st); p.line_segment([m + vec2(-3.6, 3.6), m + vec2(3.6, -3.6)], st); if b.clicked() { self.close = true } } "Minimize" => { p.line_segment([m + vec2(-4.0, 3.0), m + vec2(4.0, 3.0)], st); if b.clicked() { ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(true)) } }
                _ => { p.rect_stroke(Rect::from_center_size(m, vec2(8.0, 8.0)), 1.0, st, StrokeKind::Middle); if b.clicked() { let on = ctx.input(|i| i.viewport().maximized == Some(true)); ctx.send_viewport_cmd(egui::ViewportCommand::Maximized(!on)) } } } x -= 32.0 }
        x + 32.0
    }
    fn edges(&self, ui: &Egui, all: Rect) {
        use egui::{viewport::ResizeDirection as D, CursorIcon as I}; let e = 5.0;
        for (i, (r, d, icon)) in [(Rect::from_min_max(all.min, pos2(all.left() + e, all.bottom())), D::West, I::ResizeHorizontal), (Rect::from_min_max(pos2(all.right() - e, all.top()), all.max), D::East, I::ResizeHorizontal), (Rect::from_min_max(pos2(all.left(), all.bottom() - e), all.max), D::South, I::ResizeVertical), (Rect::from_min_max(all.max - vec2(12.0, 12.0), all.max), D::SouthEast, I::ResizeNwSe)].into_iter().enumerate() {
            let x = ui.interact(r, Id::unique(("edge", i)), Sense::drag()); if x.hovered() { ui.ctx().set_cursor_icon(icon) } if x.drag_started() { ui.ctx().send_viewport_cmd(egui::ViewportCommand::BeginResize(d)) } }
    }

    // ---- now, and any moment before

    fn now_view(&mut self, ui: &mut Egui, r: Rect) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let at = self.console.at; let past = at.is_some(); let deep = Rect::from_min_max(pos2(r.left(), r.bottom() - RECORD), r.max); let side = Rect::from_min_max(pos2(r.right() - SIDE, r.top()), pos2(r.right(), deep.top())); let harp = Rect::from_min_max(r.min, pos2(side.left(), deep.top()));
        let (apps, used) = self.apps_at(at); let total = self.v.now.total_mb; let (list, lit) = bundles(apps, used, total); let pitch = (harp.width() - 48.0) / LINES as f32; let x0 = harp.left() + 26.0; let step = ((harp.height() - 60.0) / 12.0).min(29.0);
        // With most of the memory in use the names reach the large answer, so it moves to a row of its own underneath.
        let tight = list.iter().enumerate().any(|(i, b)| harp.height() - 24.0 - i as f32 * step > 150.0 && x0 + (b.first + b.n) as f32 * pitch + width(&p, &b.name, medium(13.0)) + 96.0 > harp.right() - 380.0); let room = harp.height() - if tight { 104.0 } else { 24.0 }; let step = if tight { ((room - 36.0) / 12.0).min(29.0) } else { step }; let end = |i: usize| room - i as f32 * step; let shown = self.shown;
        let focus = list.iter().find(|b| lines::id(&b.name) == shown).map(|b| b.name.clone()).or(self.console.follow.clone()); let mut k = 0; let view = self.v.clone(); let app = |n: &str| view.apps.iter().find(|a| a.name == n); let busy = |n: &str| app(n).map_or(1.0, load); let held = |n: &str| !past && app(n).is_some_and(|a| a.paused);
        for i in 0..LINES {
            while k < list.len() && i >= list[k].first + list[k].n { k += 1 } let b = list.get(k).filter(|b| i < lit && i >= b.first); let x = x0 + i as f32 * pitch; let u = i.saturating_sub(lit) as f32 / (LINES - lit).max(1) as f32;
            let (len, w, sw, col, sd, lag) = match b { Some(b) => { let on = focus.as_ref() == Some(&b.name); let col = if held(&b.name) { c.line } else if on { c.ink } else { c.strong }; (end(k), 1.35f32.min(pitch * 0.42).max(0.8), if self.set.movement && !held(&b.name) { (lines::swing(busy(&b.name)) * 0.75).min(2.8) } else { 0.0 }, if focus.is_some() && !on { col.gamma_multiply(0.4) } else { col }, lines::seed(&b.name), (i - b.first) as f32 * 0.16) }
                None => (58.0 + 84.0 * u.powf(1.8) + 12.0 * (u * 6.283 + 1.0).sin(), 0.8, 0.0, c.line.gamma_multiply(0.42), 0.5, 0.0) };
            self.lines.push(Line { id: i as u64 + 1, a: pos2(x, harp.top()), b: pos2(x, harp.top() + len), width: w, color: col, swing: sw, seed: Some(sd), lag, plain: true, ..Default::default() });
        }
        let mut reach = 0f32; let mut plates = vec![];
        for (i, b) in list.iter().enumerate() {
            let (id, y) = (lines::id(&b.name), harp.top() + end(i)); let left = x0 + b.first as f32 * pitch - 5.0; let x = x0 + (b.first + b.n) as f32 * pitch + 6.0; let a = self.app(&b.name).filter(|_| b.one).cloned(); let paused = held(&b.name); let dim = if focus.is_some() && focus.as_ref() != Some(&b.name) { 0.45 } else { 1.0 };
            let value = if paused { "Paused".to_string() } else { size(b.mb) }; let can = !past && a.as_ref().is_some_and(|a| a.can_pause || a.paused); let nw = width(&p, &b.name, medium(13.0)); let vw = width(&p, &value, regular(13.0)); let whole = Rect::from_min_max(pos2(left, harp.top()), pos2(x, y + 4.0)); let x = x.min(harp.right() - nw - vw - if can { 48.0 } else { 22.0 }); let over = x < whole.right(); let label = Rect::from_min_size(pos2(x - 4.0, y - 19.0), vec2(nw + vw + 16.0, 24.0));
            let words = format!("{}, {value}, {}", b.name, finish::count(b.n, "line", "lines").to_lowercase()); let q = self.hit(ui, label, ("bundle", id), &words, Role::Button, Some(self.console.follow.as_ref() == Some(&b.name)), false); let z = ui.interact(whole, Id::unique(("bundle-lines", id)), Sense::click());
            if can && q.has_focus() && ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Space)) { self.run(&ctx, if paused { Do::Resume(b.name.clone()) } else { Do::Pause(b.name.clone()) }) } else if q.clicked() || z.clicked() { self.run(&ctx, Do::Follow(b.name.clone())) }
            if b.one { for x in [&q, &z] { self.right(x, |s| s.app_items(&b.name, false, past)); } }
            for (x, near) in [(&q, label), (&z, Rect::from_min_max(pos2(whole.left(), y - 19.0), label.max))] { let (n, mb) = (b.n, b.mb); let l = a.as_ref().map(load); self.explain(x, id, near, |s| Tip { near, title: Some(b.name.clone()), lines: vec![(TipLine::Plain, format!("{} {} of memory", if n == 1 { "1 line holds".to_string() } else { format!("{n} lines hold") }, size(mb))), (TipLine::Plain, match l { _ if past => "This is how it was then".into(), _ if paused => "Still, because it is paused".into(), Some(l) if l >= 1.0 => format!("Moving with {l}% of the {}", if s.app(&b.name).is_some_and(|a| a.gpu_percent > a.cpu_percent) { "graphics" } else { "processor" }), Some(_) => "Still, because it is idle".into(), None => "Counted together, because each is small or part of the system".into() })], act: if b.one { "Click to follow it. Right-click for more." } else { "Click to follow it." } }); }
            if over { p.rect_filled(label.expand2(vec2(2.0, -2.0)), 6.0, c.ground); }
            p.text(pos2(x, y - 7.0), Align2::LEFT_CENTER, &b.name, medium(13.0), c.ink.gamma_multiply(dim)); p.text(pos2(x + nw + 8.0, y - 7.0), Align2::LEFT_CENTER, &value, regular(13.0), c.quiet.gamma_multiply(dim)); let mut far = x + nw + vw + 14.0;
            if can { let g = Rect::from_min_size(pos2(far - 2.0, y - 19.0), vec2(26.0, 24.0)); far = g.right(); let word = format!("{} {}", if paused { "Resume" } else { "Pause" }, b.name); let t = self.hit(ui, g, ("bundle-pause", id), &word, Role::Button, None, true); if paused { play(&p, g.center(), c.ink) } else { bars(&p, g.center(), c.ink) } if t.clicked() { self.run(&ctx, if paused { Do::Resume(b.name.clone()) } else { Do::Pause(b.name.clone()) }) } self.right(&t, |s| s.app_items(&b.name, false, false)); }
            if b.one && a.is_some() { plates.push(Line { id: id ^ 5, a: pos2(left, y - 11.0), b: pos2(left + b.n as f32 * pitch + 6.0, y - 11.0), width: 0.6, color: Color32::TRANSPARENT, held: paused, felt: Some(Felt { at: 0.5, size: vec2(b.n as f32 * pitch + 6.0, 13.0), color: c.felt }), plain: true, ..Default::default() }) }
            if y > harp.top() + 150.0 { reach = reach.max(far) }
        }
        self.lines.extend(plates);

        // the one large answer
        let free = match at { None => self.v.now.free_mb, Some(_) => total.saturating_sub(used) }; let words = if free >= 1024 * 10 { format!("{} GB", free / 1024) } else { size(free) }; let big = light((harp.width() / 10.4).clamp(64.0, 112.0)); let bw = width(&p, &words, big.clone()); let x = (reach + 28.0).max(harp.left() + 330.0).min(harp.right() - bw.max(330.0) - 24.0); let y = harp.bottom() - 140.0;
        let (x, big) = if tight { (harp.left() + 26.0, light(56.0)) } else { (x, big) }; let g = p.layout_no_wrap(words, big, c.ink); let gw = g.size().x; let gy = if tight { harp.bottom() - 40.0 } else { y + 34.0 }; p.galley(pos2(x - if tight { 2.0 } else { 5.0 }, gy - g.size().y / 2.0), g, c.ink);
        let each = total / LINES as u64; let each = if total == 65_536 { "a quarter of a gigabyte".to_string() } else if total % 256 == 0 && each >= 1024 { format!("{} GB", each / 1024) } else { format!("{each} MB") }; if tight { p.text(pos2(x + gw + 16.0, gy - 9.0), Align2::LEFT_CENTER, format!("free of {}.", size(total)), regular(13.5), c.quiet); p.text(pos2(x + gw + 16.0, gy + 10.0), Align2::LEFT_CENTER, format!("Each line is {each}."), regular(13.5), c.quiet); } else { p.text(pos2(x, y + 97.0), Align2::LEFT_CENTER, format!("free of {}. Each line is {each}.", size(total)), regular(14.5), c.quiet); }
        self.now_side(ui, side, at);
        self.time(ui, deep);
    }

    /// Beside the memory: who needs you, how full the contexts are, what is left of the subscription, and who is watching. In the past it shows what was recorded then.
    fn now_side(&mut self, ui: &mut Egui, r: Rect, at: Option<u64>) {
        let c = self.c; ui.painter().line_segment([r.left_top(), r.left_bottom()], Stroke::new(1.0, c.edge)); let foot = r.bottom() - 100.0; ui.painter().line_segment([pos2(r.left() + 18.0, foot), pos2(r.right() - 20.0, foot)], Stroke::new(1.0, c.edge));
        let then = at.map(|t| self.sessions_at(t)); let limits = at.map_or(vec![], |t| self.limits_at(t)); let inner = Rect::from_min_max(r.min + vec2(18.0, 6.0), pos2(r.right() - 20.0, foot - 4.0)); let mut u = ui.new_child(egui::UiBuilder::new().max_rect(inner));
        egui::ScrollArea::vertical().id_salt("now-side").auto_shrink([false, false]).show(&mut u, |ui| match &then {
            None => { self.needs_strip(ui, 2); self.computer_strip(ui); let short = r.height() < 440.0 && !insight::needs(&self.feed.live).is_empty(); self.contexts(ui, if short { 2 } else { 4 }); ui.add_space(4.0); self.subscription(ui, true); let a = &self.v.agents; if !short && a.sharing && a.room_mb > 0 { ui.add_space(6.0); self.words(ui, &format!("Room for {} more. {} is always kept free.", size(a.room_mb), size(a.kept_free_mb)), regular(12.5), c.quiet); } }
            Some(l) => { self.titled(ui, "Sessions then", ""); if l.is_empty() { self.words(ui, "None was reporting.", regular(12.5), c.quiet); } for n in l.iter().take(5) { match n.c { Some(v) => self.meter(ui, &n.name(), v as f64, &format!("{v}% used"), &n.state(), None, false), None => { self.pair(ui, &n.name(), "", true); self.words(ui, &n.state(), regular(12.0), c.quiet) } } ui.add_space(8.0) } if l.len() > 5 { self.words(ui, &format!("and {} more", l.len() - 5), regular(12.0), c.quiet) } self.titled(ui, "Subscription then", ""); if limits.is_empty() { self.words(ui, "No limit was recorded.", regular(12.5), c.quiet) } for k in limits.iter().take(4) { let note = k.r.map_or(String::new(), |r| format!("Reset in {}", insight::span(r - at.unwrap_or(r)))); self.meter(ui, &k.title(), k.u as f64, &format!("{}% used", k.u), &note, None, false); ui.add_space(8.0) } }
        });
        self.senses(ui, r, at);
    }
    fn senses(&mut self, ui: &mut Egui, r: Rect, at: Option<u64>) {
        let p = ui.painter().clone(); let c = self.c; let sw = (r.width() - 38.0) / 2.0; let past = at.is_some();
        for s in [Sense4::Mic, Sense4::Screen, Sense4::Cam, Sense4::Keys] { let i = [0, 2, 1, 3][s as usize]; let q = Rect::from_min_size(pos2(r.left() + 18.0 + (i % 2) as f32 * sw, r.bottom() - 88.0 + (i / 2) as f32 * 42.0), vec2(28.0, 28.0)); let now = self.v.privacy.iter().flatten().find(|u| s.is(&u.uses)).map(|u| u.app.clone()).filter(|_| !past); let last = self.v.today.iter().filter(|u| s.is(&u.uses)).max_by_key(|u| u.last).cloned(); let unsaid = at.is_some_and(|t| finish::day(t) != finish::day(self.v.time) || last.as_ref().is_some_and(|u| u.last > t));
            let then: Vec<&str> = at.map_or(vec![], |t| { let mut l: Vec<&str> = self.v.stretches.iter().filter(|u| s.is(&u.uses) && u.from <= t + 5 && u.to + 5 >= t).map(|u| u.app.as_str()).collect(); l.sort(); l.dedup(); l });
            let (who, when) = match (&now, last) { _ if !then.is_empty() => (then.join(", "), ["listening then", "using it then", "watching then", ""][s as usize].to_string()), _ if unsaid => ("Not known".to_string(), "at that time".to_string()), (Some(a), _) => (a.clone(), ["listening", "using it", "watching", "following it"][s as usize].into()), (_, Some(u)) => (u.app, format!("at {}", clock(u.last, self.os))), _ if s == Sense4::Keys || self.v.privacy.is_none() => ("Not known".into(), "here".into()), _ => ("Not used".into(), "today".into()) };
            let on = now.is_some() || !then.is_empty(); p.rect_filled(q, 8.0, if on { c.ink } else { c.wash }); let z = self.hit(ui, q, ("console-sense", s as usize), &format!("{}: {who}, {when}", s.name()), Role::Button, None, false); sense_icon(&p, Rect::from_center_size(q.center(), vec2(16.0, 16.0)), s, if on { c.ground } else { c.ink }); self.right(&z, |u| u.sense_items(s)); let line = format!("{who}, {when}"); self.explain(&z, 140 + s as u64, q, |_| Tip { near: q, title: Some(s.name().into()), lines: vec![(TipLine::Plain, line)], act: "Right-click for more." });
            fit(&p, q.right() + 9.0, q.top() + 6.0, &who, medium(12.5), c.ink, sw - 44.0); fit(&p, q.right() + 9.0, q.top() + 22.0, &when, regular(12.5), c.quiet, sw - 44.0); }
    }

    fn time(&mut self, ui: &mut Egui, r: Rect) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); p.rect_filled(r, 0.0, c.deep); let mid = r.top() + 25.0; let mut x = r.left() + 14.0; let Some(rec) = self.console.rec.take() else { return }; let (from, to) = (rec.from, rec.to);
        for (i, n) in ["Hour", "Day", "3 days", "Week"].iter().enumerate() { let w = width(&p, n, medium(13.0)) + 20.0; let b = Rect::from_min_size(pos2(x, mid - 14.0), vec2(w, 28.0)); let on = self.console.period == i; if on { p.rect_filled(b, 7.0, c.wash); } if self.hit(ui, b, ("period", n), n, Role::RadioButton, Some(on), !on).clicked() { self.console.period = i; self.console.at = None; self.console.playing = None; ctx.request_repaint() } p.text(b.center(), Align2::CENTER_CENTER, n, medium(13.0), if on { c.ink } else { c.quiet }); x += w + 2.0 }
        let word = if self.console.playing.is_some() { "Stop" } else { "Replay" }; let b = Rect::from_min_size(pos2(x + 8.0, mid - 14.0), vec2(width(&p, "Replay", medium(13.0)) + 37.0, 28.0)); if self.hit(ui, b, "replay", word, Role::Button, None, true).clicked() { self.replay(None); ctx.request_repaint() } let m = pos2(b.left() + 15.0, mid); if word == "Stop" { p.rect_filled(Rect::from_center_size(m, vec2(7.0, 7.0)), 0.5, c.ink); } else { play(&p, m, c.ink) } p.text(pos2(m.x + 12.0, mid), Align2::LEFT_CENTER, word, medium(13.0), c.ink);
        if let Some(t) = self.console.at { let n = self.sessions_at(t).len(); let words = finish::count(n, "session", "sessions"); if self.sized(ui, pos2(b.right() + 8.0, mid - 14.0), false, 28.0, &words, if self.console.sessions { Look::Full } else { Look::Edge }).clicked() { self.console.sessions = !self.console.sessions; ctx.request_repaint() } if self.console.sessions { self.sessions_card(ui, pos2(b.right() + 8.0, r.top() - 8.0), t) } }

        let g = Rect::from_min_max(pos2(r.left() + 96.0, r.top() + 46.0), pos2(r.right() - 24.0, r.bottom() - 4.0)); let sx = |t: u64| g.left() + (t.saturating_sub(from)) as f32 / (to - from).max(1) as f32 * g.width();
        for (n, y) in [("CPU", 67.0), ("GPU", 103.0), ("Memory", 135.0), ("Mic", 156.0), ("Camera", 171.0), ("Screen", 186.0), ("Context", 206.0), ("Sessions", 231.0)] { p.text(pos2(r.left() + 24.0, r.top() + y), Align2::LEFT_CENTER, n, regular(12.5), c.quiet); }
        let gap = [900u64, 4 * 3600, 86_400, 86_400][self.console.period]; let off = finish::offset(to); let mut t = ((from as i64 + off) as u64).div_ceil(gap) * gap; while (t as i64 - off) < to as i64 { let u = (t as i64 - off) as u64; t += gap; let x = sx(u); if x > g.right() - 60.0 || x < g.left() + 4.0 { continue } p.line_segment([pos2(x, g.top() + 6.0), pos2(x, g.top() + 197.0)], Stroke::new(1.0, c.edge)); p.text(pos2(x + 6.0, g.top() + 210.0), Align2::LEFT_CENTER, if self.console.period >= 2 { finish::weekday(finish::day(u)).to_string() } else { clock(u, self.os) }, regular(11.5), c.quiet); }
        for (n, (v, y, h, w)) in [(&rec.c, 6.0, 30.0, 1.3), (&rec.g, 42.0, 30.0, 1.3), (&rec.m, 78.0, 22.0, 2.2)].into_iter().enumerate() {
            let base = g.top() + y + h; let pt = |i: usize| pos2(g.left() + i as f32 / (STEPS - 1) as f32 * g.width(), base - v[i].min(100.0) / 100.0 * h); let mut i = 0;
            while i < STEPS { if v[i].is_nan() { i += 1; continue } let a = i; while i < STEPS && !v[i].is_nan() { i += 1 } let pts: Vec<Pos2> = (a..i).map(pt).collect(); let mut fill = egui::Mesh::default(); for q in &pts { let n = fill.vertices.len() as u32; fill.colored_vertex(*q, c.wash); fill.colored_vertex(pos2(q.x, base), c.wash); if n > 0 { fill.add_triangle(n - 2, n - 1, n); fill.add_triangle(n - 1, n, n + 1); } } p.add(fill); if pts.len() > 1 { p.add(Shape::line(pts.clone(), Stroke::new(w, c.strong))); }
                // Where it was nearly all in use the line is heavier too, so the color is never the only sign.
                let level = |i: usize| strain(n, v[i], rec.p[i]); let mut j = a; while j < i { let l = level(j); let k = j; while j < i && level(j) == l { j += 1 } if l != Level::Fine { let mut q = pts[k.saturating_sub(1).max(a) - a..j - a].to_vec(); if q.len() < 2 { q.insert(0, q[0] - vec2(1.0, 0.0)) } p.add(Shape::line(q, Stroke::new(w + 0.8, if l == Level::Critical { c.very } else { c.heavy }))); } } }
        }
        for (k, y) in SENSES { let list: Vec<&Stretch> = self.v.stretches.iter().filter(|u| k.is(&u.uses) && u.to >= from && u.from <= to).collect(); let y = g.top() + y; let dot = |a: f32, b: f32| { let a = a.max(g.left()).min(g.right() - 7.0); p.rect_filled(Rect::from_min_size(pos2(a, y - 3.5), vec2((b.min(g.right()) - a).max(7.0), 7.0)), 3.5, c.felt); };
            for u in &list { dot(sx(u.from), sx(u.to)) } let now = self.v.privacy.iter().flatten().any(|u| k.is(&u.uses)); if now { dot(g.right(), g.right()) }
            // An empty row would say that nobody used it.
            if list.is_empty() && !now { if let Some(w) = self.unseen(k) { p.rect_filled(Rect::from_min_size(pos2(g.left(), y - 7.0), vec2(width(&p, w, regular(11.5)) + 6.0, 14.0)), 0.0, c.deep); p.text(pos2(g.left(), y), Align2::LEFT_CENTER, w, regular(11.5), c.quiet); } } }

        // The fullest context of any session, and how many there were. A stretch waiting for approval is the heavy part.
        self.load_sessions(); if let Some((_, all)) = &self.console.kept { let crowd = all.iter().map(|m| m.x.len()).max().unwrap_or(0).max(4) as f32; let gap = ((to - from) / 40).max(150); let wide = (60.0 / (to - from).max(1) as f32 * g.width()).max(1.0) + 0.5; let mut line: Vec<Pos2> = vec![]; let mut last = 0; let mut shapes = vec![]; let mut near: Vec<(Pos2, Pos2, Color32)> = vec![]; let mut done = |l: &mut Vec<Pos2>| if l.len() > 1 { shapes.push(Shape::line(std::mem::take(l), Stroke::new(1.3, c.strong))) } else { l.clear() };
            for m in all.iter().filter(|m| (from..=to).contains(&m.t)) { let x = sx(m.t); match m.x.iter().filter_map(|n| n.c).max() { Some(v) => { if m.t - last > gap { done(&mut line) } let q = pos2(x, g.top() + 169.0 - 18.0 * v.min(100) as f32 / 100.0); if v >= 75 { near.push((line.last().copied().unwrap_or(q - vec2(1.0, 0.0)), q, if v >= 90 { c.very } else { c.heavy })) } line.push(q); last = m.t } None => done(&mut line) }
                let n = m.x.len() as f32; let held = m.x.iter().filter(|n| n.e == "approval").count() as f32; for (n, col) in [(n, c.line), (held, c.heavy)] { if n > 0.0 { let h = 16.0 * n / crowd; p.rect_filled(Rect::from_min_size(pos2(x, g.top() + 193.0 - h), vec2(wide.min(g.right() - x).max(0.5), h)), 0.0, col); } } }
            done(&mut line); p.extend(shapes); for (a, b, col) in near { p.line_segment([a, b], Stroke::new(2.0, col)); } }

        // going to a moment
        let area = Rect::from_min_max(g.min, pos2(g.right(), g.bottom() - 20.0)); let q = ui.interact(area, Id::unique("time"), Sense::click_and_drag()); let here = self.console.at.unwrap_or(to); let t_at = |x: f32| from + (((x - g.left()) / g.width()).clamp(0.0, 1.0) as f64 * (to - from) as f64) as u64; let said = if self.console.at.is_none() { "now".to_string() } else { self.when(here) };
        let watched = self.console.at.map_or(vec![], |t| self.watchers(t, 5)); q.widget_info(|| WidgetInfo::slider(true, here as f64, if watched.is_empty() { format!("Moment to look at: {said}") } else { format!("Moment to look at: {said}. {}", watched.join(". ")) })); if q.has_focus() { p.rect_stroke(area.expand(2.0), 7.0, Stroke::new(2.0, c.ink), StrokeKind::Inside); ctx.memory_mut(|m| m.set_focus_lock_filter(q.id, egui::EventFilter { horizontal_arrows: true, ..Default::default() })); let d = (to - from) / 250; for (k, by) in [(Key::ArrowLeft, -(d as i64)), (Key::ArrowRight, d as i64)] { if ctx.input_mut(|i| i.consume_key(Modifiers::NONE, k)) { self.go_to((here as i64 + by).max(from as i64) as u64, to) } } }
        if q.clicked() || q.dragged() { q.request_focus(); if let Some(m) = q.interact_pointer_pos() { self.go_to(t_at(m.x), to) } }
        let point = q.hover_pos().filter(|_| self.console.playing.is_none() && self.menu.is_none()).map(|m| t_at(m.x)); let look = point.or(self.console.at); let menu_at = q.interact_pointer_pos().map_or(here, |m| t_at(m.x)); self.right(&q, |s| s.time_items(menu_at));
        if let Some(t) = point { let x = sx(t); p.line_segment([pos2(x, g.top() + 6.0), pos2(x, g.top() + 197.0)], Stroke::new(1.0, c.quiet)); let who = self.watchers(t, ((to - from) as f32 / g.width().max(1.0) * 7.0) as u64); if !who.is_empty() { let near = Rect::from_center_size(pos2(x, g.top() + 104.0), vec2(8.0, 8.0)); self.explain(&q, 190, near, |_| Tip { near, title: None, lines: who.into_iter().map(|w| (TipLine::Plain, w)).collect(), act: "Right-click for more." }); } }      // the time and readings above are of the pointer's moment, not of the handle's
        let x = sx(self.console.at.unwrap_or(to)); let bar = Rect::from_center_size(pos2(x.min(g.right() - 0.8), g.top() + 100.5), vec2(1.5, 197.0)); p.rect_filled(bar, 0.0, c.ink); p.rect_filled(Rect::from_center_size(pos2(x.min(g.right() - 4.0).max(g.left() + 4.0), g.top() + 89.0), vec2(8.0, 20.0)), 3.0, c.ink);

        // where something crashed
        let list = self.v.reports.clone(); let mut all: Vec<(usize, u64)> = list.iter().enumerate().flat_map(|(i, k)| k.each.iter().map(move |s| (i, s.at))).filter(|(_, t)| *t >= from && *t <= to).collect(); all.sort_by_key(|(i, t)| (!list[*i].system, std::cmp::Reverse(*t)));      // the computer itself first, so it is never hidden under an app
        let mut put: Vec<(Rect, Vec<(usize, u64)>)> = vec![]; for (i, t) in all { let b = Rect::from_center_size(pos2(sx(t), r.top() + 60.0), vec2(30.0, 26.0)); match put.iter_mut().find(|(o, _)| (o.center().x - b.center().x).abs() < 30.0) { Some((_, v)) => v.push((i, t)), None => put.push((b, vec![(i, t)])) } }
        for (n, (b, near)) in put.into_iter().enumerate() { let (i, t) = near[0]; let whole = list[i].system; let mut words: Vec<String> = vec![]; let mut met = vec![]; for (i, t) in &near { if !met.contains(i) { met.push(*i); let n = near.iter().filter(|o| o.0 == *i).count(); words.push(format!("{}{}, {}", list[*i].title, if n > 1 { format!(" {n} times") } else { String::new() }, self.when(*t))) } }
            p.rect_filled(b, 7.0, if whole { c.very } else { c.heavy }); let z = self.hit(ui, b, ("crash", n), &words.join(". "), Role::Button, None, false); let m = b.center(); let st = Stroke::new(1.8, c.deep);
            if whole { for s in [-1.0, 1.0] { p.add(Shape::line(vec![m + vec2(8.0 * s, 1.8 * -s), m + vec2(4.6 * s, 1.8 * -s), m + vec2(2.4 * s, 0.6 * -s), m + vec2(2.6 * s, 3.0 * s)], st)); } }
            else { p.add(Shape::line(std::iter::once(-8.0).chain((-8..=8).map(|j| j as f32 / 2.0)).chain([8.0]).map(|x: f32| m + vec2(x, -2.0 + if x.abs() < 4.0 { 5.0 * (x / 4.0 * std::f32::consts::FRAC_PI_2).cos().powi(2) } else { 0.0 })).collect(), st)); }
            if z.clicked() { self.run(&ctx, Do::OpenReport(i)) } self.right(&z, |s| s.time_items(t)); self.explain(&z, 200 + n as u64, b, |_| Tip { near: b, title: None, lines: words.into_iter().take(4).map(|w| (TipLine::Plain, w)).collect(), act: "Click for its report. Right-click for more." }); }

        self.console.rec = Some(rec); let (word, cpu, gpu, mem) = match look.and_then(|t| Some((t, self.sample_at(t)?))) { Some((t, s)) => (self.when(t), s.c, Some(s.g), s.m), None => ("Now".into(), self.v.now.cpu_percent, self.v.now.gpu_percent, self.v.now.memory_percent) }; let mut x = r.right() - 24.0;
        for (s, f) in [(format!("Memory {mem}%"), regular(13.0)), (gpu.map_or("GPU \u{2013}".into(), |g| format!("GPU {g}%")), regular(13.0)), (format!("CPU {cpu}%"), regular(13.0)), (word, medium(13.0))] { x = p.text(pos2(x, mid), Align2::RIGHT_CENTER, s, f, c.ink).left() - 18.0 }
    }
    /// What each agent session was doing at a moment, read once a minute at most.
    fn sessions_at(&mut self, t: u64) -> Vec<Note> { self.load_sessions(); sessions::at(&self.console.kept.as_ref().unwrap().1, t).to_vec() }
    fn limits_at(&mut self, t: u64) -> Vec<Mark> { self.load_sessions(); sessions::limits_at(&self.console.kept.as_ref().unwrap().1, t) }
    fn load_sessions(&mut self) {
        let (from, to) = self.span(); let key = (self.console.period, to / if self.console.period == 0 { 60 } else { 300 });
        if self.console.kept.as_ref().is_none_or(|k| k.0 != key) { self.console.kept = Some((key, self.act.sessions(from.saturating_sub(150), to))) }
    }
    /// The sessions of that moment in a card, its lower left corner at `at`.
    fn sessions_card(&mut self, ui: &Egui, at: Pos2, t: u64) {
        let c = self.c; let list = self.sessions_at(t); let title = format!("Agent sessions, {}", self.when(t)); let w = 440.0; let row = 62.0; let h = 78.0 + (list.len().clamp(1, 4) as f32) * row; let card = Rect::from_min_size(pos2(at.x, at.y - h), vec2(w, h));
        egui::Area::new(Id::unique("sessions")).order(egui::Order::Middle).fixed_pos(card.min).show(ui.ctx(), |ui| {
            let p = ui.painter().clone(); let p = p.with_clip_rect(card.expand(40.0)); ui.interact(card, Id::unique("sessions-card"), Sense::click()); shade(&p, card); p.rect(card, 10.0, c.card, Stroke::new(1.0, c.edge), StrokeKind::Inside);
            fit(&p, card.left() + 16.0, card.top() + 22.0, &title, medium(14.0), c.ink, w - 32.0); let inner = Rect::from_min_max(card.min + vec2(16.0, 40.0), card.max - vec2(8.0, 34.0));
            if list.is_empty() { para(&p, inner.min, "No session was reporting then. docs/HEALTH.md says how to connect one.", regular(13.0), c.quiet, w - 32.0); }
            let mut u = ui.new_child(egui::UiBuilder::new().max_rect(inner)); egui::ScrollArea::vertical().id_salt("sessions").show(&mut u, |ui| for n in &list {
                let (r, x) = ui.allocate_exact_size(vec2(w - 36.0, row), Sense::hover()); let p = ui.painter(); let mb = n.mb.map_or("Memory unknown".to_string(), size); let shared = match n.o { 0 => String::new(), o => format!("shared with {} more", o) };
                x.widget_info(|| WidgetInfo::labeled(Role::Label, true, format!("{}, {}, {}, {mb}{}{shared}", n.name(), n.state(), n.tokens(), if n.o > 0 { " " } else { "" })));
                fit(p, r.left(), r.top() + 10.0, &n.name(), medium(13.0), c.ink, 270.0); p.text(pos2(r.right() - 6.0, r.top() + 10.0), Align2::RIGHT_CENTER, &mb, medium(13.0), c.ink); p.text(pos2(r.right() - 6.0, r.top() + 28.0), Align2::RIGHT_CENTER, &shared, regular(12.0), c.quiet);
                fit(p, r.left(), r.top() + 28.0, &n.state(), regular(12.5), c.ink, 270.0); fit(p, r.left(), r.top() + 45.0, &n.tokens(), regular(12.5), c.quiet, w - 44.0);
            });
            p.text(pos2(card.left() + 16.0, card.bottom() - 18.0), Align2::LEFT_CENTER, "Memory is the agent\u{2019}s program and everything it started.", regular(12.0), c.quiet);
        });
    }
    fn go_to(&mut self, t: u64, to: u64) { self.console.playing = None; self.console.at = (t + (SPAN[self.console.period] / 400) < to).then_some(t) }

    // ---- what happened while nobody looked, and what crashed

    fn history_view(&mut self, ui: &mut Egui, r: Rect) {
        let pick = self.pick(ui, pos2(r.right() - 40.0, r.top() + 27.0), "History", &[("Summary", None), ("Crash reports", None)], Some(self.console.crashes as usize)); if let Some(i) = pick { self.console.crashes = i == 1; self.console.snapped = None }
        if self.console.crashes { return self.reports_view(ui, r) } if !std::mem::replace(&mut self.console.visited, true) && self.console.period == 0 { self.console.period = 1; self.record() }
        self.load_sessions(); let key = self.console.kept.as_ref().unwrap().0; if self.console.told.as_ref().is_none_or(|t| t.0 != key) { let all = &self.console.kept.as_ref().unwrap().1; let from = self.span().0; let all: Vec<Moment> = all.iter().filter(|m| m.t >= from).cloned().collect(); let v = self.console.rec.as_ref().map_or(vec![], |r| r.all.clone()); self.console.told = Some((key, insight::stories(&all), insight::slowdowns(&v, &all), insight::ceilings(&all))) }
        let (_, stories, slow, limits) = self.console.told.clone().unwrap(); let (from, to) = self.span(); let crashes = self.v.reports.iter().flat_map(|x| &x.each).filter(|s| s.at >= from && s.at <= to).count() as u64; let (c, p) = (self.c, ui.painter().clone()); let deep = Rect::from_min_max(pos2(r.left(), r.bottom() - RECORD), r.max);
        p.text(r.min + vec2(40.0, 44.0), Align2::LEFT_CENTER, ["In the last hour", "In the last day", "In the last three days", "In the last week"][self.console.period], light(29.0), c.ink); let h = para(&p, r.min + vec2(40.0, 66.0), &insight::summary(&stories, &limits, crashes), regular(14.0), c.quiet, (r.width() - 80.0).min(640.0)); let top = r.top() + 66.0 + h + 18.0; let half = (r.width() - 116.0) / 2.0;
        for i in 0..2 { let x = r.left() + 40.0 + i as f32 * (half + 36.0); let b = Rect::from_min_max(pos2(x, top), pos2(x + half, deep.top() - 6.0)); if b.height() < 30.0 { continue } let mut u = ui.new_child(egui::UiBuilder::new().max_rect(b)); self.titled(&mut u, ["Slowdowns", "Sessions"][i], "");
            egui::ScrollArea::vertical().id_salt(("history", i)).auto_shrink([false, false]).show(&mut u, |ui| if i == 0 {
                if slow.is_empty() { self.words(ui, "The computer never ran short of memory or processor for long.", regular(13.0), c.quiet) } for s in &slow { let when = self.when(s.from); let y = ui.cursor().top(); self.pair(ui, &s.title, &when, true); self.words(ui, &s.detail, regular(12.5), c.quiet); let b = Rect::from_min_max(pos2(x - 6.0, y - 2.0), pos2(x + half - 4.0, ui.cursor().top() + 4.0)); if self.hit(ui, b, ("slow", s.from), &format!("{}, {when}. {}", s.title, s.detail), Role::Button, None, true).clicked() { self.go_to(s.from, to) } ui.add_space(10.0) }
                if !slow.is_empty() { self.words(ui, "Growth just before is measured. That it was the cause is a guess.", regular(12.0), c.quiet) }
                if !limits.is_empty() { ui.add_space(12.0); self.titled(ui, "Subscription limits", "") } for l in limits.iter().take(12) { self.pair(ui, &l.title(), &l.full.map_or(String::new(), |t| self.when(t)), true); let w = l.words(self.v.time, |t| self.when(t)); self.words(ui, &w, regular(12.5), c.quiet); ui.add_space(10.0) }
            } else { if stories.is_empty() { self.words(ui, "No session reported in this time. docs/HEALTH.md says how to connect one.", regular(13.0), c.quiet) } for s in stories.iter().take(30) { self.pair(ui, &s.name, &insight::span((s.to - s.from).max(60)), true); self.words(ui, &s.words(), regular(12.5), c.quiet); ui.add_space(10.0) } }); }
        self.time(ui, deep);
    }

    // ---- what crashed

    fn reports_view(&mut self, ui: &mut Egui, r: Rect) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let o = r.min; let all = self.v.reports.clone(); let kind = self.os.computer(); let sys: u64 = all.iter().filter(|x| x.system).map(|x| x.times).sum(); let apps: u64 = all.iter().filter(|x| !x.system).map(|x| x.times).sum(); let times = |n: u64| if n == 1 { "once".into() } else { format!("{n} times") };
        self.heading(&p, o, &if sys == 0 { format!("Your {kind} hasn\u{2019}t crashed this week") } else { format!("Your {kind} crashed {} this week", times(sys)) }, &if apps == 0 { "No apps crashed either.".into() } else { format!("Apps crashed {}.", times(apps)) }.replace("either", if sys == 0 { "either" } else { "" }).replace(" .", "."));
        let today = finish::day(self.v.time); let days: Vec<i64> = (0..7).map(|i| today - 6 + i).collect(); let count = |d: i64, system: bool| all.iter().filter(|x| x.system == system).flat_map(|x| &x.each).filter(|s| finish::day(s.at) == d).count(); let marks: Vec<lines::Day> = days.iter().map(|d| if count(*d, true) > 0 { lines::Day::Whole } else if count(*d, false) > 0 { lines::Day::App } else { lines::Day::Fine }).collect(); let began = *self.console.snapped.get_or_insert(self.now); let age = if self.moving() { (self.now - began) as f32 } else { 9.0 }; if age < 3.0 && self.moving() { ctx.request_repaint_after_secs(lines::FRAME as f32) }
        lines::week(&p, Rect::from_min_size(o + vec2(0.0, 102.0), vec2(r.width(), 116.0)), &marks, age, 2.4, c.strong, c.very); let col = r.width() / 7.0;
        for (i, d) in days.iter().enumerate() {
            let name = if *d == today { "Today" } else { finish::weekday(*d) }; let w = width(&p, name, regular(13.0)) + 28.0; let b = Rect::from_center_size(o + vec2(col * (i as f32 + 0.5), 225.0), vec2(w, 30.0)); let on = self.console.day == Some(i); if on { p.rect_filled(b, 8.0, c.wash); }
            let (sys, apps) = (count(*d, true), count(*d, false)); let again = |n: usize| match n { 1 => String::new(), 2 => " twice".into(), n => format!(" {n} times") }; let mut said = vec![]; if sys > 0 { said.push(format!("{kind} crashed{}", again(sys))) } if apps > 0 { said.push(if apps == 1 { "1 app crash".into() } else { format!("{apps} app crashes") }) }
            if self.hit(ui, b, ("day", i), &format!("{name}, {}", if said.is_empty() { "nothing crashed".into() } else { said.join(", ") }), Role::Button, Some(on), true).clicked() { self.console.day = if on { None } else { Some(i) }; self.console.report = 0; self.console.raw = false }
            p.text(b.center(), Align2::CENTER_CENTER, name, regular(13.0), if on || !said.is_empty() { c.ink } else { c.quiet });
            for (j, s) in said.iter().enumerate() { p.text(pos2(b.center().x, b.bottom() + 7.0 + 15.0 * j as f32), Align2::CENTER_CENTER, s, regular(11.5), if j == 0 && sys > 0 { c.ink } else { c.quiet }); }
        }
        let list: Vec<Report> = all.iter().filter_map(|x| match self.console.day { Some(d) => x.only(|t| finish::day(t) == days[d]), None => Some(x.clone()) }).collect(); let sel = self.console.report.min(list.len().saturating_sub(1)); let mut y = o.y + 286.0;
        if list.is_empty() { p.text(pos2(o.x + 40.0, y + 20.0), Align2::LEFT_CENTER, if self.console.day.is_some() { "No crashes that day." } else { "Nothing to show." }, regular(14.0), c.ink); return }
        let fits = (((r.bottom() - y) / 42.0) as usize).max(1); let skip = sel.saturating_sub(fits - 1);
        for (i, x) in list.iter().enumerate().skip(skip).take(fits) { let b = Rect::from_min_size(pos2(o.x + 28.0, y), vec2(330.0, 40.0)); y += 42.0; let on = i == sel; if on { p.rect_filled(b, 9.0, c.wash); } let when = format!("{}{}", self.when(x.latest), match x.times { 1 => String::new(), 2 => ", twice".into(), n => format!(", {n} times") }); let z = self.hit(ui, b, ("report", i), &format!("{}, {when}", x.title), Role::Button, Some(on), !on); if z.clicked() { self.console.report = i; self.console.raw = false; self.console.snapped = None } self.right(&z, |s| s.report_items(x)); let w = p.text(pos2(b.right() - 12.0, b.center().y), Align2::RIGHT_CENTER, when, regular(13.0), c.quiet).width(); fit(&p, b.left() + 12.0, b.center().y, &x.title, medium(14.0), c.ink, 300.0 - w); }
        let x = &list[sel]; let q = pos2(o.x + 414.0, o.y + 286.0); let w = r.right() - q.x - 60.0; fit(&p, q.x, q.y + 13.0, &x.title, medium(20.0), c.ink, w); let h = para(&p, q + vec2(0.0, 35.0), &x.explanation, regular(14.5), c.ink, w.min(560.0)); let by = q.y + 35.0 + h + 18.0; let mut bx = q.x;
        if let Some(h) = self.helper() { let b = self.sized(ui, pos2(bx, by), false, 34.0, &format!("Investigate with {h}"), Look::Full); if b.clicked() { self.run(&ctx, Do::Investigate(h, x.file.clone())) } self.right(&b, |s| s.investigators(x)); bx = b.rect.right() + 8.0 }
        let b = self.sized(ui, pos2(bx, by), false, 34.0, self.os.files(), Look::Edge); if b.clicked() { self.run(&ctx, Do::ShowFile(x.file.clone())) } if self.sized(ui, pos2(b.rect.right() + 8.0, by), false, 34.0, if self.console.raw { "Hide technical details" } else { "Technical details" }, Look::Plain).clicked() { self.console.raw = !self.console.raw }
        if self.console.raw { let b = Rect::from_min_max(pos2(q.x, by + 52.0), pos2(r.right() - 40.0, r.bottom() - 28.0)); p.rect_filled(b, 10.0, c.deep); let s = self.act.report_text(&x.file).unwrap_or("This report can\u{2019}t be read any more.".into()); let mut u = ui.new_child(egui::UiBuilder::new().max_rect(b.shrink2(vec2(16.0, 14.0)))); egui::ScrollArea::vertical().show(&mut u, |u| { u.add(egui::Label::new(egui::RichText::new(s).monospace().size(11.5).color(c.ink)).wrap().selectable(true)); }); }
    }
    pub(super) fn heading(&self, p: &Painter, o: Pos2, title: &str, note: &str) { p.text(o + vec2(40.0, 44.0), Align2::LEFT_CENTER, title, light(29.0), self.c.ink); p.text(o + vec2(40.0, 75.0), Align2::LEFT_CENTER, note, regular(14.0), self.c.quiet); }
}
#[cfg(test)] mod tests {
    use super::*;
    #[test] fn lines_are_at_true_scale() {
        let gb = |g: f64| (g * 1024.0) as u64; let (l, lit) = bundles(vec![("Big".into(), gb(8.0)), ("Small".into(), gb(1.0))], gb(16.0), gb(64.0)); assert_eq!(lit, 64); assert_eq!((l[0].n, l[1].n, l[2].name.as_str(), l[2].n), (32, 4, "The system", 28)); assert_eq!(l.iter().map(|b| b.n).sum::<usize>(), lit);
        let (l, lit) = bundles((0..40).map(|i| (format!("a{i}"), 2048)).collect(), gb(32.0), gb(64.0)); assert_eq!(lit, 128); assert!(l.iter().map(|b| b.n).sum::<usize>() <= lit && l.windows(2).all(|w| w[0].first + w[0].n == w[1].first)); assert_eq!(l.last().unwrap().name, "30 smaller apps");      // apps that share memory add up to more than is used
        assert_eq!(bundles(vec![], 0, 0).1, 0);
    }
}
