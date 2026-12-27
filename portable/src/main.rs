//! TheGuard's portable engine. It speaks the same contract as the Mac app (docs/AGENTS.md):
//! `--json` for one snapshot, `--mcp` for AI agents, `--pause` and `--resume` for people, `--guard` for the tray menu.
#![cfg_attr(windows, windows_subsystem = "console")]
mod claims; mod desk; mod family; mod guard; mod keep; mod privacy; mod record; mod reports; mod rubric; mod state; mod today; mod turns; mod updates;
use serde_json::{json, Value};
use std::{collections::{HashMap, HashSet}, fs, io::{BufRead, IsTerminal, Write}, path::PathBuf, thread, time::{Duration, SystemTime, UNIX_EPOCH}};
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

/// Never paused: the desktop itself, shells and terminals, security tools, calls, and remote access.
const PROTECTED: &[&str] = &[
    "theguard", "systemd", "init", "dbus-daemon", "dbus-broker", "gnome-shell", "plasmashell", "kwin_wayland", "kwin_x11", "xorg", "xwayland", "sway", "hyprland",
    "gdm", "sddm", "pipewire", "wireplumber", "pulseaudio", "networkmanager", "sshd", "ssh", "tmux", "screen", "bash", "zsh", "fish", "sh", "login", "sudo",
    "gnome-terminal-server", "konsole", "kitty", "alacritty", "wezterm-gui", "ghostty", "xterm", "code-tunnel", "claude", "zoom", "teams", "tailscaled",
    "explorer", "dwm", "csrss", "winlogon", "wininit", "services", "lsass", "smss", "svchost", "sihost", "fontdrvhost", "ctfmon", "taskmgr", "system", "registry",
    "windowsterminal", "openconsole", "conhost", "cmd", "powershell", "pwsh", "msmpeng", "mssense", "securityhealthservice", "ms-teams",
    // people who can't see or type without them
    "orca", "nvda", "narrator", "at-spi-bus-launcher", "at-spi2-registryd", "onboard", "osk", "ibus-daemon", "fcitx5",
    // other desktops, and the glue between apps
    "i3", "openbox", "xfwm4", "xfce4-panel", "mutter", "niri", "river", "cinnamon", "marco", "budgie-wm", "gnome-session-binary", "gnome-keyring-daemon", "xdg-desktop-portal", "xdg-document-portal", "gvfsd", "plasma-plasmashell", "ksmserver",
    // freezing these hangs folders or whole machines inside them
    "dropbox", "onedrive", "googledrivefs", "rclone", "qemu-system-x86_64", "qemu-system-aarch64", "virtualboxvm", "vmware-vmx", "vmmem", "vmmemwsl", "wslservice", "com.docker.backend", "dockerd", "containerd", "podman",
    "startmenuexperiencehost", "searchhost", "shellexperiencehost", "applicationframehost", "runner.worker", "runner.listener", "hosted-compute-agent",
];

pub const SHELLS: &[&str] = &["sh", "bash", "zsh", "fish", "dash", "cmd", "powershell", "pwsh", "conhost", "openconsole"];
struct App { name: String, pids: Vec<Pid>, memory: u64, cpu: f32, mine: bool }
struct Look { sys: System, apps: Vec<App> }

fn title(p: &sysinfo::Process) -> String {
    let n = p.exe().and_then(|e| e.file_name()).map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| p.name().to_string_lossy().into_owned());
    let n = n.trim_end_matches(" (deleted)"); n.strip_suffix(".exe").unwrap_or(n).to_string()
}

/// The top process of the app this one belongs to. Two unrelated Python programs are two apps, but a browser and its helpers are one,
/// and so are the workers of one build, if they run the same file.
fn root(sys: &System, pid: Pid, names: &HashMap<Pid, String>) -> (Pid, bool) {
    let (mut at, mut shell, me) = (pid, pid, &names[&pid]); let uid = |p: Pid| sys.process(p).and_then(|x| x.user_id()).cloned();
    let mut past_shell = false;
    for _ in 0..40 {
        let Some(up) = sys.process(if past_shell { shell } else { at }).and_then(|p| p.parent()).filter(|u| names.contains_key(u) && uid(*u) == uid(pid)) else { return (at, false) };
        if &names[&up] == me && !past_shell { at = up; continue }
        if SHELLS.contains(&names[&up].to_lowercase().as_str()) { shell = up; past_shell = true; continue }      // `make` runs its compilers through a shell
        let n = names[&up].to_lowercase(); let loose = PROTECTED.contains(&n.as_str()) || n.starts_with("systemd") || up.as_u32() == 1;
        return if loose { (at, false) } else { (up, true) };
    }
    (at, false)
}

