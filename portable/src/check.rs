//! This computer: what it is made of, and what about it can slow an agent down or stop it.
//! It is read while a window of TheGuard is open, unless the person turned that off, and when they ask. It is shown to them and forgotten.
//! Nothing that tells one computer from another is read: no serial numbers, accounts or addresses. No agent tool offers it.
//! The Mac's words are in `Sources/TheGuardCore/Watching/Conditions.swift`.
use serde::{Deserialize, Serialize};
use std::{path::Path, sync::{atomic::{AtomicBool, Ordering::SeqCst}, Mutex}, time::{Duration, Instant, SystemTime}};

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Power { Unknown, NoBattery, Plugged, Battery { saving: Option<bool> } }
/// `None` is always "couldn't be told", never "no".
#[derive(Clone, Debug, PartialEq)] pub struct Found { pub power: Power, pub saver: Option<bool>, pub total_mb: u64, pub limit_mb: Option<u64>, pub virtual_machine: Option<bool>, pub processors: Option<(usize, usize)>, pub disk_mb: Option<(u64, u64)>, pub proxy: Option<bool>,
    /// Agents running through Intel translation. `None` where there is no such thing, because the processor is an Intel or AMD one.
    pub translated: Option<Vec<String>>, /** Seconds this clock is ahead. */ pub clock: Option<i64>, /** AI providers that the hosts file sends elsewhere. */ pub moved: Option<Vec<&'static str>>, /** Seconds since it started. */ pub up: Option<u64>, /** What it is made of, in the order to show it. Only what could be told. */ pub parts: Vec<Row> }
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)] pub struct Row { pub group: String, pub name: String, pub is: String, pub why: String, pub matters: bool }
pub const CHECKS: &str = "Checks";
/// What was found, and when. `rows` is empty until the first look.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)] pub struct Seen { pub at: u64, pub rows: Vec<Row> }
fn part(group: &str, name: &str, is: impl Into<String>, why: &str) -> Row { Row { group: group.into(), name: name.into(), is: is.into(), why: why.into(), matters: false } }
fn ago(s: u64) -> String { let n = |n: u64, w: &str| format!("{n} {w}{} ago", if n == 1 { "" } else { "s" }); if s < 3600 { n((s / 60).max(1), "minute") } else if s < 2 * 86_400 { n(s / 3600, "hour") } else { n(s / 86_400, "day") } }

