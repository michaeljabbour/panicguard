//! The first run: four short pages. Nothing is on, and nothing is saved, until Start.
use super::{finish::{light, regular}, lines::{self, Felt, Line}, *};

pub struct State { pub page: usize, pub held: bool, pub login: bool, pub auto: bool, pub share: bool }
impl Default for State { fn default() -> State { State { page: 0, held: false, login: true, auto: true, share: true } } }
pub const SIZE: egui::Vec2 = vec2(316.0, 456.0);

impl Ui {
    pub fn welcome(&mut self, ui: &mut Egui) {
        let (c, p, ctx, o) = (self.c, ui.painter().clone(), ui.ctx().clone(), ui.max_rect().min); let at = |x: f32, y: f32| o + vec2(x, y); let i = self.welcome.page; let held = self.welcome.held;
        ui.interact(Rect::from_min_size(o, vec2(SIZE.x, 196.0)), Id::unique("move"), Sense::drag()).drag_started().then(|| ctx.send_viewport_cmd(egui::ViewportCommand::StartDrag));
        let l = |k: u64, y: f32, w: f32, s: f32| Line { id: lines::id("welcome") ^ k, a: at(24.0, y), b: at(292.0, y), width: w, swing: s, color: c.strong, ..Default::default() };
        match i {
            0 => self.lines.push(l(2, 118.0, 2.0, 2.4)), 1 => self.lines.extend([Line { color: c.line, ..l(0, 54.0, 1.0, 0.2) }, l(1, 84.0, 2.0, 2.6), l(2, 114.0, 1.4, 0.2), l(3, 144.0, 5.0, 1.0), l(4, 170.0, 1.0, 3.4)]),
            2 => self.lines.extend([Line { color: c.line, ..l(0, 54.0, 1.0, 0.2) }, Line { color: if held { c.line } else { c.very }, held, felt: Some(Felt { at: 0.8, size: vec2(46.0, 24.0), color: c.felt }), ..l(2, 114.0, 9.0, 8.0) }, Line { color: c.line, ..l(4, 170.0, 1.0, 0.2) }]),
            _ => self.lines.extend([Line { a: at(92.0, 108.0), b: at(172.0, 108.0), ..l(0, 0.0, 4.0, 14.0) }, Line { a: at(164.0, 108.0), b: at(226.0, 108.0), held: true, felt: Some(Felt { at: 0.16, size: vec2(20.0, 44.0), color: c.felt }), ..l(1, 0.0, 4.0, 0.0) }]),
        }
        let kind = self.os.computer(); let (title, text, go) = [("TheGuard", format!("It watches over your {kind} and stays out of your way."), "Show me"), ("Every line is an app", "Thicker holds more memory. Moving is working. Run your pointer across them.".into(), "Next"), ("If one gets out of hand", "TheGuard lays felt on it, and it goes still. Its windows stay as they were, and you decide what happens next.".into(), "Next"), (self.os.home(), String::new(), "Start")][i].clone();
        p.text(at(24.0, 211.0), Align2::LEFT_CENTER, title, light(25.0), c.ink); para(&p, at(24.0, 235.0), &text, regular(14.5), c.quiet, 268.0);
        if i == 3 { let s = &self.welcome; let rows = [("Open when I log in", s.login), ("Pause the biggest app if memory runs out", s.auto), ("Connect my AI tools so they take turns. They may pause an app, and I\u{2019}m told", s.share)]; let mut y = 238.0;
            for (k, (name, on)) in rows.into_iter().enumerate() { let h = if k == 0 { 44.0 } else if k == 1 { 46.0 } else { 62.0 }; let g = p.layout(name.into(), regular(14.0), c.ink, 206.0); p.galley(pos2(o.x + 24.0, o.y + y + h / 2.0 - g.size().y / 2.0), g, c.ink);
                if self.toggle(ui, Rect::from_min_size(at(252.0, y + h / 2.0 - 12.0), vec2(40.0, 24.0)), Rect::from_min_size(at(18.0, y), vec2(280.0, h)), on, name) { let s = &mut self.welcome; *[&mut s.login, &mut s.auto, &mut s.share][k] ^= true } y += h } }
        p.text(at(24.0, 422.0), Align2::LEFT_CENTER, format!("{} of 4", i + 1), regular(13.0), c.quiet); let b = self.sized(ui, at(300.0, 404.0), true, 36.0, go, Look::Full);
        if b.clicked() { if i < 3 { self.welcome.page += 1; self.welcome.held = false } else { let (login, auto, share) = (self.welcome.login, self.welcome.auto, self.welcome.share); let mut s = self.act.settings(); s.welcomed = true; s.open_at_login = login; s.auto_pause = auto; s.agents_share = share; s.tools_offered = share; let d = self.act.set(s); if d.ok { if share { self.act.tools(crate::tools::Job::Connect(None)) } self.next = Some(Which::Panel) } else { self.say(d) } } ctx.request_repaint() }
        if ctx.memory(|m| m.focused()).is_none() { b.request_focus() }
        if i == 2 { let b = self.sized(ui, pos2(b.rect.left() - 8.0, o.y + 404.0), true, 36.0, if held { "Let go" } else { "Hold it" }, Look::Edge); if b.clicked() { self.welcome.held = !held } }
        if ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) { if i > 0 { self.welcome.page -= 1 } else { self.close = true } }
        let x = Rect::from_min_size(at(SIZE.x - 34.0, 8.0), vec2(26.0, 26.0)); if self.hit(ui, x, "welcome-close", "Close without starting", Role::Button, None, true).clicked() { self.close = true } let m = x.center(); for s in [1.0, -1.0] { p.line_segment([m + vec2(-3.6, -3.6 * s), m + vec2(3.6, 3.6 * s)], Stroke::new(1.3, c.quiet)); }
    }
}
