//! What the agent sessions last reported, and the parts every window shows it with.
use super::{finish::{medium, regular}, *};
use crate::insight::{self, Live, Need};

#[derive(Default)] pub struct Feed { pub live: Vec<Live>, pub limits: Vec<insight::Limit>, pub now: u64, read: Option<std::time::Instant> }

impl Ui {
    /// Reads the reports again every few seconds, while a window that shows them is open.
    pub fn hear(&mut self) {
        let now = if self.v.time > 0 { self.v.time } else { crate::now() };
        if self.feed.read.is_none_or(|t| t.elapsed().as_secs() >= 4) { self.feed.read = Some(std::time::Instant::now()); self.feed.live = insight::live(&self.act.reported(), now); self.feed.limits = crate::budgets::limits(&self.act.allowances(), now) } self.feed.now = now;
    }

    // ---- parts that follow one another down a column

    /// The name of a part, with a figure at its end.
    pub fn titled(&self, ui: &mut Egui, name: &str, right: &str) { self.line(ui, name, right, medium(13.0), self.c.ink, Role::Heading); ui.add_space(4.0) }
    pub fn pair(&self, ui: &mut Egui, name: &str, right: &str, strong: bool) { self.line(ui, name, right, if strong { medium(13.0) } else { regular(13.0) }, self.c.ink, Role::Label) }
    fn line(&self, ui: &mut Egui, name: &str, right: &str, f: FontId, col: Color32, role: Role) {
        let (r, x) = ui.allocate_exact_size(vec2(ui.available_width(), 21.0), Sense::hover()); x.widget_info(|| WidgetInfo::labeled(role, true, if right.is_empty() { name.to_string() } else { format!("{name}, {right}") })); let p = ui.painter(); let w = if right.is_empty() { 0.0 } else { width(p, right, regular(12.5)) + 10.0 };
        fit(p, r.left(), r.center().y, name, f, col, r.width() - w); if w > 0.0 { p.text(pos2(r.right(), r.center().y), Align2::RIGHT_CENTER, right, regular(12.5), self.c.quiet); }
    }
    /// A sentence or two, as many lines as it takes.
    pub fn words(&self, ui: &mut Egui, s: &str, f: FontId, col: Color32) {
        let w = ui.available_width().max(20.0); let lead = (f.size * 1.4).round(); let mut j = egui::text::LayoutJob::single_section(s.into(), egui::TextFormat { line_height: Some(lead), ..egui::TextFormat::simple(f, col) }); j.wrap.max_width = w; let g = ui.painter().layout_job(j);
        let (r, x) = ui.allocate_exact_size(vec2(w, g.size().y), Sense::hover()); x.widget_info(|| WidgetInfo::labeled(Role::Label, true, s)); ui.painter().galley(r.min, g, col);
    }
    pub fn rule(&self, ui: &mut Egui) { ui.add_space(12.0); let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 1.0), Sense::hover()); ui.painter().rect_filled(r, 0.0, self.c.edge); ui.add_space(12.0) }
    /// How full something is. Quiet until it matters, with a mark for how much of its time has gone.
    #[allow(clippy::too_many_arguments)] pub fn meter(&self, ui: &mut Egui, title: &str, value: f64, caption: &str, note: &str, tick: Option<f64>, ahead: bool) {
        let c = self.c; let level = if value >= 90.0 { Level::Critical } else if value >= 75.0 || ahead { Level::Strained } else { Level::Fine }; let col = match level { Level::Critical => c.very, Level::Strained => c.heavy, _ => c.strong }; let tall = if note.is_empty() { 27.0 } else { 44.0 };
        let (r, x) = ui.allocate_exact_size(vec2(ui.available_width(), tall), Sense::hover()); x.widget_info(|| WidgetInfo::labeled(Role::Label, true, format!("{title}, {caption}{}{note}", if note.is_empty() { "" } else { ". " }))); let p = ui.painter(); let w = p.text(pos2(r.right(), r.top() + 9.0), Align2::RIGHT_CENTER, caption, regular(12.5), if level == Level::Fine { c.ink } else { col }).width();
        let mut room = r.width() - w - 8.0; if level != Level::Fine { mark(p, pos2(r.right() - w - 9.0, r.top() + 9.0), level == Level::Critical, col); room -= 14.0 } fit(p, r.left(), r.top() + 9.0, title, regular(12.5), c.ink, room);
        let b = Rect::from_min_size(pos2(r.left(), r.top() + 20.0), vec2(r.width(), 5.0)); p.rect_filled(b, 2.5, c.wash); p.rect_filled(Rect::from_min_size(b.min, vec2((b.width() * value.clamp(0.0, 100.0) as f32 / 100.0).max(5.0), 5.0)), 2.5, col); if let Some(t) = tick { p.rect_filled(Rect::from_min_size(pos2((b.left() + b.width() * t as f32).min(b.right() - 1.5), b.top() - 3.0), vec2(1.5, 11.0)), 0.0, c.ink); }
        if !note.is_empty() { fit(p, r.left(), r.top() + 36.0, note, regular(11.5), c.quiet, r.width()); }
    }

    // ---- what the sessions add up to

    pub fn need_row(&self, ui: &Egui, r: Rect, n: &Need) -> Response {
        let (c, p) = (self.c, ui.painter()); let words = n.words(self.feed.now); let x = self.hit(ui, r, ("need", &n.id), &format!("{}, {words}", n.name), Role::Button, None, true); mark(p, pos2(r.left() + 13.0, r.center().y), false, c.heavy);
        fit(p, r.left() + 28.0, r.top() + 12.0, &n.name, medium(13.0), c.ink, r.width() - 46.0); fit(p, r.left() + 28.0, r.top() + 29.0, &words, regular(12.0), c.quiet, r.width() - 46.0); chevron(p, pos2(r.right() - 11.0, r.center().y), 0.0, c.quiet); x
    }
    /// Brings the session's own window to the front, or shows every session when that can't be done.
    pub fn show_session(&mut self, ctx: &egui::Context, id: &str) -> bool {
        if self.feed.live.iter().find(|l| l.id == id).is_some_and(|l| l.pid.is_some_and(|p| self.act.reveal(p, l.told, l.folder()))) { return true } self.agents.sub = agents::Sub::Health; self.run(ctx, Do::Open(Which::Console(Tab::Agents))); false
    }
    /// At the top of a page. A click opens the window it runs in.
    pub fn needs_strip(&mut self, ui: &mut Egui, most: usize) {
        let all = insight::needs(&self.feed.live); if all.is_empty() { return } let more = all.len() > most; let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), all.len().min(most) as f32 * 42.0 + if more { 28.0 } else { 0.0 } + 8.0), Sense::hover()); ui.painter().rect_filled(r, 10.0, self.c.wash); let (mut go, mut show) = (false, None);
        for (i, n) in all.iter().take(most).enumerate() { if self.need_row(ui, Rect::from_min_size(r.min + vec2(4.0, 4.0 + i as f32 * 42.0), vec2(r.width() - 8.0, 42.0)), n).clicked() { show = Some(n.id.clone()) } } if more { go |= self.sized(ui, pos2(r.left() + 4.0, r.bottom() - 30.0), false, 26.0, &format!("{} more", all.len() - most), Look::Plain).clicked() }
        if let Some(id) = show { let ctx = ui.ctx().clone(); self.show_session(&ctx, &id); } if go { let ctx = ui.ctx().clone(); self.agents.sub = agents::Sub::Health; self.run(&ctx, Do::Open(Which::Console(Tab::Agents))) } ui.add_space(12.0)
    }
    /// One line for each session, so that the subscription still shows below them.
    pub fn contexts(&mut self, ui: &mut Egui, most: usize) {
        self.titled(ui, "Context", ""); let going: Vec<Live> = self.feed.live.iter().filter(|l| !l.over()).cloned().collect(); if going.is_empty() { self.words(ui, "No session is reporting. docs/HEALTH.md says how to connect one.", regular(12.5), self.c.quiet) }
        let mut full: Vec<(&Live, f64)> = going.iter().filter_map(|l| Some((l, l.context?))).collect(); full.sort_by(|a, b| b.1.total_cmp(&a.1)); if full.is_empty() && !going.is_empty() { self.words(ui, "No session reports its context.", regular(12.5), self.c.quiet) }
        for (l, v) in full.iter().take(most) { self.meter(ui, &l.name, *v, &format!("{v:.0}% used"), "", None, false); ui.add_space(5.0) } if full.len() > most { self.words(ui, &format!("and {} more in Agents", full.len() - most), regular(12.0), self.c.quiet) }
    }
    pub fn session(&self, ui: &mut Egui, l: &Live) {
        match l.context { Some(v) => self.meter(ui, &l.name, v, &format!("{v:.0}% used"), &l.status, None, false), None => { self.pair(ui, &l.name, "", false); self.words(ui, &format!("{}. Context not reported", l.status), regular(11.5), self.c.quiet) } } ui.add_space(6.0)
    }
    pub fn subscription(&self, ui: &mut Egui, brief: bool) {
        self.titled(ui, "Subscription", ""); let now = self.feed.now; let all = insight::latest(self.feed.limits.clone(), now); if all.is_empty() { self.words(ui, "No limit reported. docs/USAGE.md says how to connect a provider.", regular(12.0), self.c.quiet) }
        for l in all { if brief { let used = format!("{:.0}%", l.used); self.meter(ui, &format!("{} {}", l.source, l.title().trim_end_matches(" limit").to_lowercase()), l.used, &l.resets.map_or(used.clone(), |r| format!("{used}, {} left", insight::span(r.saturating_sub(now)))), "", l.elapsed(now), l.ahead(now)); ui.add_space(5.0); continue } self.meter(ui, &format!("{} \u{b7} {}", l.source, l.title()), l.used, &format!("{:.0}% used", l.used), &l.words(now), l.elapsed(now), l.ahead(now)); ui.add_space(6.0) }
    }
}
