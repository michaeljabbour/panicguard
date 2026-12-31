//! The action table, walked row by row by pointer, right-click and keyboard, and the promises around it.
use super::{demo::{Demo, Scene}, *};
use eframe::egui::{Event, PointerButton};
use egui_kittest::{kittest::NodeT, Harness};

struct W { h: Harness<'static, (Ui, bool)>, d: Arc<Demo> }
impl W {
    fn new(which: Which, scene: Scene, set: fn(&mut Ui, &Demo)) -> W { Self::on(which, scene, Os::Windows, set) }
    fn on(which: Which, scene: Scene, os: Os, set: fn(&mut Ui, &Demo)) -> W {
        let d = Demo::new(scene, os); let mut u = Ui::new(d.clone(), os); set(&mut u, &d); let (w, h) = if matches!(which, Which::Console(_)) { (1080.0, 720.0) } else if which == Which::Welcome { (316.0, 456.0) } else if which == Which::Notices { (notices::WIDE + 2.0 * notices::EDGE, 800.0) } else { (316.0, 900.0) };
        let h = Harness::builder().with_size(vec2(w, h)).with_step_dt(1.0 / 30.0).build_ui_state(move |ui, s: &mut (Ui, bool)| { if !s.1 { s.1 = true; ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); window::style(ui.ctx()); return } s.0.frame(ui, which) }, (u, false));
        let mut w = W { h, d }; w.go(3); w
    }
    fn go(&mut self, n: usize) { for _ in 0..n { self.h.step(); } }
    fn u(&self) -> &Ui { &self.h.state().0 }
    fn rect(&self, name: &str) -> Rect { self.find(name).unwrap_or_else(|| panic!("no {name} in {:?}", self.names())) }
    fn names(&self) -> Vec<String> { self.h.root().children_recursive().filter_map(|n| n.accesskit_node().label().or_else(|| n.accesskit_node().value())).collect() }
    fn find(&self, name: &str) -> Option<Rect> { self.h.root().children_recursive().find(|n| n.accesskit_node().label().or_else(|| n.accesskit_node().value()).is_some_and(|l| l == name || l.starts_with(&format!("{name}, ")) || l.starts_with(&format!("{name}. ")) || l.starts_with(&format!("{name}:")))).map(|n| n.rect()) }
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
    let shut = w.rect("AI").left(); w.click("AI"); w.go(12); assert!(w.find("Claude").is_some()); assert_eq!(w.rect("Claude").left(), shut + 20.0, "apps sit inside their group"); w.click("AI"); assert!(w.find("Claude").is_none()); w.tab("AI"); w.key(Key::Enter); assert!(w.find("Claude").is_some());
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
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, |u, _| u.table.time = true); w.click("Gemini"); assert_eq!(w.u().agents.why, Some(4)); assert!(w.did().is_empty()); w.tab("Copilot"); w.key(Key::Enter); assert_eq!(w.u().agents.why, Some(5));
    let all = names(&w.right("Gemini")).iter().map(|s| s.to_string()).collect::<Vec<_>>(); assert_eq!(all.len(), 4, "{all:?}"); w.key(Key::Escape);
    for (n, d) in all.iter().zip(["First 4", "Less 4", "Hold 4", "NeverBid 4"]) { w.right("Gemini"); w.click(n); assert_eq!(w.did().last().unwrap(), d) } let v = w.u().v.clone(); let t = v.agents.turns.iter().find(|t| t.id == 4).unwrap(); assert!(t.first && t.state == Turn::Held && !t.may_bid);      // at once
}
#[test] fn the_table_shows_who_bids_and_what_it_counts_for() {
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, N); let all = w.names().join("\n"); for n in ["Gemini, Bids 30 for 26 GB, 71 points left", "Copilot, Bids 10 for 2.0 GB, 96 points left", "1, Gemini, 45, In about 4 minutes, after Codex", "2, Copilot, 16"] { assert!(all.contains(n), "{n} is missing from {all}") }
    let line = |w: &W, id: u64| w.u().lines.iter().find(|l| l.id == lines::id("bid") ^ id).map(|l| (l.held, l.width)).unwrap(); assert!(line(&w, 4).0 && !line(&w, 1).0 && line(&w, 1).1 > line(&w, 3).1, "felt waits, and thickness is memory");
    w.tab("Gemini"); w.key(Key::Enter); assert_eq!(w.u().agents.why, Some(4)); w.click("Put it first"); assert_eq!(w.did(), ["First 4"]); assert!(w.names().iter().any(|n| n.starts_with("Gemini, Next for 26 GB, your choice"))); assert_eq!(w.right("Gemini").len(), 4); w.key(Key::Escape); w.click("Close"); assert_eq!(w.u().agents.why, None);
    w.click("Bids: Timeline"); assert!(w.u().table.time && w.find("Close").is_none()); w.click("Bids: Table"); w.d.edit(|v| v.agents.by_bid = false); w.go(2); let all = w.names().join("\n"); assert!(all.contains("Copilot, Waits for 2.0 GB") && !all.contains("Bids 10"), "{all}");      // first to ask, first to go
}
#[test] fn a_win_is_shown_once_and_only_when_it_happened() {
    let win: fn(&mut View) = |v| { let t = &mut v.agents.turns[3]; t.state = Turn::Running; t.paid = 16; t.starts_in = 0; v.agents.seats[3].points = 55 }; let said = |w: &W| w.names().into_iter().find(|n| n.starts_with("Gemini, ")).unwrap();
    for still in [false, true] { let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, if still { |u, _| u.still = true } else { N }); assert!(!w.names().iter().any(|n| n.contains("Won")), "what already runs isn't news"); w.d.edit(win); w.go(3); assert_eq!(said(&w), "Gemini, Won, and paid 16, 55 points left"); w.go(210); assert_eq!(said(&w), "Gemini, Training a small model, 55 points left"); }
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); w.d.edit(win); w.go(210); w.click("Bids"); assert_eq!(said(&w), "Gemini, Training a small model, 55 points left", "an old win isn't told as a new one");
}
#[test] fn an_empty_table_says_so() {
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, |_, d| d.edit(|v| v.agents.turns.clear())); assert!(w.names().iter().any(|n| n == "Codex, Not bidding, 92 points left"), "{:?}", w.names()); w.d.edit(|v| v.agents.seats.clear()); w.go(2); w.rect("Copy what agents are told");
    let a = w.u().v.agents.clone(); assert_eq!(table::title(&a), "The table is open"); assert_eq!(table::title(&AgentsState { sharing: false, ..a }), "Agents aren\u{2019}t sharing");
}
#[test] fn motion_on_the_table_ends() {
    let come: fn(&mut View) = |v| { let mut t = v.agents.turns[4].clone(); t.id = 9; t.agent = "Aider".into(); t.seat = 3; t.waited = 0; v.agents.turns.push(t) }; let end = |w: &W| w.u().lines.iter().find(|l| l.id == lines::id("bid") ^ 9).unwrap().b; let asks = |w: &W| w.h.output().viewport_output.values().map(|v| v.repaint_delay).min().unwrap().as_secs_f32();
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, |_, d| d.set.lock().unwrap().movement = false); w.d.edit(come); w.go(2); let a = end(&w); w.go(60); assert_eq!(a, end(&w), "nothing slides when movement is off"); assert!(asks(&w) > 0.5);
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, N); w.d.edit(come); w.go(2); let a = end(&w); w.go(60); assert!((a - end(&w)).length() > 20.0, "a new bid is pushed forward"); assert!(asks(&w) >= lines::FRAME as f32 * 0.9, "and then only the strings move: {}", asks(&w));
}
#[test] fn free_memory_that_drifts_costs_no_frames() {
    let mut w = W::new(Which::Console(Tab::Bids), Scene::Calm, |_, d| d.edit(|v| v.agents.turns.clear())); w.go(60); for i in 1..4 { w.d.edit(|v| v.agents.room_mb -= 300); w.go(2); let wait = w.h.output().viewport_output.values().map(|v| v.repaint_delay).min().unwrap().as_secs_f32(); assert!(wait > 0.5, "time {i}: {wait}") }
}
#[test] fn the_time_record() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); let r = w.rect("Moment to look at"); let at = |x: f32| pos2(r.left() + r.width() * x, r.center().y); w.point(at(0.5)); assert_eq!(w.u().console.at, None); w.press(at(0.5), PointerButton::Primary); let a = w.u().console.at.unwrap();
    assert!(w.find("Back to now").is_some()); assert!(!w.names().iter().any(|n| n.starts_with("Pause "))); let m = w.right("Claude"); assert_eq!(m[0], ("Pause".into(), false)); w.key(Key::Escape); w.tab("Claude"); w.key(Key::Space); assert!(w.did().is_empty());      // nothing can be paused in the past
    w.h.event(Event::PointerMoved(at(0.5))); w.go(1); w.h.event(Event::PointerButton { pos: at(0.5), button: PointerButton::Primary, pressed: true, modifiers: Modifiers::NONE }); w.go(1); w.point(at(0.25)); w.point(at(0.2)); let b = w.u().console.at.unwrap(); w.h.event(Event::PointerButton { pos: at(0.2), button: PointerButton::Primary, pressed: false, modifiers: Modifiers::NONE }); w.go(2); assert!(b < a, "dragging goes there");
    w.tab("Moment to look at"); w.key(Key::ArrowRight); assert!(w.u().console.at.unwrap() > b); w.key(Key::ArrowLeft); w.press(at(0.4), PointerButton::Secondary); { let m = w.menu(); let m = names(&m); assert_eq!(m[0], "Go to this moment"); assert_eq!(m[1..], ["Replay from here", "Ask what happened here", "Copy"]) } w.key(Key::Escape); w.click("Back to now"); assert_eq!(w.u().console.at, None);
}
#[test] fn the_time_record_says_who_watched() {
    let day: fn(&mut Ui, &Demo) = |u, _| { u.console.period = 1; u.console.at = Some(demo::when() - 290 * 60) }; let w = W::new(Which::Console(Tab::Now), Scene::Calm, day); let n = w.names().join("\n"); assert!(n.contains("Microphone: Zoom. Camera: Zoom"), "{n}"); assert!(n.contains("Camera: Zoom, using it then"), "{n}");
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, _| u.console.period = 1); let r = w.rect("Moment to look at"); w.point(pos2(r.left() + r.width() * (1.0 - 134.0 / 1440.0), r.top() + 140.0)); w.go(12); assert!(w.tip().contains("Screen: Claude"), "{}", w.tip());
}
#[test] fn an_empty_row_never_passes_for_nobody() {
    let d = Demo::new(Scene::Calm, Os::Linux); let mut u = Ui::new(d.clone(), Os::Linux); u.v = d.view(); assert_eq!((u.unseen(Sense4::Mic), u.unseen(Sense4::Cam)), (None, None)); assert!(u.unseen(Sense4::Screen).is_some());
    d.edit(|v| v.privacy = None); u.v = d.view(); assert!(u.unseen(Sense4::Mic).is_some() && u.unseen(Sense4::Cam).is_none()); u.os = Os::Windows; assert!(u.unseen(Sense4::Cam).is_some());
}
#[test] fn replay_takes_ten_seconds_and_stops() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); w.click("Replay"); let mut n = 4; while w.u().console.playing.is_some() && n < 900 { w.go(1); n += 1 } let s = n as f32 / 30.0; assert!((9.0..11.5).contains(&s), "{s}"); w.click("Replay"); w.go(20); assert!(w.u().console.playing.is_some()); w.click("Stop"); assert!(w.u().console.playing.is_none());
}
#[test] fn an_app_crash_is_told_apart_from_the_computer_going_down() {
    let mut w = W::new(Which::Console(Tab::History), Scene::Calm, |u, d| { d.crashed(); u.console.crashes = true }); w.go(3); let days: Vec<String> = w.names().into_iter().filter(|n| n.contains("app crash") || n.contains("PC crashed") || n.contains("nothing crashed")).collect();
    assert_eq!(days.len(), 7, "{days:?}"); assert_eq!(days.iter().filter(|n| n.contains("PC crashed")).count(), 2, "{days:?}"); assert!(days[3].ends_with("PC crashed, 1 app crash"), "{days:?}"); assert!(days[4].contains("app crashes") && !days[4].contains("PC"), "{days:?}"); assert!(days[6].starts_with("Today") || days[5].contains("1 app crash"), "{days:?}");
    // A day shows every app that crashed on it, with that day's own time and count, also when the app crashed again since.
    w.click(&days[3]); w.go(3); let l: Vec<String> = w.names().into_iter().filter(|n| n.starts_with("Your computer crashed, ") || n.starts_with("Notes crashed, ")).collect(); assert_eq!(l.len(), 2, "{l:?}"); assert!(l.iter().all(|n| !n.contains("times") && !n.contains("twice")), "{l:?}");
}
#[test] fn a_crash_and_its_report() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, _| u.console.period = 1); let n = w.names().into_iter().find(|n| n.contains("crashed")).expect("a mark"); let r = w.rect(&n); w.point(r.center()); w.go(12); assert!(w.tip().contains("crashed"), "{}", w.tip()); w.click(&n); w.go(3); assert_eq!(w.u().console.tab, Some(Tab::History)); assert!(w.u().console.crashes);
    let mut w = W::new(Which::Console(Tab::History), Scene::Calm, |u, _| u.console.crashes = true); assert!(!w.u().console.raw); w.click("Technical details"); assert!(w.u().console.raw); w.tab("Notes crashed"); w.key(Key::Enter); assert_eq!(w.u().console.report, 1); let m = w.right("Photos crashed twice"); assert_eq!(names(&m), ["Investigate with Claude Code", "Investigate with Codex", "Show in Explorer", "Copy the report"]); w.key(Key::Escape); w.click("Investigate with Claude Code"); let f = w.u().v.reports[1].file.clone(); assert!(w.did().contains(&format!("investigate Claude Code {f}")), "the agent is told which crash: {:?}", w.did());
}
#[test] fn leaving_asks_with_something_paused() {
    let mut w = W::new(Which::Panel, Scene::Paused, N); w.click("Quit"); assert!(w.u().panel.leaving && w.did().is_empty()); w.key(Key::Escape); assert!(!w.u().panel.leaving && w.did().is_empty()); w.click("Quit"); w.key(Key::Enter); assert!(w.did().is_empty(), "Stay is the first answer"); w.click("Quit"); w.click("Quit"); assert_eq!(w.did(), ["quit TheGuard"]);
}
#[test] fn nothing_is_on_before_start() {
    let mut w = W::new(Which::Welcome, Scene::Calm, |_, d| *d.set.lock().unwrap() = Settings::default()); let was = w.d.settings(); w.click("Show me"); w.click("Next"); w.click("Next"); assert!(w.d.settings() == was && w.did().is_empty()); w.click("Open when I log in"); assert!(w.d.settings() == was); w.click("Start"); let s = w.d.settings(); assert!(s.welcomed && !s.open_at_login && s.agents_share); assert!(s.tools_offered && w.did().contains(&"tools Connect(None)".to_string()));
    let mut w = W::new(Which::Welcome, Scene::Calm, |_, d| *d.set.lock().unwrap() = Settings::default()); for b in ["Show me", "Next", "Next", "Connect my AI tools so they take turns. They ask me before they pause an app", "Start"] { w.click(b) } assert!(!w.d.settings().agents_share && !w.did().iter().any(|d| d.starts_with("tools")), "no other app\u{2019}s settings are touched");
    let mut w = W::new(Which::Welcome, Scene::Calm, |_, d| *d.set.lock().unwrap() = Settings::default()); w.key(Key::Escape); assert!(w.u().close); assert!(!w.d.settings().welcomed && w.did().is_empty(), "closing it starts nothing");
}
#[test] fn settings_fit_and_show_at_once() {
    for i in 0..settings::SECTIONS.len() { let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, |_, d| d.set.lock().unwrap().share_advice = true); w.h.state_mut().0.settings.section = i; w.go(3); let low = w.h.root().children_recursive().filter(|n| n.accesskit_node().label().is_some()).map(|n| n.rect().bottom()).fold(0.0, f32::max); assert!(low < 720.0, "section {i} ends at {low}"); }
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, N); w.click("Finish: Navy"); assert_eq!(w.u().finish, Finish::Navy); w.click("Sound and movement"); w.click("Lines move: When touched"); assert!(!w.d.settings().movement); w.go(30); assert!(w.u().lines.iter().all(|l| l.swing == 0.0));
}
#[test] fn a_short_window_reaches_every_setting() {
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, |u, d| { u.settings.section = 6; d.set.lock().unwrap().share_advice = true }); w.h.set_size(vec2(980.0, 620.0)); w.go(4); let n = "Copilot: Suggest instead"; assert!(w.rect(n).bottom() > 620.0, "it starts out of sight");
    w.point(pos2(600.0, 400.0)); w.h.event(Event::MouseWheel { unit: egui::MouseWheelUnit::Point, delta: vec2(0.0, -400.0), phase: egui::TouchPhase::Move, source: egui::MouseWheelSource::Wheel, modifiers: Modifiers::NONE }); w.go(30); assert!(w.rect(n).bottom() <= 620.0, "{:?}", w.rect(n)); w.click(n); assert_eq!(w.d.settings().consider, ["Copilot"]);
}
#[test] fn limits_are_checked_only_when_allowed() {
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, |u, _| u.settings.section = 6); assert!(w.did().is_empty() && w.d.settings().refresh.is_empty());
    w.click("Check once: Codex"); w.click("Allow automatic: Copilot"); assert_eq!(w.did(), ["usage Codex false", "usage Copilot true"]); assert!(w.d.settings().refresh.is_empty(), "not before a reading has worked");
    w.d.set.lock().unwrap().refresh = vec!["Copilot".into()]; w.go(3); w.click("Stop checking: Copilot"); assert!(w.d.settings().refresh.is_empty());
    w.click("Claude: Suggest instead"); w.click("Go easy on the last: 20%"); let s = w.d.settings(); assert_eq!((s.share_advice, s.adjust_bids, s.consider, s.usage_reserve), (true, true, vec!["Claude".to_string()], 20));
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
    let d = Demo::new(Scene::Strain, Os::Linux); d.say(&[("asks", 0); 30]); d.edit(|v| { let a = Arc::make_mut(&mut v.apps); let x = a[0].clone(); for i in 0..60 { a.push(AppView { name: format!("An app with a very long name indeed, number {i}"), memory_mb: 10 + i * 20, ..x.clone() }) } });
    for which in [Which::Panel, Which::Console(Tab::Now), Which::Console(Tab::Computer), Which::Console(Tab::Agents), Which::Console(Tab::Bids), Which::Console(Tab::History), Which::Console(Tab::Settings), Which::Welcome, Which::Notices] { for size in [vec2(316.0, 300.0), vec2(980.0, 620.0), vec2(2600.0, 1400.0), vec2(1.0, 1.0)] { let mut u = Ui::new(d.clone(), Os::Linux); u.limit = 500.0; let mut first = true;
        let mut h = Harness::builder().with_size(size).build_ui(move |ui| { if std::mem::take(&mut first) { ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); return } u.frame(ui, which); assert!(which != Which::Panel || u.height <= 500.5, "{}", u.height) }); for _ in 0..6 { h.step() } } }
    let empty = Arc::new(Demo::new(Scene::Calm, Os::Windows)); empty.edit(|v| *v = View::default()); for which in [Which::Panel, Which::Console(Tab::Now), Which::Console(Tab::Computer), Which::Console(Tab::Agents), Which::Console(Tab::Bids), Which::Console(Tab::History), Which::Console(Tab::Settings)] { let mut u = Ui::new((*empty).clone(), Os::Windows); let mut first = true; let mut h = Harness::builder().build_ui(move |ui| { if std::mem::take(&mut first) { ui.ctx().set_fonts(finish::fonts(Os::HERE, "").unwrap()); return } u.frame(ui, which) }); for _ in 0..4 { h.step() } }
}
#[test] fn nothing_to_move_asks_for_no_frames() {
    for (which, name) in [(Which::Panel, "panel"), (Which::Console(Tab::Now), "console"), (Which::Console(Tab::Computer), "computer"), (Which::Console(Tab::Agents), "agents"), (Which::Console(Tab::Bids), "bids"), (Which::Console(Tab::History), "history"), (Which::Console(Tab::Settings), "settings"), (Which::Notices, "notices")] {
        let mut w = W::new(which, Scene::Calm, |_, d| { d.set.lock().unwrap().movement = false; d.say(&[("paused", 0), ("privacy", 1)]) }); w.go(120); let ask = w.h.output().viewport_output.values().map(|v| v.repaint_delay).min().unwrap(); assert!(ask.as_secs_f32() > 0.5, "{name} still asks for frames: {ask:?} {:?}", w.h.ctx.repaint_causes());
    }
}
#[test] fn a_change_from_outside_is_said_and_answered() { for which in [Which::Panel, Which::Console(Tab::Agents)] { for (n, d) in [("Put it back", "outside false"), ("Keep the change", "outside true")] { let mut w = W::new(which, Scene::Calm, |_, d| d.edit(|v| v.notice = Some("Changed from outside.".into()))); w.click(n); assert_eq!(w.did(), [d]); assert!(w.find(n).is_none()); } } }

