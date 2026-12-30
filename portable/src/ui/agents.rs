//! Agents sharing the computer: whose turn it is, what looked wrong, and the rules for deciding that.
use super::{finish::{clock, medium, regular, size}, lines::{self, Felt, Line}, *};
use crate::rubric::{Rubric, Signal};

#[derive(Clone, Copy, Debug, Default, PartialEq)] pub enum Sub { #[default] Health, Turns, Signals, Rules }
#[derive(Default)] pub struct State { pub sub: Sub, pub why: Option<u32>, pub cell: (usize, usize), pub draft: Option<Rubric>, pub trial: Option<(Rubric, Result<(crate::rubric::Trial, crate::rubric::Trial), Vec<String>>)>, judged: usize, health: Option<(std::time::Instant, Vec<String>)> }
fn mins(s: u64) -> String { let m = s.div_ceil(60).max(1); if m == 1 { "about a minute".into() } else { format!("about {m} minutes") } }
fn limit(s: &Signal, k: usize) -> f64 { [s.note, s.less, s.hold][k] }
fn set_limit(s: &mut Signal, k: usize, v: f64) { *[&mut s.note, &mut s.less, &mut s.hold][k] = v }
pub fn shown(s: &Signal, x: f64) -> String { let n = |x: f64, d: usize| { let t = format!("{x:.d$}"); if t.contains('.') { t.trim_end_matches('0').trim_end_matches('.').to_string() } else { t } }; if s.measure == "used_over_claimed" { format!("{}\u{d7}", n(x, 2)) } else if s.measure.ends_with("_gb") { format!("{} GB", n(x, 1)) } else if s.measure.ends_with("_secs") { format!("{x:.0} s") } else { format!("{x:.0}") } }
fn range(s: &Signal) -> (f64, f64, f64) { match s.id.as_str() { "over" => (1.0, 3.0, 0.05), "unclaimed" => (0.0, 16.0, 0.5), "loose" => (0.0, 8.0, 0.1), "late" => (30.0, 120.0, 5.0), "retries" => (1.0, 20.0, 1.0), "pieces" => (2.0, 40.0, 1.0), "undone" => (1.0, 5.0, 1.0), "rules" => (1.0, 2.0, 1.0), _ => (0.0, (s.hold * 3.0).max(1.0), (s.hold / 50.0).max(0.01)) } }
const STEPS: [&str; 3] = ["write it down", "ask for less", "hold it"];

