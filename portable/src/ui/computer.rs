//! This computer: what about it is in the agents' way, and what it is made of. The guard looks while a window is open.
use super::{finish::{light, regular}, *};
use crate::{check::{Row, CHECKS}, insight, tools::Job};

impl Ui {
    fn matters(&self) -> Vec<&Row> { self.v.computer.rows.iter().filter(|r| r.matters).collect() }
    /// The tools to offer, once. Empty when it was answered, or when agents aren't sharing at all.
    fn offered(&self) -> (Vec<String>, Vec<String>) { if !self.set.agents_share || self.v.tools.busy { return Default::default() } let all = |done: bool, l: Vec<&str>| if done { vec![] } else { l.into_iter().map(String::from).collect() }; (all(self.set.tools_offered, self.v.tools.ready()), all(self.set.skills_offered, self.v.tools.untold())) }
    /// Only the tools that were named: one that was turned down before stays as it is.
    fn answered(&mut self, names: Vec<String>) { let mut s = self.act.settings(); s.tools_offered = true; s.skills_offered = true; let d = self.act.set(s); if d.ok { for n in names { self.act.tools(Job::Connect(Some(n))) } } self.say(d) }

    /// On the Now page: one line that leads to the page, and the offer while it is open.
    pub fn computer_strip(&mut self, ui: &mut Egui) {
        let ctx = ui.ctx().clone(); self.offer(ui, true); let n = self.matters().len(); let note = if self.v.computer.rows.is_empty() { String::new() } else if n == 0 { "Fine".into() } else { format!("{n} to look at") };
        let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 28.0), Sense::hover()); let x = self.hit(ui, r.expand2(vec2(6.0, 0.0)), "computer-strip", &format!("This computer. {note}"), Role::Button, None, true); let (p, y) = (ui.painter(), r.center().y);
        fit(p, r.left(), y, "This computer", finish::medium(13.0), self.c.ink, r.width() - 110.0); chevron(p, pos2(r.right() - 4.0, y), 0.0, self.c.quiet); let w = p.text(pos2(r.right() - 16.0, y), Align2::RIGHT_CENTER, note, regular(12.5), if n > 0 { self.c.heavy } else { self.c.quiet }).width(); if n > 0 { mark(p, pos2(r.right() - w - 25.0, y), false, self.c.heavy) }
        ui.add_space(8.0); if x.clicked() { self.run(&ctx, Do::Open(Which::Console(Tab::Computer))) }
    }
    fn offer(&mut self, ui: &mut Egui, small: bool) {
        let (new, untold) = self.offered(); let all = [new.clone(), untold].concat(); if all.is_empty() { return } let skill = new.is_empty();
        self.words(ui, &if skill { format!("Tell {} when to ask?", insight::list(&all)) } else { format!("Connect {} to TheGuard?", insight::list(&all)) }, finish::medium(13.0), self.c.ink); if !small { self.words(ui, if skill { "They are connected, but nothing tells their agents to ask before heavy work. TheGuard adds a short skill to each tool\u{2019}s own folder. Disconnecting removes it." } else { "Their agents then ask before heavy work and take turns. TheGuard adds one entry to each tool\u{2019}s settings and a short skill to its folder. They can\u{2019}t see your history, and you can disconnect them here." }, regular(12.5), self.c.quiet) }
        ui.add_space(6.0); let at = ui.cursor().min; let yes = self.sized(ui, at, false, 28.0, if skill { "Add the skill" } else { "Connect" }, Look::Full); let no = self.sized(ui, pos2(yes.rect.right() + 8.0, at.y), false, 28.0, "No thanks", Look::Edge); ui.add_space(38.0); if yes.clicked() { self.answered(all) } else if no.clicked() { self.answered(vec![]) }
    }

    pub fn computer_view(&mut self, ui: &mut Egui, r: Rect) {
        let a = self.v.agents.clone(); self.look_at_work(ui.ctx(), &a); let (engines, known) = self.engines();
        let (seen, c) = (self.v.computer.clone(), self.c); let n = self.matters().len(); let title = if seen.rows.is_empty() { "This computer".to_string() } else if n == 0 { "Nothing here slows your agents".into() } else { format!("{} your agents", finish::count(n, "thing can slow", "things can slow")) };
        let note = if seen.rows.is_empty() { "TheGuard hasn\u{2019}t looked yet.".into() } else { format!("Looked {} ago. It stays on this computer, and is forgotten when TheGuard closes.", insight::span(self.v.time.max(seen.at) - seen.at)) }; let p = ui.painter().clone();
        p.text(r.min + vec2(40.0, 44.0), Align2::LEFT_CENTER, title, light(29.0), c.ink); p.text(r.min + vec2(40.0, 75.0), Align2::LEFT_CENTER, note, regular(14.0), c.quiet); if self.sized(ui, pos2(r.right() - 40.0, r.top() + 35.0), true, 30.0, "Look again", Look::Edge).clicked() { self.act.look_at_computer() }
        self.columns(ui, Rect::from_min_max(r.min + vec2(0.0, 106.0), r.max), "computer-page", 0.48, |s, ui| {
            let mut l: Vec<&Row> = seen.rows.iter().filter(|r| r.group == CHECKS).collect(); l.sort_by_key(|r| !r.matters); s.titled(ui, CHECKS, ""); if l.is_empty() { s.words(ui, "What can slow agents or stop them: power, limits, disk space, a proxy, the clock, changed provider addresses, Intel translation and more.", regular(12.5), c.quiet) } for r in l { s.row(ui, r) }
            s.rule(ui); let on = s.set.check_computer; let (q, _) = ui.allocate_exact_size(vec2(ui.available_width(), 26.0), Sense::hover()); ui.painter().text(q.left_center(), Align2::LEFT_CENTER, "Look by itself", finish::medium(13.0), c.ink); if s.toggle(ui, Rect::from_min_size(pos2(q.right() - 44.0, q.top()), vec2(44.0, 26.0)), q, on, "Look by itself") { let mut x = s.act.settings(); x.check_computer = !on; let d = s.act.set(x); s.say(d) }
            s.words(ui, "While a window of TheGuard is open. Nothing is saved or sent, and nothing that tells this computer from another is read.", regular(12.0), c.quiet);
            s.rule(ui); s.ports(ui); s.rule(ui); s.containers(ui, &engines, known);
        }, |s, ui| {
            s.disk_use(ui); s.rule(ui);
            let mut g = ""; for r in seen.rows.iter().filter(|r| r.group != CHECKS) { if r.group != g { if !g.is_empty() { s.rule(ui) } s.titled(ui, &r.group, ""); g = &r.group } s.row(ui, r) }
        });
    }
    fn row(&self, ui: &mut Egui, r: &Row) { self.pair(ui, &r.name, &r.is, r.matters); if !r.why.is_empty() { self.words(ui, &r.why, regular(12.0), if r.matters { self.c.heavy } else { self.c.quiet }) } ui.add_space(6.0) }
    pub(super) fn tool_settings(&mut self, ui: &mut Egui) {
        let (t, c) = (self.v.tools.clone(), self.c); self.titled(ui, "Agent apps", if t.busy { "Working\u{2026}" } else { "" }); self.offer(ui, false);
        if !t.busy { let word = "Check and repair"; let (q, _) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::hover()); let b = Rect::from_min_size(q.min + vec2(1.0, 1.0), vec2(width(ui.painter(), word, finish::medium(13.0)) + 24.0, 28.0)); ui.painter().rect_stroke(b, 8.0, Stroke::new(1.0, c.edge), StrokeKind::Inside); if self.hit(ui, b, ("tools", "repair"), word, Role::Button, None, true).clicked() { self.act.tools(Job::Repair) } ui.painter().text(b.center(), Align2::CENTER_CENTER, word, finish::medium(13.0), c.ink); ui.add_space(4.0) }
        if !t.said.is_empty() { self.words(ui, &t.said, regular(12.5), c.ink); ui.add_space(6.0) } if t.all.is_empty() && !t.busy && t.said.is_empty() { self.words(ui, if t.known { "None with a settings file was found." } else { "Looking for them needs Python 3.9 or later." }, regular(12.5), c.quiet) }
        for x in &t.all { let (q, _) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::hover()); let word = if x.managed { "Disconnect" } else if x.ready() && self.set.agents_share { "Connect" } else { "" }; let mut right = q.right();
            if !word.is_empty() && !t.busy { let w = width(ui.painter(), word, finish::medium(13.0)) + 24.0; let b = Rect::from_min_size(pos2(right - w, q.top() + 3.0), vec2(w, 28.0)); ui.painter().rect_stroke(b, 8.0, Stroke::new(1.0, c.edge), StrokeKind::Inside); if self.hit(ui, b, ("tool", &x.name), &format!("{word} {}", x.name), Role::Button, None, true).clicked() { self.act.tools(if x.managed { Job::Remove(x.name.clone()) } else { Job::Connect(Some(x.name.clone())) }) } ui.painter().text(b.center(), Align2::CENTER_CENTER, word, finish::medium(13.0), c.ink); right = b.left() - 12.0 }
            let p = ui.painter(); let w = fit(p, q.left(), q.center().y, &x.name, regular(13.0), c.ink, right - q.left()); fit(p, q.left() + w + 10.0, q.center().y, x.says(), regular(12.5), c.quiet, right - q.left() - w - 10.0); }
        if !self.set.agents_share { self.words(ui, "Agents aren\u{2019}t sharing. Turn that on in Settings, AI agents, to connect them.", regular(12.0), c.quiet) }
    }
}
