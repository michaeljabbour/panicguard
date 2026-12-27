//! The notices window: one open, the rest as lines under it, and Earlier today when someone asks for it. It decides only what is on screen. What there is to say, and until when, is the guard's.
use super::{finish::{clock, medium, regular}, lines::{Felt, Line}, *};
use crate::notices::{order, Notice, Rank, Sort};
use egui::PointerButton;

pub const WIDE: f32 = 390.0;
/// Room around the cards for their shadows.
pub const EDGE: f32 = 12.0;
const LINES: usize = 3;
/// How long news stays open, in seconds.
pub const LIFE: f64 = 14.0;
/// A click meant for the card before it, or for what was under it, does nothing.
const CALM: f64 = 0.35;

/// Which notice is open, and for how long. Kept apart from the drawing so it can be tested.
#[derive(Default)] pub struct Stack { chosen: Option<u64>, /** Held open only while someone points at it. */ pinned: bool, front: Option<(u64, u64)>, pub since: f64, used: f64, last: f64, seen: Vec<u64> }
impl Stack {
    /// The order to show them in, with the open one first.
    pub fn settle(&mut self, l: &[Notice], now: f64, pointing: bool) -> Vec<usize> {
        let mut o = order(l); let there = |id: u64| l.iter().any(|n| n.id == id);
        if l.iter().any(|n| n.rank() == Rank::Emergency && !self.seen.contains(&n.seq)) { self.chosen = None; self.pinned = false }      // nothing covers an emergency
        else if let (true, None, Some((id, _))) = (pointing, self.chosen, self.front) { if there(id) && o.first().is_some_and(|i| l[*i].id != id) { self.chosen = Some(id); self.pinned = true } }      // and nothing slides in under a pointer about to click
        if self.pinned && !pointing || self.chosen.is_some_and(|c| !there(c)) { self.chosen = None; self.pinned = false }
        if let Some(i) = self.chosen.and_then(|c| o.iter().position(|i| l[*i].id == c)) { let x = o.remove(i); o.insert(0, x) }
        self.seen = l.iter().map(|n| n.seq).collect(); let front = o.first().map(|i| (l[*i].id, l[*i].seq));
        if front != self.front { self.front = front; self.since = now; self.used = 0.0 } else if !pointing && o.first().is_some_and(|i| l[*i].fades()) { self.used += (now - self.last).clamp(0.0, 1.5) } self.last = now; o
    }
    /// Someone clicked a line.
    pub fn bring(&mut self, id: u64) { self.chosen = Some(id); self.pinned = false }
    /// How much of its time the open news has left, from 1 to 0.
    pub fn left(&self) -> f32 { (1.0 - self.used / LIFE).max(0.0) as f32 }
}

#[derive(Default)] pub struct State { pub stack: Stack, pub all: bool, pub earlier: bool, /** Moves the keyboard to the safe answer. */ pub focus: bool, sure: Option<u64>, pointed: bool, good: bool, card: Option<Rect> }
fn ago(s: u64) -> String { let m = s / 60; if m < 1 { "now".into() } else if m < 60 { format!("{m} min") } else { format!("{} hr", m / 60) } }