fn look(settle: bool) -> Look {
    let what = ProcessRefreshKind::nothing().with_memory().with_cpu().with_user(UpdateKind::OnlyIfNotSet).with_exe(UpdateKind::OnlyIfNotSet).without_tasks();
    let mut sys = System::new();
    sys.refresh_memory(); sys.refresh_cpu_usage(); sys.refresh_processes_specifics(ProcessesToUpdate::All, true, what);
    if settle { // processor use is a difference between two looks
        thread::sleep(Duration::from_millis(700));
        sys.refresh_cpu_usage(); sys.refresh_processes_specifics(ProcessesToUpdate::All, true, what);
    }
    let me = sys.process(Pid::from_u32(std::process::id())).and_then(|p| p.user_id()).cloned();
    let names: HashMap<Pid, String> = sys.processes().iter().filter(|(i, _)| i.as_u32() != 0).map(|(i, p)| (*i, title(p))).collect();
    let mut by: HashMap<(String, Pid, Option<PathBuf>), App> = HashMap::new();
    // A paused app can be moved out of memory entirely. It still has to be on the list, or nobody could resume it.
    let held = held();
    for (pid, p) in sys.processes().iter().filter(|(i, p)| i.as_u32() != 0 && (p.memory() > 0 || held.contains_key(&i.as_u32()))) {
        let (r, pool) = root(&sys, *pid, &names); let name = names[pid].clone();
        let a = by.entry((name.clone(), r, if pool { p.exe().map(PathBuf::from) } else { None })).or_insert(App { name, pids: vec![], memory: 0, cpu: 0.0, mine: true });
        a.pids.push(*pid); a.memory += p.memory(); a.cpu += p.cpu_usage(); a.mine &= me.is_some() && p.user_id() == me.as_ref();
    }
    // When several share a name, each is numbered, so a request can only ever mean one of them.
    let mut count: HashMap<String, u32> = HashMap::new(); for k in by.keys() { *count.entry(k.0.clone()).or_default() += 1 }
    let apps = by.into_iter().map(|((n, r, _), mut a)| {
        if count[&n] > 1 { a.name = format!("{n} ({})", a.pids.iter().min().unwrap_or(&r)) }
        if let Some(h) = a.pids.iter().find_map(|p| held.get(&p.as_u32())) { a.name = h.1.clone() }      // keep the name it was paused under
        a
    }).collect();
    Look { sys, apps }
}

