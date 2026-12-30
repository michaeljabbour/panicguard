//! A whole update, from a click to the new program answering: an old copy, a folder that stands in for GitHub, and a real restart.
#![cfg(feature = "unattended")]
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs, path::{Path, PathBuf}, process::{Child, Command, Stdio}, thread::sleep, time::Duration};
const TG: &str = env!("CARGO_BIN_EXE_theguard");
const NEW: &[u8] = b"the new version";
const EXE: &str = if cfg!(windows) { "theguard.exe" } else { "theguard" };

struct Stage { d: PathBuf, first: Option<Child> }
impl Stage {
    fn new(n: &str) -> Stage { let d = std::env::temp_dir().join(format!("tup-{n}-{}", std::process::id())); fs::remove_dir_all(&d).ok(); for x in ["app", "keep", "release"] { fs::create_dir_all(d.join(x)).unwrap() } fs::copy(TG, d.join("app").join(EXE)).unwrap(); Stage { d, first: None } }
    fn exe(&self) -> PathBuf { self.d.join("app").join(EXE) }
    fn tg(&self) -> Command { let mut c = Command::new(self.exe()); c.env("THEGUARD_FOLDER", self.d.join("keep")).env("THEGUARD_QUIET", "1").env("TG_RELEASE", self.d.join("release")).stdin(Stdio::null()).stderr(Stdio::null()); c }
    fn ask(&self, q: Value) -> Value { serde_json::from_slice(&self.tg().args(["--line", &q.to_string()]).output().unwrap().stdout).unwrap_or(Value::Null) }
    fn answers(&self) -> bool { (0..150).any(|_| { sleep(Duration::from_millis(100)); self.ask(json!({"call": "status"}))["turns"].is_array() }) }
    fn start(&mut self) { self.first = Some(self.tg().arg("--guard").stdout(Stdio::null()).spawn().unwrap()); assert!(self.answers()) }
    fn offer(&self, name: &str, data: &[u8], digest: &str) { let r = self.d.join("release"); fs::write(r.join(name), data).unwrap(); fs::write(r.join("latest"), json!({"draft": false, "prerelease": false, "tag_name": "v99.0.0", "assets": [{"name": name, "size": data.len(), "digest": digest}]}).to_string()).unwrap() }
    /// The first one ends, and another takes its place.
    fn replaced(&mut self) -> bool { let c = self.first.as_mut().unwrap(); (0..150).any(|_| { sleep(Duration::from_millis(100)); c.try_wait().unwrap().is_some() }) && self.answers() }
    fn is_new(&self) -> bool { fs::read(self.exe()).unwrap().ends_with(NEW) }
    fn log(&self) -> String { fs::read_to_string(self.d.join("keep/logs/log.txt")).unwrap_or_default() }
    fn leftovers(&self) -> usize { self.d.join("app").read_dir().unwrap().filter(|e| e.as_ref().unwrap().file_name().to_string_lossy().starts_with(".theguard")).count() }
}
/// The second guard isn't this test's child, so it is found by its file.
impl Drop for Stage { fn drop(&mut self) {
    if let Some(c) = &mut self.first { c.kill().ok(); c.wait().ok(); }
    let mut s = sysinfo::System::new(); s.refresh_processes_specifics(sysinfo::ProcessesToUpdate::All, true, sysinfo::ProcessRefreshKind::nothing().with_exe(sysinfo::UpdateKind::Always)); let app = self.d.join("app"); let real = app.canonicalize().unwrap_or(app.clone());
    for p in s.processes().values() { if p.exe().is_some_and(|e| e.starts_with(&app) || e.starts_with(&real)) { p.kill(); } } sleep(Duration::from_millis(300)); fs::remove_dir_all(&self.d).ok();
} }
fn sum(b: &[u8]) -> String { format!("sha256:{:x}", Sha256::digest(b)) }
/// The download as each system gets it. The new program is the old one with a mark at its end, which both systems ignore when they start it.
fn download(d: &Path, files: &[&str]) -> (String, Vec<u8>) {
    let mut new = fs::read(TG).unwrap(); new.extend_from_slice(NEW); if cfg!(windows) { return ("theguard-99.0.0-windows-x64.exe".into(), new) }
    let stem = "theguard-99.0.0-linux-x64"; for (f, b) in files.iter().map(|f| (*f, b"new".to_vec())).chain([("theguard", new)]) { let f = d.join("make").join(stem).join(f); fs::create_dir_all(f.parent().unwrap()).unwrap(); fs::write(f, b).unwrap() }
    let out = d.join("made.tar.gz"); assert!(Command::new("tar").arg("-C").arg(d.join("make")).arg("-czf").arg(&out).arg(stem).status().unwrap().success()); (format!("{stem}.tar.gz"), fs::read(out).unwrap())
}

#[cfg(target_arch = "x86_64")] #[test] fn an_update_replaces_the_program_and_starts_it() {
    let mut s = Stage::new("whole"); let scripts = ["scripts/connect-agents.py", "integrations/health.py"]; for f in scripts { let f = s.d.join("app").join(f); fs::create_dir_all(f.parent().unwrap()).unwrap(); fs::write(f, "old").unwrap() }
    let (name, data) = download(&s.d, &scripts); s.offer(&name, &data, &sum(&data)); s.start(); assert!(!s.is_new());
    assert_eq!(s.ask(json!({"call": "update", "version": "99.0.0"}))["ok"], true); assert!(s.replaced(), "the new one should answer. First ended: {:?}, new in place: {}, its log: {}", s.first.as_mut().unwrap().try_wait(), s.is_new(), s.log()); assert!(s.is_new());
    if cfg!(target_os = "linux") { for f in scripts { assert!((0..50).any(|_| { sleep(Duration::from_millis(100)); fs::read_to_string(s.d.join("app").join(f)).unwrap() == "new" }), "{f} came with it") } assert!((0..50).any(|_| { sleep(Duration::from_millis(100)); s.leftovers() == 0 })) }
}
#[test] fn a_download_that_isnt_what_was_published_changes_nothing() {
    let mut s = Stage::new("wrong"); let (name, data) = download(&s.d, &[]); s.offer(&name, &data, &sum(b"something else")); s.start(); s.ask(json!({"call": "update", "version": "99.0.0"})); sleep(Duration::from_secs(3));
    assert!(s.first.as_mut().unwrap().try_wait().unwrap().is_none(), "the old one keeps running"); assert!(s.answers() && !s.is_new()); assert_eq!(s.leftovers(), 0);
}
