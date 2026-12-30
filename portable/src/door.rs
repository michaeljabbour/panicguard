//! Bringing the window an agent session runs in to the front: the terminal, editor or app that started it. The person asks for it with a click, so it is never done by itself.
//! `SessionDoor` in `Sources/TheGuard/Agents/Feed.swift` does the same on the Mac.
use crate::sessions::Table;

/// One window: which program it belongs to, its title, and the system's own number for it. The list has the front one first.
#[derive(Clone, Debug, PartialEq)] pub struct Win { pub pid: u32, pub title: String, pub id: u64 }

/// The program itself, then what started it, up to the desktop. Empty when the number belongs to another program by now.
pub fn chain(pid: u32, told: u64, all: &Table) -> Vec<u32> {
    let Some(p) = all.get(&pid).filter(|p| p.start <= told + 5) else { return vec![] }; let (mut v, mut up, mut start) = (vec![pid], p.up, p.start);
    while v.len() < 32 && up > 1 && !v.contains(&up) { let Some(p) = all.get(&up).filter(|p| p.start <= start) else { break }; v.push(up); (up, start) = (p.up, p.start) } v
}
/// The nearest program in the chain that has windows. When it has several, the one that names the session's folder, or else the one used last.
pub fn pick<'a>(chain: &[u32], windows: &'a [Win], folder: Option<&str>) -> Option<&'a Win> {
    let own: Vec<&Win> = chain.iter().map(|p| windows.iter().filter(|w| w.pid == *p).collect::<Vec<_>>()).find(|v| !v.is_empty())?;
    let named = folder.map(str::to_lowercase).and_then(|f| own.iter().find(|w| w.title.to_lowercase().contains(&f)).copied()); named.or(own.first().copied())
}
/// Whether a window came to the front, as far as the desktop says. GNOME and KDE on Wayland let no program ask.
pub fn open(pid: u32, told: u64, folder: Option<&str>) -> bool {
    let mut c = chain(pid, told, &crate::sessions::table()); if c.is_empty() { return false }
    // The desktop's own windows are its folders and its bar. Nobody's session is in there.
    if let Some(i) = c.iter().position(|p| crate::family::file(*p).is_some_and(|e| ["explorer", "gnome-shell", "plasmashell"].contains(&crate::family::stem(&e).to_lowercase().as_str()))) { c.truncate(i) }
    imp::open(&c, folder)
}

#[cfg(windows)] mod imp {
    use super::{pick, Win}; use windows_sys::Win32::{Foundation::{HWND, LPARAM}, UI::WindowsAndMessaging::*};
    pub fn open(chain: &[u32], folder: Option<&str>) -> bool {
        unsafe extern "system" fn each(w: HWND, to: LPARAM) -> i32 {
            let all = &mut *(to as *mut Vec<Win>); if IsWindowVisible(w) == 0 || !GetWindow(w, GW_OWNER).is_null() { return 1 } let mut t = [0u16; 512]; let n = GetWindowTextW(w, t.as_mut_ptr(), t.len() as i32); if n <= 0 { return 1 }
            let mut pid = 0; GetWindowThreadProcessId(w, &mut pid); all.push(Win { pid, title: String::from_utf16_lossy(&t[..n as usize]), id: w as usize as u64 }); 1
        }
        let mut all: Vec<Win> = vec![]; unsafe { EnumWindows(Some(each), &mut all as *mut Vec<Win> as LPARAM); }
        let Some(w) = pick(chain, &all, folder) else { return false }; let w = w.id as usize as HWND; unsafe { if IsIconic(w) != 0 { ShowWindow(w, SW_RESTORE); } SetForegroundWindow(w) != 0 }
    }
}

