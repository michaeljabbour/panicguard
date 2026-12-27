//! The parts that touch the desktop: notifications with buttons, and the tray menu. Both use what the system already has.
use crate::ui::{wire, Tab, Which};
use serde_json::Value;
#[derive(Clone, Debug)] pub enum Act { Toggle(String), /** Someone is about to look, so the numbers should be new. */ #[allow(dead_code)] Look, Monitor, Ask(&'static str), Open(Which), Update, Updates, Quit }
#[derive(Clone, Default)] pub struct Menu { pub rag: String, pub summary: String, pub figures: String, pub privacy: Vec<String>, pub apps: Vec<(String, String, bool, bool)>, pub agents: Vec<&'static str>, pub version: Option<String>, pub updates: bool }
impl Menu {
    pub fn from(s: &Value, privacy: Vec<String>, agents: Vec<&'static str>) -> Menu {
        let t = |v: &Value| v.as_str().unwrap_or("").to_string();
        let size = |mb: u64| if mb >= 1024 { format!("{:.1} GB", mb as f64 / 1024.0) } else { format!("{mb} MB") };
        Menu { rag: t(&s["rag"]), summary: t(&s["summary"]), figures: format!("Memory {}%   CPU {}%", s["memory_percent"], s["cpu_percent"]),
            apps: pick(s).into_iter().map(|a| {
                let dot = match (a["paused"] == true, a["rag"].as_str()) { (true, _) => "\u{23f8}", (_, Some("red")) => "\u{1f6d1}", (_, Some("amber")) => "\u{1f536}", _ => "\u{1f7e2}" };      // a shape each, not only a colour
                let busy = a["cpu_percent"].as_u64().unwrap_or(0); let fig = if busy >= 50 { format!("{busy}% CPU") } else { size(a["memory_mb"].as_u64().unwrap_or(0)) };
                (t(&a["name"]), format!("{dot} {}   {fig}", t(&a["name"])), a["paused"] == true, a["can_pause"] == true) }).collect(), agents, privacy, version: None, updates: true }
    }
}
/// Apps you can act on come first. System services only earn a place when they're heavy, plus the top two so nothing big is hidden.
fn pick(s: &Value) -> Vec<&Value> {
    let all: Vec<&Value> = s["apps"].as_array().into_iter().flatten().collect(); let mine = |a: &&Value| a["paused"] == true || a["can_pause"] == true;
    let mut fixed = 0; let locked = all.iter().copied().filter(|a| !mine(a) && { fixed += 1; fixed <= 2 || a["rag"] != "green" }).take(5).collect::<Vec<_>>();
    all.iter().copied().filter(mine).take(8).chain(locked).collect()
}
/// What the windows add to the menu, when windows can open here. Without them the menu does everything, as it always has.
fn doors() -> Vec<(&'static str, Which)> { if wire::able() { vec![("Open TheGuard", Which::Panel), ("Console", Which::Console(Tab::Now)), ("Settings", Which::Console(Tab::Settings))] } else { vec![] } }
fn picture(rag: &str) -> Vec<u8> { // 32 by 32 RGBA. A shield, triangle or octagon, so it reads without colour
    let c: [u8; 3] = match rag { "red" => [230, 60, 55], "amber" => [245, 150, 40], _ => [70, 190, 100] }; let mut o = Vec::with_capacity(4096);
    for y in 0..32i32 { for x in 0..32i32 {
        let dx = (x - 16).abs(); let dy = (y - 16).abs();
        let shape = match rag { "red" => dx <= 13 && dy <= 13 && dx + dy <= 19, "amber" => (3..29).contains(&y) && dx * 2 <= y - 2, _ => y >= 3 && y <= 29 && dx <= if y < 17 { 12 } else { 12 - (y - 16) * (y - 16) / 14 } };
        let mark = match rag { "red" | "amber" => dx <= 1 && ((11..20).contains(&y) || (22..25).contains(&y)), _ => (9..21).contains(&y) && (3..6).contains(&dx) };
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
        fn id(&self) -> String { "theguard".into() } fn title(&self) -> String { format!("TheGuard: {}", self.m.summary) }
        fn icon_pixmap(&self) -> Vec<ksni::Icon> { let mut d = picture(&self.m.rag); for p in d.chunks_exact_mut(4) { p.rotate_right(1) } vec![ksni::Icon { width: 32, height: 32, data: d }] }
        /// Not every desktop passes a click on; some only ever show the menu, which has the same door in it.
        fn activate(&mut self, x: i32, y: i32) { wire::open(Which::Panel, Some([x, y, 0, 0])); }
        fn menu(&self) -> Vec<ksni::MenuItem<Self>> {
            use ksni::menu::*; let say = |s: &str| StandardItem { label: s.replace('_', "__"), enabled: false, ..Default::default() }.into();
            let act = |l: String, a: Act| StandardItem { label: l.replace('_', "__"), activate: Box::new(move |t: &mut T| { t.tx.send(a.clone()).ok(); }), ..Default::default() }.into();
            let mut v: Vec<MenuItem<T>> = doors().into_iter().map(|(l, w)| act(l.into(), Act::Open(w))).collect(); v.extend([say(&self.m.summary), say(&self.m.figures)]); v.extend(self.m.privacy.iter().map(|p| say(p))); v.push(MenuItem::Separator);
            for (n, l, on, can) in &self.m.apps { v.push(if *on || *can { SubMenu { label: l.replace('_', "__"), submenu: vec![act(if *on { "Resume".into() } else { "Pause".into() }, Act::Toggle(n.clone()))], ..Default::default() }.into() } else { say(l) }) }
            v.push(MenuItem::Separator);
            if !self.m.agents.is_empty() { v.push(SubMenu { label: "Ask an Agent (sends app names and readings)".into(), submenu: self.m.agents.iter().map(|a| act(a.to_string(), Act::Ask(a))).collect(), ..Default::default() }.into()) }
            if let Some(n) = &self.m.version { v.push(act(format!("Version {n} is available"), Act::Update)) }
            v.push(act(format!("{}Look for New Versions", if self.m.updates { "\u{2713} " } else { "" }), Act::Updates));
            v.push(act("Open System Monitor".into(), Act::Monitor)); v.push(act("Quit TheGuard".into(), Act::Quit)); v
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
    use windows_sys::Win32::UI::WindowsAndMessaging::{DispatchMessageW, MsgWaitForMultipleObjects, PeekMessageW, TranslateMessage, MSG, PM_REMOVE, QS_ALLINPUT};
    /// Windows shows the name registered here. Without it, alerts would say they're from PowerShell.
    fn id() -> &'static str {
        let ok = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).create_subkey(r"Software\Classes\AppUserModelId\TheGuard").and_then(|k| k.0.set_value("DisplayName", &"TheGuard")).is_ok();
        if ok { "TheGuard" } else { Toast::POWERSHELL_APP_ID }
    }
    pub fn choose(title: &str, body: &str, b: &[(&str, &str)], secs: u64) -> Option<String> {
        let (tx, rx) = channel(); let gone = tx.clone();
        let mut t = Toast::new(id()).title(title).text1(body).scenario(Scenario::Reminder);
        for (id, l) in b { t = t.add_button(l, id) }
        t.on_activated(move |a| { if let Some(a) = a { tx.send(Some(a)).ok(); } Ok(()) }).on_dismissed(move |_| { gone.send(None).ok(); Ok(()) }).show().ok()?;
        rx.recv_timeout(Duration::from_secs(secs)).ok().flatten()
    }
    pub fn tell(title: &str, body: &str) { Toast::new(id()).title(title).text1(body).show().ok(); }
    pub struct Tray { t: TrayIcon, acts: HashMap<MenuId, Act>, tx: Sender<Act>, last: String }
    pub fn tray(tx: Sender<Act>) -> Result<Tray, String> {
        let t = TrayIconBuilder::new().with_tooltip("TheGuard").with_icon(Icon::from_rgba(picture("green"), 32, 32).map_err(|e| e.to_string())?).build().map_err(|e| e.to_string())?;
        Ok(Tray { t, acts: HashMap::new(), tx, last: String::new() })
    }
    impl Tray {
        pub fn show(&mut self, m: Menu) {
            let menu = M::new(); let mut acts = HashMap::new(); let esc = |s: &str| s.replace('&', "&&");
            let say = |s: &str| MenuItem::new(esc(s), false, None); let mut act = |l: &str, a: Act| { let i = MenuItem::new(esc(l), true, None); acts.insert(i.id().clone(), a); i };
            for (l, w) in doors() { menu.append(&act(l, Act::Open(w))).ok(); } self.t.set_show_menu_on_left_click(!wire::able());
            for s in [&m.summary, &m.figures].into_iter().chain(&m.privacy) { menu.append(&say(s)).ok(); } menu.append(&Sep::separator()).ok();
            for (n, l, on, can) in &m.apps { if *on || *can { let s = Submenu::new(esc(l), true); s.append(&act(if *on { "Resume" } else { "Pause" }, Act::Toggle(n.clone()))).ok(); menu.append(&s).ok(); } else { menu.append(&say(l)).ok(); } }
            menu.append(&Sep::separator()).ok();
            if !m.agents.is_empty() { let s = Submenu::new("Ask an Agent (sends app names and readings)", true); for a in &m.agents { s.append(&act(a, Act::Ask(a))).ok(); } menu.append(&s).ok(); }
            if let Some(n) = &m.version { menu.append(&act(&format!("Version {n} is available"), Act::Update)).ok(); }
            menu.append(&act(&format!("{}Look for New Versions", if m.updates { "\u{2713} " } else { "" }), Act::Updates)).ok();
            menu.append(&act("Open Task Manager", Act::Monitor)).ok(); menu.append(&act("Quit TheGuard", Act::Quit)).ok();
            self.t.set_menu(Some(Box::new(menu))); self.t.set_tooltip(Some(format!("TheGuard: {}", m.summary))).ok(); self.acts = acts;
            if self.last != m.rag { self.t.set_icon(Icon::from_rgba(picture(&m.rag), 32, 32).ok()).ok(); self.last = m.rag }
        }
        /// Windows delivers menu clicks as messages to this thread, so waiting means listening.
        pub fn pump(&mut self, d: Duration) {
            let end = Instant::now() + d;
            while let Some(left) = end.checked_duration_since(Instant::now()) { unsafe {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, left.as_millis().min(1000) as u32, QS_ALLINPUT);
                let mut m: MSG = std::mem::zeroed(); while PeekMessageW(&mut m, std::ptr::null_mut(), 0, 0, PM_REMOVE) != 0 { TranslateMessage(&m); DispatchMessageW(&m); }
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
    pub struct Tray; pub fn tray(_: Sender<Act>) -> Result<Tray, String> { let _ = (picture(""), Act::Toggle(String::new()), Act::Monitor, Act::Ask(""), Act::Open(Which::Panel), doors(), Act::Update, Act::Updates, Act::Quit); Ok(Tray) }
    impl Tray { pub fn show(&mut self, m: Menu) { let _ = (m.rag, m.summary, m.figures, m.privacy, m.apps, m.agents, m.version, m.updates); } pub fn pump(&mut self, d: Duration) { std::thread::sleep(d) } }
    pub fn monitor() {} pub fn terminal(_: &[String]) -> bool { false }
}
pub use imp::*;

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn menu_says_it_plainly() {
        let s = serde_json::json!({"rag":"amber","summary":"Your computer is under strain","memory_percent":88,"cpu_percent":5,"privacy":[{"app":"Claude","uses":"microphone","ai":true}],
            "apps":[{"name":"Big","rag":"red","memory_mb":9800,"cpu_percent":3,"paused":false,"can_pause":true},{"name":"Held","rag":"green","memory_mb":300,"cpu_percent":0,"paused":true,"can_pause":false}]});
        let m = Menu::from(&s, vec![], vec![]); assert_eq!(m.figures, "Memory 88%   CPU 5%");
        assert!(m.apps[0].1.ends_with("Big   9.6 GB") && m.apps[0].3); assert!(m.apps[1].1.starts_with('\u{23f8}') && m.apps[1].2);
    }
    #[test] fn services_dont_crowd_out_apps() {
        let mut v: Vec<Value> = (0..20).map(|i| serde_json::json!({"name": format!("service{i}"), "rag": if i == 9 { "amber" } else { "green" }, "paused": false, "can_pause": false})).collect();
        v.push(serde_json::json!({"name": "Mine", "rag": "green", "paused": false, "can_pause": true}));
        let m = Menu::from(&serde_json::json!({"apps": v}), vec![], vec![]); assert_eq!(m.apps.iter().map(|a| a.0.as_str()).collect::<Vec<_>>(), ["Mine", "service0", "service1", "service9"]);
    }
    #[test] fn icon_is_the_right_size() { assert_eq!(picture("red").len(), 32 * 32 * 4); let a = |r| picture(r).chunks(4).map(|p| p[3]).collect::<Vec<_>>(); assert!(a("red") != a("amber") && a("amber") != a("green")); }
}