impl Ui {
    pub fn agents_view(&mut self, ui: &mut Egui, r: Rect) {
        let p = ui.painter().clone(); let a = self.v.agents.clone(); let subs = ["Overview", "Turns", "Signals", "Rubric"]; let sub = self.agents.sub;
        let (title, note) = match sub {
            Sub::Health => ("Agent health".into(), "Measured work and reported progress".into()),
            Sub::Turns if !a.sharing => ("Agents aren\u{2019}t sharing".into(), "Turn it on in Settings, and they take turns instead of running out of memory.".into()),
            Sub::Turns => (if a.room_mb < 1024 { "No room for more".into() } else { format!("Room for {} more", if a.room_mb >= 10_240 { format!("{} GB", a.room_mb / 1024) } else { size(a.room_mb) }) }, format!("{} is always kept free. No bid can touch it.", size(a.kept_free_mb))),
            Sub::Signals => (if a.signals.is_empty() { "Nothing to look at".into() } else { finish::count(a.signals.len(), "thing to look at", "things to look at") }, "TheGuard measured these itself. What an agent says never changes the result.".into()),
            Sub::Rules => ("What counts as trouble".into(), "Pick a limit and move it. TheGuard tries the change on your last seven days before using it.".to_string()) };
        self.heading(&p, r.min, &title, &note);
        if let Some(i) = self.pick(ui, pos2(r.right() - 40.0, r.top() + 50.0), "Agents", &subs.map(|s| (s, None)), Some(sub as usize)) { self.agents.sub = [Sub::Health, Sub::Turns, Sub::Signals, Sub::Rules][i] }
        let body = Rect::from_min_max(r.min + vec2(0.0, 106.0), r.max); match sub { Sub::Health => self.health_view(ui, body, &a), Sub::Turns => self.turns(ui, body, &a), Sub::Signals => self.signals(ui, body, &a), Sub::Rules => self.rules(ui, body, &a) }
    }
    fn turns(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let n = a.turns.len(); if n == 0 { p.text(r.min + vec2(40.0, 40.0), Align2::LEFT_CENTER, if a.sharing { "No agent is doing heavy work right now." } else { "" }, regular(14.0), c.ink); }
        let bottom = 118.0; let fits = (((r.height() - bottom - 34.0) / 60.0) as usize).max(1); let each = ((r.height() - bottom - 34.0) / n.clamp(1, fits) as f32).min(72.0); let x0 = r.left() + 452.0; let far = r.right() - 128.0;
        let most = a.turns.iter().map(|t| t.starts_in + t.lasts).max().unwrap_or(0).clamp(600, 7200); let per = (far - x0) / (most as f32 * 1.08);
        for (i, t) in a.turns.iter().take(fits).enumerate() {
            let b = Rect::from_min_size(r.min + vec2(26.0, i as f32 * each), vec2(r.width() - 52.0, each.min(64.0))); let on = self.agents.why == Some(t.id); if on { p.rect_filled(b, 10.0, c.wash); }
            let what = match t.state { Turn::Held => "On hold".to_string(), Turn::Waiting => format!("Starts in {}{}", mins(t.starts_in), t.behind.as_ref().map_or(String::new(), |b| format!(", after {b}"))), Turn::Running => t.why.clone() }; let bid = if t.first { ("First".to_string(), "your choice") } else if !t.may_bid { ("No bid".into(), "your choice") } else { (t.bid.to_string(), if t.bid == 1 { "point" } else { "points" }) };
            let x = self.hit(ui, b, ("agent", t.id), &format!("{}, {}, {what}, {} {}", t.agent, size(t.mb), bid.0, bid.1), Role::Button, Some(on), !on); if x.clicked() { self.run(&ctx, Do::WhyAgent(t.id)) } self.right(&x, |s| s.agent_items(t)); let y = b.center().y;
            fit(&p, b.left() + 14.0, y - 10.0, &t.agent, medium(15.0), c.ink, 300.0); fit(&p, b.left() + 14.0, y + 10.0, &what, regular(13.0), c.quiet, 300.0); p.text(pos2(r.left() + 430.0, y), Align2::RIGHT_CENTER, size(t.mb), regular(14.0), c.ink); p.text(pos2(b.right() - 14.0, y - 9.0), Align2::RIGHT_CENTER, bid.0, regular(14.0), c.ink); p.text(pos2(b.right() - 14.0, y + 9.0), Align2::RIGHT_CENTER, bid.1, regular(12.0), c.quiet);
            let gb = t.mb as f32 / 1024.0; let w = (gb * 0.85).clamp(1.4, 26.0); let still = t.state != Turn::Running; let sx = x0 + t.starts_in as f32 * per; let ex = (sx + (t.lasts as f32 * per).max(w + 10.0)).min(far); let start = sx + w / 2.0 + if still { 4.0 } else { 0.0 };
            self.lines.push(Line { id: lines::id("turn") ^ t.id as u64, a: pos2(start, y), b: pos2((ex - w / 2.0).max(start + 4.0), y), width: w, color: if still { c.line } else { c.strong }, swing: if still || !self.set.movement { 0.0 } else { (1.0 + gb * 0.18).min(3.0) }, held: still, felt: Some(Felt { at: 0.0, size: vec2(9.0, w + 14.0), color: c.felt }), ..Default::default() });
        }
        if n > fits { p.text(pos2(r.left() + 40.0, r.bottom() - bottom - 12.0), Align2::LEFT_CENTER, format!("{} more", n - fits), regular(12.0), c.quiet); }
        if n > 0 { let y = r.top() + each * n.min(fits) as f32 + 6.0; let step = if most > 3600 { 1800 } else if most > 1500 { 600 } else { 300 }; for k in 0.. { let t = k * step; if t as f32 * per > far - x0 - 30.0 { break } p.text(pos2(x0 + t as f32 * per, y), Align2::LEFT_CENTER, if t == 0 { "Now".into() } else { format!("{} minutes", t / 60) }, regular(12.0), c.quiet); } }
        let mut y = r.bottom() - bottom + 14.0; let why = self.agents.why.and_then(|i| a.turns.iter().find(|t| t.id == i));
        let rows: Vec<(String, String)> = match why { Some(t) => vec![(t.agent.clone(), t.because.clone()), ("Doing".into(), format!("It says: {}", t.why))], None => a.decisions.iter().take(4).map(|d| (clock(d.t, self.os), d.text.clone())).collect() };
        for (k, s) in rows { let w = if why.is_some() { 96.0 } else { 78.0 }; fit(&p, r.left() + 40.0, y, &k, regular(14.0), c.quiet, w - 10.0); fit(&p, r.left() + 40.0 + w, y, &s, regular(14.0), c.ink, r.width() - 80.0 - w); y += 25.0 }
    }

