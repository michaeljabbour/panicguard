//! What runs inside Docker and the engines that speak its language. From outside they are one program, or a virtual machine, that uses a lot of memory.
//! This only ever asks: every request is a GET on the engine's own private line on this computer. `DOCKER_HOST` is never followed, because it can lead to another computer.
//! The same rules are in `Sources/TheGuardCore/Watching/Containers.swift`.
use crate::{insight::Place, ui::finish::size};
use serde_json::Value;
use std::{collections::HashMap, io::{Read, Write}, path::{Path, PathBuf}, sync::Mutex, thread, time::{Duration, Instant}};

#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub enum State { Running, Paused, Restarting }
/// One container. `None` is always "it didn't say", never zero. `share` is how many processors it kept busy since the last look.
#[derive(Clone, Debug, PartialEq)] pub struct Container { pub name: String, pub project: Option<String>, pub image: String, pub state: State, pub sick: bool, pub bytes: Option<u64>, pub limit: Option<u64>, pub share: Option<f64>, pub session: Option<String>, places: Vec<String> }
/// `held` is what the engine's virtual machine takes from this computer, when it runs in one that can be seen. `shared` is when Linux on Windows runs in the same one, so quitting the engine may not end it.
#[derive(Clone, Debug, PartialEq)] pub struct Engine { pub name: String, pub total: u64, pub cpus: u64, pub held: Option<u64>, pub shared: bool, pub all: Vec<Container>, pub more: usize }

fn clean(s: &str, n: usize) -> String { s.chars().filter(|c| c.is_ascii_alphanumeric() || "_.:/@-".contains(*c)).take(n).collect() }
const MOST: usize = 40;

