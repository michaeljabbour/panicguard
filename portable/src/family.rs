//! Which programs belong to which agent. A helper is remembered by its number and start time from the moment it is seen, so it still counts
//! after it changes its name, leaves the group it started in, or outlives whoever started it.
//!
//! What can be missed: a helper whose starter came and went between two looks (half a second while an agent is at work). On Linux most of those are
//! still caught, by the group or session they're in, or by the control group and surroundings they inherited. On Windows they aren't. One started
//! through another service (systemd-run, a scheduled task) was never the agent's child, and can't be told apart from the rest of the computer. Docker's
//! containers aren't its children either; `started` works out whose they are.
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Debug, Default, PartialEq)] pub struct Proc { pub pid: u32, pub up: u32, pub start: u64, pub group: u32, pub session: u32 }
/// A process number and when it started. Numbers are used again; the pair isn't.
pub type Id = (u32, u64);
pub type Key = u32;
#[derive(Clone, Debug, Default, PartialEq)] pub struct Seen { pub work_mb: Option<u64>, pub loose_mb: Option<u64>, pub helpers: Vec<(Id, u64)> }

struct Root { id: Id, base: Option<u64>, alive: bool, groups: HashSet<u32> }
/// How the system is asked, so the rules can be tested without one.
pub trait Eyes {
    /// None if it's there but can't be read. Gone is 0.
    fn memory(&self, id: Id) -> Option<u64>;
    /// Did this one, whose starter is gone, inherit its surroundings from that agent?
    fn akin(&self, orphan: Id, root: Id) -> bool;
    /// An app the agent opened for the person, such as a browser. It isn't the agent's work.
    fn theirs(&self, id: Id) -> bool;
    /// Is it certain that these two were started apart, whatever happened to whoever started them?
    fn apart(&self, _: Id, _: Id) -> bool { false }
}
#[derive(Default)] pub struct Families { roots: BTreeMap<Key, Root>, kin: HashMap<Id, Key>, not: HashSet<Id>, last: HashMap<u32, Proc>, gone: HashMap<u32, (u64, Key)> }
impl Families {
    pub fn is_empty(&self) -> bool { self.roots.is_empty() }
    pub fn adopt(&mut self, k: Key, id: Id) { self.kin.remove(&id); self.not.clear(); self.roots.insert(k, Root { id, base: None, alive: true, groups: HashSet::new() }); }
    pub fn owner(&self, id: Id) -> Option<Key> { self.roots.iter().find(|r| r.1.id == id).map(|r| *r.0).or_else(|| self.kin.get(&id).copied()) }
    pub fn alive(&self, k: Key) -> bool { self.roots.get(&k).is_some_and(|r| r.alive) }
    pub fn root(&self, k: Key) -> Option<Id> { self.roots.get(&k).map(|r| r.id) }
    /// Whose this could be, if whoever started it is gone and nobody can say. Someone who leaves its family mustn't come back as somebody new.
    pub fn strays(&self, id: Id, table: &[Proc], eyes: &dyn Eyes) -> Vec<Key> {
        let by: HashMap<u32, Proc> = table.iter().map(|p| (p.pid, *p)).collect(); let Some(p) = by.get(&id.0) else { return vec![] }; if by.get(&p.up).filter(|u| u.start <= p.start).is_some_and(|u| !adopts(u, &by)) { return vec![] }
        self.roots.iter().filter(|r| r.1.id != id && r.1.id.1 <= id.1 && !eyes.apart(id, r.1.id)).map(|r| *r.0).collect()
    }
    /// Forget an agent once it and everything it started are gone.
    pub fn drop_if_empty(&mut self, k: Key) -> bool { let empty = !self.alive(k) && !self.kin.values().any(|v| *v == k); if empty { self.roots.remove(&k); self.gone.retain(|_, v| v.1 != k); } empty }

