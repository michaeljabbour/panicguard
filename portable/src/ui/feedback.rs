//! Feedback, over the console under its button: write it here, send it on GitHub, and see here what came of it.
use super::{finish::{clock, medium, regular}, notices::cross, *};
use crate::feedback::{alike, boxes, fitted, hour, new_code, system, tidy, title, Ask, Kind as What, Looking, Note, Report as Sent, Shown, Status, MOST};
use egui::{ScrollArea, TextEdit, UiBuilder};

pub const SIZE: egui::Vec2 = vec2(390.0, 560.0);
pub struct State { pub open: bool, pub yours: bool, pub kind: What, pub text: String, pub system: bool, pub hour: bool, pub week: Option<String>, pub preview: bool, /** The code of an agent's report that is being read. */ pub reading: Option<String>, code: String, mine: Option<(What, String)>, want: Option<String>, about: String, typing: bool, pub at: Option<Rect> }
impl Default for State { fn default() -> State { State { open: false, yours: false, kind: What::Problem, text: String::new(), system: true, hour: false, week: None, preview: false, reading: None, code: new_code(), mine: None, want: None, about: String::new(), typing: false, at: None } } }
impl State {
    fn put_back(&mut self) { if self.reading.take().is_some() { (self.kind, self.text) = self.mine.take().unwrap_or_default() } }
    pub fn close(&mut self) { self.week = None; self.open = false; self.preview = false; self.want = None; self.at = None; self.put_back() }
    /// Puts an agent's words where the person can read all of them, change them and send them. Their own unfinished words come back afterwards.
    fn read(&mut self, r: &Sent) { if self.reading.is_none() { self.mine = Some((self.kind, std::mem::take(&mut self.text))) } self.reading = Some(r.note.code.clone()); (self.kind, self.text) = (r.note.kind, r.note.text.clone()); self.system = true; self.week = None; self.hour = false; self.yours = false; self.preview = false; self.typing = true }
}

impl Ui {
    /// `what` is empty, "yours", a report as ":" and its code, or a notice as "?" and its sort.
    pub fn open_feedback(&mut self, what: &str) {
        let f = &mut self.feedback; f.open = true; f.preview = false; f.yours = what == "yours"; f.typing = !f.yours; if let Some(c) = what.strip_prefix(':') { f.want = Some(c.into()) }
        if let Some(s) = what.strip_prefix('?').and_then(|s| serde_json::from_value::<crate::notices::Sort>(s.into()).ok()) { if f.text.trim().is_empty() { f.text = format!("{}: ", s.plainly()) } } self.look_again()
    }
    /// GitHub is asked when Feedback opens, or when someone comes back to it. The guard holds it to once a minute.
    pub fn look_again(&mut self) { if self.feedback.open { self.act.report(Ask::Look(self.feedback.yours)); } }
    /// Exactly what goes, as it fits. The page is made from this, and so is the preview.
    pub fn feedback_note(&mut self) -> Note {
        if self.feedback.about.is_empty() && self.v.now.total_mb > 0 { self.feedback.about = system(self.v.now.total_mb) } let f = &self.feedback; let agent = f.reading.as_ref().and_then(|c| self.act.feedback().book.get(c).and_then(|r| r.note.agent.clone()));
        fitted(&Note { kind: f.kind, text: tidy(&f.text), system: match (f.system,&f.week) { (true,Some(w)) => Some(format!("{}\n\n{w}",f.about)), (true,None)=>Some(f.about.clone()), (false,w)=>w.clone() }, hour: if f.hour { hour(&self.v.history, self.v.time, self.v.now.gpu_percent.is_some()) } else { None }, agent, code: f.reading.clone().unwrap_or_else(|| f.code.clone()) })
    }
    fn send_feedback(&mut self) {
        if self.feedback.week.is_some() && !self.feedback.preview { self.feedback.preview = true; return }
        if self.feedback.text.trim().is_empty() { return } let n = self.feedback_note(); let d = self.act.report(Ask::Send(n)); let ok = d.ok; self.say(d); if !ok { return }
        let f = &mut self.feedback; if f.reading.is_some() { f.put_back() } else { f.text.clear(); f.kind = What::Problem; f.code = new_code() } f.week = None; f.hour = false; f.preview = false; f.yours = true
    }
    fn decline_feedback(&mut self, c: &str) { let d = self.act.report(Ask::Decline(c.into())); self.say(d); if self.feedback.reading.as_deref() == Some(c) { self.feedback.put_back(); self.feedback.yours = true } }

