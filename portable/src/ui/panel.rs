//! The panel by the clock: how the computer is, who is listening, and every app as a line.
use super::{finish::{self, light, medium, regular, size}, lines::{self, Felt, Line}, *};
use std::collections::{BTreeMap, HashSet};

pub struct State { pub by: By, pub app: Option<String>, pub open: HashSet<Kind>, pub more: bool, pub key: bool, pub sense: Option<Sense4>, pub leaving: bool, pub clip: Option<Rect>}
impl State { pub fn new(_: &Settings) -> State { State { by: By::Memory, app: None, open: HashSet::new(), more: false, key: false, sense: None, leaving: false, clip: None } } }
const CAP: usize = 9;
const W: f32 = 316.0;
/// How far in an app sits inside an open group, and the space before and after the group's tray.
const STEP: f32 = 20.0; const LEAD: f32 = 10.0; const AFTER: f32 = 20.0;

/// One part of the list, and how tall it is.
enum Row { App(AppView, Option<Kind>), Cord(Kind, Vec<AppView>), More(usize) }
pub fn load(a: &AppView) -> f32 { a.cpu_percent.max(a.gpu_percent) as f32 }
/// Very heavy at half the memory; heavy at a quarter, or when half the processor is busy. The same as everywhere else in TheGuard.
pub fn weight(a: &AppView, total_mb: u64) -> Level { let m = a.memory_mb * 100 / total_mb.max(1); if m >= 50 { Level::Critical } else if m >= 25 || load(a) >= 50.0 { Level::Strained } else { Level::Fine } }
pub fn doing(s: Sense4) -> &'static str { [" is listening", " is using the camera", " sees your screen", " is following your keys"][s as usize] }

impl Ui {
    pub fn worth(&self, a: &AppView) -> u64 { match self.panel.by { By::Memory => a.memory_mb, By::Cpu => a.cpu_percent, By::Gpu => a.gpu_percent } }
    fn figure(&self, v: u64) -> String { if self.panel.by == By::Memory { size(v) } else { format!("{}%", v.min(100)) } }
    fn rows(&self) -> Vec<Row> {
        let mut all: Vec<AppView> = self.v.apps.iter().cloned().collect(); all.sort_by_key(|a| (!a.paused, std::cmp::Reverse(self.worth(a)), std::cmp::Reverse(a.memory_mb)));
        if !self.set.grouped { let n = all.len(); let cap = if self.panel.more { n } else { CAP }; let mut v: Vec<Row> = all.into_iter().take(cap).map(|a| Row::App(a, None)).collect(); if n > CAP { v.push(Row::More(n - CAP)) } return v }
        let mut by: BTreeMap<Kind, Vec<AppView>> = BTreeMap::new(); for a in all { by.entry(a.kind).or_default().push(a) }
        let mut kinds: Vec<_> = by.into_iter().collect(); kinds.sort_by_key(|(k, l)| (*k == Kind::System, std::cmp::Reverse(l.iter().map(|a| self.worth(a)).sum::<u64>())));
        kinds.into_iter().flat_map(|(k, l)| { let open = self.panel.open.contains(&k); let kids: Vec<Row> = if open { l.iter().cloned().map(|a| Row::App(a, Some(k))).collect() } else { vec![] }; std::iter::once(Row::Cord(k, l)).chain(kids) }).collect()
    }
    fn uses(&self, app: &str) -> Vec<Sense4> { self.v.privacy.iter().flatten().filter(|u| u.app == app).filter_map(|u| Sense4::ALL.into_iter().find(|s| s.is(&u.uses))).collect() }
    /// The last hour of one app, as heights from 0 to 1, and the most it held.
    pub fn hour(&self, app: &str) -> Option<(Arc<[f32]>, u64)> {
        let from = self.v.time.saturating_sub(3600); let v: Vec<u64> = self.v.history.iter().filter(|s| s.t >= from).filter_map(|s| s.a.as_ref()).map(|a| a.get(app).copied().unwrap_or(0)).collect();
        let peak = v.iter().copied().max().filter(|p| *p > 0 && v.len() > 2)?; let step = v.len().div_ceil(72).max(1); Some((v.chunks(step).map(|c| c.iter().sum::<u64>() as f32 / c.len() as f32 / peak as f32).collect(), peak))
    }
    pub(super) fn app_tip(&self, a: &AppView) -> Tip {
        let mut l = vec![(TipLine::Thick(lines::width(a.memory_mb as f32 / 1024.0, self.v.now.total_mb as f32 / 1024.0)), format!("Thickness: {} of memory", size(a.memory_mb)))];
        l.push(if a.paused { (TipLine::Felt, "Felt: held still until you resume it".into()) } else if load(a) < 1.0 { (TipLine::Thick(1.4), "Movement: none, it is idle".into()) } else { (TipLine::Wave((1.0 + load(a) * 0.16).min(5.5)), format!("Movement: {}% of the {}", load(a), if a.gpu_percent > a.cpu_percent { "graphics" } else { "processor" })) });
        for s in self.uses(&a.name) { l.push((TipLine::Bead, format!("Bead: {}", ["using your microphone", "using your camera", "looking at your screen", "following your keys"][s as usize]))) }
        Tip { near: Rect::NOTHING, title: None, lines: l, act: "Click for its last hour. Right-click for more." }
    }