impl Container {
    pub fn title(&self) -> String { match &self.project { Some(p) => format!("{} \u{b7} {p}", self.name), None => self.name.clone() } }
    /// Close enough to its own limit that the engine may stop a program in it.
    pub fn tight(&self) -> bool { self.bytes.zip(self.limit).is_some_and(|(b, l)| l > 0 && b as f64 >= l as f64 * 0.9) }
    pub fn matters(&self) -> bool { self.state == State::Restarting || self.sick || self.tight() }
    pub fn words(&self) -> String {
        let mut w = vec![self.image.clone()]; if self.state == State::Paused { w.push("paused".into()) }
        if let Some(c) = self.share.filter(|c| *c >= 0.1) { w.push(format!("{c:.1} processors busy")) }
        if let (Some(l), false) = (self.limit, self.tight()) { w.push(format!("limited to {}", size(l >> 20))) }
        if let Some(s) = &self.session { w.push(format!("same folder as {s}")) }
        let mut s = w.join(", ") + ".";
        if self.state == State::Restarting { s += " It keeps stopping and starting again." }
        if self.tight() { s += &format!(" It is close to its own limit of {}, and programs in it can be stopped there.", size(self.limit.unwrap_or(0) >> 20)) }
        if self.sick { s += " Its own health check is failing." } s
    }
}
impl Engine {
    #[allow(dead_code)] pub fn sample() -> Engine {
        let c = |name: &str, project: &str, image: &str, mb: u64, limit: Option<u64>, share, session: Option<&str>| Container { name: name.into(), project: Some(project.into()), image: image.into(), state: State::Running, sick: false, bytes: Some(mb << 20), limit: limit.map(|l| l << 20), share, session: session.map(Into::into), places: vec![] };
        Engine { name: "Docker".into(), total: 8 << 30, cpus: 4, held: Some(6900 << 20), shared: false, more: 0, all: vec![c("worker", "site", "site-worker", 489, Some(512), Some(1.4), Some("site \u{b7} Codex")), c("db", "site", "postgres:16", 640, None, Some(0.2), Some("site \u{b7} Codex")), c("cache", "notes", "redis:7", 44, None, None, None)] }
    }
    pub fn used(&self) -> u64 { self.all.iter().filter_map(|c| c.bytes).sum() }
    /// The one to look at first: whichever holds the most.
    pub fn top(&self) -> Option<&Container> { self.all.iter().filter(|c| c.bytes.is_some()).max_by_key(|c| c.bytes) }
    /// Containers have filled most of what the engine's own machine was given, while the computer may have plenty.
    pub fn full(&self) -> bool { self.held.is_some() && self.total > 0 && self.used() as f64 >= self.total as f64 * 0.85 }
    pub fn words(&self) -> String {
        if self.all.is_empty() { return match self.held.filter(|h| *h >= 1 << 30) { Some(h) if self.shared => format!("No container is running. The machine {} shares with WSL holds {}.", self.name, size(h >> 20)), Some(h) => format!("No container is running, but {} holds {}. Quitting it gives that back.", self.name, size(h >> 20)), None => format!("{} is open. No container is running.", self.name) } }
        let n = self.all.len() + self.more; let mut s = format!("{} {} {}", if n == 1 { "1 container".into() } else { format!("{n} containers") }, if n == 1 { "uses" } else { "use" }, size(self.used() >> 20));
        if let Some(h) = self.held.filter(|h| *h >= 1 << 30 && *h >= self.used() * 3 / 2) { s += &if self.shared { format!(", but the machine {} shares with WSL holds {} of this computer\u{2019}s memory", self.name, size(h >> 20)) } else { format!(", but {} holds {} of this computer\u{2019}s memory. Quitting it gives all of that back, and stops them", self.name, size(h >> 20)) } } s += ".";
        if self.full() { s += &format!(" That is most of the {} {} may use. Programs in them can be stopped even while this computer has room.", size(self.total >> 20), self.name) } s
    }
    /// For a notice that already names the engine: which part of it is responsible.
    pub fn blame(&self) -> Option<String> {
        let t = self.top()?; let b = t.bytes?; if b < 256 << 20 { return None } Some(format!("In {}, {} uses the most, {}.", self.name, t.title(), size(b >> 20)))
    }
    pub fn json(&self) -> Value { serde_json::json!({"engine": self.name, "memory_mb": self.used() >> 20, "held_mb": self.held.map(|h| h >> 20), "may_use_mb": self.total >> 20, "processors": self.cpus, "summary": self.words(), "containers": self.all.iter().map(|c| serde_json::json!({"name": c.name, "project": c.project, "image": c.image, "state": format!("{:?}", c.state).to_lowercase(), "memory_mb": c.bytes.map(|b| b >> 20), "limit_mb": c.limit.map(|b| b >> 20), "processors": c.share.map(|c| (c * 10.0).round() / 10.0), "matters": c.matters(), "says": c.words()})).collect::<Vec<_>>()}) }
}

// ---- reading what an engine says. Nothing here looks at the computer

