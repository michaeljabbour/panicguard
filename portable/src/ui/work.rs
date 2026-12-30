//! Agents, the first and third pages: every session with what it reported, and what the sessions have running.
use super::{finish::{regular, size}, *};
use crate::{check::{self, Found}, insight::{self, Disk, Work}};
use std::{collections::HashMap, sync::mpsc::{channel, Receiver}, thread, time::Instant};

#[derive(Default)] pub struct State { now: Work, looked: Option<Instant>, coming: Option<Receiver<Work>>, began: HashMap<u32, u64>, disk: Option<Disk>, measuring: Option<Receiver<Disk>>, checked: Option<(Found, u64)>, checking: Option<Receiver<Found>> }

impl Ui {
    /// Two columns that scroll together.
    fn columns(&mut self, ui: &mut Egui, r: Rect, name: &str, side: f32, mut left: impl FnMut(&mut Self, &mut Egui), mut right: impl FnMut(&mut Self, &mut Egui)) {
        let mut u = ui.new_child(egui::UiBuilder::new().max_rect(Rect::from_min_max(r.min + vec2(40.0, 4.0), pos2(r.right() - 28.0, r.bottom()))));
        egui::ScrollArea::vertical().id_salt(name).auto_shrink([false, false]).show(&mut u, |ui| { let all = (ui.available_width() - 12.0).max(0.0); let side = if side > 1.0 { side } else { (all - 36.0) * side }; let top = ui.cursor().min; let mut low = top.y;
            for (x, w, i) in [(0.0, all - side - 36.0, 0), (all - side, side, 1)] { let mut c = ui.new_child(egui::UiBuilder::new().max_rect(Rect::from_min_size(top + vec2(x, 0.0), vec2(w.max(40.0), 1.0e5)))); if i == 0 { left(self, &mut c) } else { right(self, &mut c) } low = low.max(c.min_rect().bottom()) }
            ui.allocate_space(vec2(all, low - top.y + 16.0)); });
    }

    pub fn sessions_view(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        let c = self.c; self.columns(ui, r, "sessions-page", 270.0, |s, ui| {
            s.needs_strip(ui, 6);
            for o in &a.overlaps { s.pair(ui, &format!("{} are working on the same files", o.agents.join(" and ")), "", true); let more = o.paths.len().saturating_sub(4); s.words(ui, &format!("{}{}. Nothing is blocked, but their changes could collide.", o.paths.iter().take(4).map(|p| if p == "." { "the whole worktree" } else { p }).collect::<Vec<_>>().join(", "), if more > 0 { format!(" and {more} more") } else { String::new() }), regular(12.5), c.quiet); ui.add_space(12.0) }
            let all = s.feed.live.clone(); let over = all.iter().filter(|l| l.over()).count(); if over == all.len() { s.words(ui, "No session is reporting now. Connect Claude Code, Codex or Amplifier to see what each one is doing, how full its context is and when it waits for you. docs/HEALTH.md says how.", regular(14.0), c.ink); ui.add_space(12.0) }
            for l in all.iter().filter(|l| s.agents.ended || !l.over()) { s.session(ui, l); s.words(ui, &l.detail, regular(12.0), c.quiet); ui.add_space(12.0) }
            if over > 0 { let b = s.sized(ui, ui.cursor().min - vec2(8.0, 0.0), false, 28.0, &if s.agents.ended { "Hide finished".into() } else { format!("Show {over} finished or quiet") }, Look::Plain); ui.add_space(32.0); if b.clicked() { s.agents.ended = !s.agents.ended } }
        }, |s, ui| {
            s.subscription(ui, false); let p = insight::providers(&s.feed.live);
            if !p.is_empty() { s.rule(ui); s.titled(ui, "Providers", ""); for p in p { s.pair(ui, &p.source, "", true); s.words(ui, &p.words(), regular(12.0), if p.trouble() { c.heavy } else { c.quiet }); ui.add_space(8.0) } }
            let mut apps: Vec<AppView> = s.v.apps.iter().filter(|x| x.kind == Kind::Ai).cloned().collect(); apps.sort_by_key(|x| std::cmp::Reverse(x.memory_mb));
            if !apps.is_empty() { s.rule(ui); s.titled(ui, "AI apps", &size(apps.iter().map(|x| x.memory_mb).sum())); for x in apps.iter().take(6) { s.pair(ui, &x.name, &format!("{}% CPU   {}", x.cpu_percent, size(x.memory_mb)), false) } }
            if !a.families.is_empty() { s.rule(ui); s.titled(ui, "Measured by TheGuard", ""); for f in &a.families { s.words(ui, f, regular(12.5), c.quiet); ui.add_space(4.0) } }
        });
    }