    pub fn panel(&mut self, ui: &mut Egui) {
        if !self.feedback.open { return self.app_list(ui); }
        let all = ui.max_rect();
        let list = Rect::from_min_size(all.min, vec2(W, all.height()));
        ui.scope_builder(egui::UiBuilder::new().max_rect(list).disabled(), |ui| self.app_list(ui));
        self.height = self.height.max(624.);
        if all.width() >= W + 420. { self.feedback_panel(ui, all); }
    }
    fn app_list(&mut self, ui: &mut Egui) {
        let (c, all) = (self.c, ui.max_rect()); let o = all.min; let ctx = ui.ctx().clone(); let p = ui.painter().clone(); let at = |x: f32, y: f32| o + vec2(x, y);
        if !self.feedback.open { self.panel_keys(&ctx); }
        let mut y = 16.0; let (title, note) = if self.panel.leaving { ("Quit TheGuard?".into(), None) } else { (self.headline(), self.v.notice.clone().or_else(|| (self.v.level == Level::Critical).then(|| "Save your work and quit the app at the top of the list.".to_string())).or_else(|| (self.v.snoozed_until > self.v.time).then(|| format!("Warnings are snoozed until {}", finish::clock(self.v.snoozed_until, self.os))))) };
        if self.helper().is_some() && !self.panel.leaving { let b = self.sized(ui, at(W - 12.0, y), true, 28.0, "Ask", Look::Edge); if b.clicked() { self.run(&ctx, Do::Ask) } self.right(&b, |s| s.ask_items()); }
        y += 2.0 + para(&p, at(16.0, y + 1.0), &title, medium(17.5), c.ink, W - 90.0); let mut hy = y + 8.0;
        if self.panel.leaving {
            let held = self.act.held(); y += 6.0; y += para(&p, at(16.0, y), &format!("{} will start running again. After that, nothing holds an app back if memory runs out.", held.join(" and ")), regular(13.0), c.quiet, W - 32.0) + 16.0;
            let w = (W - 40.0) / 2.0; let stay = self.button(ui, Rect::from_min_size(at(16.0, y), vec2(w, 32.0)), "Stay", Look::Full); if ctx.memory(|m| m.focused()).is_none() { stay.request_focus() } if stay.clicked() { self.run(&ctx, Do::Stay) } if self.button(ui, Rect::from_min_size(at(24.0 + w, y), vec2(w, 32.0)), "Quit", Look::Edge).clicked() { self.run(&ctx, Do::ReallyQuit) }
            self.height = y + 50.0; return
        }
        if let Some(n) = note { hy = y + 4.0; hy += para(&p, at(16.0, hy), &n, regular(13.0), c.quiet, W - 32.0) + 6.0; }
        if self.v.notice.is_some() { let w = (W - 40.0) / 2.0; hy += 4.0; for (i, (n, look)) in [("Put it back", Look::Full), ("Keep the change", Look::Edge)].into_iter().enumerate() { if self.button(ui, Rect::from_min_size(at(16.0 + i as f32 * (w + 8.0), hy), vec2(w, 32.0)), n, look).clicked() { self.run(&ctx, Do::Outside(i == 1)) } } hy += 42.0 }
        y = hy.max(54.0);
        y = self.needing(ui, y, &ctx);

        // memory, processor, graphics, heat
        let n = self.v.now; let heat = match n.heat { "normal" => "Cool", "warm" => "Warm", "hot" => "Hot", "critical" => "Very hot", _ => "\u{2013}" };
        let words = [(Some(By::Memory), "Memory", format!("{}%", n.memory_percent), format!("{} of {} in use", size(n.used_mb), size(n.total_mb))), (Some(By::Cpu), "CPU", format!("{}%", n.cpu_percent), format!("{}% of the processor is busy", n.cpu_percent)),
            (Some(By::Gpu), "GPU", n.gpu_percent.map_or("\u{2013}".into(), |g| format!("{g}%")), n.gpu_percent.map_or("This computer doesn\u{2019}t say".into(), |g| format!("{g}% of the graphics is busy"))),
            (None, "Heat", heat.into(), match n.heat { "normal" => "Temperature is normal", "warm" => "Warm, which is normal when working", "hot" | "critical" => "Hot, so it has slowed down to cool", _ => "This computer doesn\u{2019}t say" }.into())];
        for (i, (by, name, word, tip)) in words.into_iter().enumerate() {
            let r = Rect::from_min_size(at(8.0 + i as f32 * 74.0, y), vec2(78.0, 51.0)); let on = by == Some(self.panel.by); let hot = i == 0 && self.v.level != Level::Fine || i == 3 && matches!(n.heat, "hot" | "critical"); if on { p.rect_filled(r, 8.0, c.wash); }
            let x = self.hit(ui, r, ("gauge", i), &format!("{name}, {tip}"), Role::Button, Some(on), !on); let ink = if hot { c.heavy } else if on { c.ink } else { c.quiet };
            p.text(r.min + vec2(8.0, 17.5), Align2::LEFT_CENTER, word, light(if heat.len() > 5 && i == 3 { 17.0 } else { 22.0 }), ink); let w = p.text(r.min + vec2(8.0, 38.5), Align2::LEFT_CENTER, name, regular(11.5), ink); if hot { mark(&p, pos2(w.right() + 8.0, w.center().y), false, ink); }
            if x.clicked() { if let Some(b) = by { self.run(&ctx, Do::Rank(b)) } else { self.run(&ctx, Do::Open(Which::Console(Tab::Now))) } } self.right(&x, |s| s.gauge_items(by));
            self.explain(&x, 100 + i as u64, r, |_| Tip { near: r, title: None, lines: vec![(if i == 0 { TipLine::Thick(5.0) } else { TipLine::Plain }, tip)], act: if by.is_some() { "Click to rank apps by it. Right-click for more." } else { "Click for live readings. Right-click for more." } });
        }
        y += 58.0;
        y = self.pressure(ui, y, &ctx);

        // who is listening or watching
        let using = |s: Sense4| self.v.privacy.iter().flatten().find(|u| s.is(&u.uses)).map(|u| u.app.clone()); let last = |s: Sense4| self.v.today.iter().filter(|u| s.is(&u.uses)).max_by_key(|u| u.last).cloned();
        let now: Vec<(Sense4, Option<String>)> = Sense4::ALL.into_iter().map(|s| (s, using(s))).collect(); let lasts: Vec<_> = Sense4::ALL.into_iter().map(last).collect();
        let pick = self.panel.sense.unwrap_or_else(|| [Sense4::Screen, Sense4::Mic, Sense4::Cam].into_iter().find(|s| now[*s as usize].1.is_some()).unwrap_or(Sense4::Mic));
        let unknown = self.v.privacy.is_none(); let who = |s: Sense4| match (&now[s as usize].1, &lasts[s as usize]) { (Some(a), _) => (format!("{a}{}", doing(s)), "now".to_string()), (None, Some(u)) => (u.app.clone(), finish::clock(u.last, self.os)), _ if s == Sense4::Keys => ("This system doesn\u{2019}t say".into(), String::new()), _ if unknown => ("Can\u{2019}t tell on this system".into(), String::new()), _ => ("Not used today".into(), String::new()) };
        let told: Vec<_> = Sense4::ALL.into_iter().map(who).collect();
        for s in Sense4::ALL { let i = s as usize; let r = Rect::from_min_size(at(11.0 + i as f32 * 28.0, y + 3.0), vec2(26.0, 26.0)); let on = now[i].1.is_some(); if on { p.rect_filled(r, 7.0, c.ink); } else if s == pick { p.rect_filled(r, 7.0, c.wash); }
            let x = self.hit(ui, r, ("sense", i), format!("{}: {} {}", s.name(), told[i].0, told[i].1).trim_end(), Role::Button, Some(s == pick), !on); if on && x.has_focus() { p.rect_stroke(r.expand(2.0), 8.0, Stroke::new(2.0, c.ink), StrokeKind::Inside); } sense_icon(&p, Rect::from_center_size(r.center(), vec2(15.0, 15.0)), s, if on { c.ground } else if s == pick { c.ink } else { c.quiet });
            if x.clicked() { self.run(&ctx, Do::Uses(s)) } self.right(&x, |u| u.sense_items(s)); let t = &told[i]; let line = match (&now[i].1, &lasts[i]) { (Some(a), _) => format!("{a} is using it now"), (None, Some(u)) => format!("{}, last at {}", u.app, t.1), _ => t.0.clone() };
            self.explain(&x, 110 + i as u64, r, |_| Tip { near: r, title: Some(s.name().into()), lines: vec![(if on { TipLine::Bead } else { TipLine::Plain }, line)], act: "Click to see who. Right-click for more." }); }
        let (a, b) = &told[pick as usize]; let tw = width(&p, b, regular(12.0)); fit(&p, o.x + 131.0, o.y + y + 16.0, a, regular(12.5), c.ink, W - 131.0 - tw - 22.0); p.text(at(W - 14.0, y + 16.0), Align2::RIGHT_CENTER, b, regular(12.0), c.quiet); y += 42.0;

        // the key
        lines::stroke(&p, vec![at(18.0, y + 9.5), at(36.0, y + 9.5)], 1.0, c.ink); lines::stroke(&p, vec![at(19.5, y + 14.0), at(34.5, y + 14.0)], 4.0, c.ink); let w = p.text(at(44.0, y + 12.0), Align2::LEFT_CENTER, "Memory", regular(12.0), c.quiet);
        let x = w.right() + 14.0; lines::stroke(&p, wave(pos2(x, o.y + y + 12.0), pos2(x + 20.0, o.y + y + 12.0), 4.0), 1.3, c.ink); p.text(pos2(x + 28.0, o.y + y + 12.0), Align2::LEFT_CENTER, "Work", regular(12.0), c.quiet);
        let b = self.sized(ui, at(W - 8.0, y), true, 24.0, if self.set.grouped { "One list" } else { "By kind" }, Look::Plain); if b.clicked() { let g = self.set.grouped; self.run(&ctx, Do::OneList(g)) }
        if self.sized(ui, pos2(b.rect.left() - 2.0, o.y + y), true, 24.0, if self.panel.key { "Hide key" } else { "Key" }, Look::Plain).clicked() { self.panel.key = !self.panel.key } y += 24.0;
        if self.panel.key { y += 6.0; y += self.whole_key(&p, at(16.0, y)); y += 6.0 }

        y = self.list(ui, y, &ctx);

        if self.sized(ui, at(8.0, y), false, 28.0, "Send feedback", Look::Plain).clicked() { self.open_feedback("") }
        let mine = concat!("Version ", env!("CARGO_PKG_VERSION")); let r = p.text(at(W - 20.0, y + 14.0), Align2::RIGHT_CENTER, mine, regular(12.0), c.quiet); ui.interact(r, Id::unique("version"), Sense::hover()).widget_info(|| WidgetInfo::labeled(Role::Label, true, mine));
        y += 30.0;
        if let Some(v) = self.v.new_version.clone() { let b = self.sized(ui, at(8.0, y + 4.0), false, 28.0, &format!("Install {v} and restart"), Look::Plain); if b.clicked() { self.run(&ctx, Do::Version) } y += 30.0 }
        y += 8.0; let b = self.sized(ui, at(8.0, y), false, 28.0, "Console", Look::Plain); if b.clicked() { self.run(&ctx, Do::Open(Which::Console(Tab::Now))) }
        let quiet = self.v.snoozed_until > self.v.time; let z = self.sized(ui, pos2(b.rect.right() + 2.0, o.y + y), false, 28.0, if quiet { "Unsnooze" } else { "Snooze" }, Look::Plain); if z.clicked() { self.run(&ctx, Do::Snooze) } self.explain(&z, 120, z.rect, |_| Tip { near: Rect::NOTHING, title: None, lines: vec![(TipLine::Plain, if quiet { "Hear warnings again" } else { "No warnings for an hour. Emergencies still act." }.into())], act: "" });
        let q = self.sized(ui, at(W - 8.0, y), true, 28.0, "Quit", Look::Plain); if q.clicked() { self.run(&ctx, Do::Quit) } self.explain(&q, 121, q.rect, |_| Tip { near: Rect::NOTHING, title: None, lines: vec![(TipLine::Plain, "Resumes anything that is paused".into())], act: "" });
        if self.sized(ui, pos2(q.rect.left() - 2.0, o.y + y), true, 28.0, "Settings", Look::Plain).clicked() { self.run(&ctx, Do::Open(Which::Console(Tab::Settings))) }
        self.height = y + 37.0;
    }
    /// Agents that can't go on without you, before anything else.
    fn needing(&mut self, ui: &mut Egui, y: f32, ctx: &egui::Context) -> f32 {
        let all = crate::insight::needs(&self.feed.live); if all.is_empty() { return y } let o = ui.max_rect().min; let most = if self.limit < 640.0 { 1 } else { 2 }; let more = all.len() > most && self.limit >= 560.0; let h = all.len().min(most) as f32 * 42.0 + if more { 28.0 } else { 0.0 } + 8.0; let r = Rect::from_min_size(o + vec2(8.0, y), vec2(W - 16.0, h)); ui.painter().rect_filled(r, 10.0, self.c.wash);
        for (i, n) in all.iter().take(most).enumerate() { let b = Rect::from_min_size(r.min + vec2(4.0, 4.0 + i as f32 * 42.0), vec2(r.width() - 8.0, 42.0)); if self.need_row(ui, b, n).clicked() && self.show_session(ctx, &n.id) { self.close = true } }
        if more && self.sized(ui, pos2(r.left() + 4.0, r.bottom() - 30.0), false, 26.0, &format!("{} more", all.len() - most), Look::Plain).clicked() { self.run(ctx, Do::Open(Which::Console(Tab::Agents))) }
        y + h + 8.0
    }
    /// The fullest context and the limit that runs out first, side by side. Clicking shows every session.
    fn pressure(&mut self, ui: &mut Egui, y: f32, ctx: &egui::Context) -> f32 {
        let o = ui.max_rect().min; let now = self.feed.now; let going = self.feed.live.iter().filter(|l| !l.over()).count(); let mb: u64 = self.v.apps.iter().filter(|a| a.kind == Kind::Ai).map(|a| a.memory_mb).sum(); let full = self.feed.live.iter().filter_map(|l| l.context.map(|c| (l, c))).max_by(|a, b| a.1.total_cmp(&b.1)).map(|(l, c)| (l.name.clone(), c));
        let limits = crate::insight::latest(self.feed.limits.clone(), now); let tight = limits.iter().max_by(|a, b| (a.used + if a.ahead(now) { 25.0 } else { 0.0 }).total_cmp(&(b.used + if b.ahead(now) { 25.0 } else { 0.0 }))).cloned(); let mut y = y;
        if (full.is_some() || tight.is_some()) && self.limit >= 560.0 { let w = if full.is_some() && tight.is_some() { (W - 44.0) / 2.0 } else { W - 32.0 }; let mut x = o.x + 16.0; let mut put = |s: &Self, ui: &mut Egui, t: &str, v: f64, note: &str, tick: Option<f64>, ahead: bool| { let mut u = ui.new_child(egui::UiBuilder::new().max_rect(Rect::from_min_size(pos2(x, o.y + y + 2.0), vec2(w, 44.0)))); s.meter(&mut u, t, v, &format!("{v:.0}%"), note, tick, ahead); x += w + 12.0 };
            if let Some((n, c)) = &full { put(self, ui, "Context", *c, n, None, false) } if let Some(l) = &tight { put(self, ui, &format!("{} {}", l.source, l.title().trim_end_matches(" limit").to_lowercase()), l.used, &l.resets.map_or("Reset not reported".into(), |r| format!("Resets in {}", crate::insight::span(r.saturating_sub(now)))), l.elapsed(now), l.ahead(now)) } y += 52.0 }
        let text = { let mut v = vec![]; match going { 0 => {} 1 => v.push("1 session".to_string()), n => v.push(format!("{n} sessions")) } if mb > 0 { v.push(format!("{} of AI apps", size(mb))) } format!("Agents   {}", v.join(", ")).trim_end().to_string() }; if self.sized(ui, o + vec2(8.0, y), false, 28.0, &text, Look::Plain).clicked() { self.run(ctx, Do::Open(Which::Console(Tab::Agents))) } y + 30.0
    }
    fn whole_key(&self, p: &Painter, o: Pos2) -> f32 {
        let c = self.c; let rows = ["Thicker holds more memory", "Moving is working", "Heavy", "Very heavy", "Felt means paused", "A bead is watching or listening", "A twist is several apps of one kind"];
        for (i, s) in rows.iter().enumerate() { let y = o.y + i as f32 * 26.0 + 9.0; let (a, b) = (pos2(o.x + 2.0, y), pos2(o.x + 56.0, y));
            match i { 0 => { lines::stroke(p, vec![a - vec2(0.0, 5.0), b - vec2(0.0, 5.0)], 1.0, c.ink); lines::stroke(p, vec![a + vec2(2.0, 3.0), b + vec2(-2.0, 3.0)], 6.0, c.ink) } 1 => lines::stroke(p, wave(a, b, 5.5), 1.4, c.ink), 2 => lines::stroke(p, vec![a, b], 4.0, c.heavy), 3 => lines::stroke(p, vec![a, b], 7.0, c.very),
                4 => { lines::stroke(p, vec![a, b], 1.4, c.quiet); p.rect_filled(Rect::from_center_size(a.lerp(b, 0.5), vec2(10.0, 11.0)), 2.5, c.felt); } 5 => { lines::stroke(p, vec![a, b], 1.4, c.ink); p.circle_filled(a.lerp(b, 0.5), 4.0, c.ink); } _ => for k in [3.0, -3.0] { lines::stroke(p, wave(a, b, k), 1.4, c.ink) } }
            p.text(pos2(o.x + 72.0, y), Align2::LEFT_CENTER, s, regular(12.5), c.ink); }
        rows.len() as f32 * 26.0
    }

