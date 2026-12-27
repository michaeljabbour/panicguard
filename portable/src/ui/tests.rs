//! The action table, walked row by row by pointer, right-click and keyboard, and the promises around it.
use super::{demo::{Demo, Scene}, *};
use eframe::egui::{Event, PointerButton};
use egui_kittest::{kittest::NodeT, Harness};

struct W { h: Harness<'static, (Ui, bool)>, d: Arc<Demo> }
impl W {
    fn new(which: Which, scene: Scene, set: fn(&mut Ui, &Demo)) -> W { Self::on(which, scene, Os::Windows, set) }
    fn on(which: Which, scene: Scene, os: Os, set: fn(&mut Ui, &Demo)) -> W {
        let d = Demo::new(scene, os); let mut u = Ui::new(d.clone(), os); set(&mut u, &d); let (w, h) = if matches!(which, Which::Console(_)) { (1080.0, 720.0) } else if which == Which::Welcome { (316.0, 456.0) } else { (316.0, 900.0) };
        let h = Harness::builder().with_size(vec2(w, h)).with_step_dt(1.0 / 30.0).build_ui_state(move |ui, s: &mut (Ui, bool)| { if !s.1 { s.1 = true; ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); window::style(ui.ctx()); return } s.0.frame(ui, which) }, (u, false));
        let mut w = W { h, d }; w.go(3); w
    }
    fn go(&mut self, n: usize) { for _ in 0..n { self.h.step(); } }
    fn u(&self) -> &Ui { &self.h.state().0 }
    fn rect(&self, name: &str) -> Rect { self.find(name).unwrap_or_else(|| panic!("no {name} in {:?}", self.names())) }
    fn names(&self) -> Vec<String> { self.h.root().children_recursive().filter_map(|n| n.accesskit_node().label()).collect() }
    fn find(&self, name: &str) -> Option<Rect> { self.h.root().children_recursive().find(|n| n.accesskit_node().label().is_some_and(|l| l == name || l.starts_with(&format!("{name},")) || l.starts_with(&format!("{name}:")))).map(|n| n.rect()) }
    fn press(&mut self, p: Pos2, b: PointerButton) { self.point(p); for pressed in [true, false] { self.h.event(Event::PointerButton { pos: p, button: b, pressed, modifiers: Modifiers::NONE }); self.go(1); } self.go(3) }
    fn point(&mut self, p: Pos2) { self.h.event(Event::PointerMoved(p)); self.go(2) }
    fn click(&mut self, n: &str) { let p = self.rect(n).center(); self.press(p, PointerButton::Primary) }
    fn right(&mut self, n: &str) -> Vec<(String, bool)> { let p = self.rect(n).center(); self.press(p, PointerButton::Secondary); self.menu() }
    fn menu(&self) -> Vec<(String, bool)> { self.u().menu.as_ref().map(|m| m.items.iter().map(|i| (i.name.clone(), !i.off)).collect()).unwrap_or_default() }
    fn key(&mut self, k: Key) { self.with(k, Modifiers::NONE) }
    fn with(&mut self, k: Key, m: Modifiers) { self.h.key_press_modifiers(m, k); self.go(3) }
    /// Tab until it is reached, as someone without a pointer would.
    fn tab(&mut self, n: &str) { for _ in 0..90 { if self.h.root().children_recursive().any(|x| x.accesskit_node().is_focused() && x.accesskit_node().label().is_some_and(|l| l == n || l.starts_with(&format!("{n},")) || l.starts_with(&format!("{n}:")))) { return } self.h.key_press(Key::Tab); self.go(2) } panic!("Tab never reaches {n}: {:?}", self.names()) }
    fn did(&self) -> Vec<String> { self.d.did.lock().unwrap().clone() }
    fn tip(&self) -> String { self.u().tip.as_ref().map(|t| format!("{}|{}|{}", t.title.clone().unwrap_or_default(), t.lines.iter().map(|l| l.1.as_str()).collect::<Vec<_>>().join("|"), t.act)).unwrap_or_default() }
}
fn names(m: &[(String, bool)]) -> Vec<&str> { m.iter().map(|x| x.0.as_str()).collect() }
const N: fn(&mut Ui, &Demo) = |_, _| {};