fn notes(l: &'static [(&'static str, u64)]) -> W { let mut w = W::new(Which::Notices, Scene::Calm, N); w.d.say(l); w.go(15); w }
#[test] fn one_notice_is_open_and_the_rest_are_lines() {
    let mut w = notes(&[("reply", 0), ("privacy", 1), ("asks", 2), ("crash", 3), ("paused", 9), ("update", 20)]); assert!(w.names()[0].starts_with("Music is paused. "), "{:?}", w.names()); for n in ["Quit it\u{2026}", "Resume", "Keep paused", "Claude wants to pause Music", "Fixed, thanks to you", "Claude is using your screen", "Show 2 more waiting"] { w.rect(n); } assert!(w.find("Your PC crashed and restarted").is_none());
    assert_eq!(w.rect("Fixed, thanks to you").height(), 44.0); w.click("Show 2 more waiting"); w.rect("Your PC crashed and restarted"); assert!(w.find("Show 2 more waiting").is_none());
    w.click("Claude is using your screen"); w.go(15); w.rect("Check access"); let (a, b) = (w.rect("Music is paused").top(), w.rect("Claude wants to pause Music").top()); assert!(a < b, "the emergency is the first line"); w.click("Check access"); assert_eq!(w.did(), ["privacy see"]); w.go(15); w.rect("Keep paused");
}
#[test] fn a_click_meant_for_something_else_does_nothing() {
    let mut w = notes(&[("asks", 0), ("safe", 1)]); let p = w.rect("Don\u{2019}t allow").center(); w.press(p, PointerButton::Primary); assert_eq!(w.did(), ["asks no"]); let p = w.rect("Resume").center(); w.press(p, PointerButton::Primary); assert_eq!(w.did().len(), 1, "it has only just come up"); w.go(12); w.press(p, PointerButton::Primary); assert_eq!(w.did().len(), 2); assert!(w.did()[1].starts_with("safe resume"));
}
#[test] fn news_leaves_by_itself_and_a_question_doesnt() {
    let mut w = notes(&[("privacy", 0)]); w.go(30); let end = |w: &W| w.u().lines[0].b.x; let a = end(&w); w.go(90); assert!(end(&w) < a - 40.0, "its line gets shorter"); let p = w.rect("Claude is using your screen").center() - vec2(0.0, 30.0); w.point(p); let b = end(&w); w.go(600); assert!((end(&w) - b).abs() < 1.0 && w.did().is_empty(), "pointing stops the clock"); w.point(pos2(2.0, 700.0)); w.go(400); assert_eq!(w.did(), ["privacy gone"]); assert!(w.u().close, "and the window goes with the last");
    let mut w = notes(&[("asks", 0)]); w.go(900); assert!(w.did().is_empty() && !w.u().close); let mut w = notes(&[("crash", 0)]); w.go(900); assert!(w.did().is_empty(), "told once, so it waits to be read");
}
#[test] fn a_notice_by_keyboard() {
    let mut w = notes(&[("asks", 0)]); w.h.state_mut().0.notices.focus = true; w.go(3); w.key(Key::Enter); assert_eq!(w.did(), ["asks no"], "the safe answer has the keyboard"); let mut w = notes(&[("asks", 0)]); w.tab("Pause"); w.key(Key::Enter); assert_eq!(w.did(), ["asks yes"]); let mut w = notes(&[("safe", 0)]); w.key(Key::Escape); assert_eq!(w.did(), ["safe later"]);
    let mut w = notes(&[("paused", 0)]); w.click("Quit it\u{2026}"); w.rect("Quit Music?"); w.key(Key::Escape); assert!(w.did().is_empty() && w.find("Keep paused").is_some()); w.click("Quit it\u{2026}"); w.click("Quit Music"); assert_eq!(w.did(), ["paused quit"]);
}
#[test] fn right_clicking_a_notice() {
    let mut w = notes(&[("paused", 0)]); let p = w.rect("Music is paused").min + vec2(200.0, 30.0); w.press(p, PointerButton::Secondary); assert_eq!(names(&w.menu()), ["Snooze for an hour", "Open the console", "Send feedback about it"]); w.click("Send feedback about it"); let f = w.u().tell.clone().unwrap(); assert_eq!(f, "?Paused");
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); w.h.state_mut().0.open_feedback(&f); w.go(3); assert_eq!(w.u().feedback.text, "The notice that an app was paused: ", "and it never names the app");
}
#[test] fn earlier_today_is_read_and_closed() { let mut w = W::new(Which::Notices, Scene::Calm, |u, d| { d.say(&[]); u.notices.earlier = true }); w.go(3); w.rect("8:22 AM. Codex paused Music"); assert!(!w.u().close); w.key(Key::Escape); w.go(2); assert!(w.u().close); let mut w = W::new(Which::Notices, Scene::Calm, |u, _| u.notices.earlier = true); w.click("Close Earlier today"); assert!(w.u().close); }
fn words(w: &mut W, s: &str) { w.h.event(Event::Text(s.into())); w.go(3) }
#[test] fn what_the_preview_shows_is_what_github_gets() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |_, d| d.reports()); w.click("Feedback"); w.go(3); assert!(w.did().is_empty()); w.click("Continue on GitHub"); assert!(w.did().is_empty(), "nothing to send yet"); w.click("What happened?"); words(&mut w, "Pausing Mail & Notes drops the sound"); w.click("Idea"); w.click("The last hour"); w.click("See exactly what goes");
    let n = w.h.state_mut().0.feedback_note(); for b in crate::feedback::boxes(&n) { assert!(w.h.root().children_recursive().any(|x| x.accesskit_node().value().is_some_and(|v| v == b) || x.accesskit_node().label().is_some_and(|v| v == b)), "{b}") } assert!(!n.hour.clone().unwrap().contains("Visual"), "no app names"); w.click("Continue on GitHub"); assert_eq!(w.did(), [format!("send {}", crate::feedback::address(&n))]); assert!(w.did()[0].contains("idea.yml") && !w.did()[0].contains("labels=")); assert!(w.u().feedback.yours && w.u().feedback.text.is_empty());
}
#[test] fn someone_may_have_said_it() { let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, d| { d.reports(); u.open_feedback(""); u.feedback.text = "Please add a translation for Danish".into() }); w.go(3); w.click("Me too"); assert_eq!(w.did(), ["Join(44)"]); }
#[test] fn an_agents_words_are_the_persons_to_change_or_refuse() {
    let set: fn(&mut Ui, &Demo) = |u, d| { d.reports(); u.feedback.text = "My own words".into(); u.open_feedback(":tg-22222223") }; let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, set); w.go(3); assert_eq!(w.u().feedback.text, "Pausing Music drops the sound for good"); words(&mut w, " Every time."); w.click("Continue on GitHub"); let d = w.did(); assert!(d[0].contains("Every%20time") && d[0].contains("code=tg-22222223") && d[0].contains("Written%20by%20Claude"), "{d:?}"); assert_eq!(w.u().feedback.text, "My own words", "kept for afterwards");
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, set); w.go(3); w.click("Don\u{2019}t send"); assert_eq!(w.did(), ["Decline(\"tg-22222223\")"]); assert!(w.names().iter().any(|n| n.contains("You chose not to send it")), "{:?}", w.names());
}
#[test] fn yours_says_what_came_of_each() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, d| { d.reports(); u.open_feedback("yours") }); w.go(3); assert!(w.names().iter().any(|n| n.contains("Being worked on.") && n.contains("They wrote: Found it."))); w.click("See it on GitHub: The menu opens slowly on a second display"); w.click("Remove"); assert_eq!(w.did(), ["See(41)", "Remove(\"tg-22222225\")"]); w.click("Read it"); w.go(3); assert_eq!(w.u().feedback.reading.as_deref(), Some("tg-22222223")); w.key(Key::Escape); assert!(!w.u().feedback.open);
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |u, _| u.open_feedback("")); w.point(pos2(900.0, 300.0)); w.go(20); assert_eq!(w.tip(), "", "nothing under it answers");
}
#[test] fn sounds_and_voices_can_be_heard_first() {
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, |u, d| { u.settings.section = 5; d.set.lock().unwrap().speak = false }); w.click("Question: Listen"); w.click("All clear: Listen"); w.click("Voice: Chris"); let d: Vec<String> = w.did().into_iter().filter(|x| x != "set").collect(); assert_eq!(d, ["hear question", "hear all-clear", "hear chris"]); assert_eq!(w.d.settings().voice, "chris"); w.click("Voice: Chris"); assert_eq!(w.did().last().unwrap(), "hear chris", "again");
}
#[test] fn sessions_at_a_slowdown_last_week() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); assert!(!w.names().iter().any(|n| n.ends_with(" sessions")), "only for a moment that has passed"); w.click("Week"); let r = w.rect("Moment to look at"); let at = |x: f32| pos2(r.left() + r.width() * x, r.center().y);
    w.press(at(0.1), PointerButton::Primary); let t = w.u().console.at.unwrap(); assert!((6 * 86_400..7 * 86_400).contains(&(w.u().v.time - t))); w.click("Two sessions"); w.go(3); let n = w.names();
    assert!(n.iter().any(|n| n.starts_with("theguard \u{b7} Claude, Running a tool, Context 69K of 200K tokens") && n.contains("input tokens so far, 1.2 GB")), "{n:?}"); assert!(n.iter().any(|n| n.starts_with("site \u{b7} Codex, Waiting for approval, last heard 9 min before, Context 48K tokens") && n.ends_with("1.3 GB shared with 1 more")), "{n:?}"); assert!(n.iter().any(|n| n.starts_with("Claude \u{b7} Weekly limit, ")), "{n:?}");
    w.press(at(0.8), PointerButton::Primary); w.go(3); assert!(w.find("Three sessions").is_some() && w.names().iter().any(|n| n.starts_with("notes \u{b7} Codex, ")), "it follows the moment");
    w.click("Three sessions"); w.go(3); assert!(!w.names().iter().any(|n| n.starts_with("notes \u{b7} Codex, "))); w.click("Back to now"); assert!(w.find("Three sessions").is_none());
}