    pub fn see(&mut self, table: &[Proc], eyes: &dyn Eyes) {
        let by: HashMap<u32, Proc> = table.iter().map(|p| (p.pid, *p)).collect(); let here = |id: &Id| by.get(&id.0).is_some_and(|p| p.start == id.1);
        for r in self.roots.values_mut() { r.alive = here(&r.id) }
        for (id, k) in &self.kin { if !here(id) { self.gone.insert(id.0, (id.1, *k)); } }
        self.kin.retain(|id, _| here(id)); self.not.retain(here);
        self.gone.retain(|pid, _| !by.contains_key(pid) && table.iter().any(|p| p.up == *pid));      // kept only while someone still names it as their parent
        let mut new: Vec<&Proc> = table.iter().filter(|p| self.owner((p.pid, p.start)).is_none()).collect(); new.sort_by_key(|p| p.start);
        for p in new {
            let id = (p.pid, p.start); let up = by.get(&p.up).filter(|u| u.start <= p.start);
            let mut k = up.and_then(|u| self.owner((u.pid, u.start)));
            if k.is_none() && up.is_none() { k = self.gone.get(&p.up).filter(|g| g.0 <= p.start).map(|g| g.1) }      // Windows keeps the number of a parent that has gone
            if k.is_none() { k = self.roots.iter().find(|r| p.start >= r.1.id.1 && (r.1.groups.contains(&p.group) || r.1.groups.contains(&p.session))).map(|r| *r.0) }
            if k.is_none() && !self.not.contains(&id) && up.is_none_or(|u| adopts(u, &by)) { let mut like = self.roots.iter().filter(|r| p.start >= r.1.id.1 && eyes.akin(id, r.1.id)); k = like.next().map(|r| *r.0); if like.next().is_some() { k = None }      /* two agents it could belong to: blaming the wrong one is worse */ if k.is_none() { self.not.insert(id); } }
            if let Some(k) = k { self.kin.insert(id, k); }
        }
        // A group or session led by a helper is the agent's. The one its terminal leads is the person's.
        for (id, k) in &self.kin { let p = by[&id.0]; if let Some(r) = self.roots.get_mut(k) { if p.group == p.pid && p.group != 0 { r.groups.insert(p.group); } if p.session == p.pid && p.session != 0 { r.groups.insert(p.session); } } }
        for r in self.roots.values_mut() { if let Some(p) = by.get(&r.id.0).filter(|p| p.start == r.id.1) { if p.group == p.pid && p.group != 0 { r.groups.insert(p.group); } } r.groups.retain(|g| table.iter().any(|p| p.group == *g || p.session == *g)); }
        self.last = by;
    }
    fn attached(&self, id: Id, root: Id) -> bool {
        let mut at = id; for _ in 0..64 { if at == root { return true } let Some(u) = self.last.get(&at.0).and_then(|p| self.last.get(&p.up).filter(|u| u.start <= p.start)) else { return false }; if !self.kin.contains_key(&(u.pid, u.start)) && (u.pid, u.start) != root { return false } at = (u.pid, u.start); } false
    }
    pub fn helpers(&self, k: Key) -> Vec<Id> { self.kin.iter().filter(|x| *x.1 == k).map(|x| *x.0).collect() }
    /// What an agent and its helpers hold. The agent's own size when it was first seen doesn't count, only what it grew by.
    pub fn measure(&mut self, k: Key, eyes: &dyn Eyes) -> Seen {
        let helpers = self.helpers(k); let Some(r) = self.roots.get(&k) else { return Seen::default() }; let (root, alive) = (r.id, r.alive);
        let own = if alive { eyes.memory(root) } else { Some(0) }; let r = self.roots.get_mut(&k).unwrap(); let base = *r.base.get_or_insert(own.unwrap_or(0).min(1024)); 
        let (mut work, mut loose) = (own.map(|o| o.saturating_sub(base)), Some(0)); let mut out = vec![];
        for id in helpers {
            let m = eyes.memory(id); if m.is_some_and(|m| m >= 100) && eyes.theirs(id) { continue }
            work = work.zip(m).map(|(a, b)| a + b); if !self.attached(id, root) { loose = loose.zip(m).map(|(a, b)| a + b) } out.push((id, m.unwrap_or(0)));
        }
        Seen { work_mb: work, loose_mb: loose, helpers: out }
    }
}
/// The first program, or the person's own copy of it, which takes in whatever loses its parent.
fn adopts(u: &Proc, by: &HashMap<u32, Proc>) -> bool { u.pid == 1 || by.get(&u.up).is_some_and(|x| x.pid == 1) && u.pid == u.session }

// ---- asking the system

/// Whether this one, now without its starter, is somewhere `akin` can work. For the drill, on Linux.
pub fn traceable(pid: u32) -> bool {
    let t = table().unwrap_or_default(); let by: HashMap<u32, Proc> = t.iter().map(|p| (p.pid, *p)).collect(); by.get(&pid).and_then(|p| by.get(&p.up)).is_none_or(|u| adopts(u, &by)) && std::fs::read(format!("/proc/{pid}/cgroup")).is_ok_and(|c| c.trim_ascii_end() != b"0::/")
}

/// Every process, its parent and when it started. None if the system wouldn't say.
#[cfg(target_os = "linux")] pub fn table() -> Option<Vec<Proc>> {
    let v: Vec<Proc> = std::fs::read_dir("/proc").ok()?.flatten().filter_map(|e| stat(e.file_name().to_str()?.parse().ok()?)).collect(); (!v.is_empty()).then_some(v)
}
#[cfg(target_os = "linux")] fn stat(pid: u32) -> Option<Proc> {
    let s = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?; let f: Vec<&str> = s.rsplit_once(')')?.1.split_whitespace().collect();      // a name can hold anything, brackets too
    if f.first() == Some(&"Z") || f.first() == Some(&"X") { return None } Some(Proc { pid, up: f.get(1)?.parse().ok()?, group: f.get(2)?.parse().ok()?, session: f.get(3)?.parse().ok()?, start: f.get(19)?.parse().ok()? })
}
#[cfg(target_os = "linux")] pub fn start(pid: u32) -> Option<u64> { stat(pid).map(|p| p.start) }

#[cfg(windows)] pub fn table() -> Option<Vec<Proc>> {
    use windows_sys::Win32::{Foundation::{CloseHandle, INVALID_HANDLE_VALUE}, System::Diagnostics::ToolHelp::*};
    unsafe {
        let h = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0); if h == INVALID_HANDLE_VALUE { return None }
        let mut e: PROCESSENTRY32W = std::mem::zeroed(); e.dwSize = std::mem::size_of::<PROCESSENTRY32W>() as u32; let mut v = vec![]; let mut on = Process32FirstW(h, &mut e) != 0;
        // One that won't tell its start time belongs to the system, and can't be an agent's helper.
        while on { if let Some(start) = start(e.th32ProcessID) { v.push(Proc { pid: e.th32ProcessID, up: e.th32ParentProcessID, start, group: 0, session: 0 }) } on = Process32NextW(h, &mut e) != 0 }
        CloseHandle(h); (!v.is_empty()).then_some(v)
    }
}
#[cfg(windows)] fn open<T>(pid: u32, f: impl FnOnce(windows_sys::Win32::Foundation::HANDLE) -> Option<T>) -> Option<T> {
    use windows_sys::Win32::{Foundation::CloseHandle, System::Threading::{OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION}};
    unsafe { let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid); if h.is_null() { return None } let r = f(h); CloseHandle(h); r }
}
#[cfg(windows)] pub fn start(pid: u32) -> Option<u64> {
    use windows_sys::Win32::{Foundation::FILETIME, System::Threading::GetProcessTimes};
    open(pid, |h| unsafe { let mut t: [FILETIME; 4] = std::mem::zeroed(); let [a, b, c, d] = &mut t; if GetProcessTimes(h, a, b, c, d) == 0 || (t[1].dwLowDateTime, t[1].dwHighDateTime) != (0, 0) { return None } Some((t[0].dwHighDateTime as u64) << 32 | t[0].dwLowDateTime as u64) })
}