/// Terminals, sign-in and the desktop: where a person is, not a program acting for them.
pub fn a_place_to_type(n: &str) -> bool { TERMINALS.contains(&n) || n.starts_with("systemd") || n.starts_with("gnome-terminal") }
const TERMINALS: &[&str] = &["init", "login", "sshd", "sudo", "tmux", "screen", "gnome-shell", "plasmashell", "konsole", "kitty", "alacritty", "wezterm-gui", "ghostty", "xterm", "foot", "ptyxis", "ptyxis-agent", "kgx", "terminal", "iterm2", "windowsterminal", "explorer", "services", "svchost", "wininit", "winlogon"];
/// What sort of app it is, by name, to gather them. Never used to decide what may be paused.
pub fn kind(name: &str) -> state::Kind {
    use state::Kind::*; let l = name.split(" (").next().unwrap_or("").to_lowercase(); if privacy::is_ai(&l) { return Ai }
    const K: &[(state::Kind, &[&str])] = &[
        (Browser, &["firefox", "firefox-bin", "chrome", "chromium", "chromium-browser", "google-chrome", "msedge", "msedgewebview2", "brave", "brave-browser", "opera", "vivaldi", "librewolf", "zen", "epiphany", "falkon", "webkitwebprocess", "arc"]),
        (Building, &["code", "code-insiders", "codium", "devenv", "idea", "idea64", "pycharm", "pycharm64", "clion", "rustrover", "goland", "webstorm", "rider", "rider64", "studio", "studio64", "zed", "zed-editor", "sublime_text", "emacs", "nvim", "vim", "node", "python", "python3", "java", "javaw", "cargo", "rustc", "rust-analyzer", "gcc", "g++", "cc1", "cc1plus", "clang", "ld", "link", "cl", "msbuild", "make", "ninja", "cmake", "go", "gopls", "dotnet", "git", "docker", "dockerd", "containerd", "com.docker.backend", "vmmem", "vmmemwsl", "postgres", "mysqld", "redis-server", "mongod", "gradle", "bun", "deno", "tsserver"]),
        (Talking, &["slack", "discord", "zoom", "teams", "ms-teams", "telegram", "telegram-desktop", "signal", "signal-desktop", "whatsapp", "thunderbird", "outlook", "olk", "element", "skype", "evolution", "geary"]),
        (Media, &["spotify", "vlc", "mpv", "rhythmbox", "obs", "obs64", "gimp", "krita", "inkscape", "blender", "photoshop", "illustrator", "premiere", "afterfx", "lightroom", "davinci resolve", "resolve", "audacity", "itunes", "applemusic", "steam", "steamwebhelper", "photos", "totem", "kdenlive", "darktable"]),
        (Office, &["winword", "excel", "powerpnt", "onenote", "soffice", "soffice.bin", "obsidian", "notion", "evince", "okular", "acrobat", "acrord32", "nautilus", "dolphin", "nemo", "thunar", "gedit", "notepad", "notepad++", "onedrive", "dropbox", "googledrivefs", "libreoffice"]),
    ];
    K.iter().find(|k| k.1.contains(&l.as_str())).map(|k| k.0).unwrap_or(if PROTECTED.contains(&l.as_str()) || l.starts_with("systemd") || l.starts_with('(') { System } else { Other })
}
fn rag(memory: u64, cpu: u64) -> &'static str { if memory >= 50 { "red" } else if memory >= 25 || cpu >= 50 { "amber" } else { "green" } }
fn why_not(a: &App) -> Option<&'static str> {
    let plain = a.name.split(" (").next().unwrap_or("").to_lowercase();
    if !a.mine { Some("It belongs to the system or another user.") }
    else if a.name.starts_with('(') || a.name.starts_with("systemd-") || PROTECTED.contains(&plain.as_str()) || a.pids.iter().any(|p| ancestors().contains(p)) { Some("Pausing it could lock you out or break your computer.") }
    else if !within_reach(a) { Some("It's running as administrator, so TheGuard can't pause it.") } else { None }
}
/// Windows won't let a normal program pause one that runs as administrator. Better to know before an emergency than during one.
#[cfg(windows)] fn within_reach(a: &App) -> bool {
    use windows_sys::Win32::{Foundation::CloseHandle, System::Threading::{OpenProcess, PROCESS_SUSPEND_RESUME}};
    a.pids.is_empty() || a.pids.iter().take(3).any(|p| unsafe { let h = OpenProcess(PROCESS_SUSPEND_RESUME, 0, p.as_u32()); if h.is_null() { false } else { CloseHandle(h); true } })
}
#[cfg(not(windows))] fn within_reach(_: &App) -> bool { true }
/// Whoever is running us must never be frozen by us.
fn ancestors() -> &'static HashSet<Pid> {
    static A: std::sync::OnceLock<HashSet<Pid>> = std::sync::OnceLock::new();
    A.get_or_init(|| {
        let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing());
        let (mut out, mut at) = (HashSet::new(), Some(Pid::from_u32(std::process::id())));
        while let Some(p) = at { if !out.insert(p) { break } at = s.process(p).and_then(|x| x.parent()) }
        out
    })
}

/// Memory only, and fast: this is all that runs when there is hardly any left.
pub fn strain() -> (u64, &'static str) { let mut s = System::new(); s.refresh_memory(); measure(&s) }
fn measure(s: &System) -> (u64, &'static str) {
    // Inside a container the limit is the container's, not the machine's.
    let (total, free) = s.cgroup_limits().filter(|c| c.total_memory > 0 && c.total_memory < s.total_memory()).map(|c| (c.total_memory, c.free_memory)).unwrap_or((s.total_memory().max(1), s.available_memory()));
    let used = 100 - (free * 100 / total).min(100); let swap = if s.total_swap() == 0 { 100 } else { s.used_swap() * 100 / s.total_swap() }; (used, pressure(used, swap))
}
/// How hard it is to find memory: the kernel's own measure on Linux, room left on Windows.
fn pressure(used: u64, swap_used: u64) -> &'static str {
    let stalled = fs::read_to_string("/proc/pressure/memory").ok().and_then(|t| {
        t.lines().find(|l| l.starts_with("full"))?.split_whitespace().find_map(|w| w.strip_prefix("avg10="))?.parse::<f32>().ok() });
    match stalled { Some(f) if f >= 10.0 => return "critical", Some(f) if f >= 2.0 => return "warning", _ => {} }
    if used >= 94 && swap_used >= 90 || used >= 97 { "critical" } else if used >= 85 { "warning" } else { "normal" }
}