    /// Looks again every eight seconds while the page is open. The looking is done to the side, so the window never waits for it.
    fn look_at_work(&mut self, ctx: &egui::Context, a: &AgentsState) {
        if let Some((w, d)) = self.act.made_up() { let s = &mut self.agents.work; s.now = w; s.looked = Some(Instant::now()); s.disk = Some(d); s.checked = Some((Found::sample(), self.feed.now)); return }
        let s = &mut self.agents.work; if s.disk.is_none() { s.disk = Some(insight::last_disk()) }
        if let Some(w) = s.coming.as_ref().and_then(|r| r.try_recv().ok()) { for t in &w.trees { s.began.entry(t.pid).or_insert(t.total()); } s.now = w; s.coming = None; s.looked = Some(Instant::now()) } if let Some(f) = s.checking.as_ref().and_then(|r| r.try_recv().ok()) { s.checked = Some((f, self.feed.now)); s.checking = None } if let Some(d) = s.measuring.as_ref().and_then(|r| r.try_recv().ok()) { s.disk = Some(d); s.measuring = None }
        if s.coming.is_none() && s.looked.is_none_or(|t| t.elapsed().as_secs() >= 8) { let (tx, rx) = channel(); s.coming = Some(rx); let (ctx, before, turns) = (ctx.clone(), s.began.clone(), a.turns.clone()); let gpu = self.v.apps.iter().map(|x| (x.name.clone(), x.gpu_percent)).collect(); let roots = self.feed.live.iter().filter_map(|l| Some((l.pid?, l.name.clone(), l.told))).collect(); thread::spawn(move || { tx.send(insight::work(roots, gpu, turns, before)).ok(); ctx.request_repaint() }); }
        else { ctx.request_repaint_after_secs(2.0) }
    }
    pub fn work_view(&mut self, ui: &mut Egui, r: Rect, a: &AgentsState) {
        self.look_at_work(ui.ctx(), a); let c = self.c; let w = self.agents.work.now.clone(); let looked = self.agents.work.looked.is_some(); let wait = |s: &'static str| if looked { s } else { "Looking\u{2026}" }; self.columns(ui, r, "work-page", 0.48, |s, ui| {
            s.titled(ui, "Workers by session", ""); if w.trees.is_empty() { s.words(ui, wait("No session has said which program it runs in. docs/HEALTH.md says how to connect one."), regular(12.5), c.quiet) }
            for t in &w.trees { s.pair(ui, &t.name, &size(t.total()), true); s.words(ui, &t.words(), regular(12.5), c.quiet); if let Some(g) = t.grew.filter(|g| g.abs() >= 100) { s.words(ui, &format!("{} {} since you opened this page", if g > 0 { "Up" } else { "Down" }, size(g.unsigned_abs())), regular(12.0), if g >= 1024 { c.heavy } else { c.quiet }) } ui.add_space(10.0) }
            s.rule(ui); s.titled(ui, "Shared tools", ""); for t in &w.shared { s.pair(ui, t.name, "", true); s.words(ui, &format!("{}{}", t.words(), if t.outside() { " Whoever is using it didn\u{2019}t ask for it here." } else { "" }), regular(12.5), if t.outside() { c.heavy } else { c.quiet }); ui.add_space(8.0) }
            s.rule(ui); let spare: u64 = w.servers.iter().map(|x| x.spare).sum(); s.titled(ui, "MCP servers", &if spare > 0 { format!("{} in extra copies", size(spare)) } else { String::new() }); if w.servers.is_empty() { s.words(ui, wait("No MCP server was recognised."), regular(12.5), c.quiet) }
            for x in w.servers.iter().take(10) { s.pair(ui, &x.name, &size(x.mb), true); s.words(ui, &x.words(), regular(12.5), c.quiet); ui.add_space(8.0) } if spare > 0 { s.words(ui, "Each session starts its own copy. Closing sessions you have finished with gives the memory back.", regular(12.0), c.quiet) }
        }, |s, ui| {
            let n = w.ports.iter().filter(|p| p.clash()).count(); s.titled(ui, "Open ports", &if n > 0 { format!("{n} held twice") } else { String::new() }); if w.ports.is_empty() { s.words(ui, wait("Nothing of yours is listening."), regular(12.5), c.quiet) }
            for x in w.ports.iter().take(12) { let words = format!("{}   {}", x.port, x.words()); s.words(ui, &if x.clash() { format!("{words}. Which one answers depends on the address.") } else { words }, regular(12.5), if x.clash() { c.heavy } else { c.quiet }); ui.add_space(4.0) } if w.ports.len() > 12 { s.words(ui, &format!("and {} more", w.ports.len() - 12), regular(12.0), c.quiet) }
            s.rule(ui); s.containers(ui, &w.engines, looked);
            s.rule(ui); let d = s.agents.work.disk.clone().unwrap_or_default(); let busy = s.agents.work.measuring.is_some(); let at = ui.cursor().min + vec2(ui.available_width(), -4.0); let b = s.sized(ui, at, true, 28.0, if busy { "Measuring\u{2026}" } else if d.places.is_empty() { "Measure" } else { "Measure again" }, Look::Edge); s.titled(ui, "Disk use", ""); ui.add_space(6.0);
            if b.clicked() && !busy && s.act.made_up().is_none() { let (tx, rx) = channel(); s.agents.work.measuring = Some(rx); let (f, ctx) = (w.folders.clone(), ui.ctx().clone()); thread::spawn(move || { tx.send(insight::measure(&f)).ok(); ctx.request_repaint() }); }
            if d.places.is_empty() { s.words(ui, "Measures build output, caches, logs, containers, local models, agent records, and the worktrees of your open sessions. It can take a minute, so it only runs when you press the button.", regular(12.5), c.quiet) } let now = s.feed.now;
            for x in d.places.iter().take(12) { s.pair(ui, &x.name, &size(x.mb), true); s.words(ui, &format!("{}. {}", x.kind, x.words(now)), regular(12.0), c.quiet); ui.add_space(6.0) } if d.at > 0 { s.words(ui, &format!("Measured {} ago. TheGuard never deletes any of it.", insight::span(now.saturating_sub(d.at))), regular(12.0), c.quiet) }
            s.rule(ui); let found = s.agents.work.checked.clone(); let busy = s.agents.work.checking.is_some(); let at = ui.cursor().min + vec2(ui.available_width(), -4.0); let b = s.sized(ui, at, true, 28.0, if busy { "Checking\u{2026}" } else if found.is_none() { "Check" } else { "Check again" }, Look::Edge); s.titled(ui, "This computer", ""); ui.add_space(6.0);
            if b.clicked() && !busy && s.act.made_up().is_none() { let (tx, rx) = channel(); s.agents.work.checking = Some(rx); let ctx = ui.ctx().clone(); thread::spawn(move || { tx.send(check::look()).ok(); ctx.request_repaint() }); }
            let Some((f, at)) = found else { s.words(ui, "Looks for what can slow agents or stop them: battery power, limits on memory and processors, low disk space, a virtual machine and a proxy. It runs only when you press the button. Nothing is saved or sent, and nothing that identifies you or this computer is read.", regular(12.5), c.quiet); return };
            for x in f.rows() { s.pair(ui, x.name, &x.is, x.matters); if !x.why.is_empty() { s.words(ui, &x.why, regular(12.0), if x.matters { c.heavy } else { c.quiet }) } ui.add_space(6.0) } s.words(ui, &format!("Checked {} ago. It is forgotten when you close this window.", insight::span(now.saturating_sub(at))), regular(12.0), c.quiet)
        });
    }
}
