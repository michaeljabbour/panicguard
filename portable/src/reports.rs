//! Crash reports, shortened to what helps.
use serde_json::{json, Value};
use std::{collections::BTreeMap, path::Path, time::{Duration, SystemTime, UNIX_EPOCH}};

pub fn recent(days: u64) -> Vec<Value> {
    let since = SystemTime::now().checked_sub(Duration::from_secs(days * 86_400)).unwrap_or(UNIX_EPOCH);
    let mut met = std::collections::HashSet::new(); let mut g: BTreeMap<(bool, String), Vec<(u64, String)>> = BTreeMap::new();
    for d in folders().into_iter().chain([kept()]) {
        for e in std::fs::read_dir(d).into_iter().flatten().flatten() {
            #[cfg(unix)] if e.metadata().is_ok_and(|m| { use std::os::unix::fs::MetadataExt; m.uid() != unsafe { libc::getuid() } && m.uid() != 0 }) { continue }      // someone else's
            let Some(t) = e.metadata().ok().and_then(|m| m.modified().ok()).filter(|t| *t >= since) else { continue };
            let f = e.file_name().to_string_lossy().into_owned(); let Some((sys, app)) = read(&f) else { continue }; if !met.insert(f.clone()) { continue }      // the copy TheGuard kept
            let at = t.duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
            g.entry((sys, app)).or_default().push((at, f))
        }
    }
    g.into_iter().rev().map(|((sys, app), mut v)| { v.sort_by(|a, b| b.cmp(a)); json!({"matters": true, "app": app, "times": v.len(), "latest": v[0].0, "file": v[0].1,
        "each": v.iter().map(|(at, f)| json!({"at": at, "file": f})).collect::<Vec<_>>(),
        "title": if sys { "Your computer crashed".into() } else { format!("{app} crashed") },
        "explanation": if sys { "The system itself failed and restarted. If it keeps happening, install updates and check the hardware.".into() } else { format!("Only {app} was affected, not your computer.") }}) }).collect()
}
fn folders() -> Vec<std::path::PathBuf> {
    if cfg!(windows) {
        let v = |k: &str| std::env::var_os(k).map(std::path::PathBuf::from);
        let mut o = vec![]; for b in [v("ProgramData"), v("LOCALAPPDATA")].into_iter().flatten() { o.push(b.join(r"Microsoft\Windows\WER\ReportArchive")) }
        o.extend(v("SystemRoot").map(|r| r.join("Minidump"))); o
    } else { ["/var/lib/systemd/coredump", "/var/crash"].iter().map(|p| Path::new(p).into()).collect() }
}
fn kept() -> std::path::PathBuf { crate::state_file().with_file_name(crate::keep::CRASHES.0) }
/// Copies the ones from this week that can be read, before a cleaning program deletes them.
pub fn keep(k: &mut crate::keep::Keep) {
    let since = SystemTime::now().checked_sub(Duration::from_secs(7 * 86_400)).unwrap_or(UNIX_EPOCH);
    for e in folders().into_iter().filter_map(|d| std::fs::read_dir(d).ok()).flatten().flatten() { let n = e.file_name().to_string_lossy().into_owned(); if read(&n).is_some() && e.metadata().and_then(|m| m.modified()).is_ok_and(|t| t >= since) { crate::keep::crash(k, &e.path(), &n) } }
}
/// The start of one report's own text. Only a plain name is accepted, so nothing else can be opened with it.
pub fn text(f: &str) -> Option<String> { if f.contains(['/', '\\']) || f.starts_with('.') { return None } std::fs::read(kept().join(f)).ok().map(|b| String::from_utf8_lossy(&b).into_owned()) }
/// Where a report is, for an agent the person asked to read it. The kept copy first, because a cleaning program can remove the other.
pub fn find(f: &str) -> Option<String> { if f.contains(['/', '\\']) || f.starts_with('.') { return None } std::iter::once(kept()).chain(folders()).map(|d| d.join(f)).find(|p| p.exists()).map(|p| p.display().to_string()) }
pub fn views(v: &[Value]) -> Vec<crate::state::Report> { let t = |v: &Value| v.as_str().unwrap_or("").to_string(); v.iter().map(|r| crate::state::Report { title: t(&r["title"]), explanation: t(&r["explanation"]), app: t(&r["app"]), times: r["times"].as_u64().unwrap_or(1), latest: r["latest"].as_u64().unwrap_or(0), system: r["title"] == "Your computer crashed", file: t(&r["file"]), each: r["each"].as_array().into_iter().flatten().map(|s| crate::state::Seen { at: s["at"].as_u64().unwrap_or(0), file: t(&s["file"]) }).collect() }).collect() }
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
