//! Opens one window and stays until it closes.
use super::{wire::{self, Far, News}, *};
use crate::state::Act;
use eframe::egui::{IconData, Theme, ViewportBuilder, ViewportCommand as Cmd};
use std::{sync::{Mutex, OnceLock}, time::Duration};

struct Window { expanded: bool, ui: Ui, which: Which, at: Option<[i32; 4]>, /** Someone asked for it, so it may have the keyboard. */ wants: bool, tall: f32, frames: u32, held: bool, linked: bool, raw: Option<Arc<winit::window::Window>>, spot: Option<Spot>, page: Arc<Mutex<Option<String>>>, close: Arc<Mutex<bool>>, asked: Option<std::sync::mpsc::Receiver<(Option<bool>, bool)>> }
/// Where the panel hangs from: beside the icon, above it when that is near the bottom of the screen.
#[derive(Clone, Copy, Debug, PartialEq)] pub struct Spot { left: i32, right: i32, edge: i32, rises: bool, pub limit: f32 }
/// `screen` is left, top, width, height in the screen's own pixels, and so is the icon.
pub fn spot(icon: Option<[i32; 4]>, screen: [i32; 4], scale: f64, os: Os) -> Spot {
    let px = |x: f64| (x * scale) as i32; let [l, t, w, h] = screen; let gap = px(12.0); let icon = icon.filter(|i| i[0] >= l && i[0] < l + w && i[1] >= t && i[1] < t + h && (i[0], i[1]) != (l, t));
    let rises = icon.map_or(os == Os::Windows, |i| i[1] + i[3] / 2 > t + h / 2); let edge = match icon { Some(i) if rises => i[1] - gap, Some(i) => i[1] + i[3].max(px(20.0)) + gap, None if rises => t + h - px(60.0), None => t + px(42.0) };
    let half = px(158.0); let right = icon.map_or(l + w - gap, |i| i[0] + i[2] / 2 + half).clamp(l + 2 * half + gap, (l + w - gap).max(l + 2 * half + gap)); Spot { left: l + gap, right, edge, rises, limit: ((if rises { edge - t } else { t + h - edge } - gap) as f64 / scale) as f32 }
}
impl Spot { pub fn corner(&self, wide: i32, tall: i32) -> (i32, i32) { (self.right - wide, if self.rises { self.edge - tall } else { self.edge }) } }

