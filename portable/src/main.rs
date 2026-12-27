//! PanicGuard's portable engine. It speaks the same contract as the Mac app (docs/AGENTS.md):
//! `--json` for one snapshot, `--mcp` for AI agents, `--pause` and `--resume` for people.
use serde_json::{json, Value};
use std::{collections::{HashMap, HashSet}, fs, io::{BufRead, Write}, path::PathBuf, thread, time::{Duration, SystemTime, UNIX_EPOCH}};
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

/// Never paused: the desktop itself, shells and terminals, security tools, calls, and remote access.
const PROTECTED: &[&str] = &[
    "panicguard", "systemd", "init", "dbus-daemon", "dbus-broker", "gnome-shell", "plasmashell", "kwin_wayland", "kwin_x11", "xorg", "xwayland", "sway", "hyprland",
    "gdm", "sddm", "pipewire", "wireplumber", "pulseaudio", "networkmanager", "sshd", "ssh", "tmux", "screen", "bash", "zsh", "fish", "sh", "login", "sudo",
    "gnome-terminal-server", "konsole", "kitty", "alacritty", "wezterm-gui", "ghostty", "xterm", "code-tunnel", "claude", "zoom", "teams", "tailscaled",
    "explorer", "dwm", "csrss", "winlogon", "wininit", "services", "lsass", "smss", "svchost", "sihost", "fontdrvhost", "ctfmon", "taskmgr", "system", "registry",
    "windowsterminal", "openconsole", "conhost", "cmd", "powershell", "pwsh", "msmpeng", "mssense", "securityhealthservice", "ms-teams",
    "startmenuexperiencehost", "searchhost", "shellexperiencehost", "applicationframehost", "runner.worker", "runner.listener", "hosted-compute-agent",
];

struct App { name: String, pids: Vec<Pid>, memory: u64, cpu: f32, mine: bool }
struct Look { sys: System, apps: Vec<App> }

fn title(p: &sysinfo::Process) -> String {
    let n = p.exe().and_then(|e| e.file_stem()).map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| p.name().to_string_lossy().into_owned());
    n.trim_end_matches(".exe").trim_end_matches(" (deleted)").to_string()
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
    let mut by: HashMap<String, App> = HashMap::new();
    for (pid, p) in sys.processes() {
        if pid.as_u32() < 5 || p.memory() == 0 { continue }
        let name = title(p); let mine = me.is_some() && p.user_id() == me.as_ref();
        let a = by.entry(name.clone()).or_insert(App { name, pids: vec![], memory: 0, cpu: 0.0, mine: true });
        a.pids.push(*pid); a.memory += p.memory(); a.cpu += p.cpu_usage(); a.mine &= mine;
    }
    Look { sys, apps: by.into_values().collect() }
}

fn rag(memory: u64, cpu: u64) -> &'static str { if memory >= 50 { "red" } else if memory >= 25 || cpu >= 50 { "amber" } else { "green" } }
fn why_not(a: &App) -> Option<&'static str> {
    if !a.mine { Some("It belongs to the system or another user.") }
    else if PROTECTED.contains(&a.name.to_lowercase().as_str()) || a.pids.iter().any(|p| ancestors().contains(p)) { Some("Pausing it could lock you out or break your computer.") }
    else { None }
}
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

/// How hard it is to find memory: the kernel's own measure on Linux, room left on Windows.
fn pressure(used: u64, swap_used: u64) -> &'static str {
    let stalled = fs::read_to_string("/proc/pressure/memory").ok().and_then(|t| {
        t.lines().find(|l| l.starts_with("full"))?.split_whitespace().find_map(|w| w.strip_prefix("avg10="))?.parse::<f32>().ok() });
    match stalled { Some(f) if f >= 10.0 => return "critical", Some(f) if f >= 2.0 => return "warning", _ => {} }
    if used >= 94 && swap_used >= 90 || used >= 97 { "critical" } else if used >= 85 { "warning" } else { "normal" }
}

fn snapshot(limit: usize) -> Value {
    let l = look(true); let held = held();
    let total = l.sys.total_memory().max(1); let used = 100 - l.sys.available_memory() * 100 / total;
    let swap = if l.sys.total_swap() == 0 { 100 } else { l.sys.used_swap() * 100 / l.sys.total_swap() };
    let p = pressure(used, swap); let cores = l.sys.cpus().len().max(1) as f32;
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
        "memory_percent": used, "memory_pressure": p, "swap_mb": l.sys.used_swap() >> 20, "cpu_percent": l.sys.global_cpu_usage().round() as u64, "gpu_percent": 0, "heat": "unknown",
        "apps": apps.into_iter().take(limit).map(|a| a.2).collect::<Vec<_>>()})
}
fn now() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) }

// ---- pausing

