//! Bids: agents around a table, with this computer's memory as the stakes. Every chip, bid and price is what the guard has written down.
//! Points are chips, ten to a chip. The strings are the same as everywhere else: thickness is memory, movement is work, and felt means it isn't going yet.
use super::{finish::{clock, light, medium, regular, size}, lines::{self, Felt, Line}, *};
use std::collections::HashMap;

#[derive(Default)]
pub struct State { /** The same turns on a line of time. */ pub time: bool, was: Option<HashMap<u32, Turn>>, won: Vec<Won>, /** Claims that have just been made, and when. */ came: Vec<(u32, f64)> }
/// A turn that has just been won: whose, what it bid and paid, and when.
struct Won { id: u32, bid: u32, paid: u32, at: f64 }
#[cfg(feature = "pictures")] impl State { pub fn win(&mut self, id: u32, bid: u32, paid: u32, at: f64) { self.won.push(Won { id, bid, paid, at }) } pub fn come(&mut self, id: u32, at: f64) { self.came.push((id, at)) } }
/// How long the chips take to be paid, and how long the seat says so.
const SLIDE: f64 = 1.1; const SAID: f64 = 6.0;
/// How long a new bid takes to be pushed forward, and memory to change hands.
const PUSH: f64 = 0.6;
/// From 0 to 1, slow at both ends.
fn eased(age: f64, long: f64) -> f32 { let e = (age / long).clamp(0.0, 1.0) as f32; e * e * (3.0 - 2.0 * e) }
const CHIP: egui::Vec2 = vec2(26.0, 5.0);
const PER_CHIP: u32 = 10;

/// What decides who is next: the bid, and a point for every ten seconds of waiting.
pub fn standing(t: &AgentTurn, by_bid: bool) -> u64 { if by_bid { t.bid as u64 + t.waited / 10 } else { t.waited / 10 } }
/// The same in a word: the points, or how long it has waited where bids don't count.
fn counts(t: &AgentTurn, by_bid: bool) -> String { if t.first { "First".into() } else if by_bid { standing(t, by_bid).to_string() } else { format!("{} min", (t.waited / 60).max(1)) } }
/// Waiting claims, the next to be considered first.
pub fn queue(a: &AgentsState) -> Vec<&AgentTurn> { let mut v: Vec<&AgentTurn> = a.turns.iter().filter(|t| t.state == Turn::Waiting).collect(); v.sort_by_key(|t| (!t.first, std::cmp::Reverse(standing(t, a.by_bid)), std::cmp::Reverse(t.waited), t.id)); v }
/// The heading: who is bidding, and for what.
pub fn title(a: &AgentsState) -> String {
    let w = queue(a); let mut who: Vec<u32> = w.iter().map(|t| t.seat).collect(); who.sort(); who.dedup();
    if !a.sharing { "Agents aren\u{2019}t sharing".into() } else if who.len() == 1 { let one = &w[0].agent; if a.by_bid { format!("{one} is bidding for {}", size(w[0].mb)) } else { format!("{one} is waiting for {}", size(w[0].mb)) } }
    else if !who.is_empty() { format!("{} for a turn", finish::count(who.len(), "", if a.by_bid { "agents are bidding" } else { "agents are waiting" })) }
    else if a.turns.is_empty() { "The table is open".into() } else { "No bids right now".into() }
}
pub fn note(a: &AgentsState) -> String {
    if !a.sharing { return "Turn it on in Settings, and they take turns instead of running out of memory.".into() }
    if a.by_bid { "Each agent has 100 points an hour. The highest bid goes first, and waiting adds a point every ten seconds.".into() } else { "You chose first to ask, first to go. Bids don\u{2019}t count.".into() }
}
fn chips(p: &Painter, foot: Pos2, points: u32, color: Color32, spot: Color32) {
    for i in 0..points.div_ceil(PER_CHIP).min(12) { let r = Rect::from_center_size(foot - vec2(0.0, i as f32 * (CHIP.y + 1.0) + CHIP.y / 2.0), CHIP); p.rect_filled(r, 2.4, color); let spot = color.lerp_to_gamma(spot, 0.5); for (x, w) in [(-9.0, 2.0), (0.0, 7.0), (9.0, 2.0)] { p.rect_filled(Rect::from_center_size(r.center() + vec2(x, 0.0), vec2(w, CHIP.y)), 0.0, spot); } }
}