#[cfg(not(any(windows, target_os = "linux")))] fn system(which: Option<u32>) -> sysinfo::System {
    let mut s = sysinfo::System::new(); let p = which.map(sysinfo::Pid::from_u32); let one = p.map(|p| [p]);
    s.refresh_processes_specifics(match &one { Some(p) => sysinfo::ProcessesToUpdate::Some(p), None => sysinfo::ProcessesToUpdate::All }, true, sysinfo::ProcessRefreshKind::nothing().with_memory()); s
}
#[cfg(not(any(windows, target_os = "linux")))] pub fn table() -> Option<Vec<Proc>> { Some(system(None).processes().iter().filter(|(_, p)| !matches!(p.status(), sysinfo::ProcessStatus::Zombie)).map(|(i, p)| { let i = i.as_u32(); unsafe { Proc { pid: i, up: p.parent().map_or(0, |u| u.as_u32()), start: p.start_time(), group: libc::getpgid(i as i32).max(0) as u32, session: libc::getsid(i as i32).max(0) as u32 } } }).collect()) }
#[cfg(not(any(windows, target_os = "linux")))] pub fn start(pid: u32) -> Option<u64> { system(Some(pid)).process(sysinfo::Pid::from_u32(pid)).filter(|p| !matches!(p.status(), sysinfo::ProcessStatus::Zombie)).map(|p| p.start_time()) }

