//! The parts that touch the desktop: the tray menu, what is in front, opening at login, and the desktop's own notifications for when no window can open.
use crate::ui::{wire, Tab, Which};
use serde_json::Value;
#[derive(Clone, Debug)] pub enum Act { Toggle(String), /** Someone is about to look, so the numbers should be new. */ #[allow(dead_code)] Look, Monitor, Ask(&'static str), Open(Which), Update, Updates, /** Keep what was changed from outside, or put it back. */ Outside(bool), /** Moves the keyboard to the open notice. */ Notice, Earlier, Feedback, Quit }
#[derive(Clone, Default)] pub struct Menu { pub rag: String, pub summary: String, pub figures: String, pub privacy: Vec<String>, pub apps: Vec<(String, String, bool, bool)>, pub agents: Vec<&'static str>, pub version: Option<String>, pub updates: bool, pub outside: bool, pub waiting: bool, /** Agents that wait for a person, each in a line. */ pub needs: Vec<String>, /** How many apps use the microphone, the camera or the screen. */ pub watching: usize }
impl Menu {
    pub fn from(s: &Value, privacy: Vec<String>, agents: Vec<&'static str>) -> Menu {
        let t = |v: &Value| v.as_str().unwrap_or("").to_string();
        let size = |mb: u64| if mb >= 1024 { format!("{:.1} GB", mb as f64 / 1024.0) } else { format!("{mb} MB") };
        Menu { rag: t(&s["rag"]), summary: t(&s["summary"]), figures: format!("Memory {}%   CPU {}%", s["memory_percent"], s["cpu_percent"]),
            apps: pick(s).into_iter().map(|a| {
                let dot = match (a["paused"] == true, a["rag"].as_str()) { (true, _) => "\u{23f8}", (_, Some("red")) => "\u{1f6d1}", (_, Some("amber")) => "\u{1f536}", _ => "\u{1f7e2}" };      // a shape each, not only a colour
                let busy = a["cpu_percent"].as_u64().unwrap_or(0); let fig = if busy >= 50 { format!("{busy}% CPU") } else { size(a["memory_mb"].as_u64().unwrap_or(0)) };
                let who = a["paused_by"].as_str().map(|w| format!(", paused by {w}")).unwrap_or_default();
                (t(&a["name"]), format!("{dot} {}   {fig}{who}", t(&a["name"])), a["paused"] == true, a["can_pause"] == true) }).collect(), agents, privacy, version: None, updates: true, outside: false, waiting: false, needs: vec![], watching: 0 }
    }
    /// How the computer is, then who waits, then who is watching.
    fn title(&self) -> String { let mut v = vec![format!("TheGuard: {}", self.summary)]; if !self.needs.is_empty() { v.push(crate::insight::waiting(self.needs.len())) } match self.watching { 0 => {} 1 => v.push("1 app is using your microphone, camera or screen".into()), n => v.push(format!("{n} apps are using your microphone, camera or screen")) } v.join(". ") }
    fn signs(&self) -> (bool, bool) { (!self.needs.is_empty(), self.watching > 0) }
}
/// Apps you can act on come first. System services only earn a place when they're heavy, plus the top two so nothing big is hidden.
fn pick(s: &Value) -> Vec<&Value> {
    let all: Vec<&Value> = s["apps"].as_array().into_iter().flatten().collect(); let mine = |a: &&Value| a["paused"] == true || a["can_pause"] == true;
    let mut fixed = 0; let locked = all.iter().copied().filter(|a| !mine(a) && { fixed += 1; fixed <= 2 || a["rag"] != "green" }).take(5).collect::<Vec<_>>();
    all.iter().copied().filter(mine).take(8).chain(locked).collect()
}
/// What was said, and saying something back. Going to a notice is there while one waits.
fn talk(m: &Menu) -> Vec<(&'static str, Act)> { let mut v = vec![]; if m.waiting { v.push((if cfg!(windows) { "Go to the Notice (Ctrl+Alt+Win+G)" } else { "Go to the Notice" }, Act::Notice)) } v.push(("Earlier Today", Act::Earlier)); if wire::able() { v.push(("Send Feedback", Act::Feedback)) } v }
/// What the windows add to the menu, when windows can open here. Without them the menu does everything, as it always has.
fn doors() -> Vec<(&'static str, Which)> { if wire::able() { vec![("Open TheGuard", Which::Panel), ("Console", Which::Console(Tab::Now)), ("Settings", Which::Console(Tab::Settings))] } else { vec![] } }
/// 32 by 32 RGBA. A shield, triangle or octagon, so it reads without colour. A full dot at the lower right says an agent waits for you, and a ring at the lower left that an app is watching or listening.
fn picture(rag: &str, (needs, watching): (bool, bool)) -> Vec<u8> {
    let c: [u8; 3] = match rag { "red" => [230, 60, 55], "amber" => [245, 150, 40], _ => [70, 190, 100] }; let mut o = Vec::with_capacity(4096);
    for y in 0..32i32 { for x in 0..32i32 {
        let dx = (x - 16).abs(); let dy = (y - 16).abs();
        let shape = match rag { "red" => dx <= 13 && dy <= 13 && dx + dy <= 19, "amber" => (3..29).contains(&y) && dx * 2 <= y - 2, _ => y >= 3 && y <= 29 && dx <= if y < 17 { 12 } else { 12 - (y - 16) * (y - 16) / 14 } };
        let mark = match rag { "red" | "amber" => dx <= 1 && ((11..20).contains(&y) || (22..25).contains(&y)), _ => (9..21).contains(&y) && (3..6).contains(&dx) };
        let far = |cx: i32| (x - cx).pow(2) + (y - 25).pow(2); let (n, w) = (far(25), far(6)); let badge = |d: i32, full: bool| if d <= 36 && (full || d >= 9) { [255, 255, 255, 255] } else { [0, 0, 0, 0] };
        if needs && n <= 56 { o.extend_from_slice(&badge(n, true)); continue } if watching && w <= 56 { o.extend_from_slice(&badge(w, false)); continue }
        o.extend_from_slice(&[c[0], c[1], c[2], if shape && !mark { 255 } else { 0 }]);
    } } o
}

#[cfg(target_os = "linux")] mod imp {
    use super::*; use std::{sync::mpsc::{channel, Sender}, time::Duration};
    pub fn choose(title: &str, body: &str, b: &[(&str, &str)], secs: u64) -> Option<String> {
        let mut n = notify_rust::Notification::new(); n.appname("TheGuard").summary(title).body(body).icon("security-high").urgency(notify_rust::Urgency::Critical);
        for (id, l) in b { n.action(id, l); }
        let h = n.show().ok()?; let id = h.id(); let (tx, rx) = channel();
        std::thread::spawn(move || h.wait_for_action(|a| { tx.send(a.to_string()).ok(); }));
        let r = rx.recv_timeout(Duration::from_secs(secs)).ok().filter(|a| a != "__closed");
        if r.is_none() { std::process::Command::new("gdbus").args(["call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path", "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.CloseNotification", &id.to_string()]).output().ok(); }
        r
    }
    pub fn tell(title: &str, body: &str) { notify_rust::Notification::new().appname("TheGuard").summary(title).body(body).icon("security-high").show().ok(); }
    struct T { m: Menu, tx: Sender<Act> }
    impl ksni::Tray for T {
        fn id(&self) -> String { "theguard".into() } fn title(&self) -> String { self.m.title() }
        fn icon_pixmap(&self) -> Vec<ksni::Icon> { let mut d = picture(&self.m.rag, self.m.signs()); for p in d.chunks_exact_mut(4) { p.rotate_right(1) } vec![ksni::Icon { width: 32, height: 32, data: d }] }
        /// Not every desktop passes a click on; some only ever show the menu, which has the same door in it.
        fn activate(&mut self, x: i32, y: i32) { wire::open(Which::Panel, Some([x, y, 0, 0])); }
        fn menu(&self) -> Vec<ksni::MenuItem<Self>> {
            use ksni::menu::*; let say = |s: &str| StandardItem { label: s.replace('_', "__"), enabled: false, ..Default::default() }.into();
            let act = |l: String, a: Act| StandardItem { label: l.replace('_', "__"), activate: Box::new(move |t: &mut T| { t.tx.send(a.clone()).ok(); }), ..Default::default() }.into();
            let mut v: Vec<MenuItem<T>> = doors().into_iter().map(|(l, w)| act(l.into(), Act::Open(w))).collect(); v.extend([say(&self.m.summary), say(&self.m.figures)]); v.extend(self.m.needs.iter().take(4).map(|n| if wire::able() { act(n.clone(), Act::Open(Which::Console(Tab::Agents))) } else { say(n) })); v.extend(self.m.privacy.iter().map(|p| say(p))); v.push(MenuItem::Separator);
            for (n, l, on, can) in &self.m.apps { v.push(if *on || *can { SubMenu { label: l.replace('_', "__"), submenu: vec![act(if *on { "Resume".into() } else { "Pause".into() }, Act::Toggle(n.clone()))], ..Default::default() }.into() } else { say(l) }) }
            v.push(MenuItem::Separator);
            if !self.m.agents.is_empty() { v.push(SubMenu { label: "Ask an Agent (sends app names and readings)".into(), submenu: self.m.agents.iter().map(|a| act(a.to_string(), Act::Ask(a))).collect(), ..Default::default() }.into()) }
            if self.m.outside { v.push(say("TheGuard's rules were changed from outside")); v.push(act("Put Them Back".into(), Act::Outside(false))); v.push(act("Keep the Change".into(), Act::Outside(true))) }
            if let Some(n) = &self.m.version { v.push(act(format!("Install {n} and restart"), Act::Update)) }
            v.push(act(format!("{}Look for New Versions", if self.m.updates { "\u{2713} " } else { "" }), Act::Updates));
            v.extend(talk(&self.m).into_iter().map(|(l, a)| act(l.into(), a))); v.push(act("Open System Monitor".into(), Act::Monitor)); v.push(act("Quit TheGuard".into(), Act::Quit)); v
        }
    }
    pub struct Tray(ksni::blocking::Handle<T>);
    pub fn tray(tx: Sender<Act>) -> Result<Tray, String> { use ksni::blocking::TrayMethods; T { m: Menu::default(), tx }.spawn().map(Tray).map_err(|e| e.to_string()) }
    impl Tray { pub fn show(&mut self, m: Menu) { self.0.update(|t| t.m = m); } pub fn pump(&mut self, d: Duration) { std::thread::sleep(d) } }
    pub fn monitor() { for c in ["gnome-system-monitor", "plasma-systemmonitor", "mate-system-monitor", "xfce4-taskmanager", "missioncenter"] { if std::process::Command::new(c).spawn().is_ok() { return } } }
    pub fn terminal(line: &[String]) -> bool { [("ptyxis", "--"), ("kgx", "--"), ("gnome-terminal", "--"), ("ghostty", "-e"), ("wezterm", "start"), ("foot", "--"), ("konsole", "-e"), ("kitty", "--"), ("alacritty", "-e"), ("xterm", "-e")].iter().any(|(t, f)| std::process::Command::new(t).arg(f).args(line).spawn().is_ok()) }
}

/// A window nobody sees, because Windows only tells windows that it's shutting down. Frozen apps would otherwise hold up the log out.
#[cfg(windows)] pub fn on_logout(f: fn()) {
    use windows_sys::Win32::{Foundation::{HWND, LPARAM, LRESULT, WPARAM}, UI::WindowsAndMessaging::*};
    static F: std::sync::OnceLock<fn()> = std::sync::OnceLock::new(); F.set(f).ok();
    unsafe extern "system" fn p(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT { match m { WM_QUERYENDSESSION => { if let Some(f) = F.get() { f() } 1 } WM_ENDSESSION => 0, _ => unsafe { DefWindowProcW(h, m, w, l) } } }
    unsafe {
        let n: Vec<u16> = "TheGuardSession\0".encode_utf16().collect(); let c = WNDCLASSW { lpfnWndProc: Some(p), lpszClassName: n.as_ptr(), ..std::mem::zeroed() };
        if RegisterClassW(&c) != 0 { CreateWindowExW(0, n.as_ptr(), n.as_ptr(), 0, 0, 0, 0, 0, std::ptr::null_mut(), std::ptr::null_mut(), std::ptr::null_mut(), std::ptr::null()); }
    }
}

#[cfg(windows)] mod imp {
    use super::*; use std::{sync::mpsc::{channel, Sender}, time::{Duration, Instant}, collections::HashMap};
    use tauri_winrt_notification::{Toast, Scenario}; use tray_icon::{menu::{Menu as M, MenuEvent, MenuId, MenuItem, PredefinedMenuItem as Sep, Submenu}, Icon, TrayIcon, TrayIconBuilder};
    use windows_sys::Win32::UI::WindowsAndMessaging::{DispatchMessageW, MsgWaitForMultipleObjects, PeekMessageW, TranslateMessage, MSG, PM_REMOVE, QS_ALLINPUT, WM_HOTKEY};
    /// Windows shows the name registered here. Without it, alerts would say they're from PowerShell.
    fn id() -> &'static str {
        static STORE: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new(); if let Some(s) = STORE.get_or_init(crate::store::app_id) { return s }      // its package has a name already
        let ok = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).create_subkey(r"Software\Classes\AppUserModelId\TheGuard").and_then(|k| k.0.set_value("DisplayName", &"TheGuard")).is_ok();
        if ok { "TheGuard" } else { Toast::POWERSHELL_APP_ID }
    }
    pub fn choose(title: &str, body: &str, b: &[(&str, &str)], secs: u64) -> Option<String> {
        let (tx, rx) = channel(); let gone = tx.clone();
        let mut t = hush(Toast::new(id())).title(title).text1(body).scenario(Scenario::Reminder);
        for (id, l) in b { t = t.add_button(l, id) }
        t.on_activated(move |a| { if let Some(a) = a { tx.send(Some(a)).ok(); } Ok(()) }).on_dismissed(move |_| { gone.send(None).ok(); Ok(()) }).show().ok()?;
        rx.recv_timeout(Duration::from_secs(secs)).ok().flatten()
    }
    /// The guard has sounds of its own, so Windows needn't add one.
    fn hush(t: Toast) -> Toast { if crate::notices::on() { t.sound(None) } else { t } }
    pub fn tell(title: &str, body: &str) { hush(Toast::new(id())).title(title).text1(body).show().ok(); }
    pub struct Tray { t: TrayIcon, acts: HashMap<MenuId, Act>, tx: Sender<Act>, last: String }
    pub fn tray(tx: Sender<Act>) -> Result<Tray, String> {
        // The same keys as on the Mac. If another program has them, the menu still does it.
        unsafe { use windows_sys::Win32::UI::Input::KeyboardAndMouse::*; RegisterHotKey(std::ptr::null_mut(), 1, MOD_CONTROL | MOD_ALT | MOD_WIN | MOD_NOREPEAT, b'G' as u32); }
        let t = TrayIconBuilder::new().with_tooltip("TheGuard").with_icon(Icon::from_rgba(picture("green", (false, false)), 32, 32).map_err(|e| e.to_string())?).build().map_err(|e| e.to_string())?;
        Ok(Tray { t, acts: HashMap::new(), tx, last: String::new() })
    }
    impl Tray {
        pub fn show(&mut self, m: Menu) {
            let menu = M::new(); let mut acts = HashMap::new(); let esc = |s: &str| s.replace('&', "&&");
            let say = |s: &str| MenuItem::new(esc(s), false, None); let mut act = |l: &str, a: Act| { let i = MenuItem::new(esc(l), true, None); acts.insert(i.id().clone(), a); i };
            for (l, w) in doors() { menu.append(&act(l, Act::Open(w))).ok(); } self.t.set_show_menu_on_left_click(!wire::able());
            for s in [&m.summary, &m.figures].into_iter().chain(&m.privacy) { menu.append(&say(s)).ok(); } for n in m.needs.iter().take(4) { if wire::able() { menu.append(&act(n, Act::Open(Which::Console(Tab::Agents)))).ok(); } else { menu.append(&say(n)).ok(); } } menu.append(&Sep::separator()).ok();
            for (n, l, on, can) in &m.apps { if *on || *can { let s = Submenu::new(esc(l), true); s.append(&act(if *on { "Resume" } else { "Pause" }, Act::Toggle(n.clone()))).ok(); menu.append(&s).ok(); } else { menu.append(&say(l)).ok(); } }
            menu.append(&Sep::separator()).ok();
            if !m.agents.is_empty() { let s = Submenu::new("Ask an Agent (sends app names and readings)", true); for a in &m.agents { s.append(&act(a, Act::Ask(a))).ok(); } menu.append(&s).ok(); }
            if m.outside { menu.append(&say("TheGuard's rules were changed from outside")).ok(); menu.append(&act("Put Them Back", Act::Outside(false))).ok(); menu.append(&act("Keep the Change", Act::Outside(true))).ok(); }
            if let Some(n) = &m.version { menu.append(&act(&format!("Install {n} and restart"), Act::Update)).ok(); }
            if !crate::store::packaged() { menu.append(&act(&format!("{}Look for New Versions", if m.updates { "\u{2713} " } else { "" }), Act::Updates)).ok(); }
            for (l, a) in talk(&m) { menu.append(&act(l, a)).ok(); } menu.append(&act("Open Task Manager", Act::Monitor)).ok(); menu.append(&act("Quit TheGuard", Act::Quit)).ok();
            self.t.set_menu(Some(Box::new(menu))); self.t.set_tooltip(Some(m.title())).ok(); self.acts = acts;
            let look = format!("{} {:?}", m.rag, m.signs()); if self.last != look { self.t.set_icon(Icon::from_rgba(picture(&m.rag, m.signs()), 32, 32).ok()).ok(); self.last = look }
        }
        /// Windows delivers menu clicks as messages to this thread, so waiting means listening.
        pub fn pump(&mut self, d: Duration) {
            let end = Instant::now() + d;
            while let Some(left) = end.checked_duration_since(Instant::now()) { unsafe {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, left.as_millis().min(1000) as u32, QS_ALLINPUT);
                let mut m: MSG = std::mem::zeroed(); while PeekMessageW(&mut m, std::ptr::null_mut(), 0, 0, PM_REMOVE) != 0 { if m.message == WM_HOTKEY { self.tx.send(Act::Notice).ok(); } TranslateMessage(&m); DispatchMessageW(&m); }
            } let mut hit = false; while let Ok(e) = tray_icon::TrayIconEvent::receiver().try_recv() { use tray_icon::{MouseButton, MouseButtonState, TrayIconEvent as E};
                match e { E::Enter { .. } => { self.tx.send(Act::Look).ok(); hit = true } E::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, rect: r, .. } => { wire::open(Which::Panel, Some([r.position.x as i32, r.position.y as i32, r.size.width as i32, r.size.height as i32])); } _ => {} } }
            while let Ok(e) = MenuEvent::receiver().try_recv() { if let Some(a) = self.acts.get(e.id()) { self.tx.send(a.clone()).ok(); hit = true } } if hit { return } }
        }
    }
    pub fn monitor() { std::process::Command::new("taskmgr").spawn().ok(); }
    pub fn terminal(line: &[String]) -> bool { use std::os::windows::process::CommandExt; std::process::Command::new(&line[0]).args(&line[1..]).creation_flags(0x10 /* its own window */).spawn().is_ok() }
}