impl Ui {
    pub fn bids_view(&mut self, ui: &mut Egui, r: Rect) {
        let a = self.v.agents.clone(); let p = ui.painter().clone(); let time = if self.table.time && a.sharing { format!("{} is free for agents now. {} is always kept free, and no bid can touch it.", size(a.room_mb), size(a.kept_free_mb)) } else { note(&a) };
        self.heading(&p, r.min, &title(&a), &time);
        if let Some(i) = self.pick(ui, pos2(r.right() - 40.0, r.top() + 24.0), "Bids", &[("Table", None), ("Timeline", None)], Some(self.table.time as usize)) { self.table.time = i == 1 }
        // always in the same place, whoever is bidding
        if a.sharing { let ctx = ui.ctx().clone(); if self.sized(ui, pos2(r.right() - 192.0, r.top() + 25.0), true, 30.0, if self.settings.copied.is_some_and(|t| self.now - t < 3.0) { "Copied" } else { "Copy instructions" }, Look::Edge).on_hover_text("What agents are told, to paste into one that isn\u{2019}t connected").clicked() { ctx.copy_text(self.act.prompt().into()); self.settings.copied = Some(self.now); ctx.request_repaint_after_secs(3.1) } }
        let body = Rect::from_min_max(r.min + vec2(0.0, 100.0), r.max); if self.table.time { return self.turns(ui, body, &a) }
        let side = (r.width() * 0.25).clamp(236.0, 320.0); let board = Rect::from_min_max(pos2(body.right() - side - 28.0, body.top()), pos2(body.right() - 28.0, body.bottom() - 20.0));
        self.table(ui, Rect::from_min_max(body.min + vec2(28.0, 0.0), pos2(board.left() - 28.0, body.bottom() - 20.0)), &a); self.board(ui, board, &a);
    }
    /// A claim that was waiting and now runs has been won. Seen here, so nothing has to be kept for it anywhere else.
    pub(super) fn table_news(&mut self, a: &AgentsState) {
        let now: HashMap<u32, Turn> = a.turns.iter().map(|t| (t.id, t.state)).collect();
        if let Some(was) = &self.table.was { for t in a.turns.iter().filter(|t| !was.contains_key(&t.id)) { self.table.came.push((t.id, self.now)) } for t in a.turns.iter().filter(|t| t.state == Turn::Running && was.get(&t.id) == Some(&Turn::Waiting)) { self.table.won.push(Won { id: t.id, bid: t.bid.max(t.paid), paid: t.paid, at: self.now }) } }
        self.table.was = Some(now); let at = self.now; self.table.won.retain(|w| at - w.at < SAID); self.table.came.retain(|w| at - w.1 < PUSH);
    }

