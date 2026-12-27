//! Crash reports, shortened to what helps.
use serde_json::{json, Value};
use std::{collections::BTreeMap, path::Path, time::{Duration, SystemTime, UNIX_EPOCH}};

pub fn recent(days: u64) -> Vec<Value> {
    let since = SystemTime::now().checked_sub(Duration::from_secs(days * 86_400)).unwrap_or(UNIX_EPOCH);
    let mut g: BTreeMap<(bool, String), (u32, u64, String)> = BTreeMap::new();
    for d in folders() {
        for e in std::fs::read_dir(d).into_iter().flatten().flatten() {
            #[cfg(unix)] if e.metadata().is_ok_and(|m| { use std::os::unix::fs::MetadataExt; m.uid() != unsafe { libc::getuid() } && m.uid() != 0 }) { continue }      // someone else's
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
    if let Some(r) = f.strip_prefix("AppCrash_") { // AppCrash_my_app.exe_<hash>_...
        return Some((false, r.find(".exe").map(|i| &r[..i]).or_else(|| r.split('_').next())?.into()))
    }
    if let Some(r) = f.strip_prefix("core.") { // core.<name>.<user>.<boot>.<process>.<time>[.zst], and the name can have dots
        let p: Vec<&str> = r.trim_end_matches(".zst").trim_end_matches(".lz4").trim_end_matches(".xz").split('.').collect(); let n = if p.len() > 4 { p.len() - 4 } else { 1 };
        return Some((false, p[..n].join(".")))
    }
    let r = f.strip_suffix(".crash")?; let r = r.rsplit_once('.').map_or(r, |x| x.0); // _usr_bin_my_app.1000.crash: slashes became underscores
    let n = ["_usr_local_bin_", "_usr_bin_", "_usr_sbin_", "_bin_", "_sbin_"].iter().find_map(|p| r.strip_prefix(p)).unwrap_or_else(|| r.rsplit('_').next().unwrap_or(r)); Some((false, n.into()))
}
#[cfg(test)] mod tests {
    use super::read;
    #[test] fn file_names() {
        assert_eq!(read("AppCrash_notepad.exe_123_abc"), Some((false, "notepad".into()))); assert_eq!(read("Kernel_1a_xx"), Some((true, "The system".into())));
        assert_eq!(read("core.firefox.1000.abc.42.99.zst"), Some((false, "firefox".into()))); assert_eq!(read("core.zoom.us.1000.abc.42.99.zst"), Some((false, "zoom.us".into()))); assert_eq!(read("AppCrash_my_app.exe_1_a"), Some((false, "my_app".into()))); assert_eq!(read("_usr_bin_my_app.1000.crash"), Some((false, "my_app".into()))); assert_eq!(read("_usr_bin_gedit.1000.crash"), Some((false, "gedit".into()))); assert_eq!(read("readme.txt"), None);
    }
}