impl Ui {
    pub fn notices(&mut self, ui: &mut Egui) {
        let ctx = ui.ctx().clone(); let l = self.act.notices(); let normal = self.c; let ember = Finish::Ember.colors(); let x = ui.max_rect().left() + EDGE; let mut y = ui.max_rect().top() + EDGE; let today = self.notices.earlier.then(|| self.act.earlier());
        self.notices.pointed = self.notices.card.zip(ctx.input(|i| i.pointer.latest_pos())).is_some_and(|(r, p)| r.contains(p)) || self.menu.is_some(); let (now, pointed) = (self.now, self.notices.pointed); let o = self.notices.stack.settle(&l, now, pointed);
        if l.len() <= LINES + 1 { self.notices.all = false } if o.is_empty() { self.notices.card = None } self.close = o.is_empty() && today.is_none();
        if ctx.input(|i| i.pointer.button_pressed(PointerButton::Primary)) { self.notices.good = now - self.notices.stack.since >= CALM }
        let escape = self.menu.is_none() && ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)); let escape = if escape && today.is_some() { self.notices.earlier = false; false } else { escape };
        if let Some(n) = o.first().map(|i| l[*i].clone()) {
            self.c = if n.rank() == Rank::Emergency { ember } else { normal }; let r = self.card(ui, pos2(x, y), &n, escape); self.notices.card = Some(r); y = r.bottom();
            if n.fades() { if self.notices.stack.left() <= 0.0 { self.act.answer(n.id, n.seq, "gone"); ctx.request_repaint() } else if !pointed { ctx.request_repaint_after_secs(if self.moving() { 1.0 / 15.0 } else { 1.0 }) } }
            let rest = &o[1..]; let fits = ((self.limit - y - 60.0) / 50.0).max(3.0) as usize; let shown = if self.notices.all { rest.len().min(fits) } else { rest.len().min(LINES) }; if shown > 0 { y += 2.0 }
            for i in &rest[..shown] { let n = &l[*i]; self.c = if n.rank() == Rank::Emergency { ember } else { normal }; y += 6.0; self.waiting(ui, Rect::from_min_size(pos2(x, y), vec2(WIDE, 44.0)), n); y += 44.0 }
            self.c = normal; let more = rest.len() - shown; if more > 0 && !self.notices.all { y += 6.0; let name = format!("{more} more"); let r = Rect::from_min_size(pos2(x, y), vec2(width(ui.painter(), &name, medium(13.0)) + 40.0, 32.0)); ground(ui.painter(), r, 10.0, &self.c); if self.hit(ui, r, "more", &format!("Show {more} more waiting"), Role::Button, None, true).clicked() { self.notices.all = true; ctx.request_repaint() } ui.painter().text(r.center(), Align2::CENTER_CENTER, name, medium(13.0), self.c.ink); y = r.bottom() }
            if rest.iter().any(|_| true) { ctx.request_repaint_after_secs(30.0) }
        }
        if let Some(t) = today { self.c = normal; if !o.is_empty() { y += 12.0 } y = self.earlier_card(ui, pos2(x, y), &t) }
        self.c = normal; self.height = y + EDGE - ui.max_rect().top();
    }
    /// The one that is open. Escape gives its safe answer.
    fn card(&mut self, ui: &mut Egui, at: Pos2, n: &Notice, escape: bool) -> Rect {
        let (c, ctx) = (self.c, ui.ctx().clone()); let sure = self.notices.sure == Some(n.id); let asks = n.buttons.iter().find(|b| b.1.ends_with('\u{2026}'));
        let (title, body) = if sure { (format!("Quit {}?", n.app), "Anything you haven\u{2019}t saved may be lost.".to_string()) } else { (n.title.clone(), n.body.clone()) };
        let icon = n.exe.is_some() as u8 as f32 * 46.0; let w = WIDE - 40.0 - icon; let lay = |s: &str, f: FontId, col| { let lead = (f.size * 1.4).round(); let mut j = egui::text::LayoutJob::single_section(s.into(), egui::TextFormat { line_height: Some(lead), ..egui::TextFormat::simple(f, col) }); j.wrap.max_width = w; ui.painter().layout_job(j) };
        let (t, b) = (lay(&title, medium(16.0), c.ink), lay(&body, regular(13.5), c.quiet)); let th = t.size().y; let bh = if body.is_empty() { 0.0 } else { b.size().y + 4.0 }; let r = Rect::from_min_size(at, vec2(WIDE, 18.0 + th + bh + 42.0 + 48.0)); let p = ui.painter().clone(); ground(&p, r, 14.0, &c);
        // Right-clicking anywhere on it, and the words for a screen reader, which hears them when they change.
        let all = ui.interact(r, Id::unique(("notice", n.id)), Sense::click()); let words = format!("{title}. {body}"); all.widget_info(|| WidgetInfo::labeled(Role::Alert, true, &words)); let hot = n.rank() == Rank::Emergency; ctx.accesskit_node_builder(all.id, |b| { b.set_live(if hot { egui::accesskit::Live::Assertive } else { egui::accesskit::Live::Polite }); b.add_action(egui::accesskit::Action::ShowContextMenu) }); let sort = n.sort; self.right(&all, |s| s.notice_items(sort));
        if n.exe.is_some() { let a = AppView { name: n.app.clone(), exe: n.exe.clone(), ..Default::default() }; self.icon(&p, Rect::from_min_size(at + vec2(20.0, 20.0), vec2(32.0, 32.0)), &a) }
        p.galley(at + vec2(20.0 + icon, 18.0), t, c.ink); p.galley(at + vec2(20.0 + icon, 22.0 + th), b, c.quiet); self.notice_line(n, at + vec2(0.0, 18.0 + th + bh));
        let list: Vec<(String, String, Look)> = if sure { vec![("sure".into(), format!("Quit {}", n.app), Look::Red), ("cancel".into(), "Cancel".into(), Look::Full)] } else { n.buttons.iter().map(|b| (b.0.clone(), b.1.clone(), if b.0 == n.full { Look::Full } else { Look::Edge })).collect() };
        let mut right = r.right() - 16.0; let mut answer = escape.then(|| if sure { "cancel".to_string() } else { n.safe.clone() }); let mut places = vec![];
        for b in list.iter().rev() { let w = width(&p, &b.1, medium(13.0)) + 28.0; places.push(Rect::from_min_size(pos2(right - w, r.bottom() - 48.0), vec2(w, 32.0))); right -= w + 8.0 }
        for (b, place) in list.iter().zip(places.into_iter().rev()) { let x = self.button(ui, place, &b.1, b.2); if b.2 == Look::Full && std::mem::take(&mut self.notices.focus) { x.request_focus() } if x.clicked() && (!x.clicked_by(PointerButton::Primary) || self.notices.good) { answer = Some(b.0.clone()) } }
        if let Some(a) = answer { let quits = asks.is_some_and(|b| b.0 == a); if a == "cancel" && sure { self.notices.sure = None } else if quits { self.notices.sure = Some(n.id) } else { self.notices.sure = None; self.act.answer(n.id, n.seq, if a == "sure" { asks.map_or("", |b| &b.0) } else { &a }) } ctx.request_repaint() } r
    }
    /// Its one line says what kind of news it is: held by felt, still running, watched, or broken. On news it also shows how long is left.
    fn notice_line(&mut self, n: &Notice, at: Pos2) {
        use Sort::*; let c = self.c; let lively = self.now - self.notices.stack.since < if n.fades() { 60.0 } else { 12.0 }; let end = if n.fades() { 20.0 + 350.0 * self.notices.stack.left() } else { 370.0 };      // one left open shouldn't go on drawing
        let (w, s, col, felt) = match n.sort { Paused => (7.0, 3.6, c.very, true), Critical => (9.0, 5.0, c.very, false), GaveWay => (5.0, 2.4, c.very, true), Fast => (5.0, 4.4, c.heavy, false), Low => (2.0, 5.0, c.heavy, false), Safe => (5.0, 2.4, c.strong, true), Good | Freed => (4.0, 2.6, c.strong, false), Held | Holding => (4.0, 2.6, c.strong, true), Asks => (4.0, 2.6, c.strong, false), Leaving => (5.0, 0.0, c.strong, false), Outside => (2.0, 1.4, c.heavy, false), Privacy => (1.6, 1.4, c.strong, false), Crash => (1.6, 0.3, c.strong, false), Report => (1.6, 1.6, c.strong, false), Reply | Other => (1.6, 0.8, c.strong, false), Update => (1.2, 0.8, c.strong, false) };
        let l = Line { id: lines::id("notice") ^ n.id, a: at + vec2(20.0, 21.0), b: at + vec2(end, 21.0), width: w, color: col, swing: if lively && self.moving() { s } else { 0.0 }, held: felt, felt: felt.then_some(Felt { at: 0.86, size: vec2(36.0, 15.0), color: c.felt }), bead: (n.sort == Privacy && lively).then_some(c.ink), ..Default::default() };
        if n.sort == Crash { self.lines.push(Line { id: l.id ^ 1 << 40, a: at + vec2(270.0, 29.0), b: at + vec2(370.0, 21.0), ..l.clone() }); self.lines.push(Line { b: at + vec2(236.0, 21.0), ..l }) } else { self.lines.push(l) }
    }
    /// One that waits. A click brings it up.
    fn waiting(&mut self, ui: &mut Egui, r: Rect, n: &Notice) {
        use Sort::*; let (c, p) = (self.c, ui.painter().clone()); ground(&p, r, 12.0, &c); let when = ago(crate::now().saturating_sub(n.at)); let x = self.hit(ui, r, ("waiting", n.id), &format!("{}, {when}", n.title), Role::Button, None, true); let hot = n.rank() == Rank::Emergency; let low = matches!(n.sort, Fast | Low | Outside);
        let g = pos2(r.left() + 20.0, r.center().y); let (w, col) = if hot { (4.0, c.very) } else if low { (3.0, c.heavy) } else { (1.6, c.strong) };
        if matches!(n.sort, Critical | Paused | GaveWay | Asks | Fast | Low) { lines::stroke(&p, (0..=24).map(|i| { let s = i as f32 / 24.0; g + vec2(2.0 + 22.0 * s, -4.5 * (s * std::f32::consts::TAU).sin()) }).collect(), w, col) } else if n.sort == Crash { lines::stroke(&p, vec![g + vec2(2.0, 0.0), g + vec2(10.0, 0.0)], w, col); lines::stroke(&p, vec![g + vec2(16.0, 2.0), g + vec2(24.0, 0.0)], w, col) } else { lines::stroke(&p, vec![g + vec2(2.0, 0.0), g + vec2(24.0, 0.0)], w, col) }
        let tw = width(&p, &when, regular(12.0)); p.text(pos2(r.right() - 16.0, r.center().y), Align2::RIGHT_CENTER, &when, regular(12.0), c.quiet); fit(&p, r.left() + 58.0, r.center().y, &n.title, regular(13.0), c.ink, WIDE - 58.0 - 28.0 - tw);
        if x.clicked() { self.notices.stack.bring(n.id); x.ctx.request_repaint() }
    }
    /// Everything said since midnight, in the words it was said in.
    fn earlier_card(&mut self, ui: &mut Egui, at: Pos2, l: &[(u64, String)]) -> f32 {
        let (c, p) = (self.c, ui.painter().clone()); let rows: Vec<_> = l.iter().map(|(t, s)| { let mut j = egui::text::LayoutJob::single_section(s.clone(), egui::TextFormat { line_height: Some(19.0), ..egui::TextFormat::simple(regular(13.5), c.ink) }); j.wrap.max_width = WIDE - 74.0 - 44.0; j.wrap.max_rows = 2; let g = p.layout_job(j); (clock(*t, self.os), s, g.size().y.max(19.0) + 18.0, g) }).collect(); let all: f32 = rows.iter().map(|r| r.2).sum(); let h = if l.is_empty() { 34.0 } else { all.min(296.0) };
        let r = Rect::from_min_size(at, vec2(WIDE, 46.0 + h + 10.0)); ground(&p, r, 14.0, &c); p.text(at + vec2(20.0, 27.0), Align2::LEFT_CENTER, "Earlier today", medium(16.0), c.ink); let b = Rect::from_min_size(pos2(r.right() - 42.0, r.top() + 12.0), vec2(30.0, 30.0)); let x = self.hit(ui, b, "earlier-close", "Close Earlier today", Role::Button, None, true); cross(&p, b.center(), c.quiet); if x.clicked() { self.notices.earlier = false; x.ctx.request_repaint() }
        if l.is_empty() { p.text(at + vec2(20.0, 58.0), Align2::LEFT_CENTER, "Nothing yet.", regular(13.5), c.quiet); return r.bottom() }
        let room = Rect::from_min_size(at + vec2(20.0, 46.0), vec2(WIDE - 32.0, h)); ui.scope_builder(egui::UiBuilder::new().max_rect(room), |ui| egui::ScrollArea::vertical().id_salt("earlier").auto_shrink([false, false]).show(ui, |ui| for (when, s, h, g) in rows { let (r, x) = ui.allocate_exact_size(vec2(WIDE - 40.0, h), Sense::hover()); x.widget_info(|| WidgetInfo::labeled(Role::Label, true, format!("{when}. {s}"))); ui.painter().text(r.min + vec2(0.0, 18.5), Align2::LEFT_CENTER, when, regular(13.5), c.quiet); ui.painter().galley(r.min + vec2(74.0, 9.0), g, c.ink); })); r.bottom()
    }
    pub(super) fn notice_items(&self, s: Sort) -> Vec<Item> { vec![item(if self.v.snoozed_until > self.v.time { "Speak up again" } else { "Snooze for an hour" }, Do::Snooze), item("Open the console", Do::Open(Which::Console(Tab::Now))), item("Send feedback about it", Do::Feedback(format!("?{s:?}"))).gap()] }
}
fn ground(p: &Painter, r: Rect, round: f32, c: &Colors) { p.add(egui::Shadow { offset: [0, 3], blur: 9, spread: 0, color: Color32::from_black_alpha(70) }.as_shape(r, round)); p.rect(r, round, c.ground, Stroke::new(1.0, c.edge), StrokeKind::Inside); }
pub(super) fn cross(p: &Painter, m: Pos2, c: Color32) { let s = Stroke::new(1.6, c); p.line_segment([m + vec2(-3.6, -3.6), m + vec2(3.6, 3.6)], s); p.line_segment([m + vec2(-3.6, 3.6), m + vec2(3.6, -3.6)], s); }

