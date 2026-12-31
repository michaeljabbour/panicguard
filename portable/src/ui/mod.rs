//! The windows on Windows and Linux: the panel by the clock, the console, and the first run. Each window is a program of its own,
//! started by the guard and gone when it closes, so a closed window costs nothing and a graphics driver that falls over can't take the guard with it.
mod agents; mod computer; mod console; mod containers; mod feedback; mod feed; pub mod finish; mod icons; pub mod lines; mod notices; mod panel; mod settings; mod table; mod welcome; mod work; pub mod window; pub mod wire;
#[cfg(any(test, feature = "pictures"))] pub mod demo;
#[cfg(feature = "pictures")] pub mod shot;
#[cfg(test)] mod tests;
use crate::state::*;
use eframe::egui::{self, accesskit::Role, pos2, vec2, Align2, Color32, FontId, Id, Key, Modifiers, Painter, Pos2, Rect, Response, Sense, Shape, Stroke, StrokeKind, Ui as Egui, WidgetInfo};
use finish::{Colors, Finish, Os};
use lines::{Field, Line};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Tab { Now, Computer, Agents, Bids, History, Settings }
#[derive(Clone, Copy, Debug, PartialEq)] pub enum Which { Panel, Console(Tab), Welcome, Notices }
#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub enum Sense4 { Mic, Cam, Screen, Keys }
impl Sense4 {
    pub const ALL: [Sense4; 4] = [Sense4::Mic, Sense4::Cam, Sense4::Screen, Sense4::Keys];
    fn name(self) -> &'static str { ["Microphone", "Camera", "Screen", "Keyboard and mouse"][self as usize] }
    fn is(self, uses: &str) -> bool { uses.starts_with(["microphone", "camera", "screen", "keyboard"][self as usize]) }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub enum By { Memory, Cpu, Gpu }

/// Everything a click, a menu or a key can ask for. The action table is written in these.
#[derive(Clone, Debug, PartialEq)]
pub enum Do {
    Pause(String), Resume(String), Hour(String), Ask, AskOne(&'static str), Investigate(&'static str, String), Files(Option<String>), Protect(String, bool), QuitApp(String), ReallyQuitApp(String),
    Kind(Kind), Kinds(bool), OneList(bool), Rank(By), History, Monitor, Uses(Sense4), Access(Sense4), TellAlways,
    Agent(u32, AgentAct), WhyAgent(u32), At(u64), Replay(u64), CopyMoment(u64), OpenReport(usize), CopyReport(String), ShowFile(String), Follow(String),
    Open(Which), /** Opens Feedback, about the notice it names. */ Feedback(String), Outside(bool), Snooze, Quit, ReallyQuit, Stay, Version, CheckVersion,
}
pub struct Item { pub name: String, pub key: &'static str, pub off: bool, pub gap: bool, pub red: bool, pub run: Do }
fn item(name: impl Into<String>, run: Do) -> Item { Item { name: name.into(), key: "", off: false, gap: false, red: false, run } }
impl Item { fn key(mut self, k: &'static str) -> Self { self.key = k; self } fn off(mut self, on: bool) -> Self { self.off = on; self } fn gap(mut self) -> Self { self.gap = true; self } fn red(mut self) -> Self { self.red = true; self } }
struct Menu { at: Pos2, items: Vec<Item>, sel: usize, back: Id }
struct Tip { near: Rect, title: Option<String>, lines: Vec<(TipLine, String)>, act: &'static str }
#[derive(Clone, Copy)] enum TipLine { Plain, Thick(f32), Wave(f32), Felt, Bead }

pub struct Ui {
    pub act: Arc<dyn Act>, pub v: Arc<View>, pub set: Settings, pub os: Os, pub c: Colors, pub finish: Finish,
    pub still: bool, pub dark: Option<bool>,             // what the system asked for, when it is us who have to look
    pub field: Field, lines: Vec<Line>, was: Option<Pos2>, pub now: f64,
    menu: Option<Menu>, tip: Option<Tip>, want: (u64, f64), shown: u64, hovering: bool, question: Option<(String, String, &'static str, Do)>, said: Option<(String, f64)>,
    pub next: Option<Which>, /** Feedback, asked for from a window that isn't the console. */ pub tell: Option<String>, pub close: bool, pub height: f32, pub limit: f32,       // how tall the panel wants to be, and may be
    pub panel: panel::State, pub console: console::State, pub agents: agents::State, pub table: table::State, pub settings: settings::State, pub welcome: welcome::State, pub notices: notices::State, pub feedback: feedback::State, pub feed: feed::Feed, icons: icons::Icons,
}

impl Ui {
    pub fn new(act: Arc<dyn Act>, os: Os) -> Ui {
        let set = act.settings(); let v = act.view();
        Ui { v, os, c: Finish::Black.colors(), finish: Finish::Black, still: false, dark: None, field: Field::new(320), lines: vec![], was: None, now: 0.0, menu: None, tip: None, want: (0, 0.0), shown: 0, hovering: false, question: None, said: None,
            next: None, tell: None, close: false, height: 520.0, limit: 900.0, panel: panel::State::new(&set), console: Default::default(), agents: Default::default(), table: Default::default(), settings: Default::default(), welcome: Default::default(), notices: Default::default(), feedback: Default::default(), feed: Default::default(), icons: Default::default(), set, act }
    }
    /// One frame of a window.
    pub fn frame(&mut self, ui: &mut Egui, which: Which) {
        let ctx = ui.ctx().clone(); self.now = ctx.input(|i| i.time); self.v = self.act.view(); self.set = self.act.settings();
        let dark = self.dark.unwrap_or_else(|| ctx.input(|i| i.raw.system_theme) != Some(egui::Theme::Light)); let critical = self.v.level == Level::Critical && which == Which::Panel;
        self.finish = Finish::pick(&self.set, dark, critical); if which == Which::Welcome && !critical { self.finish = if dark { Finish::Black } else { Finish::Stone } }
        self.c = self.finish.colors(); self.lines.clear(); self.tip = None; self.hovering = false; self.menu_keys(&ctx);
        let (r, c) = (ui.max_rect(), self.c); let round = if matches!(which, Which::Console(_)) { 0.0 } else { self.os.corner() };
        if which != Which::Notices { ui.painter().rect(r, round, c.ground, if round > 0.0 { Stroke::new(1.0, c.edge) } else { Stroke::NONE }, StrokeKind::Inside); }
        if matches!(which, Which::Panel | Which::Console(_)) { self.hear() }
        match which { Which::Notices => self.notices(ui), Which::Panel => self.panel(ui), Which::Console(t) => self.console(ui, t), Which::Welcome => self.welcome(ui) }
        let still = self.still; self.field.rest = !self.set.movement; let lines = std::mem::take(&mut self.lines);
        let at = ctx.input(|i| i.pointer.latest_pos()).filter(|p| self.menu.is_none() && self.question.is_none() && !self.feedback.at.is_some_and(|r| r.contains(*p))); if !still && at != self.was { self.field.pointer(self.was, at); } self.was = at;
        // Whatever belongs under a scrolled list has been clipped already; the rest is drawn over the whole window.
        let clip = self.panel.clip.take().unwrap_or(r); let more = self.field.draw(&ui.painter().with_clip_rect(clip), &lines, self.now, still); self.lines = lines;
        if more && self.watched(&ctx) { ctx.request_repaint_after_secs(lines::FRAME as f32) }
        if !self.hovering { self.want = (0, self.now); self.shown = 0 }
        if let Some(t) = &self.tip { self.draw_tip(&ctx, r, t) }
        self.draw_said(&ctx, r); self.draw_question(&ctx, r); self.draw_menu(&ctx, r);
    }
    fn watched(&self, ctx: &egui::Context) -> bool { ctx.input(|i| { let v = i.viewport(); v.minimized != Some(true) && v.occluded != Some(true) }) }
    fn helper(&self) -> Option<&'static str> { self.act.helpers().first().copied() }
    fn ask_name(&self) -> String { self.helper().map_or("Ask an agent".into(), |h| format!("Ask {h}")) }
    /// "Fine" on its own would hide that someone is waiting. Trouble with the computer, and apps on hold, still come first.
    fn headline(&self) -> String { let n = crate::insight::needs(&self.feed.live).len(); if n > 0 && self.v.level == Level::Fine && !self.v.apps.iter().any(|a| a.paused) { crate::insight::waiting(n) } else { self.v.headline.clone() } }
    fn say(&mut self, d: Done) { if !d.message.is_empty() && !d.ok { self.said = Some((d.message, self.now)) } }
    fn app(&self, n: &str) -> Option<&AppView> { self.v.apps.iter().find(|a| a.name == n) }
    pub fn moving(&self) -> bool { self.set.movement && !self.still }

    /// The one place where anything happens.
    pub fn run(&mut self, ctx: &egui::Context, d: Do) {
        match d {
            Do::Pause(n) => { let r = self.act.pause(&n); self.say(r) } Do::Resume(n) => { let r = self.act.resume(&n); self.say(r) }
            Do::Hour(n) => { let k = lines::id(&n); self.panel.app = if self.panel.app.as_ref() == Some(&n) { None } else { Some(n) }; if !self.still { self.field.pluck(k, 0.3, 5.0) } }
            Do::Ask => if let Some(h) = self.helper() { self.act.ask_helper(h) }, Do::AskOne(h) => self.act.ask_helper(h), Do::Investigate(h, f) => self.act.investigate(h, &f),
            Do::Files(f) => { if let Some(f) = f { reveal(&f) } } Do::ShowFile(f) => reveal(&f),
            Do::Protect(n, on) => { let r = self.act.protect(&n, on); self.say(r) }
            Do::Outside(k) => { let d = self.act.outside(k); self.say(d) }
            Do::QuitApp(n) => self.question = Some((format!("Quit {n}?"), "Anything you haven\u{2019}t saved may be lost.".into(), "Quit", Do::ReallyQuitApp(n))),
            Do::ReallyQuitApp(n) => { let r = self.act.quit_app(&n); self.say(r) }
            Do::Kind(k) => { if !self.panel.open.remove(&k) { self.panel.open.insert(k); } } Do::Kinds(on) => { self.panel.open.clear(); if on { self.panel.open.extend(self.v.apps.iter().map(|a| a.kind)) } }
            Do::OneList(on) => { let mut s = self.act.settings(); s.grouped = !on; let r = self.act.set(s); self.say(r) }
            Do::Rank(b) => self.panel.by = b, Do::History => self.next = Some(Which::Console(Tab::Now)), Do::Monitor => crate::desk::monitor(),
            Do::Uses(s) => self.panel.sense = Some(s), Do::Access(s) => access(s), Do::TellAlways => { let mut s = self.act.settings(); s.privacy = if s.privacy == "always" { "first" } else { "always" }.into(); let r = self.act.set(s); self.say(r) }
            Do::Agent(id, a) => { let r = self.act.agent(id, a); self.say(r) } Do::WhyAgent(id) => self.agents.why = if self.agents.why == Some(id) { None } else { Some(id) },
            Do::At(t) => { self.console.at = Some(t); self.console.playing = None } Do::Replay(t) => self.replay(Some(t)),
            Do::CopyMoment(t) => ctx.copy_text(self.moment(t)), Do::OpenReport(i) => { self.console.report = i; self.console.raw = false; self.console.snapped = None; self.console.crashes = true; self.next = Some(Which::Console(Tab::History)) }
            Do::CopyReport(f) => ctx.copy_text(self.act.report_text(&f).unwrap_or_default()), Do::Follow(n) => self.console.follow = if self.console.follow.as_ref() == Some(&n) { None } else { Some(n) },
            Do::Open(w) => self.next = Some(w), Do::Feedback(w) => self.tell = Some(w), Do::Snooze => self.act.snooze(if self.v.snoozed_until > self.v.time { 0 } else { 60 }), Do::Version => self.act.open_new_version(), Do::CheckVersion => self.act.check_version(),
            Do::Quit => { if self.act.held().is_empty() { self.act.quit(); self.close = true } else { self.panel.leaving = true } }
            Do::ReallyQuit => { self.act.quit(); self.close = true } Do::Stay => self.panel.leaving = false,
        }
        self.v = self.act.view(); ctx.request_repaint();
    }

    // ---- what is on each menu

    /// The menu for an app, the same wherever it is shown. `when` says why it can't be paused, if this is the past.
    pub fn app_items(&self, n: &str, hour: bool, past: bool) -> Vec<Item> {
        let a = self.app(n).cloned().unwrap_or_default(); let can = (a.can_pause || a.paused) && !past;
        let mut v = vec![if a.paused { item("Resume", Do::Resume(n.into())) } else { item("Pause", Do::Pause(n.into())) }.key(if can { "Space" } else if past { "In the past" } else { "Protected" }).off(!can)];
        if hour { v.push(item(if self.panel.app.as_deref() == Some(n) { "Hide its last hour" } else { "Show its last hour" }, Do::Hour(n.into())).key("Return")) }
        v.push(item(format!("{} about it", self.ask_name()), Do::Ask).gap().off(self.helper().is_none())); v.push(item(self.os.files(), Do::Files(a.exe.clone())).off(a.exe.is_none()));
        v.push(if a.protected { item("Allow pausing", Do::Protect(n.into(), false)) } else { item("Never pause it", Do::Protect(n.into(), true)).off(!can) }.gap());
        v.push(item("Quit it\u{2026}", Do::QuitApp(n.into())).red().off(past || a.why_not.is_some() && !a.protected)); v
    }
    pub fn kind_items(&self, k: Kind) -> Vec<Item> { vec![item(if self.panel.open.contains(&k) { "Close this kind" } else { "Open this kind" }, Do::Kind(k)).key("Return"), item("Open every kind", Do::Kinds(true)), item("Close every kind", Do::Kinds(false)), item("Show as one list", Do::OneList(true)).gap()] }
    pub fn gauge_items(&self, b: Option<By>) -> Vec<Item> { vec![item("Rank", Do::Rank(b.unwrap_or(By::Memory))).off(b.is_none()).key(match b { Some(By::Memory) => "1", Some(By::Cpu) => "2", Some(By::Gpu) => "3", None => "" }), item("Show its history", Do::History), item(self.os.monitor(), Do::Monitor).gap()] }
    pub fn sense_items(&self, s: Sense4) -> Vec<Item> { vec![item("Show today\u{2019}s uses", Do::Uses(s)), item("Change access", Do::Access(s)), item(if self.set.privacy == "always" { "\u{2713} Tell me every time" } else { "Tell me every time" }, Do::TellAlways).gap()] }
    pub fn agent_items(&self, t: &AgentTurn) -> Vec<Item> { AgentAct::ALL.into_iter().map(|a| { let i = item(match a { AgentAct::First if t.first => "Stop putting it first", AgentAct::Hold if t.state == Turn::Held => "Let it go", AgentAct::NeverBid if !t.may_bid => "Let it bid again", a => a.title() }, Do::Agent(t.id, a)); if a == AgentAct::NeverBid { i.gap().red() } else { i } }).collect() }
    pub fn time_items(&self, t: u64) -> Vec<Item> { vec![item("Go to this moment", Do::At(t)), item("Replay from here", Do::Replay(t)), item("Ask what happened here", Do::Ask).gap().off(self.helper().is_none()), item("Copy", Do::CopyMoment(t))] }
    pub fn report_items(&self, r: &Report) -> Vec<Item> { let mut v = self.investigators(r); v.extend([item(self.os.files(), Do::ShowFile(r.file.clone())).gap(), item("Copy the report", Do::CopyReport(r.file.clone()))]); v }
    fn investigators(&self, r: &Report) -> Vec<Item> { self.act.helpers().into_iter().map(|h| item(format!("Investigate with {h}"), Do::Investigate(h, r.file.clone()))).collect() }
    fn ask_items(&self) -> Vec<Item> { self.act.helpers().into_iter().map(|h| item(format!("Ask {h}"), Do::AskOne(h))).collect() }

    // ---- parts every window uses

    /// Something to click: with a name for screen readers, a ring when the keyboard is on it, and a wash under the pointer.
    fn hit(&self, ui: &Egui, r: Rect, key: impl std::hash::Hash + std::fmt::Debug, name: &str, role: Role, on: Option<bool>, soft: bool) -> Response {
        let x = ui.interact(r, Id::unique(("tg", key)), Sense::click()); x.widget_info(|| match on { Some(o) => WidgetInfo::selected(role, true, o, name), None => WidgetInfo::labeled(role, true, name) });
        ui.ctx().accesskit_node_builder(x.id, |b| b.add_action(egui::accesskit::Action::ShowContextMenu));
        if soft && x.hovered() { ui.painter().rect_filled(r, 7.0, self.c.wash); }
        if x.has_focus() { ui.painter().rect_stroke(r, 7.0, Stroke::new(2.0, self.c.ink), StrokeKind::Inside); } x
    }
    /// Right-click, the menu key, Shift and F10, or a screen reader asking for the menu.
    fn right(&mut self, r: &Response, items: impl FnOnce(&Self) -> Vec<Item>) {
        let keys = r.has_focus() && r.ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Menu) || i.consume_key(Modifiers::SHIFT, Key::F10)); let asked = r.ctx.input(|i| i.has_accesskit_action_request(r.id, egui::accesskit::Action::ShowContextMenu));
        if r.secondary_clicked() || keys || asked { let at = r.interact_pointer_pos().filter(|_| r.secondary_clicked()).unwrap_or(r.rect.left_bottom() + vec2(24.0, 0.0)); let items = items(self); if !items.is_empty() { self.menu = Some(Menu { at, items, sel: 0, back: r.id }); r.ctx.request_repaint(); } }
    }
    /// After a third of a second of pointing, says what this is. Moving on to the next thing is quicker.
    fn explain(&mut self, r: &Response, key: u64, near: Rect, make: impl FnOnce(&Self) -> Tip) {
        if !r.hovered() || self.menu.is_some() || self.question.is_some() { return } self.hovering = true;
        if self.want.0 != key { self.want = (key, self.now) } let wait = if self.shown != 0 { 0.06 } else { 0.32 } - (self.now - self.want.1);
        if wait <= 0.0 || self.shown == key { self.shown = key; let mut t = make(self); t.near = near; self.tip = Some(t) } else { r.ctx.request_repaint_after_secs(wait as f32) }
    }
    fn button(&self, ui: &Egui, r: Rect, name: &str, look: Look) -> Response {
        let (c, p) = (self.c, ui.painter()); if look == Look::Full { p.rect_filled(r, 8.0, c.ink); } else if look != Look::Plain { p.rect_stroke(r, 8.0, Stroke::new(1.0, c.edge), StrokeKind::Inside); }
        let x = self.hit(ui, r, (ui.layer_id().order as u8, name), name, Role::Button, None, look != Look::Full); if look == Look::Full && x.has_focus() { p.rect_stroke(r.expand(3.0), 10.0, Stroke::new(2.0, c.ink), StrokeKind::Inside); }
        p.text(r.center(), Align2::CENTER_CENTER, name, finish::medium(13.0), match look { Look::Full => c.ground, Look::Red => c.very, _ => c.ink }); x
    }
    /// A button as wide as its words, starting or ending at a corner.
    fn sized(&self, ui: &Egui, at: Pos2, to_left: bool, h: f32, name: &str, look: Look) -> Response { let w = width(ui.painter(), name, finish::medium(13.0)) + if look == Look::Plain { 16.0 } else { 26.0 }; self.button(ui, Rect::from_min_size(at - vec2(if to_left { w } else { 0.0 }, 0.0), vec2(w, h)), name, look) }
    /// One choice out of a few. Ends at `right`, and returns the one that was clicked.
    fn pick(&self, ui: &Egui, right: Pos2, label: &str, names: &[(&str, Option<Color32>)], on: Option<usize>) -> Option<usize> {
        let (c, p) = (self.c, ui.painter()); let w: Vec<f32> = names.iter().map(|n| width(p, n.0, finish::regular(13.0)).max(width(p, n.0, finish::medium(13.0))) + 23.0 + if n.1.is_some() { 19.0 } else { 0.0 }).collect();
        let all = w.iter().sum::<f32>() + 2.0 * (names.len() - 1) as f32 + 6.0; let r = Rect::from_min_size(right - vec2(all, 0.0), vec2(all, 34.0)); p.rect_filled(r, 10.0, c.deep); let (mut x, mut out) = (r.left() + 3.0, None);
        for (i, (n, chip)) in names.iter().enumerate() { let b = Rect::from_min_size(pos2(x, r.top() + 3.0), vec2(w[i], 28.0)); let sel = on == Some(i); if sel { p.rect_filled(b, 7.0, c.card); }
            if self.hit(ui, b, (label, n), &format!("{label}: {n}"), Role::RadioButton, Some(sel), !sel).clicked() { out = Some(i) }
            let mut tx = x + 11.5; if let Some(chip) = chip { let m = pos2(tx + 6.0, b.center().y); p.circle(m, 6.0, *chip, Stroke::new(1.0, c.line)); if *n == "Match system" { p.add(Shape::convex_polygon((0..=16).map(|k| { let a = -std::f32::consts::FRAC_PI_2 + std::f32::consts::PI * k as f32 / 16.0; m + vec2(a.cos(), a.sin()) * 6.0 }).collect(), Finish::Black.colors().ground, Stroke::NONE)); } tx += 19.0 }
            p.text(pos2(tx, b.center().y), Align2::LEFT_CENTER, n, if sel { finish::medium(13.0) } else { finish::regular(13.0) }, if sel { c.ink } else { c.quiet }); x += w[i] + 2.0; }
        out
    }
    fn toggle(&self, ui: &Egui, r: Rect, row: Rect, on: bool, name: &str) -> bool {
        let x = self.hit(ui, row, ("toggle", name), name, Role::Switch, Some(on), false); let k = if self.still { on as u8 as f32 } else { ui.ctx().animate_bool_with_time(x.id.with("k"), on, 0.2) }; let (c, h) = (self.c, r.height());
        ui.painter().rect_filled(r, h / 2.0, if on { c.ink } else { c.line }); ui.painter().circle_filled(pos2(r.left() + h / 2.0 + k * (r.width() - h), r.center().y), h / 2.0 - 3.0, c.ground); x.clicked()
    }
    fn slider(&self, ui: &mut Egui, r: Rect, name: &str, v: f64, range: (f64, f64), step: f64) -> Option<f64> {
        let mut x = v; let c = self.c; let s = ui.style_mut(); s.spacing.slider_width = r.width(); s.spacing.slider_rail_height = 7.0; let w = &mut s.visuals.widgets; for k in [&mut w.inactive, &mut w.hovered, &mut w.active] { k.bg_fill = c.line; k.fg_stroke = Stroke::new(1.0, c.ink); k.expansion = 0.0 } w.inactive.bg_fill = c.line; s.visuals.selection.bg_fill = c.ink; s.visuals.slider_trailing_fill = true;
        let q = ui.put(r, egui::Slider::new(&mut x, range.0..=range.1).step_by(step).show_value(false)); q.widget_info(|| WidgetInfo::slider(true, x, name)); if q.has_focus() { ui.painter().rect_stroke(r.expand(4.0), 7.0, Stroke::new(2.0, c.ink), StrokeKind::Inside); }
        let at = ((x - range.0) / (range.1 - range.0)).clamp(0.0, 1.0) as f32; ui.painter().circle_filled(pos2(r.left() + 7.0 + at * (r.width() - 14.0), r.center().y), 7.5, c.ink); (x != v).then_some(x)
    }

    // ---- over everything

    fn menu_keys(&mut self, ctx: &egui::Context) {
        let Some(m) = &mut self.menu else { return }; let n = m.items.len();
        ctx.input_mut(|i| { for (k, by) in [(Key::ArrowDown, 1), (Key::ArrowUp, n - 1), (Key::Tab, 1)] { if i.consume_key(Modifiers::NONE, k) { for _ in 0..n { m.sel = (m.sel + by) % n; if !m.items[m.sel].off { break } } } } if i.consume_key(Modifiers::NONE, Key::Escape) { m.items.clear() } });
        if m.items.is_empty() { let b = m.back; self.menu = None; ctx.memory_mut(|x| x.request_focus(b)) }
    }
    fn draw_menu(&mut self, ctx: &egui::Context, all: Rect) {
        let Some(m) = &self.menu else { return }; let c = self.c; let h: f32 = 10.0 + m.items.iter().map(|i| 28.0 + if i.gap { 7.0 } else { 0.0 }).sum::<f32>(); let (at, sel) = (m.at, m.sel); let mut run = None; let mut away = false;
        let w = 224f32.min(all.width() - 16.0); let r = Rect::from_min_size(pos2(at.x.min(all.right() - w - 8.0).max(all.left() + 8.0), at.y.min(all.bottom() - h - 8.0).max(all.top() + 8.0)), vec2(w, h));
        egui::Area::new(Id::unique("menu")).order(egui::Order::Foreground).fixed_pos(all.min).show(ctx, |ui| {
            let out = ui.interact(all, Id::unique("menu-away"), Sense::click()); away = (out.clicked() || out.secondary_clicked()) && !out.interact_pointer_pos().is_some_and(|p| r.contains(p));
            let p = ui.painter(); shade(p, r); p.rect(r, 10.0, c.card, Stroke::new(1.0, c.edge), StrokeKind::Inside); let mut y = r.top() + 5.0;
            for (k, i) in m.items.iter().enumerate() { if i.gap { p.line_segment([pos2(r.left() + 13.0, y + 3.0), pos2(r.right() - 13.0, y + 3.0)], Stroke::new(1.0, c.edge)); y += 7.0 } let b = Rect::from_min_size(pos2(r.left() + 5.0, y), vec2(w - 10.0, 28.0)); y += 28.0;
                let x = ui.interact(b, Id::unique(("menu-item", k)), if i.off { Sense::hover() } else { Sense::click() }); x.widget_info(|| WidgetInfo::labeled(Role::MenuItem, !i.off, &i.name)); if k == sel && !i.off && !x.has_focus() { x.request_focus() }
                if !i.off && (x.hovered() || x.has_focus()) { p.rect_filled(b, 6.0, c.wash); } if x.clicked() { run = Some(i.run.clone()) }
                p.text(pos2(b.left() + 9.0, b.center().y), Align2::LEFT_CENTER, &i.name, finish::regular(13.0), if i.off { c.quiet } else if i.red { c.very } else { c.ink }); p.text(pos2(b.right() - 9.0, b.center().y), Align2::RIGHT_CENTER, i.key, finish::regular(12.0), c.quiet); }
        });
        if run.is_some() || away { let b = self.menu.take().map(|m| m.back); if let Some(b) = b { ctx.memory_mut(|x| x.request_focus(b)) } } if let Some(d) = run { self.run(ctx, d) }
    }
    /// Never over the row it describes: below it when there is room, above it otherwise.
    fn draw_tip(&self, ctx: &egui::Context, all: Rect, t: &Tip) {
        let c = self.c; let p = ctx.layer_painter(egui::LayerId::new(egui::Order::Tooltip, Id::unique("tip"))); let w = (all.width() - 32.0).min(284.0); let head = if t.title.is_some() { 20.0 } else { 0.0 };
        let h = 9.0 + head + t.lines.len() as f32 * 20.0 + if t.act.is_empty() { 8.0 } else { 30.0 }; let x = (if all.width() < 400.0 { all.left() + 16.0 } else { t.near.right() + 8.0 }).min(all.right() - w - 8.0); let y = if t.near.bottom() + 6.0 + h < all.bottom() - 6.0 { t.near.bottom() + 6.0 } else { (t.near.top() - h - 6.0).max(all.top() + 4.0) };
        let r = Rect::from_min_size(pos2(x, y), vec2(w, h)); shade(&p, r); p.rect(r, 10.0, c.card, Stroke::new(1.0, c.edge), StrokeKind::Inside); let mut y = r.top() + 9.0;
        if let Some(s) = &t.title { p.text(pos2(r.left() + 12.0, y + 10.0), Align2::LEFT_CENTER, s, finish::medium(12.5), c.ink); y += 20.0 }
        for (k, s) in &t.lines { let (a, b) = (pos2(r.left() + 12.0, y + 10.0), pos2(r.left() + 46.0, y + 10.0)); let mut tx = 56.0;
            match k { TipLine::Plain => tx = 12.0, TipLine::Thick(w) => lines::stroke(&p, vec![a, b], w.clamp(0.9, 7.0), c.ink), TipLine::Wave(w) => lines::stroke(&p, wave(a, b, *w), 1.4, c.ink), TipLine::Felt => { lines::stroke(&p, vec![a, b], 1.4, c.quiet); p.rect_filled(Rect::from_center_size(a.lerp(b, 0.5), vec2(10.0, 9.0)), 2.0, c.felt); } TipLine::Bead => { lines::stroke(&p, vec![a, b], 1.2, c.ink); p.circle_filled(a.lerp(b, 0.5), 3.5, c.ink); } }
            fit(&p, r.left() + tx, y + 10.0, s, finish::regular(12.5), c.ink, w - tx - 10.0); y += 20.0 }
        p.text(pos2(r.left() + 12.0, y + 11.0), Align2::LEFT_CENTER, t.act, finish::regular(12.0), c.quiet);
    }
    fn draw_said(&mut self, ctx: &egui::Context, all: Rect) {
        let Some((s, at)) = &self.said else { return }; let left = 7.0 - (self.now - at); if left <= 0.0 { self.said = None; return } ctx.request_repaint_after_secs(left as f32);
        let p = ctx.layer_painter(egui::LayerId::new(egui::Order::Tooltip, Id::unique("said"))); let w = (all.width() - 32.0).min(420.0); let g = p.layout(s.clone(), finish::regular(13.0), self.c.ink, w - 24.0); let r = Rect::from_min_size(pos2(all.center().x - w / 2.0, all.bottom() - g.size().y - 74.0), vec2(w, g.size().y + 20.0)); shade(&p, r); p.rect(r, 10.0, self.c.card, Stroke::new(1.0, self.c.edge), StrokeKind::Inside); p.galley(r.min + vec2(12.0, 10.0), g, self.c.ink);
    }
    /// Asked in the window, with the safe answer first and on Escape.
    fn draw_question(&mut self, ctx: &egui::Context, all: Rect) {
        let Some((title, body, yes, run)) = self.question.clone() else { return }; let c = self.c; let mut answer = ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)).then_some(false);
        let w = (all.width() - 32.0).min(330.0); egui::Area::new(Id::unique("question")).order(egui::Order::Foreground).fixed_pos(all.min).show(ctx, |ui| {
            let l = ui.layer_id(); ctx.memory_mut(|m| m.set_modal_layer(l)); ui.interact(all, Id::unique("question-away"), Sense::click()); ui.painter().rect_filled(all, 0.0, Color32::from_black_alpha(90)); let r = Rect::from_center_size(all.center(), vec2(w, 132.0)); shade(ui.painter(), r); ui.painter().rect(r, 12.0, c.ground, Stroke::new(1.0, c.edge), StrokeKind::Inside);
            fit(ui.painter(), r.left() + 16.0, r.top() + 26.0, &title, finish::medium(17.0), c.ink, w - 32.0); para(ui.painter(), r.min + vec2(16.0, 44.0), &body, finish::regular(13.0), c.quiet, w - 32.0);
            let b = Rect::from_min_size(pos2(r.left() + 16.0, r.bottom() - 48.0), vec2((w - 40.0) / 2.0, 32.0)); let no = self.button(ui, b, "Cancel", Look::Full); if no.clicked() { answer = Some(false) } if self.button(ui, b.translate(vec2(b.width() + 8.0, 0.0)), yes, Look::Edge).clicked() { answer = Some(true) }
            if ctx.memory(|m| m.focused()).is_none() { no.request_focus() }
        });
        if let Some(a) = answer { self.question = None; if a { self.run(ctx, run) } ctx.request_repaint(); }
    }
}
#[derive(Clone, Copy, PartialEq)] enum Look { Plain, Edge, Red, Full }

// ---- small drawing helpers

fn shade(p: &Painter, r: Rect) { p.add(egui::Shadow { offset: [0, 8], blur: 24, spread: 0, color: Color32::from_black_alpha(80) }.as_shape(r, 10.0)); }
fn width(p: &Painter, s: &str, f: FontId) -> f32 { p.layout_no_wrap(s.into(), f, Color32::WHITE).size().x }
/// One line of text, cut short with an ellipsis if it has to be. Returns how wide it came out.
fn fit(p: &Painter, x: f32, middle: f32, s: &str, f: FontId, c: Color32, max: f32) -> f32 {
    let mut j = egui::text::LayoutJob::single_section(s.into(), egui::TextFormat::simple(f, c)); j.wrap = egui::text::TextWrapping::truncate_at_width(max.max(8.0)); let g = p.layout_job(j); let z = g.size(); p.galley(pos2(x, middle - z.y / 2.0), g, c); z.x
}
fn para(p: &Painter, at: Pos2, s: &str, f: FontId, c: Color32, w: f32) -> f32 { let lead = (f.size * 1.45).round(); let mut j = egui::text::LayoutJob::single_section(s.into(), egui::TextFormat { line_height: Some(lead), ..egui::TextFormat::simple(f, c) }); j.wrap.max_width = w; let g = p.layout_job(j); let h = g.size().y; p.galley(at, g, c); h }
fn wave(a: Pos2, b: Pos2, amp: f32) -> Vec<Pos2> { (0..=40).map(|i| { let s = i as f32 / 40.0; a.lerp(b, s) - vec2(0.0, (s * std::f32::consts::TAU * 1.5).sin() * amp * (1.0 - s * 0.3)) }).collect() }
fn play(p: &Painter, m: Pos2, c: Color32) { p.add(Shape::convex_polygon(vec![m + vec2(-3.0, -4.2), m + vec2(4.0, 0.0), m + vec2(-3.0, 4.2)], c, Stroke::NONE)); }
fn bars(p: &Painter, m: Pos2, c: Color32) { for x in [-3.4, 1.0] { p.rect_filled(Rect::from_min_size(m + vec2(x, -4.0), vec2(2.4, 8.0)), 0.5, c); } }
/// Four little pictures, drawn as lines in a square of 16.
fn sense_icon(p: &Painter, r: Rect, s: Sense4, c: Color32) {
    let k = r.width() / 16.0; let at = |x: f32, y: f32| r.min + vec2(x, y) * k; let st = Stroke::new(1.4 * k, c); let boxed = |x: f32, y: f32, w: f32, h: f32, q: f32| { p.rect_stroke(Rect::from_min_size(at(x, y), vec2(w, h) * k), q * k, st, StrokeKind::Middle); };
    match s {
        Sense4::Mic => { boxed(5.9, 1.8, 4.2, 7.8, 2.1); p.add(Shape::line((0..=16).map(|i| { let a = std::f32::consts::PI * i as f32 / 16.0; at(8.0 + 4.4 * a.cos(), 7.3 + 4.4 * a.sin()) }).collect(), st)); p.line_segment([at(8.0, 11.7), at(8.0, 14.2)], st); }
        Sense4::Cam => { boxed(1.6, 4.3, 8.6, 7.4, 1.0); p.add(Shape::line(vec![at(10.2, 7.2), at(14.2, 4.9), at(14.2, 11.1), at(10.2, 8.8)], st)); }
        Sense4::Screen => { boxed(1.6, 3.0, 12.8, 8.4, 1.0); p.line_segment([at(5.8, 14.0), at(10.2, 14.0)], st); }
        Sense4::Keys => { boxed(1.4, 4.0, 13.2, 8.0, 1.0); for x in [4.2, 6.8, 9.3, 11.8] { p.circle_filled(at(x, 6.8), 0.8 * k, c); } p.line_segment([at(5.6, 9.4), at(10.4, 9.4)], st); }
    }
}
fn chevron(p: &Painter, m: Pos2, turn: f32, c: Color32) { let r = egui::emath::Rot2::from_angle(turn * std::f32::consts::FRAC_PI_2); p.add(Shape::line([vec2(-1.6, -3.3), vec2(1.6, 0.0), vec2(-1.6, 3.3)].map(|v| m + r * v).to_vec(), Stroke::new(1.6, c))); }
/// A shape for each state, so colour is never the only sign.
fn mark(p: &Painter, m: Pos2, very: bool, c: Color32) { p.add(Shape::convex_polygon(if very { [(-1.8, -4.3), (1.8, -4.3), (4.3, -1.8), (4.3, 1.8), (1.8, 4.3), (-1.8, 4.3), (-4.3, 1.8), (-4.3, -1.8)].map(|(x, y)| m + vec2(x, y)).to_vec() } else { vec![m + vec2(0.0, -3.8), m + vec2(4.2, 3.8), m + vec2(-4.2, 3.8)] }, c, Stroke::NONE)); }

// ---- the system's own windows

fn start(c: &str, a: &[&str]) -> bool { std::process::Command::new(c).args(a).stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().is_ok() }
fn reveal(f: &str) { match Os::HERE {
    Os::Windows => { #[cfg(windows)] { use std::os::windows::process::CommandExt; std::process::Command::new("explorer").raw_arg(format!("/select,\"{}\"", f.replace('"', ""))).spawn().ok(); } }
    Os::Mac => { start("open", &["-R", f]); }
    Os::Linux => { let uri = format!("file://{}", f.bytes().map(|b| if b.is_ascii_alphanumeric() || b"/._-~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect::<String>());
        let shown = std::process::Command::new("gdbus").args(["call", "--session", "--dest", "org.freedesktop.FileManager1", "--object-path", "/org/freedesktop/FileManager1", "--method", "org.freedesktop.FileManager1.ShowItems", &format!("['{uri}']"), ""]).output().is_ok_and(|o| o.status.success());
        if !shown { if let Some(d) = std::path::Path::new(f).parent() { start("xdg-open", &[&d.to_string_lossy()]); } } }
} }
/// From a notice that says what is in use.
pub fn open_access(uses: &str) { if let Some(s) = Sense4::ALL.into_iter().find(|s| s.is(uses)) { access(s) } }
fn access(s: Sense4) { match Os::HERE {
    Os::Windows => { start("explorer", &[["ms-settings:privacy-microphone", "ms-settings:privacy-webcam", "ms-settings:privacy-graphicscapturewithoutborder", "ms-settings:privacy"][s as usize]]); }
    Os::Mac => {} Os::Linux => { let _ = start("gnome-control-center", &["privacy"]) || start("systemsettings", &["kcm_app-permissions"]); }
} }