fn size(mb: u64) -> String { if mb < 1024 { format!("{mb} MB") } else { format!("{:.0} GB", mb as f64 / 1024.0) } }
impl Found {
    pub fn rows(&self) -> Vec<Row> {
        let row = |name: &str, is: &str, why: &str, matters| Row { matters, ..part(CHECKS, name, is, why) }; let unknown = |name| row(name, "Unknown", "This system doesn\u{2019}t say.", false); let mut v = vec![];
        let slow = "Many computers run builds and local models slower to save power."; let saves = "Builds and local models run slower until it\u{2019}s off.";
        v.push(match self.power { Power::Battery { saving: Some(true) } => row("Power", "On battery, saving power", saves, true), Power::Battery { .. } => row("Power", "On battery", slow, true), _ if self.saver == Some(true) => row("Power", "Saving power", saves, true), Power::Unknown => unknown("Power"), Power::NoBattery => row("Power", "No battery found", "", false), Power::Plugged => row("Power", "Plugged in", "", false) });
        if let Some(l) = self.limit_mb.filter(|l| *l < self.total_mb) { v.push(row("Memory limit", &format!("{} of {}", size(l), size(self.total_mb)), "A container or service sets this limit. Programs in it can be stopped there while the computer still has room.", true)) }
        v.push(match self.processors { None => unknown("Processors"), Some((may, all)) if may < all => row("Processors", &format!("{may} of {all}"), "Programs here may not use the rest, so builds take longer than the computer suggests.", true), Some((_, all)) => row("Processors", &if all == 1 { "1".into() } else { format!("All {all} may be used") }, "", false) });
        v.push(match self.disk_mb { None => unknown("Free disk space"), Some((free, all)) => { let low = free < 10 * 1024 || free * 20 < all; row("Free disk space", &format!("{} of {}", size(free), size(all)), if low { "Builds, downloads and swap fail when it runs out, often with an unclear error." } else { "" }, low) } });
        v.push(match self.virtual_machine { None => unknown("Virtual machine"), Some(true) => row("Virtual machine", "Yes", "Memory and processors are shared with the computer around it, so readings here can\u{2019}t show everything.", true), Some(false) => row("Virtual machine", "No sign of one", "", false) });
        v.push(match self.proxy { None => unknown("Proxy"), Some(true) => row("Proxy", "Set", "If agents can\u{2019}t reach their provider, look here first. Its address isn\u{2019}t shown or kept.", true), Some(false) => row("Proxy", "None found", "", false) });
        v.push(match self.moved.as_deref() { None => unknown("AI provider addresses"), Some([]) => row("AI provider addresses", "As usual", "", false), Some(l) => row("AI provider addresses", &format!("{} changed", l.join(", ")), "The hosts file on this computer sends them somewhere else. If you or your company didn\u{2019}t do that, agents may be talking to the wrong server, or to none.", true) });
        v.push(match self.clock { None => row("Clock", "Not compared yet", "TheGuard compares it with GitHub\u{2019}s when it looks for a new version.", false), Some(s) if s.abs() < 120 => row("Clock", "Right", "", false), Some(s) => { let m = s.unsigned_abs() / 60; row("Clock", &format!("{} {}", if m < 120 { format!("{m} minutes") } else if m < 2880 { format!("{} hours", m / 60) } else { format!("{} days", m / 1440) }, if s > 0 { "ahead" } else { "behind" }), "Signing in and secure connections can fail. Let the system set the time by itself.", true) } });
        match self.translated.as_deref() { None => {} Some([]) => v.push(row("Intel translation", "No agent uses it", "", false)), Some(l) => v.push(row("Intel translation", &l.join(", "), "Made for Intel, so it is translated while it runs. That is slower and takes more memory. Install the version for this processor.", true)) }
        v.push(match self.up { None => unknown("Last restart"), Some(s) => { let long = s >= 14 * 86_400; row("Last restart", &ago(s), if long { "Some programs slowly take memory and never give it back. Restarting clears that, when it suits you." } else { "" }, long) } }); v
    }
    /// The checks, then what the computer is made of.
    pub fn all(&self) -> Vec<Row> { let mut v = self.rows(); v.extend(self.parts.iter().cloned()); v }
    pub fn sample() -> Found { Found { power: Power::Battery { saving: Some(false) }, saver: Some(false), total_mb: 65_536, limit_mb: None, virtual_machine: Some(false), processors: Some((16, 16)), disk_mb: Some((38_000, 953_000)), proxy: Some(true), translated: None, clock: Some(3), moved: Some(vec![]), up: Some(17 * 86_400),
        parts: vec![part("Computer", "Model", "Framework Laptop 16", ""), part("Computer", "System", "Ubuntu 26.04", ""), part("Computer", "Kind of processor", "x86_64", ""), part("Processor", "Name", "AMD Ryzen 9 7940HS", ""), part("Processor", "Cores", "8, running 16 things at once", ""), part("Processor", "Work in line", "5.2 for 16", QUEUE), part("Processor", "Temperature", "71 \u{b0}C", ""),
            part("Graphics", "Name", "NVIDIA GeForce RTX 4070", ""), part("Graphics", "Own memory", "8 GB", VRAM), part("Memory", "Installed", "64 GB", ""), part("Memory", "Available now", "36 GB", AVAILABLE), part("Memory", "Moved to disk", "1 GB of 8 GB", SWAP), part("Battery", "Charge", "64%", ""), part("Battery", "Still holds", "91% of what it did when new", ""), part("Battery", "Times charged", "212", "")] } }
}
const QUEUE: &str = "How many things wanted a processor in the last minute. Above the number of processors, they wait for each other."; const VRAM: &str = "A local model that fits in it runs much faster."; const AVAILABLE: &str = "Free, plus what the system can take back at once."; const SWAP: &str = "Memory with no room left in the chips. Reading it back is slow.";

// ---- looking by itself

static SEEN: Mutex<Seen> = Mutex::new(Seen { at: 0, rows: vec![] }); static LOOKED: Mutex<Option<Instant>> = Mutex::new(None); static BUSY: AtomicBool = AtomicBool::new(false);
pub fn seen() -> Seen { SEEN.lock().unwrap_or_else(|e| e.into_inner()).clone() }
/// Looks to the side, so that nobody waits, and calls `then` when it is done. Not more than every half minute, unless a person asked.
pub fn again(asked: bool, then: impl FnOnce() + Send + 'static) {
    if !asked && LOOKED.lock().unwrap_or_else(|e| e.into_inner()).is_some_and(|t| t.elapsed() < Duration::from_secs(30)) || BUSY.swap(true, SeqCst) { return } *LOOKED.lock().unwrap_or_else(|e| e.into_inner()) = Some(Instant::now());
    std::thread::spawn(move || { let rows = look().all(); *SEEN.lock().unwrap_or_else(|e| e.into_inner()) = Seen { at: crate::now(), rows }; BUSY.store(false, SeqCst); then() });
}

// ---- the clock