    pub(super) fn feedback_panel(&mut self, ui: &mut Egui, all: Rect) {
        if !self.feedback.open { return } let ctx = ui.ctx().clone(); let shown = self.act.feedback(); if let Some(r) = self.feedback.want.as_ref().and_then(|c| shown.book.get(c)).cloned() { self.feedback.want = None; if r.status == Status::Asked { self.feedback.read(&r) } else { self.feedback.yours = true } }
        if self.menu.is_none() && self.question.is_none() && ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) { if self.feedback.preview { self.feedback.preview = false } else { self.feedback.close(); return } }
        let r = Rect::from_min_size(pos2(all.right() - 20.0 - SIZE.x, all.top() + 52.0), vec2(SIZE.x, SIZE.y.min(all.height() - 64.0))); self.feedback.at = Some(r);
        egui::Area::new(Id::unique("feedback")).order(egui::Order::Middle).fixed_pos(r.min).constrain(false).show(&ctx, |ui| {
            ui.set_clip_rect(all); let p = ui.painter().clone(); let c = self.c; let back = ui.interact(r, Id::unique("feedback-back"), Sense::click()); back.widget_info(|| WidgetInfo::labeled(Role::Dialog, true, "Feedback")); shade(&p, r); p.rect(r, 14.0, c.ground, Stroke::new(1.0, c.edge), StrokeKind::Inside);
            let mut x = r.left() + 10.0; for (n, yours) in [("New", false), ("Yours", true)] { let on = self.feedback.yours == yours; let b = Rect::from_min_size(pos2(x, r.top() + 18.0), vec2(width(&p, n, medium(15.0)) + 20.0, 30.0)); if self.hit(ui, b, ("feedback-tab", n), n, Role::Tab, Some(on), !on).clicked() { self.feedback.yours = yours; self.look_again() } p.text(b.center(), Align2::CENTER_CENTER, n, medium(15.0), if on { c.ink } else { c.quiet }); x = b.right() + 2.0 }
            let b = Rect::from_min_size(pos2(r.right() - 42.0, r.top() + 18.0), vec2(30.0, 30.0)); let close = self.hit(ui, b, "feedback-close", "Close feedback", Role::Button, None, true).clicked(); cross(&p, b.center(), c.quiet);
            let inside = Rect::from_min_max(r.min + vec2(20.0, 62.0), r.max - vec2(20.0, 18.0)); if self.feedback.yours { self.feedback_yours(ui, inside, &shown) } else if self.feedback.preview { self.feedback_preview(ui, inside) } else { self.feedback_writing(ui, inside, &shown) } if close { self.feedback.close() }
        });
    }
    fn feedback_writing(&mut self, ui: &mut Egui, r: Rect, shown: &Shown) {
        let (c, p, ctx) = (self.c, ui.painter().clone(), ui.ctx().clone()); let k = Rect::from_min_size(r.min, vec2(r.width(), 36.0)); p.rect_filled(k, 10.0, c.deep); let w = (r.width() - 10.0) / 3.0;
        for (i, k) in What::ALL.into_iter().enumerate() { let on = self.feedback.kind == k; let b = Rect::from_min_size(r.min + vec2(3.0 + i as f32 * (w + 2.0), 3.0), vec2(w, 30.0)); if on { p.rect_filled(b, 7.0, c.card); } if self.hit(ui, b, ("what", i), k.title(), Role::RadioButton, Some(on), !on).clicked() { self.feedback.kind = k } p.text(b.center(), Align2::CENTER_CENTER, k.title(), if on { medium(13.5) } else { regular(13.5) }, if on { c.ink } else { c.quiet }); }
        // What happened, in their own words. A long one scrolls.
        let b = Rect::from_min_size(r.min + vec2(0.0, 48.0), vec2(r.width(), 76.0)); p.rect_filled(b, 10.0, c.card); let asks = self.feedback.kind.asks(); let mut text = std::mem::take(&mut self.feedback.text); let first = std::mem::take(&mut self.feedback.typing);
        let x = ui.scope_builder(UiBuilder::new().max_rect(b.shrink2(vec2(14.0, 11.0))), |ui| { ui.visuals_mut().selection.bg_fill = c.ink.gamma_multiply(0.25); ui.visuals_mut().selection.stroke.color = c.ink; ui.visuals_mut().text_cursor.stroke.color = c.ink; ScrollArea::vertical().id_salt("words").auto_shrink([false, false]).show(ui, |ui| ui.add(TextEdit::multiline(&mut text).id(Id::unique("feedback-text")).frame(egui::Frame::NONE).margin(0.0).font(regular(14.0)).text_color(c.ink).desired_width(f32::INFINITY).desired_rows(4).char_limit(MOST).lock_focus(false))).inner }).inner;
        x.widget_info(|| WidgetInfo::text_edit(true, "", &text, asks)); ctx.accesskit_node_builder(x.id, |b| b.set_label(asks)); if first { x.request_focus() } if x.has_focus() { p.rect_stroke(b, 10.0, Stroke::new(1.0, c.ink.gamma_multiply(0.5)), StrokeKind::Inside); } if text.is_empty() { p.text(b.min + vec2(14.0, 21.0), Align2::LEFT_CENTER, asks, regular(14.0), c.quiet); } self.feedback.text = text;
        // Under it: who wrote it, or that someone may have said it already.
        let y = b.bottom() + 31.0; let two = |a: (&str, FontId, Color32), b: (&str, FontId, Color32), w: f32| { fit(&p, r.left(), y - 10.0, a.0, a.1, a.2, w); fit(&p, r.left(), y + 10.0, b.0, b.1, b.2, w); }; let wrote = self.feedback.reading.clone().and_then(|c| Some((shown.book.get(&c)?.note.agent.clone()?, c)));
        if let Some((who, code)) = wrote { let b = self.sized(ui, pos2(r.right(), y - 15.0), true, 30.0, "Don\u{2019}t send", Look::Edge); two((&format!("{who} wrote this"), regular(14.0), c.ink), ("Change anything you like", regular(13.0), c.quiet), b.rect.left() - r.left() - 12.0); if b.clicked() { self.decline_feedback(&code) } }
        else if let Some(i) = alike(&self.feedback.text, &shown.issues, 1).first() { let mine = shown.book.reports.iter().any(|r| r.number == Some(i.number)); let b = self.sized(ui, pos2(r.right(), y - 15.0), true, 30.0, if mine { "Following" } else { "Me too" }, Look::Edge); two(("Someone may have said this", regular(13.0), c.quiet), (&i.title, regular(14.0), c.ink), b.rect.left() - r.left() - 12.0); if b.clicked() { let d = self.act.report(Ask::Join(i.number)); self.say(d) } }
        let empty = self.feedback.text.trim().is_empty(); self.feedback_note(); let about = self.feedback.about.clone(); let mut y = b.bottom() + 55.0;
        for (name, note, hour) in [("Version and system", about.as_str(), false), ("The last hour", "Memory and work, without app names", true)] { let on = if hour { self.feedback.hour } else { self.feedback.system }; fit(&p, r.left(), y + 14.0, name, regular(14.0), c.ink, 280.0); fit(&p, r.left(), y + 34.0, note, regular(13.0), c.quiet, 290.0); let s = Rect::from_min_size(pos2(r.right() - 40.0, y + 12.0), vec2(40.0, 24.0)); if self.toggle(ui, s, s.expand(5.0), on, name) { if hour { self.feedback.hour ^= true } else { self.feedback.system ^= true } } y += 44.0 }
        let on = self.feedback.week.is_some();
        let label = "Last 7 days and hardware";
        fit(&p, r.left(), y + 14., label, regular(14.), c.ink, 280.);
        fit(&p, r.left(), y + 34., "Known apps and resource usage", regular(13.), c.quiet, 290.);
        let s = Rect::from_min_size(pos2(r.right()-40.,y+12.),vec2(40.,24.));
        if self.toggle(ui,s,s.expand(5.),on,label) {
            let now=self.v.time;
            self.feedback.week=(!on).then(||crate::feedback::weekly(&self.act.history(now.saturating_sub(604800),now),now,self.v.now.gpu_percent.is_some()));
        }
        y+=44.;
        if !empty && self.sized(ui, pos2(r.left() - 8.0, y + 4.0), false, 28.0, "See exactly what goes", Look::Plain).clicked() { self.feedback.preview = true }
        para(&p, pos2(r.left(), r.bottom() - 90.0), "GitHub opens with this filled in. You send it with your own account, and anyone can read it.", regular(13.0), c.quiet, r.width()); self.send_button(ui, Rect::from_min_max(pos2(r.left(), r.bottom() - 38.0), r.max), empty)
    }
    fn send_button(&mut self, ui: &mut Egui, r: Rect, empty: bool) {
        let c = self.c; if empty { ui.painter().rect_filled(r, 10.0, c.wash); ui.painter().text(r.center(), Align2::CENTER_CENTER, "Continue on GitHub", medium(14.0), c.quiet); let x = ui.interact(r, Id::unique("send-off"), Sense::hover()); x.widget_info(|| WidgetInfo::labeled(Role::Button, false, "Continue on GitHub")); return }
        let keys = ui.input_mut(|i| i.consume_key(Modifiers::COMMAND, Key::Enter)); if self.button(ui, r, if self.feedback.week.is_some() && !self.feedback.preview { "Review before sharing" } else { "Continue on GitHub" }, Look::Full).clicked() || keys { self.send_feedback() }
    }
    /// Word for word, box by box, as GitHub's page will have it.
    fn feedback_preview(&mut self, ui: &mut Egui, r: Rect) {
        let (c, p) = (self.c, ui.painter().clone()); let n = self.feedback_note(); let [what, details, code] = boxes(&n); let cut = n.text != tidy(&self.feedback.text); let b = Rect::from_min_max(r.min, r.max - vec2(0.0, 90.0)); p.rect_filled(b, 10.0, c.deep);
        ui.scope_builder(UiBuilder::new().max_rect(b.shrink(14.0)), |ui| ScrollArea::vertical().id_salt("exactly").auto_shrink([false, false]).show(ui, |ui| { ui.style_mut().interaction.selectable_labels = true; let head = title(&n.text);
            for (name, t) in [("Title", head.as_str()), (n.kind.asks(), &what), ("Details", &details), ("Code", &code)] { if t.is_empty() { continue } ui.label(egui::RichText::new(name).font(regular(12.5)).color(c.quiet)); ui.add_space(2.0); ui.add(egui::Label::new(egui::RichText::new(t).font(regular(12.0)).color(c.ink)).wrap()); ui.add_space(14.0); }
            if cut { ui.add(egui::Label::new(egui::RichText::new("GitHub takes only so much this way, so the end is cut. You can add the rest there.").font(regular(13.0)).color(c.quiet)).wrap()); } }));
        p.text(pos2(r.left(), b.bottom() + 22.0), Align2::LEFT_CENTER, "Nothing else is added. The code is how TheGuard finds it again.", regular(12.5), c.quiet); let b = Rect::from_min_size(pos2(r.left(), r.bottom() - 38.0), vec2(74.0, 38.0)); if self.button(ui, b, "Back", Look::Edge).clicked() { self.feedback.preview = false } self.send_button(ui, Rect::from_min_max(pos2(b.right() + 8.0, b.top()), r.max), false)
    }
    fn feedback_yours(&mut self, ui: &mut Egui, r: Rect, s: &Shown) {
        let (c, p) = (self.c, ui.painter().clone()); let when = |t: u64| if finish::day(t) == finish::day(self.v.time) { clock(t, self.os) } else { format!("{} {}", finish::weekday(finish::day(t)), clock(t, self.os)) };
        let foot = match s.looking { Looking::Asking => "Asking GitHub\u{2026}".into(), Looking::Unreachable => format!("Couldn\u{2019}t reach GitHub.{}", if s.book.looked > 0 { format!(" Last asked {}.", when(s.book.looked)) } else { String::new() }), Looking::Idle if s.book.looked > 0 => format!("Asked GitHub at {}.", when(s.book.looked)), _ => String::new() }; p.text(pos2(r.left(), r.bottom() - 6.0), Align2::LEFT_CENTER, foot, regular(13.0), c.quiet);
        if s.book.reports.is_empty() { para(&p, r.min + vec2(0.0, 6.0), "Nothing yet. What you send shows here, with what came of it.", regular(14.0), c.quiet, r.width()); return }
        let mut run = None; let mut read = None; let area = Rect::from_min_max(r.min - vec2(8.0, 4.0), r.max - vec2(-8.0, 22.0)); let w = r.width();
        ui.scope_builder(UiBuilder::new().max_rect(area), |ui| ScrollArea::vertical().id_salt("yours").auto_shrink([false, false]).show(ui, |ui| for q in &s.book.reports {
            let p = ui.painter().clone(); let lay = |t: String, f: FontId, col, rows: usize| { let mut j = egui::text::LayoutJob::single_section(t, egui::TextFormat { line_height: Some((f.size * 1.4).round()), ..egui::TextFormat::simple(f, col) }); j.wrap.max_width = w; j.wrap.max_rows = rows; p.layout_job(j) };
            let by = match &q.note.agent { Some(a) => format!("Written by {a}.{}", if matches!(q.status, Status::Asked | Status::Declined) { "" } else { " You approved it." }), None if q.joined => "You said the same.".into(), None => String::new() }; let words = format!("{}.", q.status.words());
            let title = lay(q.title.clone(), medium(14.0), c.ink, 2); let mut under = vec![lay(words.clone(), regular(13.0), c.ink, 2)]; if let Some(l) = &q.latest { under.push(lay(format!("\u{201c}{}\u{201d}", l.1), regular(13.0), c.quiet, 4)) } if !by.is_empty() { under.push(lay(by.clone(), regular(13.0), c.quiet, 2)) }
            let h = 10.0 + title.size().y + 26.0 + under.iter().map(|g| g.size().y + 2.0).sum::<f32>() + 32.0 + 8.0; let (b, x) = ui.allocate_exact_size(vec2(area.width(), h), Sense::hover()); let said = format!("{}. {words} {}{by}", q.title, q.latest.as_ref().map_or(String::new(), |l| format!("They wrote: {} ", l.1))); x.widget_info(|| WidgetInfo::labeled(Role::Label, true, &said));
            let o = b.min + vec2(8.0, 10.0); let mut y = o.y + title.size().y; p.galley(o, title, c.ink); let (a, z) = (pos2(o.x + 2.0, y + 13.0), pos2(o.x + w - 2.0, y + 13.0)); lines::stroke(&p, vec![a, z], 1.0, c.line); let k = q.status.along(); if k > 0.0 { let e = a.lerp(z, k); lines::stroke(&p, if q.status == Status::InProgress { wave(a, e, 2.2) } else { vec![a, e] }, 3.4, c.strong) } y += 26.0; for g in under { let h = g.size().y; p.galley(pos2(o.x, y), g, c.ink); y += h + 2.0 }
            let code = q.note.code.clone(); let acts: Vec<(&str, Ask)> = match q.status { Status::Asked => vec![("Read it", Ask::Look(true)), ("Don\u{2019}t send", Ask::Decline(code.clone()))], Status::Waiting => vec![("Open it again", Ask::Again(code.clone())), ("Remove", Ask::Remove(code.clone()))], Status::Declined | Status::Gone => vec![("Remove", Ask::Remove(code.clone()))], _ => { let mut v = vec![("See it on GitHub", Ask::See(q.number.unwrap_or(0)))]; if q.status.ended() { v.push(("Remove", Ask::Remove(code.clone()))) } v } };
            let mut x = o.x - 8.0; for (n, a) in acts { let b = Rect::from_min_size(pos2(x, y + 2.0), vec2(width(&p, n, medium(13.0)) + 16.0, 28.0)); let k = self.hit(ui, b, ("yours", &code, n), &format!("{n}: {}", q.title), Role::Button, None, true); p.text(b.center(), Align2::CENTER_CENTER, n, medium(13.0), c.quiet); if k.clicked() { if n == "Read it" { read = Some(q.clone()) } else { run = Some(a) } } x = b.right() + 2.0 }
        }));
        if let Some(q) = read { self.feedback.read(&q) } match run { Some(Ask::Decline(c)) => self.decline_feedback(&c), Some(a) => { let d = self.act.report(a); self.say(d) } None => {} }
    }
}