/// Memory without the files it only keeps at hand, the way Docker's own tools count it.
fn memory(s: &Value) -> Option<u64> {
    let m = &s["memory_stats"]; if let Some(w) = m["privateworkingset"].as_u64().filter(|w| *w > 0) { return Some(w) } let all = m["usage"].as_u64()?;
    let files = m["stats"]["total_inactive_file"].as_u64().or(m["stats"]["inactive_file"].as_u64()).unwrap_or(0); Some(if files < all { all - files } else { all })
}
fn busy(s: &Value) -> Option<u64> { s["cpu_stats"]["cpu_usage"]["total_usage"].as_u64() }
/// The folders on this computer that a container was set up in or may use.
fn places(c: &Value) -> Vec<String> {
    let l = &c["Labels"]; [&l["com.docker.compose.project.working_dir"], &l["devcontainer.local_folder"]].into_iter().chain(c["Mounts"].as_array().into_iter().flatten().filter(|m| m["Type"] == "bind").map(|m| &m["Source"])).filter_map(|v| v.as_str().map(String::from)).collect()
}
/// `at` is when a look was taken, in nanoseconds on a clock of our own.
type Before = HashMap<String, (u64, u64)>;
fn engine(name: &str, list: &Value, info: &Value, stats: &HashMap<String, (Value, u64)>, before: &Before) -> Engine {
    let total = info["MemTotal"].as_u64().unwrap_or(0); let rows = list.as_array().map_or(&[][..], |a| a);
    let mut all: Vec<Container> = rows.iter().take(MOST).filter_map(|c| {
        let id = c["Id"].as_str()?; let l = &c["Labels"]; let state = match c["State"].as_str()? { "running" => State::Running, "paused" => State::Paused, "restarting" => State::Restarting, _ => return None };
        let named = clean(c["Names"][0].as_str().unwrap_or("").trim_start_matches('/'), 60); let project = l["com.docker.compose.project"].as_str().map(|p| clean(p, 40)).filter(|p| !p.is_empty());
        let name = l["com.docker.compose.service"].as_str().filter(|_| project.is_some()).map(|s| clean(s, 60)).filter(|s| !s.is_empty()).unwrap_or(if named.is_empty() { clean(id, 12) } else { named });
        let image = clean(c["Image"].as_str().unwrap_or(""), 80); let image = if image.starts_with("sha256:") || image.is_empty() { "an image without a name".into() } else { image.split('@').next().unwrap_or("").to_string() };
        let s = stats.get(id); let share = s.and_then(|(v, at)| { let (was, then) = before.get(id)?; let now = busy(v)?; (now >= *was && *at > *then).then(|| (now - was) as f64 / (at - then) as f64) }).filter(|c| c.is_finite() && *c <= 4096.0);
        let limit = s.and_then(|(v, _)| v["memory_stats"]["limit"].as_u64()).filter(|l| *l > 0 && (total == 0 || *l < total / 100 * 99));
        Some(Container { name, project, image, state, sick: c["Status"].as_str().is_some_and(|s| s.contains("(unhealthy)")), bytes: s.filter(|_| state != State::Restarting).and_then(|(v, _)| memory(v)), limit, share, session: None, places: places(c) })
    }).collect();
    all.sort_by(|a, b| (b.matters(), b.bytes, &a.name).cmp(&(a.matters(), a.bytes, &b.name)));
    // Twins of one service are told apart by nothing a person knows, so they keep one name and stand next to each other.
    Engine { name: name.into(), total, cpus: info["NCPU"].as_u64().unwrap_or(0), held: None, shared: false, more: rows.len().saturating_sub(MOST), all }
}
/// A container belongs beside a session when it was set up in that session's folder, or one inside it. The closest folder wins. It says nothing about who started it.
pub fn beside(all: &mut [Container], sessions: &[(PathBuf, String)], home: &Path) {
    for c in all { c.session = sessions.iter().filter(|(f, _)| f != home && !home.starts_with(f)).filter(|(f, _)| c.places.iter().any(|p| Path::new(p).starts_with(f) || Path::new(p) != home && !home.starts_with(p) && f.starts_with(p))).max_by_key(|(f, _)| f.components().count()).map(|(_, n)| n.clone()) }
}
/// What an engine keeps on the disk. Its volumes hold people's data, so they are never called spare.
fn disk(name: &str, d: &Value) -> Vec<Place> {
    let sum = |k: &str, f: &str| d[k].as_array().map(|a| a.iter().filter_map(|x| x.pointer(f)?.as_u64()).sum::<u64>()); let kind = |usage: &str, k: &str, f: &str| d[usage]["TotalSize"].as_u64().or_else(|| sum(k, f)); let spare = |usage: &str| d[usage]["Reclaimable"].as_u64().filter(|r| *r >= 1 << 30).map(|r| size(r >> 20));
    [("images", d["ImageUsage"]["TotalSize"].as_u64().or(d["LayersSize"].as_u64()), spare("ImageUsage").map(|s| format!("{s} in images no container uses"))), ("build cache", kind("BuildCacheUsage", "BuildCache", "/Size"), None),
        ("volumes", kind("VolumeUsage", "Volumes", "/UsageData/Size"), spare("VolumeUsage").map(|s| format!("{s} in volumes no container uses. They can hold data"))), ("containers", kind("ContainerUsage", "Containers", "/SizeRw"), spare("ContainerUsage").map(|s| format!("{s} in containers that have stopped")))]
        .into_iter().filter_map(|(n, b, note)| Some(Place { name: format!("{name} {n}"), kind: "Containers".into(), mb: b? >> 20, was: None, since: None, note })).collect()
}

