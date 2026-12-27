//! Crash reports, shortened to what helps.
use serde_json::{json, Value};
use std::{collections::BTreeMap, path::Path, time::{Duration, SystemTime, UNIX_EPOCH}};

pub fn recent(days: u64) -> Vec<Value> {
    let since = SystemTime::now().checked_sub(Duration::from_secs(days * 86_400)).unwrap_or(UNIX_EPOCH);
    let mut g: BTreeMap<(bool, String), (u32, u64, String)> = BTreeMap::new();
    for d in folders() {
        for e in std::fs::read_dir(d).into_iter().flatten().flatten() {
            let Some(t) = e.metadata().ok().and_then(|m| m.modified().ok()).filter(|t| *t >= since) else { continue };
            let f = e.file_name().to_string_lossy().into_owned(); let Some((sys, app)) = read(&f) else { continue };
            let at = t.duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
            let x = g.entry((sys, app)).or_insert((0, 0, String::new())); x.0 += 1; if at >= x.1 { x.1 = at; x.2 = f }
        }
    }
    g.into_iter().rev().map(|((sys, app), (n, at, f))| json!({"matters": true, "app": app, "times": n, "latest": at, "file": f,
        "title": if sys { "Your computer crashed".into() } else { format!("{app} crashed") },
        "explanation": if sys { "The system itself failed and restarted. If it keeps happening, install updates and check the hardware.".into() } else { format!("Only {app} was affected, not your computer.") }})).collect()
}
fn folders() -> Vec<std::path::PathBuf> {
    if cfg!(windows) {
        let v = |k: &str| std::env::var_os(k).map(std::path::PathBuf::from);
        let mut o = vec![]; for b in [v("ProgramData"), v("LOCALAPPDATA")].into_iter().flatten() { o.push(b.join(r"Microsoft\Windows\WER\ReportArchive")) }
        o.extend(v("SystemRoot").map(|r| r.join("Minidump"))); o
    } else { ["/var/lib/systemd/coredump", "/var/crash"].iter().map(|p| Path::new(p).into()).collect() }
}
/// The name of the file says enough: whether it was the system, and which app.
fn read(f: &str) -> Option<(bool, String)> {
    let mine = || "The system".to_string();
    if f.ends_with(".dmp") || f.starts_with("Kernel_") || f.starts_with("linux-image") || f.starts_with("vmcore") { return Some((true, mine())) }
    if let Some(r) = f.strip_prefix("AppCrash_") { return Some((false, r.split('_').next()?.trim_end_matches(".exe").into())) }
    if let Some(r) = f.strip_prefix("core.") { return Some((false, r.split('.').next()?.into())) }
    f.strip_suffix(".crash").map(|r| (false, r.rsplitn(2, '.').last().unwrap_or(r).rsplit('_').next().unwrap_or(r).into()))
}
#[cfg(test)] mod tests {
    use super::read;
    #[test] fn file_names() {
        assert_eq!(read("AppCrash_notepad.exe_123_abc"), Some((false, "notepad".into()))); assert_eq!(read("Kernel_1a_xx"), Some((true, "The system".into())));
        assert_eq!(read("core.firefox.1000.abc.42.zst"), Some((false, "firefox".into()))); assert_eq!(read("_usr_bin_gedit.1000.crash"), Some((false, "gedit".into()))); assert_eq!(read("readme.txt"), None);
    }
}