    fn list(&mut self, ui: &mut Egui, y: f32, ctx: &egui::Context) -> f32 {
        let o = ui.max_rect().min; let rows = self.rows(); let total = self.v.now.total_mb; let gb = |m: u64| m as f32 / 1024.0;
        let thick = |a: &AppView| lines::width(gb(a.memory_mb), gb(total)); let tall = |s: &Self, r: &Row| match r { Row::App(a, _) => 36.0 + (thick(a) - 7.0).max(0.0) + if s.panel.app.as_ref() == Some(&a.name) { 128.0 } else { 0.0 }, Row::Cord(..) => 36.0, Row::More(_) => 32.0 };
        let inside = |i: usize| matches!(rows.get(i), Some(Row::App(_, Some(_)))); let begins = |i: usize| matches!(rows[i], Row::Cord(..)) && inside(i + 1); let ends = |i: usize| inside(i) && !inside(i + 1);
        let lead = |i: usize| if !begins(i) || i > 0 && ends(i - 1) { 0.0 } else if i == 0 { LEAD / 2.0 } else { LEAD }; let after = |i: usize| if ends(i) { AFTER } else { 0.0 };
        let full: f32 = 6.0 + rows.iter().enumerate().map(|(i, r)| lead(i) + tall(self, r) + after(i)).sum::<f32>(); let room = (self.limit - y - 80.0 - if self.v.new_version.is_some() { 30.0 } else { 0.0 }).max(120.0); let view = full.min(room); let r = Rect::from_min_size(pos2(o.x, o.y + y), vec2(W, view)); self.panel.clip = Some(r.intersect(ui.max_rect()));
        let mut inner = ui.new_child(egui::UiBuilder::new().max_rect(r)); inner.set_clip_rect(r.intersect(ui.clip_rect()));
        egui::ScrollArea::vertical().max_height(view).auto_shrink([false, false]).scroll_bar_visibility(if full > view + 1.0 { egui::scroll_area::ScrollBarVisibility::VisibleWhenNeeded } else { egui::scroll_area::ScrollBarVisibility::AlwaysHidden }).show(&mut inner, |ui| {
            let (space, _) = ui.allocate_exact_size(vec2(W, full), Sense::hover()); let mut top = 4.0; let mut order: Vec<Id> = vec![]; let mut cord = None; let shown = self.shown;
            for (i, row) in rows.iter().enumerate() {
                // An open group is a tray: a bar for its name, and a lighter field with its apps set in. Several open at once stay apart.
                top += lead(i); if begins(i) { let n = rows[i + 1..].iter().take_while(|r| matches!(r, Row::App(_, Some(_)))).count(); let high: f32 = rows[i..=i + n].iter().map(|r| tall(self, r)).sum(); let t = Rect::from_min_size(space.min + vec2(8.0, top - 2.0), vec2(W - 16.0, high + 10.0)); ui.painter().rect_filled(t, 10.0, self.c.wash); ui.painter().rect_filled(Rect::from_min_size(t.min, vec2(t.width(), 34.0)), egui::CornerRadius { nw: 10, ne: 10, sw: 0, se: 0 }, self.c.wash); ui.painter().rect_stroke(t, 10.0, Stroke::new(1.0, self.c.edge), StrokeKind::Inside); }
                let h = tall(self, row); let key = match row { Row::App(a, _) => a.name.clone(), Row::Cord(k, _) => format!("kind {k:?}"), Row::More(_) => "more".into() }; let id = lines::id(&key);
                let ty = if self.still { top } else { ctx.animate_value_with_time(Id::unique(("top", &key)), top, 0.18) }; let r = Rect::from_min_size(space.min + vec2(0.0, ty), vec2(W, h));
                match row {
                    Row::App(a, from) => { let from = from.and(cord); order.push(self.app_row(ui, r, a, id, from, thick(a), shown)) }
                    Row::Cord(k, l) => { cord = Some(r.top() + 32.0); order.push(self.cord_row(ui, r, *k, l, id, shown)) }
                    Row::More(n) => { let b = self.sized(ui, r.min + vec2(8.0, 2.0), false, 28.0, &if self.panel.more { "Show fewer".to_string() } else { format!("Show {n} more") }, Look::Plain); if b.clicked() { self.panel.more = !self.panel.more } order.push(b.id) }
                }
                top += h + after(i);
            }
            // Up and Down move from row to row, not to the small buttons beside them.
            let at = ctx.memory(|m| m.focused()).and_then(|f| order.iter().position(|i| *i == f)); let step = ctx.input_mut(|i| if i.consume_key(Modifiers::NONE, Key::ArrowDown) { 1i32 } else if i.consume_key(Modifiers::NONE, Key::ArrowUp) { -1 } else { 0 });
            if step != 0 && !order.is_empty() { let to = match at { Some(i) => (i as i32 + step).clamp(0, order.len() as i32 - 1), None => 0 } as usize; ctx.memory_mut(|m| m.request_focus(order[to])) }
        });
        y + view
    }
    fn app_row(&mut self, ui: &mut Egui, r: Rect, a: &AppView, id: u64, from: Option<f32>, w: f32, shown: u64) -> Id {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let inset = if from.is_some() { STEP } else { 0.0 }; let mid = r.top() + 16.5; let open = self.panel.app.as_ref() == Some(&a.name); let heavy = weight(a, self.v.now.total_mb); let can = a.can_pause || a.paused;
        let color = if a.paused { c.line } else { match heavy { Level::Critical => c.very, Level::Strained => c.heavy, _ if gb1(a.memory_mb) > 1.0 || load(a) > 4.0 => c.strong, _ => c.line } }; let color = if shown == id && !a.paused && heavy == Level::Fine { c.ink } else { color };
        let value = if !a.paused { self.figure(self.worth(a)) } else if let Some(b) = &a.paused_by { format!("Paused by {b}") } else { format!("Paused, {}", size(a.memory_mb)) };
        let name = format!("{}, {value}{}{}", a.name, match heavy { _ if a.paused => "", Level::Critical => ", very heavy", Level::Strained => ", heavy", _ => "" }, if load(a) >= 1.0 && !a.paused { format!(", working at {}%", load(a)) } else { String::new() });
        let hit = Rect::from_min_max(pos2(r.left() + 8.0 + inset, r.top()), pos2(r.right() - 40.0, r.top() + 36.0)); let space = ctx.memory(|m| m.has_focus(Id::unique(("tg", ("app", id))))) && ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Space));
        let x = self.hit(ui, hit, ("app", id), &name, Role::Button, Some(open), false); if x.has_focus() { ctx.memory_mut(|m| m.set_focus_lock_filter(x.id, egui::EventFilter { vertical_arrows: true, escape: true, ..Default::default() })) }
        if space && can { self.run(&ctx, if a.paused { Do::Resume(a.name.clone()) } else { Do::Pause(a.name.clone()) }) } else if x.clicked() { self.run(&ctx, Do::Hour(a.name.clone())) }
        self.right(&x, |s| s.app_items(&a.name, true, false)); if !open { let near = Rect::from_min_max(r.min, pos2(r.right(), r.top() + 36.0 + (w - 7.0).max(0.0))); self.explain(&x, id, near, |s| s.app_tip(a)); }
        self.icon(&p, Rect::from_center_size(pos2(r.left() + 24.5 + inset, mid), vec2(17.0, 17.0)), a);
        let mut right = r.right() - 40.0; let vw = width(&p, &value, regular(12.5)); p.text(pos2(right, mid), Align2::RIGHT_CENTER, &value, regular(12.5), c.quiet); right -= vw + 8.0; if !a.paused && heavy != Level::Fine { mark(&p, pos2(right - 5.0, mid), heavy == Level::Critical, color); right -= 16.0 }
        fit(&p, r.left() + 42.0 + inset, mid, &a.name, regular(13.0), c.ink, right - r.left() - 48.0 - inset);
        if can { let b = Rect::from_center_size(pos2(r.right() - 22.0, mid), vec2(28.0, 26.0)); let word = format!("{} {}", if a.paused { "Resume" } else { "Pause" }, a.name); let q = self.hit(ui, b, ("pause", id), &word, Role::Button, None, true); if a.paused { play(&p, b.center(), c.ink) } else { bars(&p, b.center(), c.ink) }
            if q.clicked() { self.run(&ctx, if a.paused { Do::Resume(a.name.clone()) } else { Do::Pause(a.name.clone()) }) } self.right(&q, |s| s.app_items(&a.name, true, false)); let near = Rect::from_min_max(r.min, pos2(r.right(), r.top() + 36.0)); let on = a.paused; self.explain(&q, id ^ 1, near, |_| Tip { near, title: Some(word), lines: vec![(TipLine::Plain, if on { "It carries on from where it was." } else { "Calls and downloads may drop while it\u{2019}s paused." }.into())], act: "" }); }
        let hour = if open { self.hour(&a.name) } else { None }; let peak = hour.as_ref().map(|h| h.1); let ly = if open { r.top() + 86.0 } else { r.top() + 32.0 + (w - 7.0).max(0.0) / 2.0 };
        let dim = if shown != id && self.tip_is_row(shown) { 0.35 } else { 1.0 };
        self.lines.push(Line { id, a: pos2(r.left() + 16.0 + inset, ly), b: pos2(r.right() - 16.0, ly), width: w, color: color.gamma_multiply(dim), swing: if self.set.movement { lines::swing(load(a)) } else { 0.0 }, held: a.paused, felt: Some(Felt { at: (W - 38.0 - inset) / (W - 32.0 - inset), size: vec2(28.0, 11.0), color: c.felt }),
            bead: (!self.uses(&a.name).is_empty()).then_some(c.ink), trend: hour.map(|h| h.0), height: 42.0, from, ..Default::default() });
        if open {
            let o = r.min + vec2(16.0 + inset, 92.0); p.text(o + vec2(0.0, 8.0), Align2::LEFT_CENTER, peak.map_or("No history for it yet".into(), |m| format!("Last hour, highest {}", size(m))), regular(12.0), c.quiet); let share = a.memory_mb * 100 / self.v.now.total_mb.max(1);
            let story = if share >= 25 { format!("Using {share}% of the memory.") } else if load(a) >= 50.0 { format!("Using {}% of the {}.", load(a), if a.gpu_percent > a.cpu_percent { "graphics" } else { "processor" }) } else { format!("{}% CPU{}. Nothing to worry about.", a.cpu_percent, self.v.now.gpu_percent.map_or(String::new(), |_| format!(", {}% GPU", a.gpu_percent))) }; fit(&p, o.x, o.y + 31.0, &story, regular(12.0), c.ink, W - 32.0 - inset);
            let mut bx = o.x - 8.0; if self.helper().is_some() { let b = self.sized(ui, pos2(bx, o.y + 47.0), false, 26.0, "Ask about it", Look::Plain); if b.clicked() { self.run(&ctx, Do::Ask) } bx = b.rect.right() + 6.0 }
            if can || a.protected { let (on, word) = (a.protected, if a.protected { "Allow pausing it" } else { "Never pause it" }); if self.sized(ui, pos2(bx, o.y + 47.0), false, 26.0, word, Look::Plain).clicked() { self.run(&ctx, Do::Protect(a.name.clone(), !on)) } }
        }
        x.id
    }
    fn tip_is_row(&self, shown: u64) -> bool { shown > 1000 }
    fn cord_row(&mut self, ui: &mut Egui, r: Rect, k: Kind, l: &[AppView], id: u64, shown: u64) -> Id {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let mid = r.top() + 16.5; let open = self.panel.open.contains(&k); let sum: u64 = l.iter().map(|a| self.worth(a)).sum(); let held: u64 = l.iter().map(|a| a.memory_mb).sum(); let value = self.figure(sum);
        let hit = Rect::from_min_max(pos2(r.left() + 8.0, r.top()), pos2(r.right() - 8.0, r.top() + 36.0)); let x = self.hit(ui, hit, ("kind", id), &format!("{}, {}, {value}", k.title(), finish::count(l.len(), "app", "apps").to_lowercase()), Role::Button, Some(open), false);
        if x.has_focus() { ctx.memory_mut(|m| m.set_focus_lock_filter(x.id, egui::EventFilter { vertical_arrows: true, escape: true, ..Default::default() })) } if x.clicked() { self.run(&ctx, Do::Kind(k)) } self.right(&x, |s| s.kind_items(k));
        let n = l.len(); self.explain(&x, id, hit, |_| Tip { near: hit, title: None, lines: vec![(TipLine::Thick(1.6), if n == 1 { "One line, for one app".into() } else { format!("{n} lines twisted together, one for each app") }), (TipLine::Thick(4.0), format!("Together they hold {} of memory", size(held)))], act: if open { "Click to close. Right-click for more." } else { "Click to open. Right-click for more." } });
        let w = fit(&p, r.left() + 16.0, mid, k.title(), medium(13.0), c.ink, 150.0); for (i, a) in l.iter().take(if open { 0 } else { 4 }).enumerate() { let b = Rect::from_center_size(pos2(r.left() + 32.0 + w + i as f32 * 11.0, mid), vec2(15.0, 15.0)); p.rect_filled(b.expand(1.5), 5.0, c.ground); self.icon(&p, b, a); }
        p.text(pos2(r.right() - 40.0, mid), Align2::RIGHT_CENTER, value, regular(12.5), c.quiet); let turn = if self.still { open as u8 as f32 } else { ctx.animate_bool_with_time(x.id.with("turn"), open, 0.2) }; chevron(&p, pos2(r.right() - 22.0, mid), turn, c.quiet);
        let busy = l.iter().map(load).fold(0.0, f32::max); let dim = if shown != 0 && shown != id && self.tip_is_row(shown) { 0.3 } else { 0.9 };
        if !open { self.lines.push(Line { id, a: pos2(r.left() + 16.0, r.top() + 32.0), b: pos2(r.right() - 16.0, r.top() + 32.0), width: 1.1, color: if shown == id { c.ink } else { c.strong }.gamma_multiply(dim), swing: if !self.set.movement { 0.12 } else { lines::swing(busy) * 0.8 }, strands: n.clamp(1, 6), twist: true, bead: l.iter().any(|a| !self.uses(&a.name).is_empty()).then_some(c.ink), ..Default::default() }) }; x.id      // open, its strands are the apps' own lines
    }
    fn panel_keys(&mut self, ctx: &egui::Context) {
        if self.menu.is_some() || self.question.is_some() { return }
        for (k, b) in [(Key::Num1, By::Memory), (Key::Num2, By::Cpu), (Key::Num3, By::Gpu)] { if ctx.input_mut(|i| i.consume_key(Modifiers::NONE, k)) { self.panel.by = b } }
        if ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) { if self.panel.leaving { self.panel.leaving = false } else if self.panel.app.take().is_some() {} else if self.panel.key { self.panel.key = false } else { self.close = true } }
    }
    pub(super) fn icon(&mut self, p: &Painter, r: Rect, a: &AppView) {
        if let Some(t) = self.icons.get(p.ctx(), a) { p.image(t, r, Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)), if a.paused { Color32::from_white_alpha(90) } else { Color32::WHITE }); return }
        // No picture: its first letter on a small tile.
        let c = self.c; p.rect_filled(r, 4.5, if a.paused { c.wash } else { c.edge }); p.text(r.center(), Align2::CENTER_CENTER, a.name.chars().find(|c| c.is_alphanumeric()).map(|c| c.to_uppercase().to_string()).unwrap_or("\u{2022}".into()), medium(10.0), if a.paused { c.quiet } else { c.ink });
    }
}
fn gb1(mb: u64) -> f32 { mb as f32 / 1024.0 }