    fn signals(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let (c, p) = (self.c, ui.painter().clone()); let mut y = r.top() + 4.0;
        for g in a.signals.iter().take(3) { let o = pos2(r.left() + 40.0, y); fit(&p, o.x, y + 50.0, &g.title, medium(18.0), c.ink, 340.0); p.text(pos2(o.x, y + 78.0), Align2::LEFT_CENTER, "", regular(14.0), c.ink); let h = para(&p, pos2(o.x, y + 68.0), &g.outcome, regular(14.0), c.ink, 330.0); p.text(pos2(o.x, y + 78.0 + h), Align2::LEFT_CENTER, clock(g.t, self.os), regular(14.0), c.quiet);
            let (x, top) = (o.x + 366.0, y + 39.0); let hot = if g.step == crate::rubric::Step::Hold { c.very } else { c.heavy }; let id = lines::id(&g.id); let sw = |v: f32| if self.set.movement { v } else { 0.0 }; let gb = |m: Option<u64>| m.map_or(1.0, |m| m as f32 / 1024.0); let (left, right);
            if let (Some(cl), Some(us)) = (g.claimed_mb, g.used_mb) { self.lines.push(Line { id, a: pos2(x + 6.0, top + 18.0), b: pos2(x + 264.0, top + 18.0), width: (gb(Some(cl)) * 0.75).clamp(1.4, 14.0), color: c.line, ..Default::default() }); self.lines.push(Line { id: id ^ 1, a: pos2(x + 6.0, top + 48.0), b: pos2(x + 264.0, top + 48.0), width: (gb(Some(us)) * 0.85).clamp(1.4, 18.0), color: hot, swing: sw(2.4), ..Default::default() }); (left, right) = (format!("Claimed {}", size(cl)), format!("Used {}", size(us))) }
            else if g.signal == "loose" { self.lines.push(Line { id, a: pos2(x + 6.0, top + 34.0), b: pos2(x + 150.0, top + 18.0), width: 2.4, color: c.strong, swing: sw(1.6), ..Default::default() }); self.lines.push(Line { id: id ^ 1, a: pos2(x + 120.0, top + 34.0), b: pos2(x + 264.0, top + 54.0), width: 1.8, color: hot, swing: sw(3.0), ..Default::default() }); (left, right) = (g.agent.clone(), g.used_mb.map_or("Helper".into(), |m| format!("Helper, {}", size(m)))) }
            else { // how far past the limit it went: the limit is where the quiet line ends
                let s = a.rubric.as_ref().and_then(|r| r.signals.iter().find(|s| s.id == g.signal)); let lim = s.map_or(1.0, |s| s.less); let is = g.measured.unwrap_or(f64::NAN); let f = if is.is_finite() && is > 0.0 { (lim / is).clamp(0.08, 1.0) as f32 } else { 1.0 };
                self.lines.push(Line { id, a: pos2(x + 6.0, top + 18.0), b: pos2(x + 6.0 + 258.0 * f, top + 18.0), width: 3.0, color: c.line, ..Default::default() }); if is.is_finite() { self.lines.push(Line { id: id ^ 1, a: pos2(x + 6.0, top + 48.0), b: pos2(x + 264.0, top + 48.0), width: 3.0, color: hot, swing: sw(2.4), ..Default::default() }) } (left, right) = (s.map_or(String::new(), |s| format!("Limit {}", shown(s, lim))), match s { _ if !is.is_finite() => "Couldn\u{2019}t be measured".into(), Some(s) => format!("Reached {}", shown(s, is)), None => String::new() }) }
            p.text(pos2(x, top + 80.0), Align2::LEFT_CENTER, left, regular(13.0), c.quiet); p.text(pos2(x + 270.0, top + 80.0), Align2::RIGHT_CENTER, right, regular(13.0), c.quiet);
            let x = x + 306.0; let says = g.says.as_ref().map_or("It says: nothing about it.".into(), |s| format!("It says: \u{201c}{s}\u{201d}")); let h = para(&p, pos2(x, y + 41.0), &says, regular(14.0), c.quiet, (r.right() - x - 40.0).max(120.0)); let mut bx = x;
            for (i, (name, w)) in [("Worth telling me", true), ("Not worth it", false)].into_iter().enumerate() { let on = g.worth == Some(w); let b = Rect::from_min_size(pos2(bx, y + 53.0 + h), vec2(width(&p, name, medium(13.0)) + 24.0, 30.0)); if on { p.rect_filled(b, 8.0, c.wash); } p.rect_stroke(b, 8.0, Stroke::new(if on { 1.6 } else { 1.0 }, if on { c.ink } else { c.edge }), StrokeKind::Inside); if self.hit(ui, b, ("judge", &g.id, i), &format!("{name}: {}", g.title), Role::Button, Some(on), true).clicked() { self.act.judged(&g.id, w); self.agents.judged += 1; ui.ctx().request_repaint() } p.text(b.center(), Align2::CENTER_CENTER, name, medium(13.0), c.ink); bx = b.right() + 6.0 }
            y += 148.0;
        }
        let mut foot = vec![]; if a.more > 0 { foot.push(format!("{} not shown here.", finish::count(a.more, "more is", "more are"))) } if self.agents.judged > 0 { foot.push(if self.agents.judged == 1 { "Your answer is in the record, and the next change to the rubric is tried against it." } else { "Your answers are in the record, and the next change to the rubric is tried against them." }.into()) } else if a.settled > 0 { foot.push(if a.settled == 1 { "One smaller thing today settled itself.".into() } else { format!("{} smaller things today settled themselves.", a.settled) }) }
        p.text(pos2(r.left() + 40.0, y + 32.0), Align2::LEFT_CENTER, foot.join(" "), regular(14.0), c.ink);
    }