#[cfg(target_os = "linux")] mod imp {
    use super::{pick, Win}; use serde_json::Value;
    fn run(c: &str, a: &[&str]) -> Option<String> { let o = std::process::Command::new(c).args(a).stderr(std::process::Stdio::null()).output().ok().filter(|o| o.status.success())?; Some(String::from_utf8_lossy(&o.stdout).into_owned()) }
    pub fn open(chain: &[u32], folder: Option<&str>) -> bool {
        let has = |v: &str| std::env::var_os(v).is_some_and(|x| !x.is_empty());
        if has("HYPRLAND_INSTANCE_SIGNATURE") { run("hyprctl", &["clients", "-j"]).and_then(|t| { let all = hypr(&serde_json::from_str(&t).ok()?); let w = pick(chain, &all, folder)?; run("hyprctl", &["dispatch", "focuswindow", &format!("address:0x{:x}", w.id)]) }).is_some_and(|t| t.trim() == "ok") }
        else if has("SWAYSOCK") { run("swaymsg", &["-t", "get_tree"]).and_then(|t| { let mut all = vec![]; sway(&serde_json::from_str(&t).ok()?, &mut all); let w = pick(chain, &all, folder)?; run("swaymsg", &[&format!("[con_id={}] focus", w.id)]) }).is_some() }
        else if has("DISPLAY") && !has("WAYLAND_DISPLAY") { x11(chain, folder).unwrap_or(false) } else { false }
    }
    /// The one used last has the lowest number.
    pub fn hypr(v: &Value) -> Vec<Win> { let mut all: Vec<(i64, Win)> = v.as_array().into_iter().flatten().filter_map(|w| Some((w["focusHistoryID"].as_i64().unwrap_or(i64::MAX), Win { pid: u32::try_from(w["pid"].as_u64()?).ok()?, title: w["title"].as_str().unwrap_or("").into(), id: u64::from_str_radix(w["address"].as_str()?.trim_start_matches("0x"), 16).ok()? }))).collect(); all.sort_by_key(|w| w.0); all.into_iter().map(|w| w.1).collect() }
    /// `focus` lists what is inside in the order it was used.
    pub fn sway(v: &Value, out: &mut Vec<Win>) {
        let inside: Vec<&Value> = ["nodes", "floating_nodes"].iter().filter_map(|k| v[*k].as_array()).flatten().collect();
        if inside.is_empty() { if let (Some(p), Some(id)) = (v["pid"].as_u64().and_then(|p| u32::try_from(p).ok()), v["id"].as_u64()) { out.push(Win { pid: p, title: v["name"].as_str().unwrap_or("").into(), id }) } return }
        let order = v["focus"].as_array().cloned().unwrap_or_default(); let mut inside = inside; inside.sort_by_key(|n| order.iter().position(|o| *o == n["id"]).unwrap_or(usize::MAX)); for n in inside { sway(n, out) }
    }
    fn x11(chain: &[u32], folder: Option<&str>) -> Option<bool> {
        use x11rb::{connection::Connection, protocol::xproto::*, wrapper::ConnectionExt as _};
        let (x, screen) = x11rb::connect(None).ok()?; let root = x.setup().roots.get(screen)?.root; let atom = |n: &str| Some(x.intern_atom(false, n.as_bytes()).ok()?.reply().ok()?.atom); let (pid, name, active) = (atom("_NET_WM_PID")?, atom("_NET_WM_NAME")?, atom("_NET_ACTIVE_WINDOW")?);
        // Without a window manager that lists its windows, there is nobody to ask.
        let list = ["_NET_CLIENT_LIST_STACKING", "_NET_CLIENT_LIST"].iter().find_map(|n| x.get_property(false, root, atom(n)?, AtomEnum::WINDOW, 0, 4096).ok()?.reply().ok()?.value32().map(|v| v.collect::<Vec<u32>>()).filter(|v| !v.is_empty()))?;
        let all: Vec<Win> = list.into_iter().rev().filter_map(|w| { let p = x.get_property(false, w, pid, AtomEnum::CARDINAL, 0, 1).ok()?.reply().ok()?.value32()?.next()?; let t = x.get_property(false, w, name, AtomEnum::ANY, 0, 256).ok()?.reply().ok()?; Some(Win { pid: p, title: String::from_utf8_lossy(&t.value).into_owned(), id: w as u64 }) }).collect();
        let w = pick(chain, &all, folder)?.id as u32; let ask = ClientMessageEvent::new(32, w, active, [2 /* as a person's pager would */, x11rb::CURRENT_TIME, 0, 0, 0]);
        x.send_event(false, root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, ask).ok()?; x.sync().ok()?;
        // The window manager may refuse, so look whether it did it.
        Some((0..20).any(|_| { std::thread::sleep(std::time::Duration::from_millis(20)); x.get_property(false, root, active, AtomEnum::WINDOW, 0, 1).ok().and_then(|c| c.reply().ok()).and_then(|r| r.value32()?.next()) == Some(w) }))
    }
}
#[cfg(not(any(windows, target_os = "linux")))] mod imp { pub fn open(_: &[u32], _: Option<&str>) -> bool { false } }

#[cfg(test)] mod tests {
    use super::*; use crate::sessions::Proc;
    fn w(pid: u32, title: &str, id: u64) -> Win { Win { pid, title: title.into(), id } }
    #[test] fn the_window_is_the_nearest_above_the_session() {
        let t: Table = [(10, 1, 100), (20, 10, 200), (30, 20, 300), (40, 30, 900)].map(|(p, up, start)| (p, Proc { up, start, bytes: 0 })).into();
        assert_eq!(chain(30, 400, &t), [30, 20, 10]); assert!(chain(40, 400, &t).is_empty(), "the number was used again"); assert!(chain(99, 400, &t).is_empty());
        let mut u = t.clone(); u.get_mut(&10).unwrap().start = 250; assert_eq!(chain(30, 400, &u), [30, 20], "whoever has the starter's number now didn't start it");
        let all = [w(77, "theguard", 1), w(10, "notes", 2), w(10, "main.rs - TheGuard", 3)]; let c = chain(30, 400, &t);
        assert_eq!(pick(&c, &all, Some("theguard")).unwrap().id, 3); assert_eq!(pick(&c, &all, None).unwrap().id, 2, "the one used last"); assert_eq!(pick(&c, &all, Some("other")).unwrap().id, 2); assert_eq!(pick(&c, &all[..1], None), None, "somebody else's window stays where it is");
    }
    /// By hand, on a real desktop: `TG_DOOR=<pid of something in a terminal> cargo test -- --ignored a_real_window`.
    #[ignore] #[test] fn a_real_window_comes_forward() { let pid = std::env::var("TG_DOOR").unwrap().parse().unwrap(); assert!(open(pid, crate::now(), std::env::var("TG_FOLDER").ok().as_deref())); }
    #[cfg(target_os = "linux")] #[test] fn the_desktops_lists_are_read() {
        let v = serde_json::json!([{"address": "0x5a", "pid": 10, "title": "old", "focusHistoryID": 3}, {"address": "0x5b", "pid": 10, "title": "new", "focusHistoryID": 0}, {"pid": 4}]); assert_eq!(imp::hypr(&v), [w(10, "new", 0x5b), w(10, "old", 0x5a)]);
        let v = serde_json::json!({"id": 1, "focus": [3, 2], "nodes": [{"id": 2, "pid": 10, "name": "a", "nodes": []}, {"id": 3, "focus": [], "nodes": [{"id": 4, "pid": 11, "name": "b"}]}], "floating_nodes": []}); let mut all = vec![]; imp::sway(&v, &mut all); assert_eq!(all, [w(11, "b", 4), w(10, "a", 2)]);
    }
}