#[cfg(not(any(windows, target_os = "linux")))] mod imp { // macOS has its own app; this keeps the engine testable there
    use super::*; use std::{sync::mpsc::Sender, time::Duration};
    pub fn choose(_: &str, _: &str, _: &[(&str, &str)], _: u64) -> Option<String> { None } pub fn tell(t: &str, b: &str) { eprintln!("{t}. {b}") }
    pub struct Tray; pub fn tray(_: Sender<Act>) -> Result<Tray, String> { let _ = (picture("", Menu::default().signs()), Menu::default().title(), Act::Toggle(String::new()), Act::Monitor, Act::Ask(""), Act::Open(Which::Panel), doors(), Act::Update, Act::Updates, Act::Outside(true), Act::Quit, talk(&Menu::default())); Ok(Tray) }
    impl Tray { pub fn show(&mut self, m: Menu) { let _ = (m.rag, m.summary, m.figures, m.privacy, m.apps, m.agents, m.version, m.updates, m.outside, m.waiting, m.needs, m.watching); } pub fn pump(&mut self, d: Duration) { std::thread::sleep(d) } }
    pub fn monitor() {} pub fn terminal(_: &[String]) -> bool { false }
}
pub use imp::{monitor, terminal, tray};
/// A drill makes no noise: nobody is there to answer, and nothing it does concerns the person.
/// Only with a folder of its own, so the guard that looks after a person can never be started silent.
pub fn quiet() -> bool { std::env::var_os("THEGUARD_QUIET").is_some() && std::env::var_os("THEGUARD_FOLDER").is_some() }
/// The desktop can take long to show something, most of all when memory is short. In the guard, someone else waits for it.
static VOICE: std::sync::Mutex<Option<(std::sync::mpsc::Sender<(String, String)>, std::sync::mpsc::Receiver<()>)>> = std::sync::Mutex::new(None);
pub fn say_from_a_thread() { let (tx, rx) = std::sync::mpsc::channel::<(String, String)>(); let (end, done) = std::sync::mpsc::channel(); if std::thread::Builder::new().name("voice".into()).spawn(move || { for (t, b) in rx { imp::tell(&t, &b) } end.send(()).ok(); }).is_ok() { VOICE.lock().unwrap_or_else(|e| e.into_inner()).replace((tx, done)); } }
/// Waits a moment for what is still to be said.
pub fn finish() { let v = VOICE.lock().unwrap_or_else(|e| e.into_inner()).take(); if let Some((tx, done)) = v { drop(tx); done.recv_timeout(std::time::Duration::from_secs(1)).ok(); } }
/// The desktop's own notification, for when no window can open.
pub fn plain_tell(title: &str, body: &str) { if quiet() { return } let sent = VOICE.lock().unwrap_or_else(|e| e.into_inner()).as_ref().is_some_and(|v| v.0.send((title.into(), body.into())).is_ok()); if !sent { imp::tell(title, body) } }
pub fn plain_choose(title: &str, body: &str, b: &[(&str, &str)], secs: u64) -> Option<String> { if quiet() { None } else { imp::choose(title, body, b, secs) } }
/// Something small to say, about nothing else in particular.
pub fn tell(title: &str, body: &str) { use crate::notices::*; crate::notices::tell(Notice::new(Sort::Other, title, title, body)) }
pub fn choose(title: &str, body: &str, b: &[(&str, &str)], secs: u64) -> Option<String> { noted(title, body); plain_choose(title, body, b, secs) }
/// For tests: what the person would have been told.
pub fn noted(_title: &str, _body: &str) { #[cfg(feature = "unattended")] if let Some(f) = std::env::var_os("TG_SAID") { use std::io::Write; if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(f) { let _ = writeln!(f, "{_title}. {_body}"); } } }

/// What is in front: this program, nothing, something that can't be told which, or a desktop that never says.
#[cfg_attr(target_os = "macos", allow(dead_code))] #[derive(Clone, Copy, Debug, PartialEq)] pub enum Front { App(u32), Nothing, Hidden, Unknown }
pub fn front() -> Front {
    #[cfg(feature = "unattended")] if let Some(f) = std::env::var_os("TG_FRONT") { return std::fs::read_to_string(f).ok().and_then(|t| t.trim().parse().ok()).map_or(Front::Nothing, Front::App) }
    if quiet() { Front::Unknown } else { ahead() }
}
/// Does this desktop say what is in front at all?
pub fn says() -> bool { if cfg!(feature = "unattended") && std::env::var_os("TG_FRONT").is_some() { return true } let has = |v: &str| std::env::var_os(v).is_some(); !quiet() && (cfg!(windows) || cfg!(target_os = "linux") && (has("HYPRLAND_INSTANCE_SIGNATURE") || has("SWAYSOCK") || has("DISPLAY") && !has("WAYLAND_DISPLAY"))) }
/// Is the person using one of these right now? None if this desktop won't say.
pub fn in_front(now: Front, pids: &[u32]) -> Option<bool> { match now { Front::App(p) => Some(pids.contains(&p)), Front::Nothing => Some(false), _ if quiet() => Some(false), _ => windowless(pids).then_some(false) } }
#[cfg(windows)] fn windowless(_: &[u32]) -> bool { false }
#[cfg(windows)] fn ahead() -> Front {
    use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};
    let mut p = 0; unsafe { let w = GetForegroundWindow(); if w.is_null() { return Front::Unknown } GetWindowThreadProcessId(w, &mut p); }
    match crate::family::file(p) { Some(e) if !crate::family::stem(&e).eq_ignore_ascii_case("applicationframehost") => Front::App(p), _ => Front::Hidden }      // a Store app's window belongs to another program
}
#[cfg(target_os = "linux")] fn ahead() -> Front {
    let run = |c: &str, a: &[&str]| std::process::Command::new(c).args(a).stderr(std::process::Stdio::null()).output().ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).into_owned()); let has = |v: &str| std::env::var_os(v).is_some();
    let app = |p: Option<u64>, none: Front| p.map_or(none, |p| Front::App(p as u32)); let json = |t: &str| serde_json::from_str::<Value>(t).ok();
    if has("HYPRLAND_INSTANCE_SIGNATURE") { run("hyprctl", &["activewindow", "-j"]).and_then(|t| json(&t)).map_or(Front::Unknown, |v| app(v["pid"].as_u64(), Front::Nothing)) }
    else if has("SWAYSOCK") { run("swaymsg", &["-t", "get_tree"]).and_then(|t| json(&t)).map_or(Front::Unknown, |v| app(focused(&v), Front::Nothing)) }
    else if has("DISPLAY") && !has("WAYLAND_DISPLAY") { run("xprop", &["-root", "_NET_ACTIVE_WINDOW"]).and_then(|t| t.split_whitespace().find(|w| w.starts_with("0x")).map(|w| w.trim_end_matches(',').to_string())).map_or(Front::Unknown, |w| if w == "0x0" { Front::Nothing } else { app(run("xprop", &["-id", &w, "_NET_WM_PID"]).and_then(|t| t.split_whitespace().last()?.parse().ok()), Front::Hidden) }) } else { Front::Unknown }
}
/// GNOME and KDE keep it to themselves. Something that never loaded what windows are drawn with can't be in front.
#[cfg(target_os = "linux")] fn windowless(pids: &[u32]) -> bool {
    !pids.iter().any(|p| std::fs::read_to_string(format!("/proc/{p}/maps")).map_or(true, |m| ["libwayland-client", "libxcb", "libX11"].iter().any(|l| m.contains(l))))
}
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn focused(v: &Value) -> Option<u64> { if v["focused"] == true { return v["pid"].as_u64() } ["nodes", "floating_nodes"].iter().filter_map(|k| v[*k].as_array()).flatten().find_map(focused) }
#[cfg(not(any(windows, target_os = "linux")))] fn ahead() -> Front { Front::Unknown }
#[cfg(not(any(windows, target_os = "linux")))] fn windowless(_: &[u32]) -> bool { cfg!(feature = "unattended") }
/// When the person last had each program in front. What was used before anyone was looking can't be known, so for ten minutes that counts as used.
#[derive(Default)] pub struct Fronts { since: Option<u64>, seen: u64, hidden: Option<u64>, last: std::collections::HashMap<crate::family::Id, u64> }
#[derive(Clone, Copy, Debug, PartialEq)] pub enum Used { No, Lately, CantTell }
impl Fronts {
    pub fn saw(&mut self, f: Front, start: Option<u64>, t: u64) {
        if f == Front::Unknown { return } self.since.get_or_insert(t); self.seen = t; self.last.retain(|_, x| t.saturating_sub(*x) < 700); match (f, start) { (Front::App(p), Some(s)) => { self.last.insert((p, s), t); } (Front::App(_), None) | (Front::Hidden, _) => self.hidden = Some(t), _ => {} }
    }
    pub fn watching(&self) -> bool { self.since.is_some() }
    /// `CantTell` where the desktop doesn't say, hasn't said for a while, or showed something it couldn't name.
    pub fn used(&self, ids: &[crate::family::Id], t: u64) -> Used {
        let Some(since) = self.since else { return Used::CantTell }; let lately = |x: &u64| t.saturating_sub(*x) < 600; if ids.iter().any(|i| self.last.get(i).is_some_and(lately)) || lately(&since) { return Used::Lately } if t.saturating_sub(self.seen) > 30 || self.hidden.as_ref().is_some_and(lately) { Used::CantTell } else { Used::No }
    }
}