    fn rules(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let (c, p) = (self.c, ui.painter().clone()); let Some(now) = &a.rubric else { p.text(r.min + vec2(40.0, 40.0), Align2::LEFT_CENTER, "The rubric can\u{2019}t be read, so agents\u{2019} work is on hold.", regular(14.0), c.ink); return };
        let draft = self.agents.draft.clone().unwrap_or(now.clone()); let (mut si, k) = self.agents.cell; si = si.min(draft.signals.len().saturating_sub(1)); let col = |i: usize| r.right() - 40.0 - 59.0 - 118.0 * (2 - i) as f32; let n = draft.signals.len(); let each = ((r.height() - 120.0) / n.max(1) as f32).min(46.0);
        for (i, h) in ["Write it down", "Ask for less", "Hold it"].iter().enumerate() { p.text(pos2(col(i), r.top() + 9.0), Align2::CENTER_CENTER, h, regular(13.0), c.quiet); }
        for (i, s) in draft.signals.iter().enumerate() { let y = r.top() + 18.0 + each * (i as f32 + 0.5); fit(&p, r.left() + 40.0, y, &s.asks, regular(15.0), c.ink, col(0) - r.left() - 100.0);
            for j in 0..3 { let on = (i, j) == (si, k); let b = Rect::from_center_size(pos2(col(j), y), vec2(78.0, 32.0)); if on { p.rect_filled(b, 8.0, c.wash); } let v = shown(s, limit(s, j)); if self.hit(ui, b, ("limit", i, j), &format!("{} {} at {v}", s.asks, STEPS[j]), Role::Button, Some(on), !on).clicked() { self.agents.cell = (i, j) } p.text(b.center(), Align2::CENTER_CENTER, v, if on { medium(15.0) } else { regular(15.0) }, c.ink); } }
        let Some(s) = draft.signals.get(si) else { return }; let y = r.top() + 18.0 + each * n as f32 + 20.0; let name = format!("{}: {} at {}", s.asks.trim_end_matches('?'), STEPS[k], shown(s, limit(s, k))); fit(&p, r.left() + 40.0, y + 20.0, &name, regular(14.0), c.ink, 390.0); let (lo, hi, step) = range(s);
        if let Some(v) = self.slider(ui, Rect::from_min_size(pos2(r.left() + 40.0, y + 36.0), vec2(260.0, 20.0)), &name, limit(s, k), (lo.min(limit(s, k)), hi.max(limit(s, k))), step) { let mut d = draft.clone(); set_limit(&mut d.signals[si], k, (v / step).round() * step); self.agents.draft = Some(d); ui.ctx().request_repaint() }
        let same = draft.signals.iter().zip(&now.signals).all(|(a, b)| (0..3).all(|k| (limit(a, k) - limit(b, k)).abs() < 1e-9)); let times = |n: usize| match n { 1 => "once".to_string(), n => format!("{n} times") }; let w = a.week;
        let (words, no) = if same { (if w.caught + w.missed + w.false_alarms == 0 { "Nothing on the record this week yet.".into() } else { format!("This week it caught {}{}.", if w.missed == 0 { format!("all {} that mattered", w.caught) } else { format!("{} of {} that mattered", w.caught, w.caught + w.missed) }, if w.false_alarms > 0 { format!(", and spoke up {} for nothing", times(w.false_alarms)) } else { String::new() }) }, false) } else {
            // Tried when the slider rests somewhere new, not at every frame.
            let key = |r: &Rubric| r.signals.iter().flat_map(|s| [s.note, s.less, s.hold]).collect::<Vec<_>>(); if self.agents.trial.as_ref().is_none_or(|t| key(&t.0) != key(&draft)) { let t = self.act.trial(&draft); self.agents.trial = Some((draft.clone(), t)) }
            match &self.agents.trial.as_ref().unwrap().1 { Err(e) => (format!("Refused. {}", e.first().cloned().unwrap_or_default()), true), Ok((was, is)) => (format!("Passed. It still catches all {}{}.", is.caught, if was.false_alarms > is.false_alarms { let d = was.false_alarms - is.false_alarms; format!(", with {d} fewer false alarm{} a week", if d > 1 { "s" } else { "" }) } else { String::new() }), false) } };
        para(&p, pos2(r.left() + 458.0, y + 14.0), &words, regular(14.0), if no { c.heavy } else { c.ink }, (r.right() - r.left() - 458.0 - 190.0).max(150.0));
        let right = pos2(r.right() - 40.0, y + 16.0);
        if same { let s = format!("Version {}", now.version); let w = width(&p, &s, medium(13.0)) + 32.0; let b = Rect::from_min_size(right - vec2(w, 0.0), vec2(w, 34.0)); p.rect_filled(b, 9.0, c.wash); p.text(b.center(), Align2::CENTER_CENTER, s, medium(13.0), c.quiet); }
        else { let b = self.sized(ui, right, true, 34.0, if no { "Undo" } else { "Use it" }, if no { Look::Edge } else { Look::Full }); if b.clicked() { if !no { if let Err(e) = self.act.propose(draft) { self.said = Some((e.join(" "), self.now)) } } self.agents.draft = None; self.agents.trial = None; ui.ctx().request_repaint() } if !no && self.sized(ui, pos2(b.rect.left() - 6.0, right.y), true, 34.0, "Undo", Look::Plain).clicked() { self.agents.draft = None } }
    }
}