    fn table(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let cloth = |k: f32| c.ground.lerp_to_gamma(c.felt, k);
        // the cloth, with a rail around it
        p.rect(r, 44.0, cloth(0.17), Stroke::new(1.4, cloth(0.5)), StrokeKind::Inside); p.rect_stroke(r.shrink(7.0), 37.0, Stroke::new(1.0, cloth(0.3)), StrokeKind::Inside);
        let seat_h = 74.0; let high = ((r.height() - 2.0 * seat_h) * 0.27).clamp(54.0, 104.0); let bar = Rect::from_center_size(r.center(), vec2(r.width() - 56.0, high));

        // the stakes: all of the memory, to scale
        let total = self.v.now.total_mb.max(1) as f32; let running: Vec<&AgentTurn> = a.turns.iter().filter(|t| t.state != Turn::Waiting).collect(); let theirs: u64 = running.iter().map(|t| t.mb).sum();
        let (house, open) = (a.kept_free_mb as f32 / total, a.room_mb as f32 / total); let taken = theirs as f32 / total; let others = (1.0 - house - open - taken).max(0.0); let k = bar.width() / (house + open + taken + others).max(1.0);
        // memory changes hands in half a second. Movement off, or only the usual drift of free memory, is shown at once and costs no frames
        let slow = self.moving(); let news = !self.table.came.is_empty() || self.table.won.iter().any(|w| self.now - w.at < SLIDE); let flow = |key: u32, f: f32, new: bool| { let i = Id::unique(("share", key)); if !slow || !news { ctx.animate_value_with_time(i, f, 0.0) } else { if new { ctx.animate_value_with_time(i, 0.0, 0.0); } ctx.animate_value_with_time(i, f, PUSH as f32) } };
        let new: Vec<u32> = self.table.came.iter().map(|w| (w.0, w.1)).chain(self.table.won.iter().map(|w| (w.id, w.at))).filter(|w| w.1 == self.now).map(|w| w.0).collect(); let shares: Vec<f32> = running.iter().map(|t| flow(t.id, t.mb as f32 / total, new.contains(&t.id))).collect(); let (others, open) = (flow(u32::MAX, others, false), flow(u32::MAX - 1, open, false)); let k = if slow { bar.width() / (house + open + others + shares.iter().sum::<f32>()).max(0.01) } else { k };
        if slow && news && self.watched(&ctx) { ctx.request_repaint() }
        let mut x = bar.left(); let mut part = |f: f32| { let q = Rect::from_min_max(pos2(x, bar.top()), pos2(x + f * k, bar.bottom())); x = q.right(); q };
        let say = |q: Rect, name: &str, much: &str, ink: Color32, quiet: Color32| { let w = q.width() - 12.0; let (f, g) = (regular(12.0), medium(if q.width() < 60.0 { 11.5 } else { 13.0 })); if width(&p, much, g.clone()) > w {      // too narrow for words side by side, so they run up it
                for gap in [" ", "\n"] { let t = p.layout_no_wrap(format!("{name}{gap}{much}"), regular(11.5), ink); if t.size().x > q.height() - 8.0 || t.size().y > q.width() - 2.0 { continue } let at = q.center() + vec2(-t.size().y, t.size().x) / 2.0; p.add(egui::epaint::TextShape::new(at, t, ink).with_angle(-std::f32::consts::FRAC_PI_2)); break } return
            } let whole = width(&p, name, f.clone()) <= w || w > 60.0; if whole { fit(&p, q.left() + 8.0, q.top() + 15.0, name, f, quiet, w); } fit(&p, q.left() + 8.0, q.top() + if whole { 32.0 } else { 15.0 }, much, g, ink, w); };
        let q = part(others); p.rect_filled(q.shrink(1.0), 5.0, c.wash); say(q, "You and your apps", &size((others * total) as u64), c.ink, c.quiet);
        let mut mine: HashMap<u32, Rect> = HashMap::new(); for (t, f) in running.iter().zip(&shares) { let q = part(*f); mine.insert(t.id, q); p.rect_filled(q.shrink(1.0), 5.0, cloth(0.42)); if let (true, Some(w)) = (slow, self.table.won.iter().find(|w| w.id == t.id)) { let glow = 1.0 - eased(self.now - w.at - SLIDE, 0.8); if glow > 0.0 { p.rect_stroke(q.shrink(1.0), 5.0, Stroke::new(2.0, c.heavy.gamma_multiply(glow)), StrokeKind::Inside); } } say(q, &t.agent, &size(t.mb), c.ink, c.quiet); }
        let pot = part(open); p.rect(pot.shrink(1.0), 5.0, cloth(0.26), Stroke::new(1.6, c.felt), StrokeKind::Inside);
        let big = size(a.room_mb); let f = light((high * 0.46).clamp(24.0, 46.0)); if width(&p, &big, f.clone()) + 20.0 < pot.width() { p.text(pot.center() - vec2(0.0, 7.0), Align2::CENTER_CENTER, big, f, c.ink); let word = if a.sharing { "up for bids" } else { "free" }; fit(&p, pot.center().x - width(&p, word, regular(12.5)).min(pot.width() - 12.0) / 2.0, pot.bottom() - 13.0, word, regular(12.5), c.ink, pot.width() - 12.0); }
        let bank = part(house); p.rect(bank.shrink(1.0), 5.0, c.deep, Stroke::new(1.0, c.edge), StrokeKind::Inside); say(bank, if bank.width() < 74.0 { "House" } else { "The house" }, &size(a.kept_free_mb), c.ink, c.quiet);
        let z = ui.interact(bank, Id::unique("house"), Sense::hover()); let kept = size(a.kept_free_mb); self.explain(&z, 7, bank, |_| Tip { near: bank, title: Some("The house".into()), lines: vec![(TipLine::Plain, format!("{kept} is always kept free.")), (TipLine::Plain, "No bid can touch it.".into())], act: "Change it in Settings, under Agents." });

        // the seats, in the order the agents came, so nobody moves when someone wins
        let cols = ((r.width() - 24.0) / 178.0).floor().clamp(1.0, 6.0) as usize; let most = cols * 2; let mut seats: Vec<Seat> = if a.sharing { a.seats.clone() } else { vec![] };
        for t in &a.turns { if !seats.iter().any(|s| s.id == t.seat) { seats.push(Seat { id: t.seat, agent: t.agent.clone(), points: 0, may_bid: t.may_bid }) } }
        if seats.len() > most { let busy = |s: &Seat| a.turns.iter().any(|t| t.seat == s.id); let (mut on, off): (Vec<Seat>, Vec<Seat>) = seats.into_iter().partition(busy); on.extend(off); seats = on }
        let more = seats.len().saturating_sub(most); let shown = seats.len().min(most); let (up, down) = (shown.div_ceil(2), shown / 2); let q = queue(a);
        for (i, s) in seats.iter().take(most).enumerate() {
            let top = i % 2 == 0; let (n, of) = (i / 2, if top { up } else { down }); let wide = (r.width() - 24.0) / of.max(1) as f32; let w = wide.min(250.0) - 8.0; let mid = r.left() + 12.0 + wide * (n as f32 + 0.5);
            let b = Rect::from_min_size(pos2(mid - w / 2.0, if top { r.top() + 12.0 } else { r.bottom() - 12.0 - seat_h }), vec2(w, seat_h)); self.seat(ui, b, top, bar, pot, bank, s, a, &q, &mine);
        }
        if seats.is_empty() && !a.sharing { let b = pos2(r.center().x - 80.0, r.bottom() - 12.0 - seat_h / 2.0 - 15.0); if self.button(ui, Rect::from_min_size(b, vec2(160.0, 30.0)), "Open agent settings", Look::Edge).clicked() { self.settings.section = 4; self.run(&ctx, Do::Open(Which::Console(Tab::Settings))) } }
        else if seats.is_empty() { p.text(pos2(r.center().x, r.top() + 12.0 + seat_h / 2.0), Align2::CENTER_CENTER, "No agent has sat down yet. Each one takes a seat when it first asks for memory.", regular(14.0), c.ink); let b = pos2(r.center().x - 96.0, r.bottom() - 12.0 - seat_h / 2.0 - 15.0); if self.button(ui, Rect::from_min_size(b, vec2(192.0, 30.0)), if self.settings.copied.is_some_and(|t| self.now - t < 3.0) { "Copied" } else { "Copy what agents are told" }, Look::Edge).clicked() { ctx.copy_text(self.act.prompt().into()); self.settings.copied = Some(self.now); ui.ctx().request_repaint_after_secs(3.1) } }
        if more > 0 { p.text(pos2(r.center().x, r.bottom() + 10.0), Align2::CENTER_CENTER, format!("{more} more {} on the timeline", if more == 1 { "agent" } else { "agents" }), regular(12.0), c.quiet); }
    }