/// What GitHub's clock said when TheGuard last looked for a new version: that time, and how long this computer had been running.
static HEARD: Mutex<Option<(i64, u64)>> = Mutex::new(None);
fn wall() -> i64 { SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or_else(|e| -(e.duration().as_secs() as i64), |d| d.as_secs() as i64) }
/// Takes the time out of the top of an answer. Nothing is asked for on its account.
pub fn hear(head: &str) { if let Some(t) = head.lines().rev().find_map(|l| { let (k, v) = l.split_once(':')?; k.eq_ignore_ascii_case("date").then(|| moment(v.trim())).flatten() }) { *HEARD.lock().unwrap_or_else(|e| e.into_inner()) = Some((t, sysinfo::System::uptime())) } }
/// "Wed, 30 Dec 2026 17:20:26 GMT", the one way a server may write it, in seconds since 1970.
fn moment(s: &str) -> Option<i64> {
    let p: Vec<&str> = s.split_whitespace().collect(); let [_, d, m, y, t, "GMT"] = p[..] else { return None }; let n = |s: &str| s.parse::<i64>().ok(); let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].iter().position(|x| *x == m)? as i64 + 1; let (d, y) = (n(d)?, n(y)?); let t: Vec<i64> = t.split(':').filter_map(n).collect(); let [h, min, sec] = t[..] else { return None };
    let y = if month <= 2 { y - 1 } else { y }; let era = y.div_euclid(400); let of = y - era * 400; let day = (153 * ((month + 9) % 12) + 2) / 5 + d - 1; Some((era * 146_097 + of * 365 + of / 4 - of / 100 + day - 719_468) * 86_400 + h * 3600 + min * 60 + sec)
}
/// Seconds ahead. Time asleep counts as running, so a clock put right since then is right again here.
fn clock() -> Option<i64> {
    if let Some((t, up)) = *HEARD.lock().unwrap_or_else(|e| e.into_inner()) { return Some(wall() - t - sysinfo::System::uptime().saturating_sub(up) as i64) }
    let made = std::env::current_exe().ok()?.metadata().ok()?.modified().ok()?.duration_since(SystemTime::UNIX_EPOCH).ok()?.as_secs() as i64; let off = wall() - made; (off < -86_400).then_some(off)      // before this program was even put here
}

// ---- where the providers are

const PROVIDERS: &[(&str, &str)] = &[("api.anthropic.com", "Anthropic"), ("claude.ai", "Anthropic"), ("console.anthropic.com", "Anthropic"), ("platform.claude.com", "Anthropic"), ("api.openai.com", "OpenAI"), ("auth.openai.com", "OpenAI"), ("chatgpt.com", "OpenAI"), ("generativelanguage.googleapis.com", "Google"), ("cloudcode-pa.googleapis.com", "Google"), ("aiplatform.googleapis.com", "Google"), ("api.githubcopilot.com", "GitHub Copilot"), ("api.individual.githubcopilot.com", "GitHub Copilot"), ("api.business.githubcopilot.com", "GitHub Copilot"), ("api2.cursor.sh", "Cursor"), ("openrouter.ai", "OpenRouter"), ("api.mistral.ai", "Mistral"), ("api.x.ai", "xAI"), ("api.deepseek.com", "DeepSeek")];
/// Only whose names are in it. Where they are sent, and everything else in the file, goes no further than this.
fn moved(hosts: &str) -> Vec<&'static str> {
    let mut v = vec![]; for l in hosts.lines() { for n in l.split('#').next().unwrap_or("").split_whitespace().skip(1) { let n = n.trim_end_matches('.').to_lowercase(); if let Some(p) = PROVIDERS.iter().find(|p| p.0 == n) { if !v.contains(&p.1) { v.push(p.1) } } } } v
}
fn hosts() -> Option<Vec<&'static str>> {
    #[cfg(windows)] let f = std::path::PathBuf::from(std::env::var_os("SystemRoot")?).join(r"System32\drivers\etc\hosts"); #[cfg(not(windows))] let f = Path::new("/etc/hosts");
    match std::fs::read(f) { Ok(b) => Some(moved(&String::from_utf8_lossy(&b))), Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some(vec![]), Err(_) => None }
}

// ---- what it is made of