/// One answer: its status and body. Bodies come whole or in pieces, and one that says how long it is must be all there.
fn body(raw: &[u8]) -> Option<Vec<u8>> {
    let at = raw.windows(4).position(|w| w == b"\r\n\r\n")?; let head = std::str::from_utf8(&raw[..at]).ok()?.to_ascii_lowercase(); if head.split_whitespace().nth(1)? != "200" { return None } let mut rest = &raw[at + 4..];
    if !head.lines().any(|l| l.starts_with("transfer-encoding:") && l.contains("chunked")) { let long = head.lines().find_map(|l| l.strip_prefix("content-length:")?.trim().parse::<usize>().ok()); return if long.is_some_and(|n| rest.len() < n) { None } else { Some(rest.to_vec()) } }
    let mut out = vec![]; loop { let e = rest.windows(2).position(|w| w == b"\r\n")?; let n = usize::from_str_radix(std::str::from_utf8(&rest[..e]).ok()?.split(';').next()?.trim(), 16).ok()?; if n == 0 { return Some(out) } let end = (e + 2).checked_add(n)?; out.extend_from_slice(rest.get(e + 2..end)?); rest = rest.get(end + 2..)? }
}

// ---- asking the engine

/// Where the engines on this computer listen, and what each is called.
#[cfg(target_os = "linux")] fn lines() -> Vec<(String, PathBuf)> {
    // Some systems start Docker when anyone knocks. Looking must never do that, so it is only asked while it runs.
    let runs = std::fs::read_dir("/proc").into_iter().flatten().flatten().any(|d| std::fs::read_to_string(d.path().join("comm")).is_ok_and(|n| n.trim() == "dockerd")); let mut v = vec![];
    if runs { v.push(("Docker".to_string(), PathBuf::from("/var/run/docker.sock"))); if let Some(r) = std::env::var_os("XDG_RUNTIME_DIR") { v.push(("Docker".into(), Path::new(&r).join("docker.sock"))) } }
    if let Some(h) = std::env::home_dir() { v.push(("Docker Desktop".into(), h.join(".docker/desktop/docker.sock"))) }
    let mut seen = vec![]; v.retain(|(_, p)| p.canonicalize().is_ok_and(|p| if seen.contains(&p) { false } else { seen.push(p); true })); v
}
#[cfg(windows)] fn lines() -> Vec<(String, PathBuf)> {
    let open: Vec<String> = std::fs::read_dir(r"\\.\pipe\").into_iter().flatten().flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect();
    [("Docker", "dockerDesktopLinuxEngine"), ("Docker", "docker_engine")].into_iter().find(|(_, p)| open.iter().any(|o| o == p)).map(|(n, p)| (n.to_string(), PathBuf::from(format!(r"\\.\pipe\{p}")))).into_iter().collect()
}
#[cfg(not(any(windows, target_os = "linux")))] fn lines() -> Vec<(String, PathBuf)> { vec![] }