    #[allow(clippy::too_many_arguments)]
    fn seat(&mut self, ui: &mut Egui, b: Rect, top: bool, bar: Rect, pot: Rect, bank: Rect, s: &Seat, a: &AgentsState, queue: &[&AgentTurn], mine: &HashMap<u32, Rect>) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let all: Vec<&AgentTurn> = a.turns.iter().filter(|t| t.seat == s.id).collect(); let bids: Vec<&&AgentTurn> = queue.iter().filter(|t| t.seat == s.id).collect();
        let main = all.iter().find(|t| Some(t.id) == self.agents.why).or(bids.first().map(|t| **t).as_ref()).or(all.first()).copied().cloned(); let won = main.as_ref().and_then(|t| self.table.won.iter().find(|w| w.id == t.id)).map(|w| (w.bid, w.paid, self.now - w.at));
        let line = match &main {
            None if !s.may_bid => "You don\u{2019}t let it bid".to_string(), None => "Not bidding".into(),
            Some(t) => match (t.state, won) { (Turn::Running, Some((_, 0, _))) => "Its turn. Nobody bid against it".into(), (Turn::Running, Some((_, paid, _))) => format!("Won, and paid {paid}"), (Turn::Running, None) => t.why.clone(), (Turn::Held, _) => "On hold".into(),
                (Turn::Waiting, _) if t.first => format!("Next for {}, your choice", size(t.mb)), (Turn::Waiting, _) if !t.may_bid || !a.by_bid => format!("Waits for {}", size(t.mb)), (Turn::Waiting, _) => format!("Bids {} for {}", t.bid, size(t.mb)) } };
        let left = format!("{} {} left", s.points, if s.points == 1 { "point" } else { "points" }); let on = main.as_ref().is_some_and(|t| Some(t.id) == self.agents.why); if on { p.rect_filled(b, 10.0, c.wash); }
        let x = self.hit(ui, b, ("seat", s.id), &format!("{}, {line}, {left}", s.agent), Role::Button, Some(on), !on);
        if let Some(t) = &main { if x.clicked() { self.run(&ctx, Do::WhyAgent(t.id)) } self.right(&x, |s| s.agent_items(t)); }