impl Ui {
    fn health_view(&mut self, ui: &mut Egui, body: Rect, a: &AgentsState) {
        if self.agents.health.as_ref().is_none_or(|(t,_)| t.elapsed().as_secs() >= 5) {
            self.agents.health = Some((std::time::Instant::now(), crate::budgets::summary(crate::now()).into_iter().chain(crate::health::read().unwrap_or_default()).collect()));
        }
        let rows = &self.agents.health.as_ref().unwrap().1;
        ui.scope_builder(egui::UiBuilder::new().max_rect(body.shrink2(vec2(40., 8.))), |ui| {
            egui::ScrollArea::vertical().id_salt("health").show(ui, |ui| {
                ui.heading(format!("{} available for new work", size(a.room_mb)));
                ui.label(format!("{} turns · {} signals · {} decisions", a.turns.len(), a.signals.len(), a.decisions.len()));
                ui.add_space(14.);
                ui.heading("AI apps running now");
                let mut apps: Vec<_> = self.v.apps.iter().filter(|app| app.kind == Kind::Ai).collect();
                apps.sort_by_key(|app| std::cmp::Reverse(app.memory_mb));
                if apps.is_empty() { ui.label("No recognized AI apps in the current sample."); }
                for app in apps {
                    ui.label(format!("{}    {}    {}% CPU    {}% GPU", app.name, size(app.memory_mb), app.cpu_percent, app.gpu_percent));
                }
                ui.add_space(16.);
                ui.heading("Process families and session reports");
                if rows.is_empty() { ui.label(egui::RichText::new("Connect a harness or the Ollama collector. See docs/HEALTH.md.").color(self.c.quiet)); }
                for text in a.families.iter().chain(rows) {
                    ui.label(egui::RichText::new(text).size(15.).color(self.c.ink));
                    ui.add_space(12.);
                }
            });
        });
    }
}