fn state_file() -> PathBuf {
    let base = if cfg!(windows) { std::env::var_os("LOCALAPPDATA").map(PathBuf::from) } else { std::env::var_os("XDG_STATE_HOME").map(PathBuf::from).or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state"))) };
    let d = base.unwrap_or_else(std::env::temp_dir).join("panicguard"); let _ = fs::create_dir_all(&d); d.join("paused.json")
}
/// Paused process number to start time, so a recycled number is never touched.
fn held() -> HashMap<u32, u64> { fs::read(state_file()).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default() }
fn hold(h: &HashMap<u32, u64>) -> bool {
    let f = state_file(); let t = f.with_extension("tmp");
    serde_json::to_vec(h).ok().and_then(|b| fs::write(&t, b).ok()).and_then(|_| fs::rename(&t, &f).ok()).is_some()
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

fn reply(ok: bool, status: &str, message: String) -> Value { json!({"ok": ok, "status": status, "message": message}) }
fn change(on: bool, app: &str) -> Value {
    let l = look(false); let mut h = held();
    let Some(a) = l.apps.iter().find(|a| a.name.eq_ignore_ascii_case(app)) else { return reply(false, "refused", format!("There's no app called {app}. Use the exact name from the status.")) };
    let start = |p: &Pid| l.sys.process(*p).map(|x| x.start_time());
    if on {
        if let Some(w) = why_not(a) { return reply(false, "refused", w.into()) }
        let new: Vec<_> = a.pids.iter().filter(|p| !h.contains_key(&p.as_u32())).collect();
        if new.is_empty() { return reply(false, "refused", format!("{} is already paused.", a.name)) }
        for p in &new { if let Some(t) = start(p) { h.insert(p.as_u32(), t); } }
        if !hold(&h) { return reply(false, "failed", "Couldn't write the recovery record, so nothing was paused.".into()) }     // written first, so a crash can't strand an app
        let done = new.iter().filter(|p| freeze(p.as_u32(), true)).count();
        if done == 0 { for p in new { h.remove(&p.as_u32()); } hold(&h); return reply(false, "failed", "The system didn't allow it.".into()) }
        reply(true, "paused", format!("{} is paused. Nothing in it is lost.", a.name))
    } else {
        let mine: Vec<_> = a.pids.iter().filter(|p| h.get(&p.as_u32()).copied() == start(p)).collect();
        if mine.is_empty() { return reply(false, "refused", format!("{} isn't paused.", a.name)) }
        let all = mine.iter().fold(true, |ok, p| freeze(p.as_u32(), false) && ok);
        for p in mine { h.remove(&p.as_u32()); }
        h.retain(|p, t| l.sys.process(Pid::from_u32(*p)).is_some_and(|x| x.start_time() == *t)); hold(&h);
        if all { reply(true, "resumed", format!("{} is running again.", a.name)) } else { reply(false, "failed", format!("Part of {} didn't resume.", a.name)) }
    }
}

// ---- agents

fn tools() -> Value {
    json!([{"name": "mac_status", "description": "Memory and processor now, with red/amber/green and the busiest apps. Works the same on every system despite the name. Check this before starting heavy work such as builds, renders or local models.",
        "inputSchema": {"type": "object", "properties": {"limit": {"type": "integer", "minimum": 1, "maximum": 50}}, "additionalProperties": false}, "annotations": {"readOnlyHint": true, "destructiveHint": false, "openWorldHint": false}}])
}
fn answer(line: &str) -> Option<Value> {
    let Ok(m) = serde_json::from_str::<Value>(line) else { return Some(json!({"jsonrpc": "2.0", "id": null, "error": {"code": -32700, "message": "Not a JSON-RPC message."}})) };
    let id = m.get("id")?.clone();
    let r = match m["method"].as_str().unwrap_or("") {
        "initialize" => json!({"protocolVersion": m["params"]["protocolVersion"].as_str().unwrap_or("2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "panicguard", "version": env!("CARGO_PKG_VERSION")}}),
        "ping" => json!({}),
        "tools/list" => json!({"tools": tools()}),
        "tools/call" if m["params"]["name"] == "mac_status" => {
            let n = m["params"]["arguments"]["limit"].as_u64().unwrap_or(8).clamp(1, 50) as usize;
            json!({"content": [{"type": "text", "text": snapshot(n).to_string()}], "isError": false})
        }
        "tools/call" => return Some(json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32602, "message": "No such tool here. Pausing needs a person to approve it, which this version can't ask for yet."}})),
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
        let r = change(on, app); println!("{}", if a.iter().any(|x| x == "--json") { r.to_string() } else { r["message"].as_str().unwrap_or("").into() });
        if r["ok"] != true { std::process::exit(1) }
    } else if a.iter().any(|x| x == "--json") { println!("{:#}", snapshot(12)) }
    else if a.iter().any(|x| x == "--help") { println!("PanicGuard\n  (nothing)       what is using this computer\n  --json          the same for programs\n  --pause <app>   freeze an app; nothing is lost\n  --resume <app>  let it carry on\n  --mcp           speak Model Context Protocol, for AI agents") }
    else {
        let s = snapshot(8); println!("{}. Memory {}%, processor {}%.\n", s["summary"].as_str().unwrap_or(""), s["memory_percent"], s["cpu_percent"]);
        for x in s["apps"].as_array().into_iter().flatten() {
            println!("  {:<6} {:<28} {:>7} MB {:>4}% CPU{}", x["rag"].as_str().unwrap_or(""), x["name"].as_str().unwrap_or(""), x["memory_mb"], x["cpu_percent"], if x["paused"] == true { "  paused" } else { "" });
        }
    }
}