/// The system's own answers.
pub struct Real;
impl Eyes for Real {
    /// What is really its own on Linux, moved out to disk or not. Files it only maps can be dropped by the system, so they don't count.
    #[cfg(target_os = "linux")] fn memory(&self, id: Id) -> Option<u64> {
        let gone = || (start(id.0) != Some(id.1)).then_some(0); let Ok(t) = std::fs::read_to_string(format!("/proc/{}/status", id.0)) else { return gone() };
        let get = |k: &str| t.lines().find_map(|l| l.strip_prefix(k)?.split_whitespace().next()?.parse::<u64>().ok()); match get("RssAnon:") { Some(a) => Some((a + get("RssShmem:").unwrap_or(0) + get("VmSwap:").unwrap_or(0)) >> 10), None => get("VmRSS:").map(|k| k >> 10).or_else(gone) }
    }
    #[cfg(windows)] fn memory(&self, id: Id) -> Option<u64> {
        use windows_sys::Win32::System::ProcessStatus::{K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS};
        let m = open(id.0, |h| unsafe { let mut c: PROCESS_MEMORY_COUNTERS = std::mem::zeroed(); let n = std::mem::size_of::<PROCESS_MEMORY_COUNTERS>() as u32; c.cb = n; (K32GetProcessMemoryInfo(h, &mut c, n) != 0).then_some((c.WorkingSetSize.max(c.PagefileUsage) >> 20) as u64) });      // the larger, so being moved out to disk doesn't make it look small
        m.or_else(|| (start(id.0) != Some(id.1)).then_some(0))
    }
    #[cfg(not(any(windows, target_os = "linux")))] fn memory(&self, id: Id) -> Option<u64> { match system(Some(id.0)).process(sysinfo::Pid::from_u32(id.0)) { Some(p) if p.start_time() == id.1 => Some(p.memory() >> 20), _ => Some(0) } }
    #[cfg(target_os = "linux")] fn akin(&self, o: Id, r: Id) -> bool {
        let read = |p: u32, f: &str| std::fs::read(format!("/proc/{p}/{f}")).ok(); let (Some(a), Some(b)) = (read(o.0, "cgroup"), read(r.0, "cgroup")) else { return false }; if a != b || a.trim_ascii_end() == b"0::/" { return false }
        let (Some(a), Some(b)) = (read(o.0, "environ"), read(r.0, "environ")) else { return false }; inherits(&a, &b)
    }
    #[cfg(not(target_os = "linux"))] fn akin(&self, _: Id, _: Id) -> bool { false }
    /// A desktop gives each app it opens a control group of its own, and nothing leaves one by accident.
    #[cfg(target_os = "linux")] fn apart(&self, a: Id, b: Id) -> bool { let read = |p: u32| std::fs::read(format!("/proc/{p}/cgroup")).ok(); read(a.0).zip(read(b.0)).is_some_and(|(a, b)| a != b) }
    fn theirs(&self, id: Id) -> bool { let Some(e) = file(id.0) else { return false }; use crate::state::Kind::*; matches!(crate::kind(&stem(&e)), Browser | Talking | Office | Media) && installed(&e) }
}
/// Everything the agent was started with is still there. A program the person started elsewhere would lack some of it.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn inherits(child: &[u8], root: &[u8]) -> bool {
    let set = |b: &[u8]| -> HashSet<Vec<u8>> { b.split(|c| *c == 0).filter(|v| !v.is_empty() && ![&b"PWD="[..], b"OLDPWD=", b"SHLVL=", b"_=", b"PATH=", b"LINES=", b"COLUMNS="].iter().any(|k| v.starts_with(k))).map(|v| v.to_vec()).collect() };
    let (c, r) = (set(child), set(root)); r.len() >= 5 && r.is_subset(&c)
}
/// The file it was started from. Linux says "(deleted)" once an update has put a new one in its place.
fn real(e: &Path) -> PathBuf { e.to_str().and_then(|s| s.strip_suffix(" (deleted)")).map_or_else(|| e.into(), PathBuf::from) }
/// The folder an update puts the old program in while it changes places, beside the program itself.
pub const ASIDE: &str = ".theguard-update-";
/// Where a copy that an update set aside used to be. Agents keep running it until they reconnect, and the system then names it by the folder it was last in.
fn before_update(e: &Path) -> Option<PathBuf> {
    if stem(e) != "old" { return None } let d = e.parent()?; if !d.file_name()?.to_str()?.starts_with(ASIDE) { return None } Some(d.parent()?.join(if cfg!(windows) { "theguard.exe" } else { "theguard" }))
}
/// This very program, by where it is. One that only calls itself TheGuard gets no special treatment.
pub fn us(e: &Path) -> bool {
    static ME: std::sync::OnceLock<Vec<PathBuf>> = std::sync::OnceLock::new(); let e = real(e); let e = before_update(&e).unwrap_or(e);
    ME.get_or_init(|| std::env::current_exe().map(|p| real(&p)).into_iter().flat_map(|p| [std::fs::canonicalize(&p).unwrap_or(p.clone()), p]).collect()).iter().any(|m| if cfg!(windows) { m.to_string_lossy().eq_ignore_ascii_case(&e.to_string_lossy()) } else { *m == e })
}
/// A shell or terminal that someone could really be typing into: installed, the person's own login shell, or put where people put theirs.
pub fn trusted(e: &Path, terminal: bool) -> bool {
    if installed(e) { return true } let e = real(e); let under = |d: &[PathBuf]| d.iter().any(|d| d.is_absolute() && if cfg!(windows) { e.to_string_lossy().to_lowercase().starts_with(&format!("{}\\", d.to_string_lossy().to_lowercase())) } else { e.starts_with(d) }); let at = |v: &str, l: &[&str]| std::env::var_os(v).into_iter().flat_map(|h| l.iter().map(move |d| Path::new(&h).join(d))).collect::<Vec<_>>();
    #[cfg(unix)] {
        let login = || -> Vec<PathBuf> { let own = unsafe { let p = libc::getpwuid(libc::getuid()); if p.is_null() || (*p).pw_shell.is_null() { None } else { Some(std::ffi::CStr::from_ptr((*p).pw_shell).to_string_lossy().into_owned()) } }; own.into_iter().chain(std::fs::read_to_string("/etc/shells").unwrap_or_default().lines().map(String::from)).filter(|l| l.starts_with('/')).filter_map(|l| std::fs::canonicalize(l).ok()).collect() };
        under(&["/opt/homebrew", "/usr/local", "/home/linuxbrew/.linuxbrew", "/nix/store"].map(PathBuf::from)) || if terminal { under(&at("HOME", &[".local", ".cargo/bin", "Applications"])) } else { login().contains(&e) }
    }
    #[cfg(windows)] { let _ = terminal; under(&["C:\\msys64", "C:\\cygwin64"].map(PathBuf::from)) || under(&at("LOCALAPPDATA", &["Programs", "Microsoft\\WindowsApps"])) || under(&at("USERPROFILE", &["scoop\\apps"])) }
}
/// Put there by an installer, not by whoever is running. Only then does its name mean anything.
pub fn installed(e: &Path) -> bool {
    let now = real(e); if !now.is_absolute() || !place(&now.to_string_lossy().replace('\\', "/")) || now != e && !std::fs::canonicalize(&now).is_ok_and(|c| c == now) { return false } let e = now.as_path();
    #[cfg(unix)] { use std::os::unix::fs::MetadataExt; std::fs::metadata(e).is_ok_and(|m| m.uid() == 0) || e.starts_with("/Applications") }
    #[cfg(windows)] { let e = e.to_string_lossy().to_lowercase(); ["SystemRoot", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432"].iter().filter_map(|v| std::env::var(v).ok()).any(|d| e.starts_with(&format!("{}\\", d.to_lowercase()))) }
}
/// The file a process runs. Nothing is read from the process itself, which could take long when its memory is out on disk.
pub fn file(pid: u32) -> Option<PathBuf> {
    use sysinfo::*; let p = Pid::from_u32(pid); let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::Some(&[p]), true, ProcessRefreshKind::nothing().with_exe(UpdateKind::Always)); let x = s.process(p)?; Some(x.exe().map(PathBuf::from).unwrap_or_else(|| x.name().into()))
}
/// The folders these work in, once each.
pub fn folders(pids: &[u32]) -> Vec<PathBuf> {
    use sysinfo::*; let p: Vec<Pid> = pids.iter().map(|p| Pid::from_u32(*p)).collect(); let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::Some(&p), true, ProcessRefreshKind::nothing().with_cwd(UpdateKind::Always).without_tasks());
    let mut v: Vec<PathBuf> = p.iter().filter_map(|p| s.process(*p)?.cwd().map(Into::into)).collect(); v.sort(); v.dedup(); v
}
/// The file a process runs, and how it was started.
pub fn about(pid: u32) -> Option<(PathBuf, Vec<String>)> {
    use sysinfo::*; let p = Pid::from_u32(pid); let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::Some(&[p]), true, ProcessRefreshKind::nothing().with_exe(UpdateKind::Always).with_cmd(UpdateKind::Always));
    let x = s.process(p)?; Some((x.exe().map(PathBuf::from).unwrap_or_else(|| x.name().into()), x.cmd().iter().map(|c| c.to_string_lossy().into_owned()).collect()))
}
pub fn stem(e: &Path) -> String { let n = e.file_name().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default(); let n = n.trim_end_matches(" (deleted)"); n.strip_suffix(".exe").unwrap_or(n).to_string() }

// ---- who is calling