        // its chips: what is left of the hour, less what it has pushed forward
        let gone = won.is_some_and(|w| w.2 < SLIDE); let pushed: u32 = if a.by_bid { bids.iter().map(|t| t.bid).sum() } else { 0 }; let hand = s.points.saturating_sub(pushed); let foot = pos2(b.left() + 24.0, b.bottom() - 6.0); chips(&p, foot, hand, c.strong, c.ground);
        let tx = b.left() + 48.0; let tw = b.width() - 54.0; let ty = b.center().y; fit(&p, tx, ty - 17.0, &s.agent, medium(14.5), c.ink, tw); let hot = won.is_some_and(|w| w.1 > 0); fit(&p, tx, ty + 1.0, &line, if hot { medium(12.5) } else { regular(12.5) }, if hot { c.heavy } else { c.ink }, tw);
        fit(&p, tx, ty + 18.0, &if all.len() > 1 { format!("{left} \u{b7} {} claims", all.len()) } else { left }, regular(12.0), c.quiet, tw);

        // from the seat to the stakes: one string for each claim
        let edge = |x: f32| pos2(x, if top { b.bottom() + 5.0 } else { b.top() - 5.0 }); let near = |q: Rect, x: f32| pos2(x.clamp(q.left() + 8.0, (q.right() - 8.0).max(q.left() + 8.0)), if top { bar.top() - 3.0 } else { bar.bottom() + 3.0 }); let total = self.v.now.total_mb as f32 / 1024.0;
        let mut all = all; if let Some(m) = bids.iter().find(|t| Some(t.id) == self.agents.why).or(bids.first()) { let m = m.id; all.sort_by_key(|t| t.id == m) }
        // the one that says its number is at the outside: on the right, or on the left near the table’s right edge
        let n = all.len() as f32; let gap = ((b.width() - CHIP.x) / (n - 1.0).max(1.0)).min(34.0); let left = b.center().x + (n - 1.0) / 2.0 * gap + 146.0 > bar.right() + 4.0; if left { all.reverse() }
        for (i, t) in all.iter().enumerate() {
            let x = b.center().x + (i as f32 - (n - 1.0) / 2.0) * gap; let to = near(*mine.get(&t.id).unwrap_or(&pot), if t.state == Turn::Waiting { x } else { mine[&t.id].center().x }); let from = edge(x); let w = lines::width(t.mb as f32 / 1024.0, total).clamp(1.2, 9.0); let waits = t.state == Turn::Waiting; let still = t.state != Turn::Running;
            let tall = if a.by_bid && t.may_bid && !t.first { t.bid.div_ceil(PER_CHIP).min(12) as f32 * (CHIP.y + 1.0) } else { 0.0 }; let stop = if !waits { to } else if top { pos2(from.x, to.y - 10.0 - w / 2.0 - tall.max(22.0)) } else { from.lerp(pos2(from.x, to.y), 0.5) };
            let new = self.table.came.iter().find(|w| w.0 == t.id).map(|w| eased(self.now - w.1, PUSH)); let old = self.table.won.iter().find(|w| w.id == t.id).map(|w| eased(self.now - w.at, PUSH)); let stop = match (self.moving(), new, old) { (true, Some(e), _) => from.lerp(stop, 0.08 + 0.92 * e), (true, None, Some(e)) if !waits => from.lerp(stop, 0.5 + 0.5 * e), _ => stop };
            self.lines.push(Line { id: lines::id("bid") ^ t.id as u64, a: from, b: stop, width: w, color: if still { c.line } else { c.strong }, swing: if still || !self.set.movement { 0.0 } else { (0.9 + w * 0.22).min(2.6) }, held: still, felt: Some(Felt { at: if waits { 0.5 } else { 0.8 }, size: vec2(w + 14.0, 8.0), color: c.felt }), ..Default::default() });
            if waits { // its bid, on the cloth in front of it, and what it counts for now
                let foot = if top { pos2(stop.x, to.y - 4.0) } else { pos2(stop.x, stop.y - 4.0 - w / 2.0) }; if a.by_bid && t.may_bid && !t.first { let e = if self.moving() { new.unwrap_or(1.0) } else { 1.0 }; chips(&p, (from + vec2(0.0, if top { 14.0 } else { -4.0 })).lerp(foot, e), t.bid, c.heavy, c.ground); if e < 1.0 { continue } }
                if i != if left { 0 } else { all.len() - 1 } { continue } let extra = if t.first { "your choice".into() } else if !a.by_bid { "waiting".into() } else if t.waited < 10 { "points".into() } else { format!("{} + {} for waiting", t.bid, t.waited / 10) }; let (dx, side) = if left { (-20.0, Align2::RIGHT_CENTER) } else { (20.0, Align2::LEFT_CENTER) };
                p.text(foot + vec2(dx, -17.0), side, counts(t, a.by_bid), medium(17.0), c.ink); p.text(foot + vec2(dx, -2.0), side, extra, regular(11.5), c.quiet);
            }
        }
        // the winner pays the house what the next best bid, and keeps the rest
        if let (true, Some((bid, paid, age)), false, true) = (gone, won, !self.moving(), a.by_bid) { if bid > 0 { let e = eased(age, SLIDE); let from = edge(b.center().x) + vec2(0.0, if top { 34.0 } else { -14.0 }); let fade = 1.0 - (e - 0.75).max(0.0) * 4.0;
            if paid > 0 { chips(&p, from.lerp(bank.center(), e), paid, c.heavy.gamma_multiply(fade), c.ground.gamma_multiply(fade)); } if bid > paid { chips(&p, from.lerp(foot, e), bid - paid, c.strong.gamma_multiply(fade), c.ground.gamma_multiply(fade)); } } if self.watched(&ctx) { ctx.request_repaint() } }
        else if won.is_some() { ctx.request_repaint_after_secs(1.0) }
    }

    /// Beside the table: who is next and what was settled, or everything about the claim that was picked.
    fn board(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let mut y = r.top() + 10.0; let head = |y: &mut f32, s: &str| { p.text(pos2(r.left(), *y), Align2::LEFT_CENTER, s, medium(14.0), c.ink); *y += 24.0 };
        if let Some(t) = self.agents.why.and_then(|i| a.turns.iter().find(|t| t.id == i)) {
            fit(&p, r.left(), y, &t.agent, medium(17.0), c.ink, r.width() - 60.0); if self.sized(ui, pos2(r.right(), y - 14.0), true, 28.0, "Close", Look::Plain).clicked() { self.agents.why = None } y += 20.0;
            for (s, col) in [(t.because.clone(), c.ink), (if t.why.is_empty() { "It didn\u{2019}t say what for.".into() } else { format!("It says: \u{201c}{}\u{201d}", t.why) }, c.quiet), (if t.tools.is_empty() { String::new() } else { format!("{} {} to itself.", if t.state == Turn::Waiting { "Needs" } else { "Has" }, t.tools.join(" and ")) }, c.quiet)] { if !s.is_empty() { y += para(&p, pos2(r.left(), y), &s, regular(13.5), col, r.width()) + 8.0 } }
            y += 4.0; for i in self.agent_items(t) { if self.sized(ui, pos2(r.left(), y), false, 30.0, &i.name, if i.red { Look::Red } else { Look::Edge }).clicked() { self.run(&ctx, i.run) } y += 36.0 } return
        }
        let q = queue(a); if !q.is_empty() { head(&mut y, "Next up");
            for (i, t) in q.iter().take(4).enumerate() { let b = Rect::from_min_size(pos2(r.left() - 8.0, y - 10.0), vec2(r.width() + 16.0, 42.0)); let n = counts(t, a.by_bid); let when = if t.starts_in == 0 { "Can start now".into() } else { format!("In {}{}", super::agents::mins(t.starts_in), t.behind.as_ref().map_or(String::new(), |b| format!(", after {b}"))) };
                if self.hit(ui, b, ("next", t.id), &format!("{}, {}, {n}, {when}", i + 1, t.agent), Role::Button, None, true).clicked() { self.run(&ctx, Do::WhyAgent(t.id)) }
                p.text(pos2(r.left(), y), Align2::LEFT_CENTER, (i + 1).to_string(), regular(13.5), c.quiet); let w = width(&p, &n, medium(14.0)); fit(&p, r.left() + 20.0, y, &t.agent, medium(13.5), c.ink, r.width() - 30.0 - w); p.text(pos2(r.right(), y), Align2::RIGHT_CENTER, n, medium(14.0), c.ink); fit(&p, r.left() + 20.0, y + 18.0, &when, regular(12.5), c.quiet, r.width() - 20.0); y += 46.0 }
            if q.len() > 4 { p.text(pos2(r.left() + 20.0, y - 2.0), Align2::LEFT_CENTER, format!("{} more", q.len() - 4), regular(12.5), c.quiet); y += 20.0 } y += 10.0 }
        head(&mut y, "Settled"); if a.decisions.is_empty() { para(&p, pos2(r.left(), y - 8.0), "Wins, prices and waits are written here.", regular(13.0), c.quiet, r.width()); }
        for d in a.decisions.iter().take(20) { let t = clock(d.t, self.os); let mut j = egui::text::LayoutJob::single_section(d.text.clone(), egui::TextFormat { line_height: Some(18.0), ..egui::TextFormat::simple(regular(13.0), c.ink) }); j.wrap.max_width = r.width(); j.wrap.max_rows = 3; let g = p.layout_job(j); let h = g.size().y; if y + 8.0 + h > r.bottom() { break } p.text(pos2(r.left(), y), Align2::LEFT_CENTER, t, regular(12.0), c.quiet); p.galley(pos2(r.left(), y + 9.0), g, c.ink); y += h + 26.0 }
    }
}