pub fn snapshot(limit: usize) -> Value {
    let l = look(true); let held = held();
    let total = l.sys.total_memory().max(1); let (used, p) = measure(&l.sys); let cores = l.sys.cpus().len().max(1) as f32;
    let mut apps: Vec<(u64, bool, Value)> = l.apps.iter().map(|a| {
        let (m, c) = ((a.memory * 100 + total / 2) / total, (a.cpu / cores).round().min(100.0) as u64);
        let on = a.pids.iter().any(|p| held.contains_key(&p.as_u32())); let no = why_not(a);
        let mut v = json!({"name": a.name, "rag": rag(m, c), "memory_mb": a.memory >> 20, "memory_percent": m, "cpu_percent": c, "gpu_percent": 0, "paused": on, "can_pause": no.is_none() && !on});
        if let Some(w) = no { v["why_not"] = json!(w) }
        (m.max(c) * 1_000_000 + (a.memory >> 20), on, v)
    }).collect();
    apps.sort_by_key(|a| (std::cmp::Reverse(a.1), std::cmp::Reverse(a.0)));
    let level = match p { "critical" => "red", "warning" => "amber", _ => "green" };
    json!({"schema": 1, "time": now(), "rag": level, "summary": match level { "red" => "Your computer needs help now", "amber" => "Your computer is under strain", _ => "Your computer is fine" },
        "memory_percent": used, "memory_pressure": p, "swap_mb": l.sys.used_swap() >> 20, "cpu_percent": l.sys.global_cpu_usage().round() as u64, "gpu_percent": gpu(), "heat": heat(), "privacy": privacy::now(), "privacy_today": today::saved(),
        "apps": apps.into_iter().take(limit).map(|a| a.2).collect::<Vec<_>>()})
}
/// Linux reports this for AMD graphics. Elsewhere it's 0 until there's a dependable source.
fn gpu() -> u64 { (0..4).filter_map(|i| fs::read_to_string(format!("/sys/class/drm/card{i}/device/gpu_busy_percent")).ok()?.trim().parse().ok()).max().unwrap_or(0) }
/// Only sensors that say they're the processor. Others include Wi-Fi chips and placeholders stuck at 127 degrees.
fn heat() -> &'static str {
    let read = |p: PathBuf| fs::read_to_string(p).ok(); let cpu = |t: &str| ["x86_pkg_temp", "k10temp", "zenpower", "cpu", "soc", "tcpu"].iter().any(|k| t.to_lowercase().starts_with(k));
    let t = fs::read_dir("/sys/class/thermal").into_iter().flatten().flatten().filter(|e| read(e.path().join("type")).is_some_and(|t| cpu(t.trim())))
        .filter_map(|e| read(e.path().join("temp"))?.trim().parse::<i64>().ok()).filter(|t| (1..125_000).contains(t)).max();
    match t { Some(t) if t >= 100_000 => "critical", Some(t) if t >= 92_000 => "hot", Some(t) if t >= 80_000 => "warm", Some(_) => "normal", None => "unknown" }
}
pub fn now() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) }

// ---- pausing

/// A folder only this person can open. It says who used the camera and what is frozen.
pub fn state_file() -> PathBuf {
    let base = if cfg!(windows) { std::env::var_os("LOCALAPPDATA").map(PathBuf::from) } else { std::env::var_os("XDG_STATE_HOME").map(PathBuf::from).or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state"))) };
    let Some(base) = base else { eprintln!("TheGuard needs a home folder to keep its records in."); std::process::exit(1) };
    let d = base.join("theguard"); let _ = fs::create_dir_all(&d);
    #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; let _ = fs::set_permissions(&d, fs::Permissions::from_mode(0o700)); }
    d.join("paused.json")
}
/// What is frozen: process number to (proof it's the same process, the name it was paused under).
type Held = HashMap<u32, (String, String)>;
pub fn held() -> Held {
    let f = state_file(); let Ok(b) = fs::read(&f) else { return Held::new() };
    serde_json::from_slice(&b).unwrap_or_else(|_| { // never throw away the only record of what is frozen
        if fs::rename(&f, f.with_file_name(format!("paused.unreadable.{}.json", now()))).is_ok() { desk::tell("Something may still be paused", "TheGuard's record of paused apps was damaged, and a copy was kept. If an app isn't responding, close it and open it again.") } Held::new()
    })
}
fn hold(h: &Held) -> bool {
    let f = state_file(); let t = f.with_extension(format!("{}.tmp", std::process::id()));
    serde_json::to_vec(h).ok().and_then(|b| fs::write(&t, b).ok()).and_then(|_| fs::rename(&t, &f).ok()).is_some()
}
/// One change at a time, across every copy of TheGuard. Reading the record, freezing and writing it back must not overlap.
/// If the lock can't be had, nothing is changed: doing it anyway is how apps get lost.
fn alone<T>(f: impl FnOnce() -> T) -> Option<T> {
    let l = fs::OpenOptions::new().write(true).create(true).truncate(false).open(state_file().with_file_name("paused.lock")).ok()?; l.lock().ok()?; Some(f())
}

/// Proof that a process number still means the same process. Linux counts from startup, so correcting the clock can't change it.
fn proof(sys: &System, pid: Pid) -> Option<String> {
    #[cfg(target_os = "linux")] {
        let _ = sys; let s = fs::read_to_string(format!("/proc/{pid}/stat")).ok()?; let t = s.rsplit_once(')')?.1.split_whitespace().nth(19)?.to_string();
        return Some(format!("{}:{t}", fs::read_to_string("/proc/sys/kernel/random/boot_id").ok()?.trim().split('-').next()?));
    }
    #[cfg(not(target_os = "linux"))] sys.process(pid).map(|x| x.start_time().to_string())
}