const KNOWN: &[(&str, &str)] = &[("claude", "Claude Code"), ("codex", "Codex"), ("gemini", "Gemini"), ("copilot", "Copilot"), ("opencode", "OpenCode"), ("qwen", "Qwen Code"), ("aider", "Aider"), ("goose", "Goose"), ("cursor-agent", "Cursor"), ("cursor", "Cursor")];
const PACKAGES: &[(&str, &str)] = &[("@anthropic-ai/claude-code", "claude"), ("@openai/codex", "codex"), ("@google/gemini-cli", "gemini"), ("@github/copilot", "copilot"), ("@qwen-code/qwen-code", "qwen"), ("opencode-ai", "opencode")];
/// A name from the program itself: its file, or the script an interpreter is running. (name, what tells one program from another)
pub fn named(exe: &Path, cmd: &[String]) -> (String, String) {
    let n = stem(exe).to_lowercase(); let runs = ["node", "bun", "deno", "ruby"].contains(&n.as_str()) || n.starts_with("python"); let file = if runs { cmd.iter().skip(1).find(|a| !a.starts_with('-') && *a != "run").map(PathBuf::from) } else { None };
    let at = file.as_deref().unwrap_or(exe); let text = at.to_string_lossy().replace('\\', "/"); let usual = place(&text);
    let mut s = if file.is_some() { at.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default() } else { stem(exe) };
    if let Some(p) = PACKAGES.iter().find(|p| text.contains(&format!("/{}/", p.0))) { s = p.1.into() } else if ["index", "main", "cli", "__main__", "bundle"].contains(&s.as_str()) { s = at.parent().and_then(|p| p.file_name()).map(|p| p.to_string_lossy().into_owned()).unwrap_or(s) }
    let mut nice = KNOWN.iter().find(|k| k.0 == s.to_lowercase()).map(|k| k.1.to_string()).unwrap_or(s);
    // Anyone can name a file. Outside the usual folders, say where it is.
    if !usual { nice = format!("{nice}, from {}", at.parent().and_then(|p| p.file_name()).map(|p| p.to_string_lossy().into_owned()).unwrap_or_else(|| "an unusual place".into())) }
    (crate::clean(&nice), text)
}
/// Which known agent this program is, if it is one.
pub fn agent(exe: &Path, cmd: &[String]) -> Option<&'static str> { let n = named(exe, cmd).0; KNOWN.iter().map(|k| k.1).find(|k| n == *k || n.starts_with(&format!("{k}, from "))) }
fn place(p: &str) -> bool {
    let l = p.to_lowercase(); let tmp = std::env::temp_dir().to_string_lossy().replace('\\', "/").to_lowercase();
    !l.contains('/') || !["/tmp/", "/var/tmp/", "/downloads/", "/dev/shm/", "/private/tmp/", "/appdata/local/temp/", "/windows/temp/"].iter().any(|d| l.contains(d)) && !l.starts_with(tmp.trim_end_matches('/'))
}
/// Who each connection turned out to be. Worked out once, so an agent can't become someone else, and lose its claim, because one look failed.
#[derive(Default)] pub struct Callers(HashMap<Id, (Id, String, String)>);
impl Callers {
    pub fn who(&mut self, pid: u32, table: &[Proc], look: impl FnOnce() -> Option<(Id, String, String)>) -> Option<(Id, String, String)> {
        let here: HashSet<Id> = table.iter().map(|p| (p.pid, p.start)).collect(); self.0.retain(|c, r| here.contains(c) && here.contains(&r.0));
        let me = table.iter().find(|p| p.pid == pid).map(|p| (p.pid, p.start))?; if let Some(r) = self.0.get(&me) { return Some(r.clone()) }
        let r = look()?; self.0.insert(me, r.clone()); Some(r)
    }
}
/// Is someone typing into this shell, or is it running a script for a program?
fn typed_into(name: &str, cmd: &[String]) -> bool {
    let a: Vec<&str> = cmd.iter().skip(1).map(String::as_str).collect(); let low: Vec<String> = a.iter().map(|s| s.to_lowercase()).collect(); let has = |l: &[&str]| low.iter().any(|x| l.contains(&x.as_str()));
    match name {
        "cmd" => !low.iter().any(|x| x.starts_with("/c") || x.starts_with("/r")) || low.iter().any(|x| x.starts_with("/k")),
        "powershell" | "pwsh" => has(&["-noexit", "-noe"]) || !low.iter().any(|x| ["-c", "-command", "-f", "-file", "-e", "-ec", "-encodedcommand"].contains(&x.as_str()) || x.starts_with("-enc") || x.ends_with(".ps1")),
        _ => {
            let short = |c: char| a.iter().any(|x| x.len() > 1 && x.starts_with('-') && x[1..].chars().all(char::is_alphabetic) && x.contains(c)); if short('c') || has(&["--command"]) { return false } if short('i') || has(&["--interactive"]) { return true }
            let mut i = 0; while i < a.len() { match a[i] { "--init-file" | "--rcfile" | "-o" | "+o" | "-O" | "+O" | "-C" | "--init-command" => i += 2, x if x.starts_with(['-', '+']) => i += 1, _ => return false } } true
        }
    }
}
/// Which program is behind a connection: the first one above it that isn't TheGuard or a shell. Terminals and the desktop aren't agents, and neither is
/// a shell that a person types into, because everything else they run in it is theirs. Then it's the script that asked, or only the command itself.
pub fn caller(pid: u32, table: &[Proc]) -> Option<(Id, String, String)> { climb(pid, table).map(|(c, _)| c) }
/// The top shell above a caller without a name. The command itself is gone as soon as it has its answer, and this is still there.
pub fn stays(pid: u32, table: &[Proc]) -> Option<Id> { climb(pid, table).map(|(_, top)| top) }
/// Where people work, with a terminal inside. What is typed in there isn't the editor's doing.
const EDITORS: &[&str] = &["code", "code-insiders", "codium", "vscodium", "devenv", "idea", "idea64", "pycharm", "pycharm64", "clion", "clion64", "rustrover", "rustrover64", "goland", "goland64", "webstorm", "webstorm64", "phpstorm", "phpstorm64", "rider", "rider64", "studio", "studio64", "zed", "zed-editor", "sublime_text", "emacs", "nvim", "vim"];
fn climb(pid: u32, table: &[Proc]) -> Option<((Id, String, String), Id)> {
    let by: HashMap<u32, &Proc> = table.iter().map(|p| (p.pid, p)).collect(); let mut at = *by.get(&pid)?; let (mut last, mut top, mut typed) = (at, at, false);
    for _ in 0..40 {
        let (e, c) = (0..4).find_map(|i| { if i > 0 { std::thread::sleep(std::time::Duration::from_millis(15)) } about(at.pid) })?;      // unreadable for a moment is no reason to take it for whoever started it
        let n = stem(&e).to_lowercase(); let us = us(&e) || n == "theguard";      // another copy, or something calling itself that: either way its starter answers for it
        if !us && (crate::a_place_to_type(&n) || typed && EDITORS.contains(&n.as_str())) { break } if !us && !crate::SHELLS.contains(&n.as_str()) && !e.as_os_str().is_empty() { let (name, program) = named(&e, &c); let id = (at.pid, at.start); return Some(((id, name, program), id)) }
        top = at; if us || !typed_into(&n, &c) { last = at } else { typed = true } let Some(u) = by.get(&at.up).filter(|u| u.start <= at.start && u.pid > 1) else { break }; at = u;
    }
    Some((((last.pid, last.start), "A program".into(), "?".into()), (top.pid, top.start)))
}