const LARGEST: usize = 16 << 20;
fn get(line: &Path, what: &str, until: Instant) -> Option<Value> { let q = format!("GET {what} HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n"); serde_json::from_slice(&body(&exchange(line, q.as_bytes(), until)?)?).ok() }
#[cfg(unix)] fn exchange(line: &Path, q: &[u8], until: Instant) -> Option<Vec<u8>> {
    let mut c = std::os::unix::net::UnixStream::connect(line).ok()?; c.set_write_timeout(Some(Duration::from_secs(1))).ok()?; c.write_all(q).ok()?; let (mut d, mut b) = (vec![], [0u8; 16 << 10]);
    loop { c.set_read_timeout(Some(until.checked_duration_since(Instant::now()).filter(|l| !l.is_zero())?)).ok()?; match c.read(&mut b) { Ok(0) => return Some(d), Ok(n) => d.extend_from_slice(&b[..n]), Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {} Err(_) => return None } if d.len() > LARGEST { return None } }
}
/// Is this all of it? One that doesn't say how long it is ends when the engine closes the line.
#[cfg(any(windows, test))] fn ended(d: &[u8]) -> bool { let head = String::from_utf8_lossy(&d[..d.windows(4).position(|w| w == b"\r\n\r\n").unwrap_or(0)]).to_ascii_lowercase(); head.lines().any(|l| l.starts_with("content-length:") || l.starts_with("transfer-encoding:")) && body(d).is_some() }
/// Looks before it reads, because a plain read would wait for ever.
#[cfg(windows)] fn exchange(line: &Path, q: &[u8], until: Instant) -> Option<Vec<u8>> {
    use std::os::windows::{fs::OpenOptionsExt, io::AsRawHandle}; use windows_sys::Win32::{Storage::FileSystem::{SECURITY_IDENTIFICATION, SECURITY_SQOS_PRESENT}, System::Pipes::PeekNamedPipe};
    // Whoever is at the other end may learn who asks, and no more.
    let mut c = std::fs::OpenOptions::new().read(true).write(true).security_qos_flags(SECURITY_IDENTIFICATION | SECURITY_SQOS_PRESENT).open(line).ok()?; c.write_all(q).ok()?; let (mut d, mut b) = (vec![], [0u8; 16 << 10]);
    loop { let mut n = 0; if unsafe { PeekNamedPipe(c.as_raw_handle().cast(), std::ptr::null_mut(), 0, std::ptr::null_mut(), &mut n, std::ptr::null_mut()) } == 0 { return Some(d) } if n == 0 { if ended(&d) { return Some(d) } if Instant::now() >= until { return None } thread::sleep(Duration::from_millis(5)); continue } match c.read(&mut b) { Ok(0) | Err(_) => return Some(d), Ok(n) => d.extend_from_slice(&b[..n]) } if d.len() > LARGEST { return None } }
}