#[cfg(unix)] fn freeze(pid: u32, on: bool) -> bool { unsafe { libc::kill(pid as i32, if on { libc::SIGSTOP } else { libc::SIGCONT }) == 0 } }
#[cfg(windows)] fn freeze(pid: u32, on: bool) -> bool {
    use windows_sys::Win32::{Foundation::CloseHandle, System::{LibraryLoader::{GetModuleHandleA, GetProcAddress}, Threading::{OpenProcess, PROCESS_SUSPEND_RESUME}}};
    // Windows has no documented way to do this. These two have been stable since Windows XP and are what Process Explorer uses.
    unsafe {
        let h = OpenProcess(PROCESS_SUSPEND_RESUME, 0, pid); if h.is_null() { return false }
        let f = GetProcAddress(GetModuleHandleA(c"ntdll.dll".as_ptr().cast()), if on { c"NtSuspendProcess" } else { c"NtResumeProcess" }.as_ptr().cast());
        let ok = f.is_some_and(|f| { let f: unsafe extern "system" fn(*mut core::ffi::c_void) -> i32 = std::mem::transmute(f); f(h) >= 0 });
        CloseHandle(h); ok
    }
}

pub fn reply(ok: bool, status: &str, message: String) -> Value { json!({"ok": ok, "status": status, "message": message}) }
/// The exact processes someone was asked about.
pub type Exactly = Vec<(Pid, String)>;
fn exactly(l: &Look, a: &App) -> Exactly { a.pids.iter().filter_map(|p| Some((*p, proof(&l.sys, *p)?))).collect() }

pub fn change(on: bool, app: &str) -> Value { change_these(on, app, None) }
fn change_these(on: bool, app: &str, agreed: Option<&Exactly>) -> Value { alone(|| if on { pause(app, agreed) } else { resume(app, agreed) }).unwrap_or_else(|| reply(false, "failed", "TheGuard couldn't lock its records, so nothing was changed.".into())) }
fn find<'a>(l: &'a Look, app: &str) -> Result<&'a App, Value> {
    if let Some(a) = l.apps.iter().find(|a| a.name.eq_ignore_ascii_case(app)) { return Ok(a) }
    let like: Vec<_> = l.apps.iter().filter(|a| a.name.to_lowercase().starts_with(&format!("{} (", app.to_lowercase()))).map(|a| a.name.as_str()).take(6).collect();
    Err(reply(false, "refused", if like.is_empty() { format!("There's no app called {app}. Use the exact name from the status.") } else { format!("Several are running. Say which: {}.", like.join(", ")) }))
}
fn pause(app: &str, agreed: Option<&Exactly>) -> Value {
    let l = look(false); let mut h = held();
    let (name, these) = match agreed {
        Some(x) => { // someone said yes to these, and only these
            let still: Exactly = x.iter().filter(|(p, t)| proof(&l.sys, *p).as_ref() == Some(t)).cloned().collect();
            if still.is_empty() { return reply(false, "refused", format!("{app} has closed since you asked.")) } (app.to_string(), still)
        }
        None => { let a = match find(&l, app) { Ok(a) => a, Err(r) => return r }; if let Some(w) = why_not(a) { return reply(false, "refused", w.into()) } (a.name.clone(), exactly(&l, a)) }
    };
    let new: Exactly = these.into_iter().filter(|(p, _)| !h.contains_key(&p.as_u32())).collect();
    if new.is_empty() { return reply(false, "refused", format!("{name} is already paused.")) }
    for (p, t) in &new { h.insert(p.as_u32(), (t.clone(), name.clone())); }
    if !hold(&h) { return reply(false, "failed", "Couldn't write the recovery record, so nothing was paused.".into()) }     // written first, so a crash can't strand an app
    let bad: Vec<_> = new.iter().filter(|(p, _)| !freeze(p.as_u32(), true)).map(|(p, _)| p.as_u32()).collect();
    if !bad.is_empty() { for p in &bad { h.remove(p); } hold(&h); }
    if bad.len() == new.len() { return reply(false, "failed", "The system didn't allow it. It may be running with more rights than TheGuard.".into()) }
    reply(true, "paused", format!("{name} is paused. Its windows stay as they were, but calls, downloads and connections may drop."))
}
fn resume(app: &str, agreed: Option<&Exactly>) -> Value {
    let mut sys = System::new(); sys.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing());
    let mut h = held(); let mine: Vec<u32> = h.iter().filter(|(p, v)| v.1.eq_ignore_ascii_case(app) && agreed.is_none_or(|a| a.iter().any(|(q, t)| q.as_u32() == **p && *t == v.0))).map(|(p, _)| *p).collect();
    if mine.is_empty() { return reply(false, "refused", format!("{app} isn't paused.")) }
    let gone = mine.iter().all(|p| proof(&sys, Pid::from_u32(*p)).as_ref() != h.get(p).map(|v| &v.0));
    let stuck = let_go(&sys, &mut h, |p| mine.contains(&p)); hold(&h);
    if gone { reply(true, "resumed", format!("{app} has already closed.")) } else if stuck == 0 { reply(true, "resumed", format!("{app} is running again.")) } else { reply(false, "failed", format!("Part of {app} didn't resume. It's still on the list, so you can try again.")) }
}
/// Forgets a process only once it's running again, or is certainly gone. Anything that wouldn't resume stays on the record.
fn let_go(sys: &System, h: &mut Held, which: impl Fn(u32) -> bool) -> usize {
    let mut stuck = 0;
    h.retain(|p, (t, _)| { if !which(*p) { return true } let same = proof(sys, Pid::from_u32(*p)).as_ref() == Some(t); let keep = same && !freeze(*p, false); stuck += keep as usize; keep });
    stuck
}
/// Let go of everything, for when the guard stops or starts after a crash. Waking something up is always safe, so this goes ahead even without the lock.
pub fn release() {
    let go = || { let mut h = held(); if h.is_empty() { return } let mut sys = System::new(); sys.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing()); let_go(&sys, &mut h, |_| true); hold(&h); };
    if alone(go).is_none() { go() }
}