impl Window {
    /// The panel and the notices choose their own place, and are as tall as what is in them.
    fn hangs(&self) -> bool { matches!(self.which, Which::Panel | Which::Notices) }
    fn place(&mut self, ctx: &egui::Context) {
        let Some(w) = self.raw.clone() else { return }; let spot = *self.spot.get_or_insert_with(|| {
            let of = |m: &winit::monitor::MonitorHandle| { let (p, s) = (m.position(), m.size()); [p.x, p.y, s.width as i32, s.height as i32] }; let all: Vec<_> = w.available_monitors().collect();
            let mut s = { let m = self.at.and_then(|a| all.iter().find(|m| { let s = of(m); a[0] >= s[0] && a[0] < s[0] + s[2] && a[1] >= s[1] && a[1] < s[1] + s[3] }).cloned()).or(w.primary_monitor()).or(all.first().cloned()); m.map_or(Spot { left: 0, right: 1200, edge: 60, rises: false, limit: 700.0 }, |m| spot(self.at, of(&m), m.scale_factor(), Os::HERE)) }; if self.which == Which::Notices { s.right += (4.0 * w.scale_factor()) as i32 } s });      // its cards stand a little inside it
        let width = if self.which == Which::Panel && self.ui.feedback.open { 746. } else { room(self.which).0 }; self.ui.limit = spot.limit; let k = ctx.pixels_per_point(); let (wide, tall) = ((width * k).round() as i32, (self.tall * k).round() as i32); let (x, y) = spot.corner(wide, tall); let x = if self.ui.feedback.open { x.max(spot.left) } else { x }; if spot.rises { w.set_outer_position(winit::dpi::PhysicalPosition::new(x, y)); } ctx.send_viewport_cmd(Cmd::InnerSize(vec2(width, self.tall))); if !spot.rises { w.set_outer_position(winit::dpi::PhysicalPosition::new(x, y)); }
    }
}
impl eframe::App for Window {
    fn clear_color(&self, _: &egui::Visuals) -> [f32; 4] { if matches!(self.which, Which::Console(_)) { self.ui.c.ground.to_normalized_gamma_f32() } else { [0.0; 4] } }
    fn ui(&mut self, ui: &mut Egui, _: &mut eframe::Frame) {
        let ctx = ui.ctx().clone(); self.frames += 1;
        if let Some(p) = self.page.lock().unwrap().take() { if self.which == Which::Notices { self.ui.notices.earlier = p == "earlier"; self.ui.notices.focus = true } else if let Some(w) = p.strip_prefix("feedback ") { self.ui.open_feedback(w) } else { self.ui.console.tab = match wire::which("console", &p) { Which::Console(t) => Some(t), _ => None } } ctx.send_viewport_cmd(Cmd::Minimized(false)); ctx.send_viewport_cmd(Cmd::Focus); self.wants = true }
        self.ui.frame(ui, self.which);
        let focus = ctx.input(|i| i.viewport().focused);
        if focus == Some(true) && !self.held { self.held = true; self.wishes(&ctx); self.ui.look_again() } else if focus == Some(false) && self.held { self.held = false; self.ui.notices.earlier = false; if self.which == Which::Panel && !self.ui.feedback.open && self.ui.next.is_none() && std::env::var_os("THEGUARD_STAY").is_none() { self.ui.close = true } }
        if let Some((d, s)) = self.asked.as_ref().and_then(|r| r.try_recv().ok()) { self.asked = None; if self.ui.dark != d || self.ui.still != s { self.ui.dark = d; self.ui.still = s; ctx.request_repaint() } }
        let theme = if self.ui.finish == Finish::Stone { Theme::Light } else { Theme::Dark }; if ctx.theme() != theme { ctx.set_theme(theme) }
        if self.hangs() && ((self.ui.height - self.tall).abs() > 0.5 || (self.which == Which::Panel && self.ui.feedback.open != self.expanded)) { self.expanded = self.ui.feedback.open; self.tall = self.ui.height; self.place(&ctx); ctx.request_repaint() }
        if self.frames == 2 { if self.hangs() { self.place(&ctx) } ctx.send_viewport_cmd(Cmd::Visible(true)); if std::env::var_os("THEGUARD_STAY").is_none() && (self.which != Which::Notices || self.wants) { ctx.send_viewport_cmd(Cmd::Focus) } if self.linked      // a notice never takes the keyboard by itself
            { wire::say(&serde_json::json!({"shown": true})) } } else if self.frames < 2 { ctx.request_repaint() }
        if let Some(w) = self.ui.next.take() { if self.linked { wire::say_open(w); if self.which == Which::Notices {} else if self.which != Which::Panel || w != Which::Panel { self.ui.close = !matches!(self.which, Which::Console(_)) } } else { self.which = w; let (a, b) = room(w); ctx.send_viewport_cmd(Cmd::InnerSize(vec2(a, b))) } }
        if let Some(w) = self.ui.tell.take() { if self.linked { wire::say_feedback(&w) } }
        if self.ui.close || *self.close.lock().unwrap() { ctx.send_viewport_cmd(Cmd::Close) }
    }
}
impl Window {
    /// The system's answers can take a moment, so they are asked for to the side, each time someone comes back to the window.
    fn wishes(&mut self, ctx: &egui::Context) { let (tx, rx) = std::sync::mpsc::channel(); self.asked = Some(rx); let ctx = ctx.clone(); std::thread::spawn(move || { tx.send((finish::dark(), finish::still())).ok(); ctx.request_repaint(); }); }
}
fn room(w: Which) -> (f32, f32) { match w { Which::Panel => (316.0, 520.0), Which::Console(_) => (1080.0, 720.0), Which::Welcome => (welcome::SIZE.x, welcome::SIZE.y), Which::Notices => (notices::WIDE + 2.0 * notices::EDGE, 200.0) } }

/// A window the guard started: everything comes and goes over the pipes. Ends with an error if no window can open, so the guard can fall back to its menu.
pub fn child(which: Which, at: Option<[i32; 4]>, start: &str) -> bool {
    static CTX: OnceLock<egui::Context> = OnceLock::new(); let page = Arc::new(Mutex::new((which == Which::Notices && !start.is_empty() || start.starts_with("feedback ")).then(|| start.to_string()))); let close = Arc::new(Mutex::new(false)); let (p, c) = (page.clone(), close.clone());
    let (far, first) = Far::start(move |n| { match n { News::Fresh => {} News::Page(x) => *p.lock().unwrap() = Some(x), News::Close => { *c.lock().unwrap() = true; if CTX.get().is_none() { std::process::exit(0) } } } if let Some(x) = CTX.get() { x.request_repaint() } });
    if first.recv_timeout(Duration::from_secs(8)).is_err() { return false }
    show(far, which, at, true, page, close, |c| { CTX.set(c.clone()).ok(); })
}
/// The same windows over an act in this process, for looking at them.
#[cfg(feature = "pictures")] pub fn local(act: Arc<dyn Act>, which: Which, at: Option<[i32; 4]>) -> bool { show(act, which, at, false, Default::default(), Default::default(), |_| {}) }