fn clock() -> u64 { static T: std::sync::OnceLock<Instant> = std::sync::OnceLock::new(); T.get_or_init(Instant::now).elapsed().as_nanos() as u64 + 1 }
static BEFORE: Mutex<Option<Before>> = Mutex::new(None);
/// `%7B%22status%22...` is {"status":["running","paused","restarting"]}.
const LIST: &str = "/containers/json?filters=%7B%22status%22%3A%5B%22running%22%2C%22paused%22%2C%22restarting%22%5D%7D";
/// Every engine that answers within a few seconds, and what runs in it. Never on a thread that draws.
pub fn look() -> Vec<Engine> { within(Duration::from_secs(4)) }
fn within(most: Duration) -> Vec<Engine> {
    let until = Instant::now() + most; let before = BEFORE.lock().unwrap().clone().unwrap_or_default(); let mut after = Before::new();
    let v = lines().into_iter().filter_map(|(name, line)| {
        let list = get(&line, LIST, until)?; let info = get(&line, "/info", until)?; let ids: Vec<String> = list.as_array()?.iter().take(MOST).filter_map(|c| c["Id"].as_str()).filter(|i| i.len() <= 80 && i.bytes().all(|b| b.is_ascii_alphanumeric())).map(String::from).collect(); let mut stats = HashMap::new();
        for some in ids.chunks(8) { thread::scope(|s| { let all: Vec<_> = some.iter().map(|id| { let line = &line; s.spawn(move || Some((id.clone(), (get(line, &format!("/containers/{id}/stats?stream=false&one-shot=true"), until)?, clock())))) }).collect(); stats.extend(all.into_iter().filter_map(|t| t.join().ok()?)) }) }
        for (i, (s, at)) in &stats { if let Some(b) = busy(s) { after.insert(i.clone(), (b, *at)); } } Some(engine(&name, &list, &info, &stats, &before))
    }).collect(); *BEFORE.lock().unwrap() = Some(after); v
}
/// Every container and when it was made, with what it holds for those that `wanted` picks. Nothing if an engine didn't answer in time.
pub fn made(mut wanted: impl FnMut(&str, u64, &[String]) -> bool) -> Vec<crate::started::Listed> {
    let until = Instant::now() + Duration::from_secs(3); let mut v = vec![]; for (_, line) in lines() {
        let Some(list) = get(&line, LIST, until) else { continue }; for (id, at, c) in list.as_array().into_iter().flatten().filter_map(|c| Some((c["Id"].as_str()?, c["Created"].as_u64()?, c))).filter(|c| c.0.len() <= 80 && c.0.bytes().all(|b| b.is_ascii_alphanumeric())) { v.push((id.to_string(), at, if wanted(id, at, &places(c)) { get(&line, &format!("/containers/{id}/stats?stream=false&one-shot=true"), until).as_ref().and_then(memory).map(|b| b >> 20) } else { None })) }
    } v
}
/// How much each engine keeps on the disk. It adds up every layer, so it can take a minute.
pub fn space() -> Vec<Place> { lines().iter().filter_map(|(n, l)| Some(disk(n, &get(l, "/system/df", Instant::now() + Duration::from_secs(90))?))).flatten().collect() }
/// When memory runs low because of an engine: which container holds the most. Waits a second and a half at most.
pub fn blame() -> Option<String> { within(Duration::from_millis(1500)).iter().max_by_key(|e| e.used())?.blame() }
/// Whether an app of this name is, or holds, the machine that containers run in.
pub fn is_engine(app: &str) -> bool { let a = app.split(" (").next().unwrap_or("").to_lowercase(); ["vmmem", "vmmemwsl", "com.docker.backend", "docker desktop", "dockerd"].contains(&a.as_str()) }
/// What Windows calls the machine that Docker shares with WSL.
pub fn is_machine(process: &str) -> bool { process.eq_ignore_ascii_case("vmmem") || process.eq_ignore_ascii_case("vmmemWSL") }
pub fn print(json: bool) {
    look(); thread::sleep(Duration::from_secs(1)); let v = look(); if json { println!("{:#}", Value::from(v.iter().map(Engine::json).collect::<Vec<_>>())); return }
    if v.is_empty() { println!("No container engine answered. Docker isn\u{2019}t running, or this account may not ask it.") }
    for e in v { println!("{}\n{}\n", e.name, e.words()); for c in &e.all { println!("{} {:<36} {:>8}\n    {}", if c.matters() { "!" } else { " " }, c.title(), c.bytes.map_or("-".into(), |b| size(b >> 20)), c.words()) } if e.more > 0 { println!("  and {} more", e.more) } }
}