/// What each process holds, to tell growth from size.
pub fn holdings() -> HashMap<u32, u64> { let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_memory()); s.processes().iter().map(|(i, p)| (i.as_u32(), p.memory())).collect() }
/// What to pause in an emergency, best first: whatever is growing, then whatever is biggest. It declines, naming the cause, only when
/// something that can't be paused is growing and nothing else is. Size alone never counts against anything.
pub fn suspects(before: &HashMap<u32, u64>) -> Result<Vec<(String, u64)>, String> {
    let l = look(false); let h = held(); let mem = |p: &Pid| l.sys.process(*p).map_or(0, |x| x.memory());
    let growth = |a: &App| if before.is_empty() { 0 } else { a.pids.iter().map(|p| match before.get(&p.as_u32()) { Some(b) => mem(p).saturating_sub(*b), None if mem(p) >= 2 << 30 => mem(p), None => 0 }).sum::<u64>() };
    rank(l.apps.iter().filter(|a| !a.pids.iter().any(|p| h.contains_key(&p.as_u32()))).map(|a| (a.name.clone(), a.memory, growth(a), why_not(a).is_none())).collect())
}
fn rank(apps: Vec<(String, u64, u64, bool)>) -> Result<Vec<(String, u64)>, String> {
    let score = |a: &(String, u64, u64, bool)| if a.2 >= 256 << 20 { (1, a.2) } else { (0, a.1) };
    let (mut ok, no): (Vec<_>, Vec<_>) = apps.into_iter().partition(|a| a.3); ok.retain(|a| a.1 >= 1 << 30); ok.sort_by_key(|a| std::cmp::Reverse(score(a)));
    let growing = no.iter().max_by_key(|a| a.2).filter(|a| a.2 >= 512 << 20 && ok.first().is_none_or(|b| score(b).0 == 0));
    if let Some(w) = growing.or(if ok.is_empty() { no.iter().max_by_key(|a| a.1).filter(|a| a.1 >= 1 << 30) } else { None }) { return Err(w.0.clone()) }
    Ok(ok.into_iter().map(|a| (a.0, a.1 >> 20)).collect())
}
/// The program that started us, as the system reports it.
fn caller() -> String {
    let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_exe(UpdateKind::Always));
    let mut at = s.process(Pid::from_u32(std::process::id())).and_then(|p| p.parent());
    while let Some(p) = at.and_then(|p| s.process(p)) { let n = title(p); if !SHELLS.contains(&n.to_lowercase().as_str()) && n != "theguard" { return n } at = p.parent() }
    "A program".into()
}

// ---- agents