/// A name as its maker wrote it, without the marks. Boards that were never given one say so in many ways.
fn tidy(s: &str) -> Option<String> {
    let s = s.replace("(R)", "").replace("(TM)", "").replace("(r)", "").replace("(tm)", ""); let s = s.split(" @").next().unwrap_or(""); let s = s.split_whitespace().filter(|w| !["CPU", "Processor"].contains(w)).collect::<Vec<_>>().join(" "); let l = s.to_lowercase();
    (!s.is_empty() && s.len() < 80 && !["to be filled", "default string", "system product name", "system manufacturer", "not specified", "not applicable", "o.e.m", "unknown"].iter().any(|x| l.contains(x))).then_some(s)
}
fn model(maker: Option<String>, name: Option<String>) -> Option<String> { let (m, n) = (maker.and_then(|s| tidy(&s)), name.and_then(|s| tidy(&s))); match (m, n) { (Some(m), Some(n)) => Some(if n.to_lowercase().starts_with(&m.to_lowercase()) { n } else { format!("{m} {n}") }), (m, n) => n.or(m) } }
/// Each system's own files or registry fill this in. Anything it can't tell is left out.
#[derive(Default)] struct Inside { model: Option<String>, graphics: Vec<(String, Option<u64>)>, heat: Option<u64>, charge: Option<u64>, holds: Option<u64>, times: Option<u64> }
fn parts(s: &sysinfo::System, i: Inside) -> Vec<Row> {
    use sysinfo::System; let mut v = vec![]; let mut add = |g: &str, n: &str, is: Option<String>, why: &str| if let Some(x) = is { v.push(part(g, n, x, why)) }; let n = s.cpus().len();
    add("Computer", "Model", i.model, ""); add("Computer", "System", System::long_os_version().and_then(|s| tidy(&s)), ""); add("Computer", "Kind of processor", Some(System::cpu_arch()).filter(|a| !a.is_empty()), "");
    add("Processor", "Name", s.cpus().first().and_then(|c| tidy(c.brand())), ""); add("Processor", "Cores", System::physical_core_count().filter(|c| *c > 0).map(|c| if n > c { format!("{c}, running {n} things at once") } else { c.to_string() }), "");
    if cfg!(unix) && n > 0 { add("Processor", "Work in line", Some(format!("{:.1} for {n}", System::load_average().one)), QUEUE) } add("Processor", "Temperature", i.heat.map(|t| format!("{t} \u{b0}C")), "");
    for (name, mb) in i.graphics { add("Graphics", "Name", Some(name), ""); add("Graphics", "Own memory", mb.filter(|m| *m > 0).map(size), VRAM) }
    let mb = |b: u64| size(b >> 20); add("Memory", "Installed", Some(mb(s.total_memory())), ""); add("Memory", "Available now", Some(mb(s.available_memory())), AVAILABLE); add("Memory", "Moved to disk", Some(if s.total_swap() == 0 { "No space set aside".into() } else { format!("{} of {}", mb(s.used_swap()), mb(s.total_swap())) }), if s.used_swap() >> 20 > 0 { SWAP } else { "" });
    let pc = |x: u64| format!("{}%", x.min(100)); add("Battery", "Charge", i.charge.map(pc), ""); add("Battery", "Still holds", i.holds.map(|x| format!("{} of what it did when new", pc(x))), ""); add("Battery", "Times charged", i.times.filter(|n| *n > 0).map(|n| n.to_string()), ""); v
}