#[test] fn who_waits_comes_first_in_the_panel_and_in_the_console() {
    for which in [Which::Panel, Which::Console(Tab::Now), Which::Console(Tab::Agents)] { let mut w = W::new(which, Scene::Calm, N); let n = w.names().into_iter().find(|n| n.starts_with("theguard") && n.contains("for approval")).unwrap_or_else(|| panic!("{which:?}: {:?}", w.names())); if which == Which::Panel { assert!(w.rect(&n).bottom() < w.rect("Memory").top()); assert!(w.names().iter().any(|n| n.starts_with("Claude 5-hour, 64%")), "{:?}", w.names()); w.click(&n); assert_eq!(w.u().next, Some(Which::Console(Tab::Agents))) } }
}
#[test] fn a_click_opens_the_window_of_the_session_that_waits() {
    for which in [Which::Panel, Which::Console(Tab::Now)] { let mut w = W::new(which, Scene::Calm, N); let n = w.names().into_iter().find(|n| n.starts_with("notes") && n.contains("failing")).unwrap_or_else(|| panic!("{which:?}: {:?}", w.names())); w.click(&n); assert_eq!(w.did(), ["reveal 523 notes"]); assert!(w.u().next.is_none()); assert_eq!(w.u().close, which == Which::Panel, "the panel makes room for it") }
}
#[test] fn work_and_history_say_what_was_found() {
    let w = W::new(Which::Console(Tab::Agents), Scene::Calm, |u, _| u.agents.sub = agents::Sub::Work); let all = w.names().join("\n"); for n in ["Workers by session", "@playwright/mcp", "Nobody reserved it"] { assert!(all.contains(n), "{n} is missing from {all}") }
    let w = W::new(Which::Console(Tab::Computer), Scene::Calm, N); let all = w.names().join("\n"); for n in ["Open ports, 1 held twice", "Disk use"] { assert!(all.contains(n), "{n} is missing from {all}") }
    let mut w = W::new(Which::Console(Tab::Agents), Scene::Calm, N); let n = w.names().into_iter().find(|n| n.ends_with("Review issues")).expect("a way to the issues"); w.click(&n); assert_eq!(w.u().agents.sub, agents::Sub::Signals); w.click("Back to sessions"); assert_eq!(w.u().agents.sub, agents::Sub::Health);
    let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, |u, _| u.settings.section = 4); w.click("Edit rules\u{2026}"); w.go(3); assert_eq!(w.u().agents.sub, agents::Sub::Rules); assert!(w.names().contains(&"Back to sessions".to_string()), "{:?}", w.names());
    let mut w = W::new(Which::Console(Tab::History), Scene::Calm, N); assert_eq!(w.u().console.period, 1); let all = w.names().join("\n"); for n in ["theguard", "Subscription limits", "Claude \u{b7} 5-hour limit, ", "Used up by ", "Highest recorded use was"] { assert!(all.contains(n), "{n} is missing from {all}") } w.click("History: Crash reports"); assert!(w.u().console.crashes);
    let w = W::new(Which::Console(Tab::Agents), Scene::Calm, N); assert!(w.names().iter().any(|n| n.contains("are working on the same files")));
}
#[test] fn fine_never_hides_an_agent_that_waits() {
    let title = |s, f: fn(&mut View)| { let w = W::new(Which::Panel, s, N); w.d.edit(f); let mut w = w; w.go(3); w.u().headline() };
    assert_eq!(title(Scene::Calm, |_| ()), "2 agents need you"); assert_eq!(title(Scene::Paused, |_| ()), "One app is paused"); assert!(title(Scene::Strain, |_| ()).ends_with("is under strain")); assert!(title(Scene::Alarm, |_| ()).ends_with("needs help now"));
}
#[test] fn agents_ask_before_they_pause_unless_someone_chose() { let mut s = Settings::default(); assert_eq!(s.agents_pause(), "ask"); s = serde_json::from_str(r#"{"agentsPause": "tell"}"#).unwrap(); assert_eq!(s.agents_pause(), "tell", "what was chosen stays"); }
#[test] fn the_menu_shows_which_version_this_is() { let w = W::new(Which::Panel, Scene::Calm, N); let v = concat!("Version ", env!("CARGO_PKG_VERSION")); assert!(w.names().iter().any(|n| n == v), "{:?}", w.names()); }
#[test] fn it_can_look_for_a_new_version_at_once() { let mut w = W::new(Which::Console(Tab::Settings), Scene::Calm, N); w.click("Check now"); assert_eq!(w.did(), ["check version"]); w.go(2); assert_eq!(w.d.view().version_said, "You have the latest."); }
#[test] fn a_snooze_says_when_it_ends() { let mut w = W::new(Which::Panel, Scene::Calm, |_, d| d.edit(|v| v.snoozed_until = v.time + 3600)); w.go(2); w.rect("Unsnooze"); let u = w.u().v.clone(); assert!(u.snoozed_until > u.time); }