#[cfg(test)] pub mod tests {
    use super::*; use serde_json::json;
    /// Shortened from what Docker 29 answered on Linux, with a session's folder and an unhealthy one added.
    pub fn list() -> Value { json!([
        {"Id": "aa1", "Names": ["/shop-tight-1"], "Image": "alpine", "State": "running", "Status": "Up 9 seconds", "Labels": {"com.docker.compose.project": "shop", "com.docker.compose.service": "tight", "com.docker.compose.project.working_dir": "/home/me/dev/shop"}, "Mounts": []},
        {"Id": "aa2", "Names": ["/shop-loop-1"], "Image": "alpine", "State": "restarting", "Status": "Restarting (1) 1 second ago", "Labels": {"com.docker.compose.project": "shop", "com.docker.compose.service": "loop", "com.docker.compose.project.working_dir": "/home/me/dev/shop"}, "Mounts": []},
        {"Id": "aa3", "Names": ["/db"], "Image": "postgres:16@sha256:ab", "State": "running", "Status": "Up 2 hours (unhealthy)", "Labels": {}, "Mounts": [{"Type": "bind", "Source": "/home/me/other/data"}, {"Type": "volume", "Source": "/var/lib/x"}]},
        {"Id": "aa4", "Names": ["/idle"], "Image": "sha256:0123", "State": "running", "Status": "Up 2 hours", "Labels": null, "Mounts": null}]) }
    fn stat(used: u64, files: u64, limit: u64, cpu: u64) -> Value { json!({"memory_stats": {"usage": used, "limit": limit, "stats": {"inactive_file": files}}, "cpu_stats": {"cpu_usage": {"total_usage": cpu}}}) }
    fn sample() -> Engine {
        let g = 1u64 << 30; let m = 1u64 << 20; let s = HashMap::from([("aa1".to_string(), (stat(125 * m, 5 * m, 128 * m, 5_000_000_000), 2_000_000_000)), ("aa2".into(), (json!({"memory_stats": {}}), 1)), ("aa3".into(), (stat(3 * g, g, 8 * g, 9), 2_000_000_000)), ("aa4".into(), (stat(300 * m, 0, 8 * g, 1), 5))]);
        engine("Docker", &list(), &json!({"MemTotal": 8 * g, "NCPU": 4}), &s, &HashMap::from([("aa1".to_string(), (4_000_000_000, 1_000_000_000)), ("aa3".into(), (50, 1_000_000_000))]))
    }
    #[test] fn each_container_says_what_it_holds() {
        let e = sample(); assert_eq!(e.all.iter().map(|c| c.title()).collect::<Vec<_>>(), ["db", "tight \u{b7} shop", "loop \u{b7} shop", "idle"], "what needs a person comes first"); let (db, tight, lo, idle) = (&e.all[0], &e.all[1], &e.all[2], &e.all[3]);
        assert_eq!((db.bytes, db.limit, db.share), (Some(2 << 30), None, None), "files kept at hand aren't counted, the whole machine isn't a limit, and a counter that went back says nothing"); assert_eq!(db.words(), "postgres:16. Its own health check is failing.");
        assert_eq!(tight.words(), "alpine, 1.0 processors busy. It is close to its own limit of 128 MB, and programs in it can be stopped there."); assert_eq!((lo.bytes, lo.matters()), (None, true)); assert!(lo.words().ends_with("It keeps stopping and starting again.")); assert_eq!((idle.words().as_str(), idle.matters()), ("an image without a name.", false));
        assert_eq!(e.blame().unwrap(), "In Docker, db uses the most, 2.0 GB.");
    }
    #[test] fn what_the_machine_around_them_takes() {
        let mut e = sample(); assert_eq!(e.words(), "4 containers use 2.4 GB."); e.held = Some(9 << 30); assert_eq!(e.words(), "4 containers use 2.4 GB, but Docker holds 9.0 GB of this computer\u{2019}s memory. Quitting it gives all of that back, and stops them."); e.shared = true; assert_eq!(e.words(), "4 containers use 2.4 GB, but the machine Docker shares with WSL holds 9.0 GB of this computer\u{2019}s memory."); e.shared = false; e.held = Some(3 << 30); assert_eq!(e.words(), "4 containers use 2.4 GB.");
        e.total = 5 << 29; assert!(e.full() && e.words().contains("most of the 2.5 GB Docker may use")); e.held = None; assert!(!e.full(), "without a machine of its own the computer's memory is what counts"); e.all.clear(); assert_eq!((e.words().as_str(), e.blame()), ("Docker is open. No container is running.", None)); e.held = Some(4 << 30); assert!(e.words().contains("No container is running, but Docker holds 4.0 GB"));
    }
    #[test] fn a_container_stands_beside_the_session_in_its_folder() {
        let s = |f: &str, n: &str| (PathBuf::from(f), n.to_string()); let home = Path::new("/home/me"); let mut e = sample(); beside(&mut e.all, &[s("/home/me", "home"), s("/home/me/dev", "dev"), s("/home/me/dev/shop", "shop"), s("/home/me/other/data/x", "deep"), s("/home/me/dev/shopping", "not it")], home);
        assert_eq!(e.all.iter().map(|c| c.session.as_deref()).collect::<Vec<_>>(), [Some("deep"), Some("shop"), Some("shop"), None]); assert!(e.all[1].words().contains("same folder as shop")); let all = format!("{}", e.json()); assert!(!all.contains("/home"), "folders are compared and never shown");
    }
    #[test] fn answers_whole_in_pieces_and_broken() {
        assert_eq!(body(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n[]").unwrap(), b"[]"); assert_eq!(body(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n[1,\r\n2;x=y\r\n2]\r\n0\r\n\r\n").unwrap(), b"[1,2]");
        let part = |s: &str| format!("HTTP/1.1 200 OK\r\n{s}").into_bytes(); for (d, y) in [("Content-Length: 5\r\n\r\n[1,2]", true), ("Content-Length: 5\r\n\r\n[1,", false), ("Content-Length: 5\r\n\r\n", false), ("Content-Length: 5\r\n", false), ("Transfer-Encoding: chunked\r\n\r\n2\r\n[]\r\n", false), ("Transfer-Encoding: chunked\r\n\r\n2\r\n[]\r\n0\r\n\r\n", true), ("Connection: close\r\n\r\n[]", false)] { assert_eq!(ended(&part(d)), y, "{d}") }
        for bad in [&b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\n[1"[..], b"HTTP/1.1 404 Not Found\r\n\r\n{}", b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n[1", b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nffffffffffffffff\r\n[", b"nonsense", b""] { assert_eq!(body(bad), None) }
        let e = engine("Docker", &json!([{"Id": 5}, "x", {"Id": "a", "State": "running"}, {"Id": "b", "State": "exited"}]), &json!("no"), &HashMap::new(), &HashMap::new()); assert_eq!((e.all.len(), e.all[0].name.as_str(), e.all[0].bytes), (1, "a", None)); assert!(engine("Docker", &json!({}), &json!({}), &HashMap::new(), &HashMap::new()).all.is_empty());
    }
    #[test] fn what_it_keeps_on_the_disk() {
        let g = 1u64 << 30; let new = disk("Docker", &json!({"LayersSize": 1, "ImageUsage": {"TotalSize": 142 * g, "Reclaimable": 112 * g}, "VolumeUsage": {"TotalSize": 43 * g, "Reclaimable": 42 * g}, "BuildCacheUsage": {}, "BuildCache": [{"Size": g}, {"Size": g}]}));
        assert_eq!(new.iter().map(|p| (p.name.as_str(), p.mb >> 10)).collect::<Vec<_>>(), [("Docker images", 142), ("Docker build cache", 2), ("Docker volumes", 43)]); assert_eq!(new[0].words(0), "First measurement. 112 GB in images no container uses"); assert!(new[2].words(0).ends_with("They can hold data"));
        let old = disk("Docker", &json!({"LayersSize": 5 * g, "Volumes": [{"UsageData": {"Size": -1}}, {"UsageData": {"Size": g}}, {"UsageData": null}], "Containers": [{"SizeRw": g}, {}]})); assert_eq!(old.iter().map(|p| p.mb >> 10).collect::<Vec<_>>(), [5, 1, 1]); assert!(disk("Docker", &json!([])).is_empty());
    }
    #[test] fn looking_never_changes_anything() { let me = include_str!("containers.rs"); let me = &me[..me.find("#[cfg(test)]").unwrap()]; for verb in ["POST", "PUT", "DELETE", "HEAD"] { assert!(!me.contains(&format!("{verb} ")), "{verb}") } assert_eq!(me.matches("GET {what}").count(), 1); look(); }
}