pub fn look() -> Found {
    let mut s = sysinfo::System::new(); s.refresh_memory(); s.refresh_cpu_list(sysinfo::CpuRefreshKind::nothing()); let all = s.cpus().len(); let (power, saver) = power();
    Found { power, saver, total_mb: s.total_memory() >> 20, limit_mb: limit(), virtual_machine: virtual_machine(), processors: std::thread::available_parallelism().ok().filter(|_| all > 0).map(|n| (n.get().min(all), all)), disk_mb: disk(), proxy: proxy(), translated: translated(), clock: clock(), moved: hosts(), up: Some(sysinfo::System::uptime()).filter(|u| *u > 0), parts: parts(&s, inside()) }
}
/// Every program that is a known agent, by the machine it was made for. `foreign` says whether a program is being translated.
#[cfg(any(windows, target_os = "linux"))] fn agents(foreign: impl Fn(u32, &Path, &[String]) -> Option<usize>) -> Vec<String> {
    use sysinfo::*; let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_exe(UpdateKind::Always).with_cmd(UpdateKind::Always)); let mut v = vec![];
    for (pid, p) in s.processes() { let Some(exe) = p.exe() else { continue }; let cmd: Vec<String> = p.cmd().iter().map(|c| c.to_string_lossy().into_owned()).collect(); let Some(skip) = foreign(pid.as_u32(), exe, &cmd) else { continue }; let n = if skip == 0 { crate::family::agent(exe, &cmd) } else { cmd.get(skip).and_then(|e| crate::family::agent(Path::new(e), &cmd[skip..])) }; if let Some(n) = n { if !v.iter().any(|x| x == n) { v.push(n.to_string()) } } } v.sort(); v
}
#[cfg(windows)] fn translated() -> Option<Vec<String>> {
    use windows_sys::Win32::{Foundation::CloseHandle, System::{SystemInformation::{IMAGE_FILE_MACHINE_AMD64, IMAGE_FILE_MACHINE_ARM64, IMAGE_FILE_MACHINE_I386}, Threading::*}};
    let (mut own, mut native) = (0, 0); if unsafe { IsWow64Process2(GetCurrentProcess(), &mut own, &mut native) } == 0 || native != IMAGE_FILE_MACHINE_ARM64 { return None }
    // The older question answers "no" for a 64-bit Intel program, so this asks what the program was made for.
    Some(agents(|pid, _, _| unsafe { let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid); if h.is_null() { return None } let mut m: PROCESS_MACHINE_INFORMATION = std::mem::zeroed(); let ok = GetProcessInformation(h, ProcessMachineTypeInfo, (&raw mut m).cast(), std::mem::size_of::<PROCESS_MACHINE_INFORMATION>() as u32); CloseHandle(h); (ok != 0 && [IMAGE_FILE_MACHINE_AMD64, IMAGE_FILE_MACHINE_I386].contains(&m.ProcessMachine)).then_some(0) }))
}
/// On Linux a translator runs the program, so it is the translator that shows, with the program after it.
#[cfg(any(target_os = "linux", test))] fn translator(exe: &Path, cmd: &[String]) -> Option<usize> { let n = crate::family::stem(exe).to_lowercase(); if !["qemu-x86_64", "qemu-i386", "box64", "box86", "fexinterpreter"].iter().any(|t| n.starts_with(t)) { return None } cmd.iter().enumerate().skip(1).find(|(i, a)| !a.starts_with('-') && crate::family::agent(Path::new(a), &cmd[*i..]).is_some()).map(|x| x.0) }
#[cfg(target_os = "linux")] fn translated() -> Option<Vec<String>> { sysinfo::System::cpu_arch().starts_with("aarch64").then(|| agents(|_, e, c| translator(e, c))) }
#[cfg(not(any(windows, target_os = "linux")))] fn translated() -> Option<Vec<String>> { None }
#[cfg(target_os = "linux")] fn inside() -> Inside { files::inside(Path::new("/")) }
#[cfg(not(any(windows, target_os = "linux")))] fn inside() -> Inside { Inside::default() }
#[cfg(windows)] fn inside() -> Inside {
    use windows_sys::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS}; let top = winreg::RegKey::predef(winreg::enums::HKEY_LOCAL_MACHINE); let bios = top.open_subkey(r"HARDWARE\DESCRIPTION\System\BIOS").ok(); let say = |n: &str| bios.as_ref().and_then(|k| k.get_value::<String, _>(n).ok());
    // One key for each card there has been, so one that shows twice is listed once.
    let mut graphics: Vec<(String, Option<u64>)> = vec![]; if let Ok(k) = top.open_subkey(r"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}") { for n in k.enum_keys().flatten().filter(|n| n.len() == 4) { let Ok(c) = k.open_subkey(n) else { continue }; let Some(name) = c.get_value::<String, _>("DriverDesc").ok().and_then(|s| tidy(&s)).filter(|s| !s.starts_with("Microsoft")) else { continue }; if !graphics.iter().any(|g| g.0 == name) { graphics.push((name, c.get_value::<u64, _>("HardwareInformation.qwMemorySize").ok().map(|b| b >> 20))) } } }
    let mut p: SYSTEM_POWER_STATUS = unsafe { std::mem::zeroed() }; let charge = (unsafe { GetSystemPowerStatus(&mut p) } != 0 && p.BatteryLifePercent <= 100 && p.BatteryFlag & 128 == 0).then_some(p.BatteryLifePercent as u64);
    Inside { model: model(say("SystemManufacturer"), say("SystemProductName")), graphics, charge, ..Default::default() }
}
pub fn print(json: bool) {
    let r = look().all(); if json { println!("{:#}", serde_json::json!(r)); return }
    println!("This computer, and what about it can slow agents. Nothing is saved or sent."); let mut g = String::new(); for r in r { if r.group != g { println!("\n{}", r.group); g = r.group.clone() } println!("{} {:<22} {}", if r.matters { "!" } else { " " }, r.name, r.is); if !r.why.is_empty() { println!("{:25}{}", "", r.why) } }
}
/// Only whether one is there. The address can hold a name and a password, so it isn't kept even for a moment longer than this.
fn named() -> bool { ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"].iter().any(|n| std::env::var_os(n).is_some_and(|v| !v.is_empty())) }

#[cfg(unix)] fn disk() -> Option<(u64, u64)> {
    let home = std::ffi::CString::new(std::os::unix::ffi::OsStrExt::as_bytes(std::env::var_os("HOME")?.as_os_str())).ok()?; let mut s: libc::statvfs = unsafe { std::mem::zeroed() }; if unsafe { libc::statvfs(home.as_ptr(), &mut s) } != 0 { return None }
    #[allow(clippy::unnecessary_cast)] let mb = |n: u64| ((n as u128 * s.f_frsize as u128) >> 20) as u64; #[allow(clippy::unnecessary_cast)] Some((mb(s.f_bavail as u64), mb(s.f_blocks as u64))).filter(|d| d.1 > 0)
}
#[cfg(windows)] fn disk() -> Option<(u64, u64)> {
    let home: Vec<u16> = std::os::windows::ffi::OsStrExt::encode_wide(std::env::var_os("USERPROFILE")?.as_os_str()).chain([0]).collect(); let (mut free, mut all) = (0u64, 0u64);
    (unsafe { windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW(home.as_ptr(), &mut free, &mut all, std::ptr::null_mut()) } != 0 && all > 0).then_some((free >> 20, all >> 20))
}
#[cfg(windows)] fn power() -> (Power, Option<bool>) {
    use windows_sys::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS}; let mut s: SYSTEM_POWER_STATUS = unsafe { std::mem::zeroed() }; if unsafe { GetSystemPowerStatus(&mut s) } == 0 { return (Power::Unknown, None) }
    let saving = Some(s.SystemStatusFlag == 1); (match (s.ACLineStatus, s.BatteryFlag) { (_, f) if f != 255 && f & 128 != 0 => Power::NoBattery, (0, _) => Power::Battery { saving }, (1, _) => Power::Plugged, _ => Power::Unknown }, saving)
}
/// Windows runs under its own hypervisor on many ordinary computers, so the usual signs say nothing.
#[cfg(windows)] fn virtual_machine() -> Option<bool> { None }
#[cfg(windows)] fn limit() -> Option<u64> { None }
#[cfg(windows)] fn proxy() -> Option<bool> {
    let k = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings").ok(); let on = |k: &winreg::RegKey| k.get_value::<u32, _>("ProxyEnable").is_ok_and(|v| v != 0) || k.get_raw_value("AutoConfigURL").is_ok();
    if named() { return Some(true) } k.as_ref().map(on)
}
#[cfg(not(windows))] fn proxy() -> Option<bool> { Some(named()) }