fn show(act: Arc<dyn Act>, which: Which, at: Option<[i32; 4]>, linked: bool, page: Arc<Mutex<Option<String>>>, close: Arc<Mutex<bool>>, ready: impl FnOnce(&egui::Context) + 'static) -> bool {
    let also: String = act.view().apps.iter().map(|a| a.name.as_str()).collect(); let Some(fonts) = finish::fonts(Os::HERE, &also) else { return false }; let size = room(which); let console = matches!(which, Which::Console(_));
    let mut v = ViewportBuilder::default().with_title("TheGuard").with_app_id("theguard").with_inner_size(size).with_icon(icon()).with_visible(false).with_decorations(console && Os::HERE != Os::Linux).with_resizable(console).with_transparent(!console);
    if console { v = v.with_min_inner_size((980.0, 620.0)).with_clamp_size_to_monitor_size(true) } if which == Which::Panel { v = v.with_taskbar(false).with_always_on_top().with_window_type(egui::X11WindowType::Utility) }
    if which == Which::Notices { v = v.with_taskbar(false).with_always_on_top().with_active(false).with_window_type(egui::X11WindowType::Notification) }
    #[allow(unused_mut)] let mut o = eframe::NativeOptions { viewport: v, centered: !matches!(which, Which::Panel | Which::Notices), renderer: eframe::Renderer::Glow, ..Default::default() };
    // Wayland doesn't let a window choose its place, so the panel and the notices go through X when they can. The others are sharper without.
    #[cfg(target_os = "linux")] if matches!(which, Which::Panel | Which::Notices) && std::env::var_os("DISPLAY").is_some_and(|d| !d.is_empty()) { o.event_loop_builder = Some(Box::new(|b| { use winit::platform::x11::EventLoopBuilderExtX11; b.with_x11(); })); }
    #[cfg(target_os = "macos")] { o.event_loop_builder = Some(Box::new(|b| { use winit::platform::macos::{ActivationPolicy, EventLoopBuilderExtMacOS}; b.with_activation_policy(ActivationPolicy::Accessory); })); }
    let r = eframe::run_native("TheGuard", o, Box::new(move |cc| { cc.egui_ctx.set_fonts(fonts); style(&cc.egui_ctx); ready(&cc.egui_ctx); let mut ui = Ui::new(act, Os::HERE); (ui.dark, ui.still) = (finish::dark(), finish::still()); if let Which::Console(t) = which { ui.console.tab = Some(t) }
        Ok(Box::new(Window { expanded: false, ui, which, at, wants: false, tall: size.1, frames: 0, held: false, linked, raw: cc.winit_window().cloned(), spot: None, page, close, asked: None })) }));
    if let Err(e) = &r { eprintln!("No window here ({e}).") } r.is_ok()
}
pub fn style(ctx: &egui::Context) { ctx.options_mut(|o| { o.zoom_with_keyboard = false; o.input_options.max_double_click_delay = 0.35; }); ctx.global_style_mut(|s| { s.interaction.selectable_labels = false; s.spacing.scroll = egui::style::ScrollStyle::floating(); s.spacing.item_spacing = vec2(0.0, 0.0); }); }
/// The mark: a line that waves, meets the felt, and goes still.
fn icon() -> IconData {
    const N: usize = 64; let mut rgba = vec![0u8; N * N * 4]; let g = Finish::Black.colors(); let k = N as f32 / 24.0;
    for y in 0..N { for x in 0..N { let (u, v) = ((x as f32 + 0.5) / k, (y as f32 + 0.5) / k); let d = vec2((u - 12.0).abs() - 7.0, (v - 12.0).abs() - 7.0); let edge = d.max(egui::Vec2::ZERO).length() - 5.0; if edge > 0.0 { continue }
        let near = (0..60).map(|i| { let s = i as f32 / 59.0 * 10.0; let q = vec2(3.0 + s, 12.0 - (s / 10.0 * std::f32::consts::TAU * 1.4).sin() * 3.6); (q - vec2(u, v)).length() }).fold(9.0f32, f32::min); let felt = (12.6..=16.2).contains(&u) && (7.4..=16.6).contains(&v); let rest = u > 16.2 && u < 21.0 && (v - 12.0).abs() < 0.9;
        let c = if felt { g.felt } else if near < 0.9 || rest { g.ink } else { g.ground }; rgba[(y * N + x) * 4..][..4].copy_from_slice(&[c.r(), c.g(), c.b(), 255]); } }
    IconData { rgba, width: N as u32, height: N as u32 }
}

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn the_panel_hangs_beside_its_icon() {
        let s = spot(Some([1700, 1040, 32, 40]), [0, 0, 1920, 1080], 1.0, Os::Windows); assert!(s.rises); assert_eq!(s.corner(316, 500), (1558, 528));       // above the taskbar, over the icon
        let s = spot(Some([1880, 0, 24, 32]), [0, 0, 1920, 1080], 1.0, Os::Linux); assert!(!s.rises); assert_eq!(s.corner(316, 500), (1920 - 12 - 316, 44));      // under the top bar, and not off the edge
        let s = spot(None, [0, 0, 3840, 2160], 2.0, Os::Windows); assert!(s.rises); assert_eq!(s.corner(632, 1000), (3840 - 24 - 632, 2160 - 120 - 1000)); assert!(s.limit > 900.0);
        assert!(!spot(Some([0, 0, 0, 0]), [0, 0, 1920, 1080], 1.0, Os::Linux).rises);      // some desktops say nothing about where
        assert!(spot(Some([2500, 1400, 24, 24]), [1920, 0, 1920, 1440], 1.0, Os::Linux).rises);      // a panel at the bottom of a second screen
    }
}