#[test] fn an_app_line() {
    let mut w = W::new(Which::Panel, Scene::Calm, N); let r = w.rect("Music"); assert_eq!(r.height(), 36.0); assert!(w.find("Music").is_some() && w.names().iter().any(|n| n.starts_with("Music, 2.2 GB")));      // the name and the number, always
    w.point(r.center()); w.go(5); assert_eq!(w.tip(), ""); w.go(8); let t = w.tip(); assert!(t.contains("Thickness: 2.2 GB of memory") && t.contains("Movement:") && t.contains("Click for its last hour. Right-click for more."), "{t}"); assert!(w.did().is_empty());      // pointing changes nothing
    w.click("Music"); assert_eq!(w.u().panel.app.as_deref(), Some("Music")); w.click("Music"); assert_eq!(w.u().panel.app, None); w.click("Music"); w.key(Key::Escape); assert_eq!((w.u().panel.app.as_deref(), w.u().close), (None, false));
    let m = w.right("Music"); assert_eq!(names(&m), ["Pause", "Show its last hour", "Ask Claude Code about it", "Show in Explorer", "Never pause it", "Quit it…"]); let q = w.u().menu.as_ref().unwrap(); assert!(q.items.last().unwrap().red && q.items.iter().filter(|i| i.red).count() == 1);
    w.key(Key::Escape); assert!(w.u().menu.is_none()); w.right("Music"); w.key(Key::ArrowUp); w.key(Key::Enter); assert!(w.u().question.is_some() && w.did().is_empty()); w.key(Key::Escape); assert!(w.u().question.is_none() && w.did().is_empty());      // it asks, and Escape is no
    w.right("Music"); w.key(Key::ArrowUp); w.key(Key::Enter); w.key(Key::Tab); w.key(Key::Enter); assert_eq!(w.did(), ["quit Music"]);
}
#[test] fn an_app_line_by_keyboard() {
    let mut w = W::new(Which::Panel, Scene::Calm, N); w.tab("Visual Studio"); w.key(Key::ArrowDown); w.key(Key::ArrowDown); w.key(Key::Enter); assert_eq!(w.u().panel.app.as_deref(), Some("Music")); w.key(Key::Escape); assert_eq!(w.u().panel.app, None);
    w.key(Key::Space); assert_eq!(w.did(), ["pause Music"]); w.key(Key::Space); assert_eq!(w.did(), ["pause Music", "resume Music"]);
    w.with(Key::F10, Modifiers::SHIFT); assert_eq!(w.menu().len(), 6); for _ in 0..3 { w.key(Key::ArrowDown) } w.key(Key::Enter); assert_eq!(w.did().last().unwrap(), "protect Music true");      // past the one that can't be used
}
#[test] fn the_pause_button() {
    let mut w = W::new(Which::Panel, Scene::Calm, N); let p = w.rect("Pause Music").center(); w.point(p); w.go(12); assert!(w.tip().contains("downloads may drop"), "{}", w.tip()); let line = lines::id("Music");
    w.click("Pause Music"); assert_eq!(w.did(), ["pause Music"]); w.go(12); let e = &w.u().field.ease[&line]; assert!(e.felt > 0.95 && e.swing < 0.3, "still in under half a second: {} {}", e.felt, e.swing); assert!(w.names().iter().any(|n| n.starts_with("Music, Paused")));
    assert_eq!(names(&w.right("Resume Music"))[0], "Resume"); w.key(Key::Escape); w.click("Resume Music"); w.go(20); assert!(w.u().field.ease[&line].felt < 0.05);
    assert!(w.find("Pause Terminal").is_none()); let m = w.right("Terminal"); assert_eq!(m[0], ("Pause".into(), false));      // protected: no button, and said to be unavailable
}
#[test] fn a_cord() {
    let mut w = W::new(Which::Panel, Scene::Calm, |_, d| d.set.lock().unwrap().grouped = true); assert!(w.find("Claude").is_none()); let r = w.rect("AI"); w.point(r.center()); w.go(12); assert!(w.tip().contains("3.2 GB") && w.tip().contains("one for each app"), "{}", w.tip());
    w.click("AI"); assert!(w.find("Claude").is_some()); w.click("AI"); assert!(w.find("Claude").is_none()); w.tab("AI"); w.key(Key::Enter); assert!(w.find("Claude").is_some());
    assert_eq!(names(&w.right("AI")), ["Close this kind", "Open every kind", "Close every kind", "Show as one list"]); w.click("Open every kind"); w.go(10); assert!(w.find("Music").is_some()); w.right("AI"); w.click("Close every kind"); w.go(10); assert!(w.find("Music").is_none());
    w.right("AI"); w.click("Show as one list"); assert!(!w.d.settings().grouped && w.find("Music").is_some()); w.click("By kind"); assert!(w.d.settings().grouped);      // remembered
}
#[test] fn the_readings() {
    let mut w = W::new(Which::Panel, Scene::Calm, N); let p = w.rect("Memory").center(); w.point(p); w.go(12); assert!(w.tip().contains("GB"), "{}", w.tip()); let first = |w: &W| { let mut r: Vec<(f32, String)> = w.v_apps().into_iter().filter_map(|a| w.find(&a).map(|r| (r.top(), a))).collect(); r.sort_by(|a, b| a.0.total_cmp(&b.0)); r[0].1.clone() };
    let a = first(&w); w.click("CPU"); w.go(10); let b = first(&w); assert!(a == "Visual Studio" && b != "", "{a} {b}"); let top = w.u().v.apps.iter().max_by_key(|a| a.cpu_percent).unwrap().cpu_percent; assert_eq!(w.u().app(&b).unwrap().cpu_percent, top);
    let m = w.right("GPU"); assert_eq!(m.len(), 3); assert_eq!(names(&m)[1..], ["Show its history", "Open Task Manager"]); w.key(Key::Escape); w.key(Key::Num1); w.go(10); assert_eq!(first(&w), a); w.right("GPU"); w.click("Show its history"); assert_eq!(w.u().next, Some(Which::Console(Tab::Now)));
}
impl W { fn v_apps(&self) -> Vec<String> { self.u().v.apps.iter().map(|a| a.name.clone()).collect() } }
#[test] fn who_is_watching() {
    let mut w = W::new(Which::Panel, Scene::Calm, N); assert!(w.u().lines.iter().any(|l| l.id == lines::id("ChatGPT") && l.bead.is_some())); assert!(!w.u().lines.iter().any(|l| l.id == lines::id("Music") && l.bead.is_some()));
    let p = w.rect("Screen").center(); w.point(p); w.go(12); assert!(w.tip().contains("Claude"), "{}", w.tip()); w.click("Screen"); assert!(w.did().is_empty()); let m = w.right("Microphone"); assert_eq!(m.len(), 3, "{m:?}"); w.click("Tell me every time"); assert_eq!(w.d.settings().privacy, "always"); w.tab("Camera"); w.key(Key::Enter);
    w.d.edit(|v| v.privacy = Some(vec![])); w.go(2); assert!(!w.u().lines.iter().any(|l| l.bead.is_some()));      // as long as it lasts, and no longer
}
#[test] fn a_bundle() {
    let c = Which::Console(Tab::Now); let mut w = W::new(c, Scene::Calm, N); let p = w.rect("Music").center(); w.point(p); w.go(12); assert!(w.tip().contains("lines hold 2.2 GB of memory"), "{}", w.tip()); w.click("Music"); assert_eq!(w.u().console.follow.as_deref(), Some("Music"));
    let m = w.right("Music"); assert_eq!((names(&m)[0], *names(&m).last().unwrap()), ("Pause", "Quit it…")); w.key(Key::Escape); w.tab("Music"); w.key(Key::Space); assert_eq!(w.did(), ["pause Music"]); w.go(15); w.key(Key::Space); assert_eq!(w.did().len(), 2);
    assert_eq!(w.u().lines.iter().filter(|l| (1..=256).contains(&l.id)).count(), 256);
}
#[test] fn an_agents_turn() {
    let mut w = W::new(Which::Console(Tab::Agents), Scene::Calm, N); w.click("Gemini"); assert_eq!(w.u().agents.why, Some(4)); assert!(w.did().is_empty()); w.tab("Copilot"); w.key(Key::Enter); assert_eq!(w.u().agents.why, Some(5));
    let all = names(&w.right("Gemini")).iter().map(|s| s.to_string()).collect::<Vec<_>>(); assert_eq!(all.len(), 4, "{all:?}"); w.key(Key::Escape);
    for (n, d) in all.iter().zip(["First 4", "Less 4", "Hold 4", "NeverBid 4"]) { w.right("Gemini"); w.click(n); assert_eq!(w.did().last().unwrap(), d) } let v = w.u().v.clone(); let t = v.agents.turns.iter().find(|t| t.id == 4).unwrap(); assert!(t.first && t.state == Turn::Held && !t.may_bid);      // at once
}
#[test] fn the_time_record() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); let r = w.rect("Moment to look at"); let at = |x: f32| pos2(r.left() + r.width() * x, r.center().y); w.point(at(0.5)); assert_eq!(w.u().console.at, None); w.press(at(0.5), PointerButton::Primary); let a = w.u().console.at.unwrap();
    assert!(w.find("Back to now").is_some()); assert!(!w.names().iter().any(|n| n.starts_with("Pause "))); let m = w.right("Claude"); assert_eq!(m[0], ("Pause".into(), false)); w.key(Key::Escape); w.tab("Claude"); w.key(Key::Space); assert!(w.did().is_empty());      // nothing can be paused in the past
    w.h.event(Event::PointerMoved(at(0.5))); w.go(1); w.h.event(Event::PointerButton { pos: at(0.5), button: PointerButton::Primary, pressed: true, modifiers: Modifiers::NONE }); w.go(1); w.point(at(0.25)); w.point(at(0.2)); let b = w.u().console.at.unwrap(); w.h.event(Event::PointerButton { pos: at(0.2), button: PointerButton::Primary, pressed: false, modifiers: Modifiers::NONE }); w.go(2); assert!(b < a, "dragging goes there");
    w.tab("Moment to look at"); w.key(Key::ArrowRight); assert!(w.u().console.at.unwrap() > b); w.key(Key::ArrowLeft); w.press(at(0.4), PointerButton::Secondary); { let m = w.menu(); let m = names(&m); assert_eq!(m[0], "Go to this moment"); assert_eq!(m[1..], ["Replay from here", "Ask what happened here", "Copy"]) } w.key(Key::Escape); w.click("Back to now"); assert_eq!(w.u().console.at, None);
}
#[test] fn replay_takes_ten_seconds_and_stops() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); w.click("Replay"); let mut n = 4; while w.u().console.playing.is_some() && n < 900 { w.go(1); n += 1 } let s = n as f32 / 30.0; assert!((9.0..11.5).contains(&s), "{s}"); w.click("Replay"); w.go(20); assert!(w.u().console.playing.is_some()); w.click("Stop"); assert!(w.u().console.playing.is_none());
}
#[test] fn a_crash_and_its_report() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, _| u.console.period = 1); let n = w.names().into_iter().find(|n| n.contains("crashed")).expect("a mark"); let r = w.rect(&n); w.point(r.center()); w.go(12); assert!(w.tip().contains("crashed"), "{}", w.tip()); w.click(&n); w.go(3); assert_eq!(w.u().console.tab, Some(Tab::Reports));
    let mut w = W::new(Which::Console(Tab::Reports), Scene::Calm, N); assert!(!w.u().console.raw); w.click("Technical details"); assert!(w.u().console.raw); w.tab("Notes crashed"); w.key(Key::Enter); assert_eq!(w.u().console.report, 1); let m = w.right("Photos crashed twice"); assert_eq!(names(&m), ["Ask Claude Code", "Show in Explorer", "Copy the report"]);
}
#[test] fn leaving_asks_with_something_paused() {
    let mut w = W::new(Which::Panel, Scene::Paused, N); w.click("Quit"); assert!(w.u().panel.leaving && w.did().is_empty()); w.key(Key::Escape); assert!(!w.u().panel.leaving && w.did().is_empty()); w.click("Quit"); w.key(Key::Enter); assert!(w.did().is_empty(), "Stay is the first answer"); w.click("Quit"); w.click("Quit"); assert_eq!(w.did(), ["quit TheGuard"]);
}
#[test] fn nothing_is_on_before_start() {
    let mut w = W::new(Which::Welcome, Scene::Calm, |_, d| *d.set.lock().unwrap() = Settings::default()); let was = w.d.settings(); w.click("Show me"); w.click("Next"); w.click("Next"); assert!(w.d.settings() == was && w.did().is_empty()); w.click("Open when I log in"); assert!(w.d.settings() == was); w.click("Start"); let s = w.d.settings(); assert!(s.welcomed && !s.open_at_login && s.agents_share);
    let mut w = W::new(Which::Welcome, Scene::Calm, |_, d| *d.set.lock().unwrap() = Settings::default()); w.key(Key::Escape); assert!(w.u().close); assert!(!w.d.settings().welcomed && w.did().is_empty(), "closing it starts nothing");
}
#[test] fn settings_fit_and_show_at_once() {
    for i in 0..6 { let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, N); w.h.state_mut().0.settings.section = i; w.go(3); let low = w.h.root().children_recursive().filter(|n| n.accesskit_node().label().is_some()).map(|n| n.rect().bottom()).fold(0.0, f32::max); assert!(low < 720.0, "section {i} ends at {low}"); }
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, N); w.click("Finish: Navy"); assert_eq!(w.u().finish, Finish::Navy); w.click("Sound and movement"); w.click("Lines move: When touched"); assert!(!w.d.settings().movement); w.go(30); assert!(w.u().lines.iter().all(|l| l.swing == 0.0));
}
#[test] fn a_limit_is_moved_in_the_console() {
    let mut w = W::new(Which::Console(Tab::Agents), Scene::Calm, |u, _| u.agents.sub = agents::Sub::Rules); assert_eq!(w.u().v.agents.rubric.as_ref().unwrap().signals.len(), 8);
    let set = |w: &mut W, x| { let mut r = w.d.view().agents.rubric.clone().unwrap(); r.signals[0].less = x; w.h.state_mut().0.agents.draft = Some(r); w.go(3) };
    set(&mut w, 1.45); assert!(w.find("Undo").is_some() && !w.names().iter().any(|n| n.starts_with("Use ")), "{:?}", w.names()); w.click("Undo"); assert!(w.did().is_empty()); set(&mut w, 1.3); let n = w.names().into_iter().find(|n| n.starts_with("Use ")).expect("a way to use it"); w.click(&n); assert_eq!(w.did(), ["rubric 2"]);
    let mut w = W::new(Which::Console(Tab::Agents), Scene::Calm, |u, _| u.agents.sub = agents::Sub::Signals); let n = w.names().into_iter().find(|n| n.starts_with("Worth telling me")).unwrap(); w.click(&n); assert!(w.did()[0].ends_with("true"));
}
#[test] fn reduced_motion_moves_nothing_and_loses_nothing() {
    let mut a = W::new(Which::Panel, Scene::Paused, |u, _| u.still = true); let mut b = W::new(Which::Panel, Scene::Paused, N); assert_eq!(a.names(), b.names()); a.go(40); b.go(40); assert!(a.u().field.ease.values().all(|e| e.swing == 0.0)); assert!(b.u().field.ease.values().any(|e| e.swing > 0.0)); let ask = a.h.output().viewport_output.values().map(|v| v.repaint_delay).min().unwrap(); assert!(ask.as_secs_f32() > 0.5, "still asks for frames: {ask:?}");
}
#[test] fn the_key_shows_every_sign() { let mut w = W::new(Which::Panel, Scene::Calm, N); let (a, h) = (w.rect("Music").top(), w.u().height); w.click("Key"); w.go(12); assert!(w.rect("Music").top() > a + 150.0 && w.u().height > h); w.click("Hide key"); w.go(12); assert_eq!(w.rect("Music").top(), a); }
#[test] fn an_alarm_turns_the_panel_rust_and_says_what_to_do() { let w = W::new(Which::Panel, Scene::Alarm, N); assert_eq!(w.u().finish, Finish::Ember); assert!(w.names().iter().any(|n| n.contains("very heavy"))); }
#[test] fn every_word_is_at_home() { for (os, pc, files) in [(Os::Windows, "Your PC is fine", "Show in Explorer"), (Os::Linux, "Your computer is fine", "Show in Files")] { let mut w = W::on(Which::Panel, Scene::Calm, os, N); assert_eq!(w.u().v.headline, pc); assert!(names(&w.right("Music")).contains(&files)); } }
/// The windows come in all sizes, and the names all lengths.
#[test] fn nothing_breaks_when_small_or_crowded() {
    let d = Demo::new(Scene::Strain, Os::Linux); d.edit(|v| { let a = Arc::make_mut(&mut v.apps); let x = a[0].clone(); for i in 0..60 { a.push(AppView { name: format!("An app with a very long name indeed, number {i}"), memory_mb: 10 + i * 20, ..x.clone() }) } });
    for which in [Which::Panel, Which::Console(Tab::Now), Which::Console(Tab::Agents), Which::Console(Tab::Reports), Which::Console(Tab::Settings), Which::Welcome] { for size in [vec2(316.0, 300.0), vec2(980.0, 620.0), vec2(2600.0, 1400.0), vec2(1.0, 1.0)] { let mut u = Ui::new(d.clone(), Os::Linux); u.limit = 500.0; let mut first = true;
        let mut h = Harness::builder().with_size(size).build_ui(move |ui| { if std::mem::take(&mut first) { ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); return } u.frame(ui, which); assert!(which != Which::Panel || u.height <= 500.5, "{}", u.height) }); for _ in 0..6 { h.step() } } }
    let empty = Arc::new(Demo::new(Scene::Calm, Os::Windows)); empty.edit(|v| *v = View::default()); for which in [Which::Panel, Which::Console(Tab::Now), Which::Console(Tab::Agents), Which::Console(Tab::Reports), Which::Console(Tab::Settings)] { let mut u = Ui::new((*empty).clone(), Os::Windows); let mut first = true; let mut h = Harness::builder().build_ui(move |ui| { if std::mem::take(&mut first) { ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); return } u.frame(ui, which) }); for _ in 0..4 { h.step() } }
}
#[test] fn nothing_to_move_asks_for_no_frames() {
    for (which, name) in [(Which::Panel, "panel"), (Which::Console(Tab::Now), "console"), (Which::Console(Tab::Agents), "agents"), (Which::Console(Tab::Reports), "reports"), (Which::Console(Tab::Settings), "settings")] {
        let mut w = W::new(which, Scene::Calm, |_, d| { d.set.lock().unwrap().movement = false }); w.go(120); let ask = w.h.output().viewport_output.values().map(|v| v.repaint_delay).min().unwrap(); assert!(ask.as_secs_f32() > 0.5, "{name} still asks for frames: {ask:?} {:?}", w.h.ctx.repaint_causes());
    }
}
#[test] fn a_change_from_outside_is_said_and_answered() { for which in [Which::Panel, Which::Console(Tab::Agents)] { for (n, d) in [("Put it back", "outside false"), ("Keep the change", "outside true")] { let mut w = W::new(which, Scene::Calm, |_, d| d.edit(|v| v.notice = Some("Changed from outside.".into()))); w.click(n); assert_eq!(w.did(), [d]); assert!(w.find(n).is_none()); } } }