/// Linux says all of this in small files. `root` is `/`, or an invented computer in the tests.
#[cfg(any(target_os = "linux", test))] mod files {
    use super::*;
    fn read(p: impl AsRef<Path>) -> Option<String> { std::fs::read_to_string(p).ok().map(|s| s.trim().to_string()) }
    pub fn power(root: &Path) -> (Power, Option<bool>) {
        let saver = read(root.join("sys/firmware/acpi/platform_profile")).map(|p| p == "low-power"); let Ok(d) = std::fs::read_dir(root.join("sys/class/power_supply")) else { return (Power::Unknown, saver) }; let (mut battery, mut empties, mut mains) = (false, false, false);
        for e in d.flatten().map(|e| e.path()) { let is = |n: &str| read(e.join(n)).unwrap_or_default(); match is("type").as_str() { "Battery" if is("scope") != "Device" => { battery = true; empties |= is("status") == "Discharging" } "Mains" | "USB" => mains |= is("online") == "1", _ => {} } }      // a mouse has a battery too
        (if !battery { Power::NoBattery } else if empties && !mains { Power::Battery { saving: saver } } else { Power::Plugged }, saver)
    }
    /// The tightest limit on this program's group or any around it.
    pub fn limit(root: &Path) -> Option<u64> {
        let groups = read(root.join("proc/self/cgroup"))?; let at = |kind: &str| groups.lines().find_map(|l| { let mut p = l.splitn(3, ':').skip(1); (p.next()? == kind).then(|| p.next().map(|s| s.trim_start_matches('/').to_string()))? }); let mut all = vec![];
        for (kind, base, file) in [("", "sys/fs/cgroup", "memory.max"), ("memory", "sys/fs/cgroup/memory", "memory.limit_in_bytes")] { let Some(g) = at(kind).filter(|g| !g.contains("..")) else { continue }; let base = root.join(base); let mut d = base.join(g); loop { if let Some(n) = read(d.join(file)).and_then(|s| s.parse::<u64>().ok()) { all.push(n >> 20) } if d == base || !d.pop() { break } } }
        all.into_iter().min()
    }
    fn number(p: impl AsRef<Path>) -> Option<u64> { read(p)?.parse().ok() }
    fn list(p: impl AsRef<Path>) -> Vec<std::path::PathBuf> { let mut v: Vec<_> = std::fs::read_dir(p).into_iter().flatten().flatten().map(|e| e.path()).collect(); v.sort(); v }
    pub fn inside(root: &Path) -> Inside {
        let id = |n: &str| read(root.join("sys/class/dmi/id").join(n)); let board = read(root.join("proc/device-tree/model")).map(|s| s.trim_end_matches('\0').to_string());
        let mut cards: Vec<(String, Option<u64>)> = list(root.join("proc/driver/nvidia/gpus")).iter().filter_map(|g| read(g.join("information"))?.lines().find_map(|l| l.strip_prefix("Model:").and_then(tidy))).map(|n| (n, None)).collect(); let known = !cards.is_empty();
        for c in list(root.join("sys/class/drm")).iter().filter(|c| c.file_name().is_some_and(|n| n.to_string_lossy().strip_prefix("card").is_some_and(|n| n.bytes().all(|b| b.is_ascii_digit())))) { let d = c.join("device"); let name = match read(d.join("vendor")).as_deref() { Some("0x10de") if !known => "NVIDIA graphics", Some("0x1002") => "AMD graphics", Some("0x8086") => "Intel graphics", _ => continue }; cards.push((name.into(), number(d.join("mem_info_vram_total")).map(|b| b >> 20))) }
        let heat = list(root.join("sys/class/thermal")).iter().filter(|z| read(z.join("type")).is_some_and(|t| ["x86_pkg_temp", "cpu", "soc"].iter().any(|k| t.to_lowercase().starts_with(k)))).filter_map(|z| number(z.join("temp"))).map(|t| t / 1000).filter(|t| (1..150).contains(t)).max();
        let cell = list(root.join("sys/class/power_supply")).into_iter().find(|e| read(e.join("type")).as_deref() == Some("Battery") && read(e.join("scope")).as_deref() != Some("Device")); let of = |n: &str| cell.as_ref().and_then(|c| number(c.join(n)));
        let holds = ["energy", "charge"].iter().find_map(|k| Some((of(&format!("{k}_full"))?, of(&format!("{k}_full_design")).filter(|d| *d > 0)?))).map(|(a, b)| a * 100 / b);
        Inside { model: model(id("sys_vendor"), id("product_name")).or(board.and_then(|b| tidy(&b))), graphics: cards, heat, charge: of("capacity"), holds, times: of("cycle_count") }
    }
    pub fn virtual_machine(root: &Path) -> Option<bool> { let c = read(root.join("proc/cpuinfo"))?; let mut f = c.lines().filter(|l| l.starts_with("flags")).peekable(); f.peek()?; Some(f.any(|l| l.split_whitespace().any(|w| w == "hypervisor"))) }
}
#[cfg(target_os = "linux")] fn power() -> (Power, Option<bool>) { files::power(Path::new("/")) }
#[cfg(target_os = "linux")] fn limit() -> Option<u64> { files::limit(Path::new("/")) }
#[cfg(target_os = "linux")] fn virtual_machine() -> Option<bool> { files::virtual_machine(Path::new("/")) }
#[cfg(not(any(windows, target_os = "linux")))] fn power() -> (Power, Option<bool>) { (Power::Unknown, None) }
#[cfg(not(any(windows, target_os = "linux")))] fn limit() -> Option<u64> { None }
#[cfg(not(any(windows, target_os = "linux")))] fn virtual_machine() -> Option<bool> { let _ = Path::new(""); None }

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn only_what_matters_is_marked() {
        let calm = Found { power: Power::Plugged, saver: Some(false), total_mb: 16_384, limit_mb: Some(u64::MAX >> 20), virtual_machine: Some(false), processors: Some((8, 8)), disk_mb: Some((200_000, 500_000)), proxy: Some(false), translated: Some(vec![]), clock: Some(-20), moved: Some(vec![]), up: Some(3 * 86_400), parts: vec![] }; assert!(calm.rows().iter().all(|r| !r.matters && r.why.is_empty() && r.name != "Memory limit"));
        let bad = Found { power: Power::Battery { saving: Some(true) }, saver: Some(true), limit_mb: Some(2_048), virtual_machine: Some(true), processors: Some((2, 8)), disk_mb: Some((3_000, 500_000)), proxy: Some(true), translated: Some(vec!["Claude Code".into()]), clock: Some(-360), moved: Some(vec!["Anthropic", "OpenAI"]), up: Some(20 * 86_400), ..calm.clone() }; let r = bad.rows(); assert!(r.iter().all(|r| r.matters && !r.why.is_empty()), "{r:?}"); assert_eq!((r[1].is.as_str(), r[2].is.as_str()), ("2 GB of 16 GB", "2 of 8")); let is = |n: &str| r.iter().find(|r| r.name == n).unwrap().is.clone(); assert_eq!((is("Clock").as_str(), is("Intel translation").as_str(), is("AI provider addresses").as_str(), is("Last restart").as_str()), ("6 minutes behind", "Claude Code", "Anthropic, OpenAI changed", "20 days ago"));
        let dark = Found { power: Power::Unknown, saver: None, limit_mb: None, virtual_machine: None, processors: None, disk_mb: None, proxy: None, translated: None, clock: None, moved: None, up: None, ..calm }; assert!(dark.rows().iter().all(|r| ["Unknown", "Not compared yet"].contains(&r.is.as_str()) && !r.matters), "not knowing is said, and isn't a no");
    }
    #[test] fn linux_files_are_read_as_they_are() {
        let d = std::env::temp_dir().join(format!("tc-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); let put = |p: &str, s: &str| { let f = d.join(p); std::fs::create_dir_all(f.parent().unwrap()).unwrap(); std::fs::write(f, s).unwrap() };
        assert_eq!((files::power(&d), files::limit(&d), files::virtual_machine(&d)), ((Power::Unknown, None), None, None)); put("sys/class/power_supply/mouse/type", "Battery\n"); put("sys/class/power_supply/mouse/scope", "Device\n"); assert_eq!(files::power(&d).0, Power::NoBattery);
        put("sys/class/power_supply/BAT0/type", "Battery\n"); put("sys/class/power_supply/BAT0/status", "Discharging\n"); put("sys/firmware/acpi/platform_profile", "low-power\n"); assert_eq!(files::power(&d).0, Power::Battery { saving: Some(true) }); put("sys/class/power_supply/AC/type", "Mains\n"); put("sys/class/power_supply/AC/online", "1\n"); assert_eq!(files::power(&d).0, Power::Plugged);
        put("proc/self/cgroup", "0::/a/b\n"); put("sys/fs/cgroup/a/b/memory.max", "max\n"); put("sys/fs/cgroup/a/memory.max", "4294967296\n"); assert_eq!(files::limit(&d), Some(4_096), "a limit around it counts"); put("proc/self/cgroup", "5:memory:/x\n"); put("sys/fs/cgroup/memory/x/memory.limit_in_bytes", "1073741824\n"); assert_eq!(files::limit(&d), Some(1_024));
        put("proc/cpuinfo", "model name : x\nflags\t\t: fpu hypervisor lm\n"); assert_eq!(files::virtual_machine(&d), Some(true)); put("proc/cpuinfo", "flags : fpu lm\n"); assert_eq!(files::virtual_machine(&d), Some(false)); put("proc/cpuinfo", "Features : fp asimd\n"); assert_eq!(files::virtual_machine(&d), None);
        assert!(files::inside(&d).model.is_none()); put("sys/class/dmi/id/sys_vendor", "Framework\n"); put("sys/class/dmi/id/product_name", "Laptop 16\n"); put("sys/class/dmi/id/product_serial", "SECRET1\n"); put("proc/driver/nvidia/gpus/0/information", "Model: \t\t NVIDIA GeForce RTX 4070\nGPU UUID: \t GPU-SECRET2\n"); put("sys/class/drm/card0/device/vendor", "0x10de\n"); put("sys/class/drm/card1/device/vendor", "0x1002\n"); put("sys/class/drm/card1/device/mem_info_vram_total", "536870912\n"); put("sys/class/drm/card1-DP-1/device/vendor", "0x1002\n");
        put("sys/class/thermal/thermal_zone0/type", "x86_pkg_temp\n"); put("sys/class/thermal/thermal_zone0/temp", "71000\n"); put("sys/class/power_supply/BAT0/capacity", "64\n"); put("sys/class/power_supply/BAT0/energy_full", "50\n"); put("sys/class/power_supply/BAT0/energy_full_design", "80\n"); put("sys/class/power_supply/BAT0/cycle_count", "212\n"); put("sys/class/power_supply/BAT0/serial_number", "SECRET3\n");
        let i = files::inside(&d); assert_eq!((i.model.as_deref(), i.graphics.clone(), i.heat, i.charge, i.holds, i.times), (Some("Framework Laptop 16"), vec![("NVIDIA GeForce RTX 4070".to_string(), None), ("AMD graphics".to_string(), Some(512))], Some(71), Some(64), Some(62), Some(212))); assert!(!format!("{:?}", parts(&sysinfo::System::new(), i)).contains("SECRET")); std::fs::remove_dir_all(d).unwrap();
    }
    #[test] fn only_whose_name_was_moved_is_told() { let h = "127.0.0.1 localhost\n# 1.2.3.4 api.openai.com\n10.0.0.9\tAPI.Anthropic.com. claude.ai # work\n0.0.0.0 statsig.anthropic.com ads.example\n::1 openrouter.ai\n"; assert_eq!(moved(h), ["Anthropic", "OpenRouter"]); assert!(moved("127.0.0.1 localhost\n").is_empty()) }
    #[test] fn a_servers_date_sets_nothing_but_the_comparison() {
        assert_eq!((moment("Thu, 01 Jan 1970 00:00:00 GMT"), moment("Sun, 29 Feb 2032 12:00:01 GMT"), moment("yesterday"), moment("Wed, 30 Dec 2026 17:20 GMT")), (Some(0), Some(1_961_668_801), None, None)); hear("HTTP/1.1 200 Connection established\r\n\r\nHTTP/2 200\r\ndate: Thu, 01 Jan 1970 00:00:00 GMT\r\n"); assert!(clock().unwrap() > 1_700_000_000); *HEARD.lock().unwrap() = Some((wall() + 360, sysinfo::System::uptime())); assert!((-361..=-359).contains(&clock().unwrap())); *HEARD.lock().unwrap() = None;
    }
    #[test] fn a_translator_shows_the_agent_behind_it() { let c = |l: &[&str]| l.iter().map(|s| s.to_string()).collect::<Vec<_>>(); let q = Path::new("/usr/bin/qemu-x86_64-static"); assert_eq!(translator(q, &c(&["/usr/bin/qemu-x86_64-static", "/home/a/.local/bin/claude"])), Some(1)); assert_eq!(translator(q, &c(&["qemu", "/usr/bin/top"])), None); assert_eq!(translator(Path::new("/usr/bin/claude"), &c(&["claude"])), None) }
    #[test] fn names_are_tidied() { assert_eq!((tidy("Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz").as_deref(), tidy("To Be Filled By O.E.M."), model(Some("LENOVO".into()), Some("Lenovo Legion".into())).as_deref()), (Some("Intel Core i7-9750H"), None, Some("Lenovo Legion"))) }
    #[test] fn this_computer_answers_without_naming_itself() { let r = look().all(); assert!(r.len() >= 12 && r.iter().any(|r| r.name == "Installed")); assert!(r.iter().any(|r| r.name == "Free disk space" && r.is != "Unknown")); let all = format!("{r:?}"); assert!(!all.contains("://") && !all.contains('@')); }
}