/// Opens with the desktop, or stops doing so. False if it couldn't be arranged.
#[cfg(windows)] pub fn at_login(on: bool) -> bool {
    if crate::store::packaged() { return crate::store::at_login(on) }
    let Ok((k, _)) = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).create_subkey(r"Software\Microsoft\Windows\CurrentVersion\Run") else { return false };
    if on { std::env::current_exe().is_ok_and(|e| k.set_value("TheGuard", &format!("\"{}\" --guard", e.display())).is_ok()) } else { k.delete_value("TheGuard").is_ok() || k.get_value::<String, _>("TheGuard").is_err() }
}
#[cfg(target_os = "linux")] pub fn at_login(on: bool) -> bool {
    let Some(d) = std::env::var_os("XDG_CONFIG_HOME").map(std::path::PathBuf::from).or_else(|| std::env::var_os("HOME").map(|h| std::path::Path::new(&h).join(".config"))) else { return false }; let f = d.join("autostart/theguard.desktop");
    if !on { return !f.exists() || std::fs::remove_file(f).is_ok() } let Ok(e) = std::env::current_exe() else { return false }; let e = e.to_string_lossy().replace('\\', "\\\\").replace('"', "\\\"").replace('$', "\\$").replace('`', "\\`").replace('%', "%%");
    std::fs::create_dir_all(f.parent().unwrap()).and_then(|_| std::fs::write(&f, format!("[Desktop Entry]\nType=Application\nName=TheGuard\nComment=What is using this computer\nExec=\"{e}\" --guard\nTerminal=false\n"))).is_ok()
}
#[cfg(not(any(windows, target_os = "linux")))] pub fn at_login(_: bool) -> bool { false }
/// Asks a program to close, the way closing its window does. It can still say no.
#[cfg(unix)] pub fn close(pid: u32) -> bool { unsafe { libc::kill(pid as i32, libc::SIGTERM) == 0 } }
#[cfg(windows)] pub fn close(pid: u32) -> bool {
    use windows_sys::Win32::{Foundation::{HWND, LPARAM}, UI::WindowsAndMessaging::*};
    struct Seen { pid: u32, asked: bool }
    unsafe extern "system" fn each(w: HWND, l: LPARAM) -> i32 { unsafe { let s = &mut *(l as *mut Seen); let mut p = 0; GetWindowThreadProcessId(w, &mut p); if p == s.pid && GetWindow(w, GW_OWNER).is_null() { s.asked |= PostMessageW(w, WM_CLOSE, 0, 0) != 0 } 1 } }
    let mut s = Seen { pid, asked: false }; unsafe { EnumWindows(Some(each), &mut s as *mut Seen as LPARAM); } s.asked
}

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn menu_says_it_plainly() {
        let s = serde_json::json!({"rag":"amber","summary":"Your computer is under strain","memory_percent":88,"cpu_percent":5,"privacy":[{"app":"Claude","uses":"microphone","ai":true}],
            "apps":[{"name":"Big","rag":"red","memory_mb":9800,"cpu_percent":3,"paused":false,"can_pause":true},{"name":"Held","rag":"green","memory_mb":300,"cpu_percent":0,"paused":true,"can_pause":false}]});
        let m = Menu::from(&s, vec![], vec![]); assert_eq!(m.figures, "Memory 88%   CPU 5%");
        assert!(m.apps[0].1.ends_with("Big   9.6 GB") && m.apps[0].3); assert!(m.apps[1].1.starts_with('\u{23f8}') && m.apps[1].2);
    }
    #[test] fn the_menu_says_who_paused_it() { let m = Menu::from(&serde_json::json!({"apps": [{"name": "Music", "memory_mb": 300, "paused": true, "paused_by": "Codex"}]}), vec![], vec![]); assert!(m.apps[0].1.ends_with("Music   300 MB, paused by Codex")); }
    #[test] fn it_says_who_waits_and_who_watches() { let m = Menu { summary: "Your PC is fine".into(), needs: vec!["a".into(), "b".into()], watching: 1, ..Default::default() }; assert_eq!(m.title(), "TheGuard: Your PC is fine. 2 agents need you. 1 app is using your microphone, camera or screen"); }
    #[test] fn finds_what_is_in_front() { let t = serde_json::json!({"nodes": [{"focused": false, "nodes": [{"focused": false, "pid": 4}], "floating_nodes": [{"focused": true, "pid": 7}]}]}); assert_eq!(focused(&t), Some(7)); }
    #[test] fn ten_minutes_since_it_was_used() {
        let mut f = Fronts::default(); let (a, b) = ((7, 1), (8, 1)); assert_eq!(f.used(&[a], 5), Used::CantTell); f.saw(Front::Unknown, None, 5); assert_eq!(f.used(&[a], 6), Used::CantTell, "a desktop that doesn't say");
        for t in (10..1_400).step_by(5) { f.saw(if t < 500 { Front::App(7) } else { Front::App(8) }, Some(1), t); let want = |used: bool| if used || t < 610 { Used::Lately } else { Used::No }; assert_eq!((f.used(&[a], t), f.used(&[b], t), f.used(&[(9, 1)], t)), (want(t < 1_095), want(t >= 500), want(false)), "at {t}"); }
        assert_eq!(f.used(&[(8, 2)], 1_396), Used::No, "the same number, another program"); assert_eq!(f.used(&[a], 1_500), Used::CantTell, "nobody has looked for a while"); f.saw(Front::Hidden, None, 1_500); f.saw(Front::Nothing, None, 1_505); assert_eq!((f.used(&[a], 1_505), f.used(&[b], 1_505)), (Used::CantTell, Used::Lately));
    }
    #[test] fn services_dont_crowd_out_apps() {
        let mut v: Vec<Value> = (0..20).map(|i| serde_json::json!({"name": format!("service{i}"), "rag": if i == 9 { "amber" } else { "green" }, "paused": false, "can_pause": false})).collect();
        v.push(serde_json::json!({"name": "Mine", "rag": "green", "paused": false, "can_pause": true}));
        let m = Menu::from(&serde_json::json!({"apps": v}), vec![], vec![]); assert_eq!(m.apps.iter().map(|a| a.0.as_str()).collect::<Vec<_>>(), ["Mine", "service0", "service1", "service9"]);
    }
    #[test] fn icon_is_the_right_size() { let no = (false, false); assert_eq!(picture("red", no).len(), 32 * 32 * 4); let all = [no, (true, false), (false, true), (true, true)].map(|s| picture("green", s)); assert!((0..4).all(|i| (0..i).all(|j| all[i] != all[j])), "who waits and who watches have a sign each"); let a = |r| picture(r, no).chunks(4).map(|p| p[3]).collect::<Vec<_>>(); assert!(a("red") != a("amber") && a("amber") != a("green")); }
}