#[test] fn this_computer_is_one_click_from_now() {
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); assert!(!w.names().iter().any(|n| n == "No thanks"), "answered already"); w.click("This computer. 4 to look at"); let all = w.names().join("\n"); for n in ["Four things can slow your agents", "Last restart, 17 days ago", "Clock, Right", "Own memory, 8 GB"] { assert!(all.contains(n) || n.starts_with("Four"), "{n} is missing from {all}") }
    w.h.set_size(vec2(1080.0, 1400.0)); w.go(4); w.click("Look again"); w.click("Look by itself"); assert_eq!(w.did()[0], "look at computer"); assert!(!w.d.settings().check_computer);
    assert!(!w.names().iter().any(|s| s == "Disconnect Codex" || s == "Connect Gemini CLI"));
    w.click("Settings"); w.click("AI tools"); w.click("Disconnect Codex"); w.click("Connect Gemini CLI"); w.click("Check and repair"); let did = w.did(); assert!(did.contains(&"tools Repair".into()) && did.contains(&"tools Remove(\"Codex\")".into()) && did.contains(&"tools Connect(Some(\"Gemini CLI\"))".into()), "{did:?}");
}
#[test] fn the_instructions_can_be_copied_whoever_is_bidding() {
    for scene in [Scene::Calm, Scene::Strain] { let mut w = W::new(Which::Console(Tab::Bids), scene, |_, _| {}); for page in ["Bids: Table", "Bids: Timeline"] { w.click(page); w.go(3); assert!(w.names().iter().any(|n| n == "Copy instructions"), "{page}") } }
}
#[test] fn tools_are_offered_once() {
    for (b, connects) in [("Connect", true), ("No thanks", false)] { let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |_, d| d.set.lock().unwrap().tools_offered = false); assert!(w.d.did.lock().unwrap().is_empty()); w.click(b); w.go(3); assert!(w.d.settings().tools_offered && !w.names().iter().any(|n| n == "No thanks")); assert_eq!(w.did().iter().any(|d| d == "tools Connect(Some(\"Gemini CLI\"))"), connects) }
    // tools that were connected before there was a skill are asked about once too, and one that was turned down stays out of it
    fn old(d: &Demo) { let mut v = d.view.lock().unwrap(); for t in &mut std::sync::Arc::make_mut(&mut v).tools.all { if t.name == "Codex" { t.skill = "Missing".into() } } }
    let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, |_, d| old(d)); w.click("Add the skill"); w.go(3); assert!(w.d.settings().skills_offered && !w.names().iter().any(|n| n == "No thanks")); let did = w.did(); assert!(did.iter().any(|d| d == "tools Connect(Some(\"Codex\"))") && !did.iter().any(|d| d.contains("Gemini")), "{did:?}");
    let w = W::new(Which::Console(Tab::Now), Scene::Calm, |_, d| { let mut s = d.set.lock().unwrap(); s.tools_offered = false; s.agents_share = false }); assert!(!w.names().iter().any(|n| n == "No thanks"), "not while agents aren\u{2019}t sharing");
}
#[test] fn the_tabs_never_cover_a_button() { for size in [vec2(980.0, 620.0), vec2(1080.0, 720.0)] { let mut w = W::new(Which::Console(Tab::Now), Scene::Calm, N); w.h.state_mut().0.os = Os::Linux; w.h.set_size(size); w.go(4); let (a, b) = (w.rect("Settings"), w.rect("Feedback")); assert!(a.right() <= b.left(), "{a:?} {b:?}") } }