#[cfg(test)] mod tests {
    use super::*;
    fn n(id: u64, s: Sort) -> Notice { let mut n = Notice::new(s, id.to_string(), id.to_string(), ""); (n.id, n.seq) = (id, id); n }
    fn ids(l: &[Notice], o: Vec<usize>) -> Vec<u64> { o.into_iter().map(|i| l[i].id).collect() }
    #[test] fn the_line_someone_clicks_comes_up_until_a_new_emergency() {
        let mut s = Stack::default(); let mut l = vec![n(1, Sort::Update), n(2, Sort::Asks), n(3, Sort::Critical)]; let o = s.settle(&l, 0.0, false); assert_eq!(ids(&l, o), [3, 2, 1]);
        s.bring(1); let o = s.settle(&l, 1.0, true); assert_eq!(ids(&l, o), [1, 3, 2], "and the emergency is the first line under it"); l.push(n(4, Sort::Other)); let o = s.settle(&l, 2.0, false); assert_eq!(ids(&l, o)[0], 1); l.push(n(5, Sort::Paused)); let o = s.settle(&l, 3.0, true); assert_eq!(ids(&l, o)[..2], [5, 3], "even while pointing");
    }
    #[test] fn nothing_slides_in_under_the_pointer() {
        let mut s = Stack::default(); let mut l = vec![n(1, Sort::Update)]; s.settle(&l, 0.0, true); l.push(n(2, Sort::Asks)); let o = s.settle(&l, 1.0, true); assert_eq!(ids(&l, o), [1, 2]); let o = s.settle(&l, 2.0, false); assert_eq!(ids(&l, o), [2, 1], "once it moves away"); assert_eq!(s.since, 2.0);
        s.settle(&l, 3.0, true); l.push(n(3, Sort::Critical)); let o = s.settle(&l, 4.0, true); assert_eq!(ids(&l, o)[0], 3); l.clear(); assert!(s.settle(&l, 5.0, true).is_empty());
    }
    #[test] fn fourteen_seconds_count_only_while_it_is_open_and_nobody_points() {
        let mut s = Stack::default(); let l = [n(1, Sort::Update)]; let mut t = 0.0; let mut go = |s: &mut Stack, l: &[Notice], secs: f64, on: bool| { let end = t + secs; while t < end { t += 0.1; s.settle(l, t, on); } }; go(&mut s, &l, 7.1, false); assert!((s.left() - 0.5).abs() < 0.02, "{}", s.left()); go(&mut s, &l, 60.0, true); assert!((s.left() - 0.5).abs() < 0.02, "pointing stops the clock"); go(&mut s, &l, 7.2, false); assert_eq!(s.left(), 0.0);
        let two = [n(1, Sort::Update), n(2, Sort::Asks)]; go(&mut s, &two, 40.0, false); assert_eq!(s.left(), 1.0, "a question doesn't go, and news behind it waits"); go(&mut s, &l, 1.0, false); assert!(s.left() > 0.9);
    }
    #[test] fn ages_read_well() { assert_eq!([0, 59, 60, 3599, 7300].map(ago), ["now", "now", "1 min", "59 min", "2 hr"]); }
}