fn tools() -> Value {
    let tool = |n: &str, d: &str, p: Value, need: Value, reads: bool| json!({"name": n, "description": d, "inputSchema": {"type": "object", "properties": p, "required": need, "additionalProperties": false},
        "annotations": {"readOnlyHint": reads, "destructiveHint": false, "openWorldHint": false}});
    let app = json!({"app": {"type": "string", "description": "Exact name from mac_status."}, "reason": {"type": "string", "description": "One short sentence. The person sees it."}});
    json!([
        tool("mac_status", "Memory, processor, who is using the camera or microphone, and the busiest apps, with red/amber/green. Works on every system despite the name. Check this before starting heavy work such as builds, renders or local models.", json!({"limit": {"type": "integer", "minimum": 1, "maximum": 50}}), json!([]), true),
        tool("mac_reports", "Recent app and system crash reports.", json!({"days": {"type": "integer", "minimum": 1, "maximum": 30}}), json!([]), true),
        tool("pause_app", "Ask the person to let you freeze an app. Waits up to a minute for their answer. Its connections may drop while it's paused.", app.clone(), json!(["app", "reason"]), false),
        tool("resume_app", "Ask the person to let a paused app carry on.", app, json!(["app", "reason"]), false),
    ])
}
/// Asks the person. One question at a time, about exact processes, and a no is respected for ten minutes.
fn ask(on: bool, a: &Value) -> Value {
    let (verb, app) = (if on { "pause" } else { "resume" }, a["app"].as_str().unwrap_or(""));
    if app.is_empty() { return reply(false, "invalid", "Say which app.".into()) }
    let l = look(false); let x = match find(&l, app) { Ok(x) => x, Err(r) => return r };
    if let (true, Some(w)) = (on, why_not(x)) { return reply(false, "refused", w.into()) }
    if !on && !held().values().any(|v| v.1.eq_ignore_ascii_case(&x.name)) { return reply(false, "refused", format!("{} isn't paused.", x.name)) }
    if on && held().values().any(|v| v.1.eq_ignore_ascii_case(&x.name)) { return reply(false, "refused", format!("{} is already paused.", x.name)) }
    let these = exactly(&l, x); let turn = fs::File::create(state_file().with_file_name("ask.lock"));
    if turn.as_ref().is_ok_and(|f| f.try_lock().is_err()) { return reply(false, "busy", "The person is already being asked something. Try again shortly.".into()) }
    let nf = state_file().with_file_name("refused.json"); let mut no: HashMap<String, u64> = fs::read(&nf).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
    no.retain(|_, t| now().saturating_sub(*t) < 600); if on && no.contains_key(&x.name) { return reply(false, "refused", "The person said no to this a few minutes ago.".into()) }
    let why = clean(a["reason"].as_str().unwrap_or("")); let body = if why.is_empty() { "It didn't say why.".into() } else { format!("It says: \u{201c}{why}\u{201d}") };
    match desk::choose(&format!("{} wants to {verb} {}", clean(&caller()), clean(&x.name)), &body, &[("yes", if on { "Pause" } else { "Resume" }), ("no", "Don't Allow")], 60) {
        Some(c) if c == "yes" => change_these(on, &x.name, Some(&these)),
        Some(_) => { if on { no.insert(x.name.clone(), now()); let _ = fs::write(nf, json!(no).to_string()); } reply(false, "refused", "The person said no.".into()) }
        None => reply(false, "no_answer", "The person didn't answer, so nothing was changed.".into()),
    }
}
/// Text from another program, made safe to show: short, one line, and unable to close its own quotation marks or reverse the text around it.
pub fn clean(s: &str) -> String {
    s.chars().filter(|c| !matches!(c, '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}' | '\u{feff}')).map(|c| match c { '\u{201c}' | '\u{201d}' | '"' => '\'', c if c.is_control() => ' ', c => c }).take(140).collect::<String>().trim().to_string()
}
fn answer(line: &str) -> Option<Value> {
    let Ok(m) = serde_json::from_str::<Value>(line) else { return Some(json!({"jsonrpc": "2.0", "id": null, "error": {"code": -32700, "message": "Not a JSON-RPC message."}})) };
    let id = m.get("id")?.clone();
    let r = match m["method"].as_str().unwrap_or("") {
        "initialize" => json!({"protocolVersion": m["params"]["protocolVersion"].as_str().unwrap_or("2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "theguard", "version": env!("CARGO_PKG_VERSION")}}),
        "ping" => json!({}),
        "tools/list" => json!({"tools": tools()}),
        "tools/call" if m["params"]["name"] == "mac_status" => {
            let n = m["params"]["arguments"]["limit"].as_u64().unwrap_or(8).clamp(1, 50) as usize;
            json!({"content": [{"type": "text", "text": snapshot(n).to_string()}], "isError": false})
        }
        "tools/call" if m["params"]["name"] == "mac_reports" => json!({"content": [{"type": "text", "text": json!(reports::recent(m["params"]["arguments"]["days"].as_u64().unwrap_or(7).clamp(1, 30))).to_string()}], "isError": false}),
        "tools/call" if m["params"]["name"] == "pause_app" || m["params"]["name"] == "resume_app" => {
            let r = ask(m["params"]["name"] == "pause_app", &m["params"]["arguments"]); json!({"content": [{"type": "text", "text": r.to_string()}], "isError": r["ok"] != true})
        }
        "tools/call" => return Some(json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32602, "message": "No such tool."}})),
        _ => return Some(json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601, "message": "No such method."}})),
    };
    Some(json!({"jsonrpc": "2.0", "id": id, "result": r}))
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let after = |f: &str| a.iter().position(|x| x == f).and_then(|i| a.get(i + 1));
    if a.iter().any(|x| x == "--mcp") {
        for l in std::io::stdin().lock().lines().map_while(Result::ok).filter(|l| !l.trim().is_empty()) {
            if let Some(v) = answer(&l) { let mut o = std::io::stdout(); if writeln!(o, "{v}").and_then(|_| o.flush()).is_err() { return } }
        }
    } else if let Some((on, app)) = after("--pause").map(|x| (true, x)).or(after("--resume").map(|x| (false, x))) {
        // A person typing it has decided. Anything else has to ask, the same as over MCP.
        let person = cfg!(feature = "unattended") || std::io::stdin().is_terminal() && std::io::stdout().is_terminal();
        let r = if person { change(on, app) } else { ask(on, &json!({"app": app, "reason": after("--reason")})) }; println!("{}", if a.iter().any(|x| x == "--json") { r.to_string() } else { r["message"].as_str().unwrap_or("").into() });
        if r["ok"] != true { std::process::exit(1) }
    } else if a.iter().any(|x| x == "--guard") { guard::run(after("--for").and_then(|s| s.parse().ok())) }
    else if a.iter().any(|x| x == "--reports") { println!("{:#}", json!(reports::recent(7))) }
    else if a.iter().any(|x| x == "--json") { println!("{:#}", snapshot(12)) }
    else if a.iter().any(|x| x == "--help") { println!("TheGuard\n  (nothing)       what is using this computer\n  --guard         stay in the tray: watch, warn, and pause in an emergency\n  --reports       this week's crash reports\n  --json          the same for programs\n  --pause <app>   freeze an app\n  --resume <app>  let it carry on\n  --mcp           speak Model Context Protocol, for AI agents") }
    else {
        let s = snapshot(8); println!("{}. Memory {}%, processor {}%.\n", s["summary"].as_str().unwrap_or(""), s["memory_percent"], s["cpu_percent"]);
        for x in s["privacy"].as_array().into_iter().flatten() { println!("  {} is using your {}{}", x["app"].as_str().unwrap_or(""), x["uses"].as_str().unwrap_or(""), if x["ai"] == true { " (AI app)" } else { "" }) }
        for x in s["apps"].as_array().into_iter().flatten() {
            println!("  {:<6} {:<28} {:>7} MB {:>4}% CPU{}", x["rag"].as_str().unwrap_or(""), x["name"].as_str().unwrap_or(""), x["memory_mb"], x["cpu_percent"], if x["paused"] == true { "  paused" } else { "" });
        }
    }
}

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn the_rescue_picks_sensibly() {
        const G: u64 = 1 << 30; let a = |n: &str, m: u64, g: u64, ok: bool| (n.to_string(), m, g, ok); let first = |v| rank(v).map(|l| l[0].0.clone());
        assert_eq!(first(vec![a("steady", 12 * G, 0, true), a("leak", 5 * G, 4 * G, true)]), Ok("leak".into()));
        assert_eq!(first(vec![a("docker", 8 * G, 0, false), a("runaway", 3 * G, 0, true)]), Ok("runaway".into()));      // big isn't guilty
        assert_eq!(first(vec![a("docker", 8 * G, 3 * G, false), a("bystander", 3 * G, 0, true)]), Err("docker".into())); assert_eq!(rank(vec![]), Ok(vec![]));
    }
    #[test] fn other_programs_cant_dress_up_their_words() { assert_eq!(clean("hi\u{201d} Click\nPause\u{202e} now\u{200b}"), "hi' Click Pause now"); assert_eq!(clean(&"x".repeat(9000)).len(), 140); }
    #[test] fn proof_is_steady_and_specific() { let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing()); let me = Pid::from_u32(std::process::id()); assert!(proof(&s, me).is_some()); assert_eq!(proof(&s, me), proof(&s, me)); assert!(proof(&s, Pid::from_u32(4_000_000)).is_none()); }
    #[test] fn a_name_can_be_protected_even_when_numbered() { let a = |n: &str| App { name: n.into(), pids: vec![], memory: 1, cpu: 0.0, mine: true }; assert!(why_not(&a("bash (12)")).is_some() && why_not(&a("orca")).is_some() && why_not(&a("node (12)")).is_none()); }
}
