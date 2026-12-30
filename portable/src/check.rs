//! What about this computer can slow an agent down or stop it. It is read only when a person asks, shown to them, and forgotten.
//! Nothing that tells one computer from another is read: no serial numbers, accounts or addresses. No agent tool offers it.
//! The Mac's words are in `Sources/TheGuardCore/Watching/Conditions.swift`.
use std::path::Path;

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Power { Unknown, NoBattery, Plugged, Battery { saving: Option<bool> } }
/// `None` is always "couldn't be told", never "no".
#[derive(Clone, Debug, PartialEq)] pub struct Found { pub power: Power, pub saver: Option<bool>, pub total_mb: u64, pub limit_mb: Option<u64>, pub virtual_machine: Option<bool>, pub processors: Option<(usize, usize)>, pub disk_mb: Option<(u64, u64)>, pub proxy: Option<bool> }
#[derive(Clone, Debug, PartialEq)] pub struct Row { pub name: &'static str, pub is: String, pub why: String, pub matters: bool }

fn size(mb: u64) -> String { if mb < 1024 { format!("{mb} MB") } else { format!("{:.0} GB", mb as f64 / 1024.0) } }
impl Found {
    pub fn rows(&self) -> Vec<Row> {
        let row = |name, is: &str, why: &str, matters| Row { name, is: is.into(), why: why.into(), matters }; let unknown = |name| row(name, "Unknown", "This system doesn\u{2019}t say.", false); let mut v = vec![];
        let slow = "Many computers run builds and local models slower to save power."; let saves = "Builds and local models run slower until it\u{2019}s off.";
        v.push(match self.power { Power::Battery { saving: Some(true) } => row("Power", "On battery, saving power", saves, true), Power::Battery { .. } => row("Power", "On battery", slow, true), _ if self.saver == Some(true) => row("Power", "Saving power", saves, true), Power::Unknown => unknown("Power"), Power::NoBattery => row("Power", "No battery found", "", false), Power::Plugged => row("Power", "Plugged in", "", false) });
        if let Some(l) = self.limit_mb.filter(|l| *l < self.total_mb) { v.push(row("Memory limit", &format!("{} of {}", size(l), size(self.total_mb)), "A container or service sets this limit. Programs in it can be stopped there while the computer still has room.", true)) }
        v.push(match self.processors { None => unknown("Processors"), Some((may, all)) if may < all => row("Processors", &format!("{may} of {all}"), "Programs here may not use the rest, so builds take longer than the computer suggests.", true), Some((_, all)) => row("Processors", &if all == 1 { "1".into() } else { format!("All {all} may be used") }, "", false) });
        v.push(match self.disk_mb { None => unknown("Free disk space"), Some((free, all)) => { let low = free < 10 * 1024 || free * 20 < all; row("Free disk space", &format!("{} of {}", size(free), size(all)), if low { "Builds, downloads and swap fail when it runs out, often with an unclear error." } else { "" }, low) } });
        v.push(match self.virtual_machine { None => unknown("Virtual machine"), Some(true) => row("Virtual machine", "Yes", "Memory and processors are shared with the computer around it, so readings here can\u{2019}t show everything.", true), Some(false) => row("Virtual machine", "No sign of one", "", false) });
        v.push(match self.proxy { None => unknown("Proxy"), Some(true) => row("Proxy", "Set", "If agents can\u{2019}t reach their provider, look here first. Its address isn\u{2019}t shown or kept.", true), Some(false) => row("Proxy", "None found", "", false) }); v
    }
    pub fn sample() -> Found { Found { power: Power::Battery { saving: Some(false) }, saver: Some(false), total_mb: 65_536, limit_mb: None, virtual_machine: Some(false), processors: Some((16, 16)), disk_mb: Some((38_000, 953_000)), proxy: Some(true) } }
}
pub fn look() -> Found {
    let mut s = sysinfo::System::new(); s.refresh_memory(); s.refresh_cpu_list(sysinfo::CpuRefreshKind::nothing()); let all = s.cpus().len(); let (power, saver) = power();
    Found { power, saver, total_mb: s.total_memory() >> 20, limit_mb: limit(), virtual_machine: virtual_machine(), processors: std::thread::available_parallelism().ok().filter(|_| all > 0).map(|n| (n.get().min(all), all)), disk_mb: disk(), proxy: proxy() }
}
pub fn print(json: bool) {
    let r = look().rows(); if json { println!("{:#}", serde_json::json!(r.iter().map(|r| serde_json::json!({"name": r.name, "is": r.is, "why": r.why, "matters": r.matters})).collect::<Vec<_>>())); return }
    println!("What can slow agents here. Nothing is saved or sent.\n"); for r in r { println!("{} {:<16} {}", if r.matters { "!" } else { " " }, r.name, r.is); if !r.why.is_empty() { println!("{:19}{}", "", r.why) } }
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
        let calm = Found { power: Power::Plugged, saver: Some(false), total_mb: 16_384, limit_mb: Some(u64::MAX >> 20), virtual_machine: Some(false), processors: Some((8, 8)), disk_mb: Some((200_000, 500_000)), proxy: Some(false) }; assert!(calm.rows().iter().all(|r| !r.matters && r.why.is_empty() && r.name != "Memory limit"));
        let bad = Found { power: Power::Battery { saving: Some(true) }, saver: Some(true), limit_mb: Some(2_048), virtual_machine: Some(true), processors: Some((2, 8)), disk_mb: Some((3_000, 500_000)), proxy: Some(true), ..calm.clone() }; let r = bad.rows(); assert!(r.iter().all(|r| r.matters && !r.why.is_empty()), "{r:?}"); assert_eq!((r[1].is.as_str(), r[2].is.as_str()), ("2 GB of 16 GB", "2 of 8"));
        let dark = Found { power: Power::Unknown, saver: None, limit_mb: None, virtual_machine: None, processors: None, disk_mb: None, proxy: None, ..calm }; assert!(dark.rows().iter().all(|r| r.is == "Unknown" && !r.matters), "not knowing is said, and isn't a no");
    }
    #[test] fn linux_files_are_read_as_they_are() {
        let d = std::env::temp_dir().join(format!("tc-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); let put = |p: &str, s: &str| { let f = d.join(p); std::fs::create_dir_all(f.parent().unwrap()).unwrap(); std::fs::write(f, s).unwrap() };
        assert_eq!((files::power(&d), files::limit(&d), files::virtual_machine(&d)), ((Power::Unknown, None), None, None)); put("sys/class/power_supply/mouse/type", "Battery\n"); put("sys/class/power_supply/mouse/scope", "Device\n"); assert_eq!(files::power(&d).0, Power::NoBattery);
        put("sys/class/power_supply/BAT0/type", "Battery\n"); put("sys/class/power_supply/BAT0/status", "Discharging\n"); put("sys/firmware/acpi/platform_profile", "low-power\n"); assert_eq!(files::power(&d).0, Power::Battery { saving: Some(true) }); put("sys/class/power_supply/AC/type", "Mains\n"); put("sys/class/power_supply/AC/online", "1\n"); assert_eq!(files::power(&d).0, Power::Plugged);
        put("proc/self/cgroup", "0::/a/b\n"); put("sys/fs/cgroup/a/b/memory.max", "max\n"); put("sys/fs/cgroup/a/memory.max", "4294967296\n"); assert_eq!(files::limit(&d), Some(4_096), "a limit around it counts"); put("proc/self/cgroup", "5:memory:/x\n"); put("sys/fs/cgroup/memory/x/memory.limit_in_bytes", "1073741824\n"); assert_eq!(files::limit(&d), Some(1_024));
        put("proc/cpuinfo", "model name : x\nflags\t\t: fpu hypervisor lm\n"); assert_eq!(files::virtual_machine(&d), Some(true)); put("proc/cpuinfo", "flags : fpu lm\n"); assert_eq!(files::virtual_machine(&d), Some(false)); put("proc/cpuinfo", "Features : fp asimd\n"); assert_eq!(files::virtual_machine(&d), None); std::fs::remove_dir_all(d).unwrap();
    }
    #[test] fn this_computer_answers_without_naming_itself() { let r = look().rows(); assert!(r.len() >= 5); assert!(r.iter().any(|r| r.name == "Free disk space" && r.is != "Unknown")); let all = format!("{r:?}"); assert!(!all.contains("://") && !all.contains('@')); }
}