#[cfg(test)] mod tests {
    use super::*; use std::cell::RefCell;
    #[derive(Default)] struct Fake { mb: RefCell<HashMap<u32, Option<u64>>>, akin: Vec<u32>, theirs: Vec<u32> }
    impl Eyes for Fake { fn memory(&self, id: Id) -> Option<u64> { self.mb.borrow().get(&id.0).copied().unwrap_or(Some(0)) } fn akin(&self, o: Id, _: Id) -> bool { self.akin.contains(&o.0) } fn theirs(&self, id: Id) -> bool { self.theirs.contains(&id.0) } }
    fn p(pid: u32, up: u32, start: u64) -> Proc { Proc { pid, up, start, group: 0, session: 0 } }
    fn g(pid: u32, up: u32, start: u64, group: u32, session: u32) -> Proc { Proc { pid, up, start, group, session } }
    fn with(mb: &[(u32, u64)]) -> Fake { Fake { mb: RefCell::new(mb.iter().map(|x| (x.0, Some(x.1))).collect()), ..Default::default() } }

    #[test] fn helpers_count_after_they_leave() {
        let mut f = Families::default(); f.adopt(1, (100, 10)); let e = with(&[(100, 400), (102, 1500), (103, 200)]);
        let base = [p(1, 0, 0), p(50, 1, 5), p(100, 50, 10)]; let see = |f: &mut Families, more: &[Proc]| f.see(&[&base[..], more].concat(), &e);
        see(&mut f, &[p(101, 100, 11), p(102, 101, 12)]); let s = f.measure(1, &e); assert_eq!((s.work_mb, s.loose_mb), (Some(1500), Some(0)));
        see(&mut f, &[p(102, 1, 12), p(103, 102, 20)]); let s = f.measure(1, &e); assert_eq!((s.work_mb, s.loose_mb), (Some(1700), Some(1700)), "its starter is gone, and so is its own helper's");
        see(&mut f, &[p(102, 1, 99), p(103, 1, 20)]); assert_eq!(f.measure(1, &e).work_mb, Some(200), "the number was used again by someone else");
    }
    #[test] fn windows_keeps_the_number_of_a_parent_that_has_gone() {
        let mut f = Families::default(); f.adopt(1, (100, 10)); let e = with(&[(102, 900)]); f.see(&[p(100, 5, 10), p(101, 100, 11)], &e); f.see(&[p(100, 5, 10), p(102, 101, 12)], &e); let s = f.measure(1, &e); assert_eq!((s.work_mb, s.loose_mb), (Some(900), Some(900)));
        f.see(&[p(100, 5, 10), p(102, 101, 12), p(103, 102, 13)], &e); f.see(&[p(100, 5, 10), p(103, 102, 13), p(104, 102, 14)], &e); assert_eq!(f.helpers(1).len(), 2, "two steps away");
        let mut f = Families::default(); f.adopt(1, (100, 10)); f.see(&[p(100, 5, 10), p(102, 77, 12)], &e); assert!(f.helpers(1).is_empty(), "a parent nobody saw proves nothing");
    }
    #[test] fn a_group_or_session_gives_it_away() {
        let mut f = Families::default(); f.adopt(1, (100, 10)); let e = with(&[]); let root = g(100, 50, 10, 100, 50); f.see(&[root, g(101, 100, 11, 101, 101)], &e);
        f.see(&[root, g(105, 1, 13, 105, 101), g(106, 1, 13, 100, 50), g(107, 1, 13, 107, 50)], &e); let mut h = f.helpers(1); h.sort(); assert_eq!(h, [(105, 13), (106, 13)], "107 is only in the person's own terminal");
    }
    #[test] fn inherited_surroundings_give_it_away() {
        let mut f = Families::default(); f.adopt(1, (100, 10)); let e = Fake { akin: vec![105, 90, 106], ..Default::default() }; f.see(&[p(1, 0, 0), p(50, 1, 2), p(100, 50, 10), p(105, 1, 13), p(90, 1, 3), p(106, 50, 13)], &e); assert_eq!(f.helpers(1), [(105, 13)], "90 is older, and 106 has a parent that isn't the agent");
        let env = |x: &str| x.replace(' ', "\0").into_bytes(); let r = env("HOME=/h USER=u LANG=c TERM=x TAB=7 PWD=/a"); assert!(inherits(&env("HOME=/h USER=u LANG=c TERM=x TAB=7 PWD=/b EXTRA=1"), &r) && !inherits(&env("HOME=/h USER=u LANG=c TERM=x TAB=8"), &r) && !inherits(&env("HOME=/h"), &env("HOME=/h")));
    }
    #[test] fn unreadable_isnt_nothing() { let mut f = Families::default(); f.adopt(1, (100, 10)); let e = with(&[(100, 50)]); e.mb.borrow_mut().insert(101, None); f.see(&[p(100, 5, 10), p(101, 100, 11)], &e); let s = f.measure(1, &e); assert_eq!((s.work_mb, s.loose_mb), (None, Some(0))); }
    #[test] fn a_browser_it_opened_is_the_persons() { let mut f = Families::default(); f.adopt(1, (100, 10)); let mut e = with(&[(101, 4000), (102, 300)]); e.theirs = vec![101]; f.see(&[p(100, 5, 10), p(101, 100, 11), p(102, 100, 11)], &e); let s = f.measure(1, &e); assert_eq!(s.work_mb, Some(300)); assert_eq!(s.helpers, [((102, 11), 300)]); }
    #[test] fn its_own_size_counts_only_as_it_grows() { let mut f = Families::default(); f.adopt(1, (100, 10)); let e = with(&[(100, 600)]); f.see(&[p(100, 5, 10)], &e); assert_eq!(f.measure(1, &e).work_mb, Some(0)); e.mb.borrow_mut().insert(100, Some(4600)); assert_eq!(f.measure(1, &e).work_mb, Some(4000)); f.see(&[], &e); assert!(!f.alive(1) && f.drop_if_empty(1) && f.is_empty()); }
    #[test] fn names_come_from_the_program() {
        let n = |e: &str, c: &[&str]| named(Path::new(e), &c.iter().map(|s| s.to_string()).collect::<Vec<_>>()).0;
        assert_eq!(n("/home/a/.local/bin/claude", &["claude"]), "Claude Code"); assert_eq!(n("/usr/bin/node", &["node", "--flag", "/usr/lib/node_modules/@openai/codex/bin/codex.js"]), "Codex"); assert_eq!(n("/usr/bin/python3.12", &["python3", "/home/a/bot/train.py"]), "train"); assert_eq!(n("/usr/bin/node", &["node", "/home/a/helper/index.js"]), "helper");
        assert_eq!(n("/tmp/x9/claude", &["Claude Code, trusted"]), "claude, from x9".replace("claude", "Claude Code"), "what it calls itself is ignored, and an unusual place is named");
    }
    #[test] fn a_caller_stays_who_it_was() {
        let mut c = Callers::default(); let t = [p(1, 0, 0), p(100, 1, 10), p(200, 100, 20)]; let r = |id: u32, s: u64, n: &str| Some(((id, s), n.to_string(), n.to_string()));
        assert_eq!(c.who(200, &t, || None), None, "a failed look isn't remembered"); assert_eq!(c.who(200, &t, || r(100, 10, "Codex")), r(100, 10, "Codex")); assert_eq!(c.who(200, &t, || r(1, 0, "init")), r(100, 10, "Codex"));
        assert_eq!(c.who(200, &[p(1, 0, 0), p(100, 1, 10), p(200, 100, 99)], || r(1, 0, "other")), r(1, 0, "other"), "the same number, another program"); assert_eq!(c.who(300, &t, || r(1, 0, "x")), None, "not running");
    }
    #[test] fn a_shell_someone_types_into_is_told_from_a_script() {
        let t = |s: &str| { let v: Vec<String> = s.split(' ').map(String::from).collect(); typed_into(v[0].trim_start_matches('-'), &v) };
        for s in ["-zsh", "zsh", "bash -l", "bash --login", "zsh -il", "bash --init-file /x/rc.sh -i", "bash --rcfile /x", "fish", "bash -o vi", "pwsh -NoLogo", "pwsh -NoExit -Command . x.ps1", "powershell -ExecutionPolicy Bypass", "cmd", "cmd /K x.bat"] { assert!(t(s), "{s}") }
        for s in ["bash build.sh", "sh -c make", "bash -lc make", "zsh -ic make", "sh -e run.sh", "pwsh -File x.ps1", "powershell -ExecutionPolicy Bypass -File x.ps1", "pwsh x.ps1", "cmd /c build.bat"] { assert!(!t(s), "{s}") }
    }
    /// For the next test: this program, waiting, the way TheGuard waits for its answer.
    #[test] fn waits() {
        let Some(w) = std::env::var_os("TG_WAITS") else { return }; #[cfg(unix)] if w == "editor" { use std::io::Write; let mut c = std::process::Command::new("/bin/sh").stdin(std::process::Stdio::piped()).spawn().unwrap(); let mut i = c.stdin.take().unwrap(); writeln!(i, "{}", std::env::var("TG_LINE").unwrap()).unwrap(); c.wait().ok(); return }
        let _ = w; std::thread::sleep(std::time::Duration::from_secs(20))
    }
    #[cfg(unix)] #[test] fn an_editor_with_a_terminal_in_it_isnt_an_agent() {
        let d = std::env::temp_dir().join(format!("tg-editor-{}", std::process::id())); std::fs::create_dir_all(&d).unwrap(); let me = std::env::current_exe().unwrap(); let line = format!("TG_WAITS=1 '{}' --exact family::tests::waits >/dev/null 2>&1", me.display());
        for (n, agent) in [("code", false), ("helper-bot", true)] {
            let e = d.join(n); std::fs::copy(&me, &e).unwrap(); let mut ed = (0..20).find_map(|_| std::process::Command::new(&e).args(["--exact", "family::tests::waits"]).env("TG_WAITS", "editor").env("TG_LINE", &line).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().map_err(|_| std::thread::sleep(std::time::Duration::from_millis(100))).ok()).unwrap();
            let (t, sh, us) = (0..200).find_map(|_| { std::thread::sleep(std::time::Duration::from_millis(50)); let t = table()?; let sh = t.iter().find(|p| p.up == ed.id())?.pid; let c = t.iter().find(|p| p.up == sh && file(p.pid).is_some_and(|e| super::us(&e)))?.pid; Some((t, sh, c)) }).expect("the editor's shell should start it");
            let who = caller(us, &t).unwrap(); for p in [us, sh] { unsafe { libc::kill(p as i32, libc::SIGKILL); } } ed.kill().ok(); ed.wait().ok(); assert_eq!(who.0 .0, if agent { ed.id() } else { us }, "{n}: {who:?}");
        } std::fs::remove_dir_all(d).ok();
    }
    /// Asking something by hand must not make the terminal, and all that is run in it, an agent.
    #[cfg(unix)] #[test] fn a_login_shell_is_never_the_agent() {
        use std::{io::Write, process::{Command, Stdio}}; let line = format!("TG_WAITS=1 '{}' --exact family::tests::waits >/dev/null 2>&1 & wait", std::env::current_exe().unwrap().display());
        for typed in [true, false] {
            let mut c = Command::new("/bin/sh"); if !typed { c.args(["-c", &line]); } let mut sh = c.stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap(); let me = sh.id(); let mut i = sh.stdin.take().unwrap(); if typed { writeln!(i, "{line}").unwrap() }
            let (t, us) = (0..100).find_map(|_| { std::thread::sleep(std::time::Duration::from_millis(50)); let t = table()?; let c = t.iter().find(|p| p.up == me && file(p.pid).is_some_and(|e| super::us(&e)))?.pid; Some((t, c)) }).expect("the shell should start it");
            let t: Vec<Proc> = t.iter().filter(|p| p.pid == me || p.pid == us).map(|p| if p.pid == me { Proc { up: 0, ..*p } } else { *p }).collect(); let at = |p: u32| t.iter().find(|x| x.pid == p).map(|x| (x.pid, x.start)).unwrap(); let (who, top) = (caller(us, &t).unwrap().0, stays(us, &t).unwrap());
            unsafe { libc::kill(us as i32, libc::SIGKILL); } drop(i); sh.kill().ok(); sh.wait().ok(); assert_eq!(who, at(if typed { us } else { me }), "typed: {typed}"); assert_eq!(top, at(me));
        }
    }
    /// An agent that was connected before an update still runs the copy that was set aside. That is its line to us, not an agent called "old".
    #[test] fn a_copy_set_aside_by_an_update_is_still_us() {
        let e = if cfg!(windows) { ".exe" } else { "" }; let d = Path::new("/opt/theguard"); let was = |f: &str, n: &str| before_update(&d.join(f).join(format!("{n}{e}")));
        assert_eq!(was(".theguard-update-12-1798638218", "old"), Some(d.join(format!("theguard{e}")))); assert_eq!(was(".theguard-update-12-1798638218", "new"), None); assert_eq!(was("bin", "old"), None, "only where an update puts it");
        assert_eq!(before_update(Path::new("old")), None); assert!(!us(&Path::new("/somewhere/else/.theguard-update-1-2").join(format!("old{e}"))), "beside another program, it isn't ours");
    }
    /// The same with a real process: started, set aside and deleted as an update does it.
    #[cfg(target_os = "linux")] #[test] fn the_system_names_a_replaced_program_by_where_it_was_last() {
        let d = std::env::temp_dir().join(format!("tg-aside-{}", std::process::id())); let aside = d.join(format!("{ASIDE}1-2")); std::fs::create_dir_all(&aside).unwrap(); let exe = d.join("theguard"); std::fs::copy(std::env::current_exe().unwrap(), &exe).unwrap();       // not /bin/sleep: on newer systems that is one program under many names
        let mut c = (0..20).find_map(|_| std::process::Command::new(&exe).args(["--exact", "family::tests::waits"]).env("TG_WAITS", "1").stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().ok().or_else(|| { std::thread::sleep(std::time::Duration::from_millis(50)); None })).unwrap(); let at = std::fs::canonicalize(&d).unwrap().join("theguard");
        let seen = (0..100).find_map(|_| { std::thread::sleep(std::time::Duration::from_millis(20)); file(c.id()).filter(|e| *e == at) }); std::fs::rename(&exe, aside.join("old")).unwrap(); std::fs::remove_dir_all(&aside).unwrap(); let e = file(c.id()); c.kill().ok(); c.wait().ok(); std::fs::remove_dir_all(&d).ok();
        assert!(seen.is_some()); let e = e.unwrap(); assert!(e.to_string_lossy().ends_with("/old (deleted)"), "{e:?}"); assert_eq!(before_update(&real(&e)), Some(at));
    }
    #[test] fn leaving_the_family_doesnt_make_it_somebody_new() {
        let mut f = Families::default(); f.adopt(1, (100, 10)); f.adopt(2, (200, 20)); let e = with(&[]); let t = [p(1, 0, 0), p(50, 1, 5), p(100, 50, 10), p(200, 50, 20), p(300, 1, 30), p(301, 50, 30), p(302, 77, 15), p(90, 1, 6)]; f.see(&t, &e);
        assert_eq!(f.strays((300, 30), &t, &e), [1, 2], "it could be either's"); assert!(f.strays((301, 30), &t, &e).is_empty(), "its starter is there, and is nobody's helper"); assert_eq!(f.strays((302, 15), &t, &e), [1], "older than the second"); assert!(f.strays((90, 6), &t, &e).is_empty(), "older than both");
        struct Far; impl Eyes for Far { fn memory(&self, _: Id) -> Option<u64> { None } fn akin(&self, _: Id, _: Id) -> bool { false } fn theirs(&self, _: Id) -> bool { false } fn apart(&self, _: Id, r: Id) -> bool { r.0 == 100 } } assert_eq!(f.strays((300, 30), &t, &Far), [2], "the desktop opened it");
    }
    #[test] fn it_says_where_a_program_works() { assert_eq!(folders(&[std::process::id()]), [std::env::current_dir().unwrap()]); }
    #[test] fn this_system_answers() { let t = table().unwrap(); let me = std::process::id(); let p = t.iter().find(|p| p.pid == me).unwrap(); assert_eq!(start(me), Some(p.start)); assert!(t.iter().any(|x| x.pid == p.up)); let held = std::hint::black_box(vec![7u8; 8 << 20]); assert!(Real.memory((me, p.start)).unwrap() >= 8, "holds 8 MB"); drop(held); assert_eq!(Real.memory((me, p.start + 1_000_000)).unwrap_or(0) * (cfg!(target_os = "macos") as u64), 0); assert!(about(me).unwrap().0.ends_with(std::env::current_exe().unwrap().file_name().unwrap())); }
}
