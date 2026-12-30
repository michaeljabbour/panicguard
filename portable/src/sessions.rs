//! What each agent session was doing, written beside the record once a minute, so a slowdown can be matched to it days later.
//! The adapters in `integrations/` report sessions; this only copies their latest state, and measures the program behind each one.
//! No prompts, full paths or arguments: they never reach the file this reads. Of a path only the last folder's name is kept. `Sessions.swift` keeps the same lines on the Mac.
use crate::keep::{Keep, SESSIONS};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};

/// One session at one moment. Short keys, because there is one of these for every session every minute.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Note {
    /// The shortened hash the adapter made of the session's own id.
    pub i: String,
    /// Which client, and what it last reported.
    pub s: String, pub e: String,
    /// Seconds since that report.
    #[serde(default)] pub q: u64,
    /// The model, for a local runtime.
    #[serde(default, skip_serializing_if = "Option::is_none")] pub n: Option<String>,
    /// Tokens so far, tokens in the context, the size of the context, and how full it is in percent.
    #[serde(default, skip_serializing_if = "Option::is_none")] pub k: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub u: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub w: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub c: Option<u64>,
    /// Memory of its program and everything that started, in MB. None when it can't be told.
    #[serde(default, skip_serializing_if = "Option::is_none")] pub mb: Option<u64>,
    /// The name of the folder it works in. Never a path.
    #[serde(default, skip_serializing_if = "Option::is_none")] pub f: Option<String>,
    /// How many other sessions run in that same program, and so share that memory.
    #[serde(default, skip_serializing_if = "none")] pub o: u64,
}
fn none(n: &u64) -> bool { *n == 0 }
/// Every session at one moment. An empty list says that the last of them had gone.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Moment { pub t: u64, pub x: Vec<Note>, /** The subscription limits, when one of them changed or ten minutes have passed. */ #[serde(default, skip_serializing_if = "Vec::is_empty")] pub l: Vec<Mark> }
/// How far one subscription limit was used: whose it is, how many minutes it runs, percent used, and when it starts again.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Mark { pub s: String, #[serde(default, skip_serializing_if = "none")] pub m: u64, pub u: u64, #[serde(default, skip_serializing_if = "Option::is_none")] pub r: Option<u64> }
/// Rounded down, so 100 means that nothing was left.
pub fn marks(all: &[crate::insight::Limit]) -> Vec<Mark> { all.iter().take(12).map(|l| Mark { s: l.source.clone(), m: l.minutes, u: l.used.clamp(0.0, 100.0) as u64, r: l.resets }).collect() }
/// What to write of them now: nothing while they are the same, except every ten minutes.
pub fn due(last: &mut (u64, Vec<Mark>), t: u64, now: Vec<Mark>) -> Vec<Mark> {
    let same = last.1.len() == now.len() && last.1.iter().zip(&now).all(|(a, b)| (&a.s, a.m, a.u) == (&b.s, b.m, b.u) && a.r.unwrap_or(0).abs_diff(b.r.unwrap_or(0)) <= 600);
    if same && t.saturating_sub(last.0) < 600 { return vec![] } *last = (t, now.clone()); now
}

/// One running program: who started it, when, in seconds since 1970, and its memory in bytes.
#[derive(Clone, Copy, Debug, Default)] pub struct Proc { pub up: u32, pub start: u64, pub bytes: u64 }
pub type Table = HashMap<u32, Proc>;

/// More than anyone runs at once. The most recent are kept.
pub const MOST: usize = 40;
const RUNTIMES: [&str; 2] = ["Ollama", "llama.cpp"];
const SOURCES: [&str; 6] = ["Claude", "Codex", "Amplifier", "Generic", "Ollama", "llama.cpp"];

/// The sessions still there at `now`, from the adapters' latest states. Any program of this person's can write that file, so nothing in it is taken on trust.
pub fn notes(rows: &[Value], table: &Table, now: u64) -> Vec<Note> {
    let runtime = |s: &str| RUNTIMES.contains(&s);
    let mut live: Vec<(u64, Option<u32>, Note)> = rows.iter().filter_map(|v| {
        let s = v["source"].as_str().filter(|s| SOURCES.contains(s))?; let i = v["id"].as_str().filter(|i| i.len() <= 16 && !i.is_empty() && i.bytes().all(|b| b.is_ascii_hexdigit()))?;
        let e = v["state"].as_str().filter(|e| e.len() <= 16 && !e.is_empty() && e.bytes().all(|b| b.is_ascii_lowercase()))?; let seen = v["seen"].as_u64().filter(|t| *t <= now + 60)?;
        if matches!(e, "closed" | "online" | "empty" | "unavailable" | "unloaded") { return None }
        // The program it reported from is still that one only if it had started by then: numbers are used again.
        let pid = v["pid"].as_u64().and_then(|p| u32::try_from(p).ok()).filter(|p| *p > 1 && table.get(p).is_some_and(|x| x.start <= v["pid_seen"].as_u64().unwrap_or(seen).min(seen) + 5));
        let q = now.saturating_sub(seen); if pid.is_none() && q > if runtime(s) { 45 } else { 900 } { return None }
        let n = |k: &str| v[k].as_f64().filter(|x| (0.0..=1e16).contains(x)).map(|x| x as u64);
        let (u, w) = (n("used"), n("window").filter(|w| *w > 0)); let c = n("percent").or_else(|| Some(u? as u128 * 100 / w? as u128).map(|c| c as u64)).map(|c| c.min(100));
        let model = v["model"].as_str().map(|m| m.chars().filter(|c| c.is_ascii_alphanumeric() || "_.:/-".contains(*c)).take(64).collect::<String>()).filter(|m| !m.is_empty());
        Some((seen, pid, Note { i: i.into(), s: s.into(), e: e.into(), q, n: model, k: n("tokens"), u, w, c, mb: n("bytes").filter(|_| runtime(s)).map(|b| b >> 20), f: crate::insight::folder(v["folder"].as_str()), o: 0 }))
    }).collect();
    live.sort_by_key(|x| std::cmp::Reverse(x.0)); live.truncate(MOST);
    let roots: HashSet<u32> = live.iter().filter_map(|x| x.1).collect(); let sizes = measure(&roots, table);
    let mut with: HashMap<u32, u64> = HashMap::new(); for p in live.iter().filter_map(|x| x.1) { *with.entry(p).or_default() += 1 }
    live.into_iter().map(|(_, pid, mut n)| { if let Some(p) = pid { n.mb = sizes.get(&p).map(|b| b >> 20); n.o = with[&p] - 1 } n }).collect()
}
/// Each program with everything it started. A session started by another counts for itself, and not for that one too.
fn measure(roots: &HashSet<u32>, table: &Table) -> HashMap<u32, u64> {
    let mut out: HashMap<u32, u64> = HashMap::new(); if roots.is_empty() { return out }
    for (pid, p) in table { let mut at = *pid; let mut begun = p.start; for _ in 0..64 {
        if roots.contains(&at) { *out.entry(at).or_default() += p.bytes; break }
        let Some(x) = table.get(&at) else { break }; let Some(up) = table.get(&x.up).filter(|u| x.up != at && u.start <= begun) else { break }; at = x.up; begun = up.start;
    } }
    out
}

/// A look at the sessions now, if any report. `had` is whether the last look found some, so that their end is written once.
pub fn look(now: u64, had: bool) -> Option<Moment> {
    let rows = crate::health::rows().unwrap_or_default(); let table = if rows.iter().any(|v| v["pid"].is_u64()) { table() } else { Table::new() };
    let x = notes(&rows, &table, now); (had || !x.is_empty()).then_some(Moment { t: now, x, l: vec![] })
}
pub fn table() -> Table {
    use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, System}; let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_memory().without_tasks());
    s.processes().iter().map(|(i, p)| (i.as_u32(), Proc { up: p.parent().map_or(0, |u| u.as_u32()), start: p.start_time(), bytes: p.memory() })).collect()
}
pub fn write(k: &mut Keep, m: &Moment) -> bool { serde_json::to_string(m).is_ok_and(|l| k.line(SESSIONS, m.t, &(l + "\n"))) }
pub fn read(k: &mut Keep, from: u64, to: u64) -> Vec<Moment> { k.lines(SESSIONS.0, from).iter().filter_map(|l| serde_json::from_str::<Moment>(l).ok()).filter(|m| (from..=to).contains(&m.t)).collect() }
/// The last look at or before `t`. None when nobody looked within two and a half minutes: no session was reporting, or TheGuard wasn't running.
pub fn at(all: &[Moment], t: u64) -> &[Note] { let i = all.partition_point(|m| m.t <= t); all[..i].last().filter(|m| t - m.t <= 150).map_or(&[], |m| &m.x) }
/// The limits as last written at or before `t`. Empty when nothing was written for eleven minutes. One that had started again by then is left out.
pub fn limits_at(all: &[Moment], t: u64) -> Vec<Mark> { let i = all.partition_point(|m| m.t <= t); all[..i].iter().rev().take_while(|m| t - m.t <= 660).find(|m| !m.l.is_empty()).map_or(vec![], |m| m.l.iter().filter(|k| k.r.is_none_or(|r| r > t)).cloned().collect()) }

impl Mark { pub fn title(&self) -> String { format!("{} \u{b7} {}", self.s, crate::insight::term(self.m)) } }
impl Note {
    pub fn name(&self) -> String { if let Some(f) = &self.f { return format!("{f} \u{b7} {}", self.s) } format!("{} · {}", self.s, self.n.clone().unwrap_or_else(|| self.i.chars().take(6).collect())) }
    pub fn state(&self) -> String {
        let s = match self.e.as_str() { "tool" => "Running a tool", "approval" => "Waiting for approval", "denied" => "Approval denied", "limited" => "Rate limited", "failure" => "Something failed", "retry" => "Retrying", "done" => "Finished its turn", "loaded" => "Model in memory", "unknown" => "Usage reported", "working" => "Working", "ready" => "Ready", "serving" => "Serving", x => x };
        if self.q < 120 || RUNTIMES.contains(&self.s.as_str()) { s.into() } else if self.q < 7200 { format!("{s}, last heard {} min before", self.q / 60) } else { format!("{s}, last heard {} h before", self.q / 3600) }
    }
    pub fn tokens(&self) -> String {
        let mut v = vec![]; match (self.u, self.w) { (Some(u), Some(w)) => v.push(format!("Context {} of {} tokens", short(u), short(w))), (Some(u), None) => v.push(format!("Context {} tokens", short(u))), _ => {} }
        if let Some(c) = self.c { v.push(if v.is_empty() { format!("Context {c}% full") } else { format!("{c}% full") }) } if let Some(k) = self.k { v.push(format!("{} {}tokens so far", short(k), if self.s == "Claude" { "input " } else { "" })) }
        if v.is_empty() { "Tokens not reported".into() } else { v.join(", ") }
    }
}
/// 950, 130K, 2.1M
pub fn short(n: u64) -> String { if n < 1000 { n.to_string() } else if n < 999_500 { format!("{:.0}K", n as f64 / 1e3) } else { format!("{:.1}M", n as f64 / 1e6) } }

#[cfg(test)] mod tests {
    use super::*; use serde_json::json;
    const T: u64 = 1_800_000_000;
    fn table() -> Table { [(10, 1, 5), (11, 10, 200), (12, 11, 300), (20, 11, 1000), (30, 1, 7)].map(|(p, up, mb)| (p, Proc { up, start: T - 5000 + p as u64, bytes: mb << 20 })).into() }
    fn row(id: &str, more: Value) -> Value { let mut v = json!({"source": "Claude", "id": id, "state": "tool", "seen": T - 5}); v.as_object_mut().unwrap().extend(more.as_object().unwrap().clone()); v }

    #[test] fn a_session_is_its_program_and_what_that_started() {
        let x = notes(&[row("a1", json!({"pid": 11, "used": 130_000, "window": 200_000, "tokens": 2_100_000})), row("b2", json!({"pid": 20, "seen": T - 9})), row("c3", json!({"pid": 20, "seen": T - 10}))], &table(), T);
        assert_eq!((x[0].mb, x[0].c, x[0].o), (Some(500), Some(65), 0), "what another session started isn't counted twice"); assert_eq!((x[1].mb, x[1].o, x[2].mb, x[2].o), (Some(1000), 1, Some(1000), 1), "two in one program share its memory, and say so");
        assert_eq!((x[0].tokens(), x[0].state()), ("Context 130K of 200K tokens, 65% full, 2.1M input tokens so far".into(), "Running a tool".into()));
    }
    #[test] fn a_number_used_again_is_not_the_session() {
        let mut t = table(); t.get_mut(&11).unwrap().start = T - 2; let x = notes(&[row("a1", json!({"pid": 11, "seen": T - 60}))], &t, T); assert_eq!(x[0].mb, None); assert_eq!(notes(&[row("a1", json!({"pid": 11, "seen": T, "pid_seen": T - 60}))], &t, T)[0].mb, None, "telemetry heard since doesn't make it the same program"); assert!(notes(&[row("a1", json!({"pid": 11, "seen": T - 1000}))], &t, T).is_empty(), "its program has gone and nobody has heard from it");
        assert_eq!(notes(&[row("a1", json!({"pid": 11, "seen": T - 4000}))], &table(), T)[0].state(), "Running a tool, last heard 66 min before", "a quiet one still holds its memory");
        assert!(notes(&[row("a1", json!({"state": "closed", "pid": 11}))], &table(), T).is_empty());
    }
    #[test] fn only_what_it_should_hold_is_kept() {
        let bad = [json!({"source": "secret"}), json!({"id": "../secret"}), json!({"state": "Secret words"}), json!({"id": 5}), json!({"seen": T + 900}), json!({"seen": "secret"})]; for b in bad { assert!(notes(&[row("a1", b.clone())], &table(), T).is_empty(), "{b}"); }
        let x = notes(&[row("a1", json!({"prompt": "secret", "cwd": "/secret", "used": -4, "tokens": "secret", "window": 0, "model": "tiny:1b \n<secret>"}))], &table(), T); let s = serde_json::to_string(&x).unwrap(); assert_eq!(x[0].n.as_deref(), Some("tiny:1bsecret")); assert!(!s.contains("prompt") && !s.contains("cwd") && !s.contains("/secret") && x[0].u.is_none() && x[0].c.is_none(), "{s}");
        assert_eq!(notes(&(0..99).map(|i| row(&format!("{i:x}"), json!({}))).collect::<Vec<_>>(), &table(), T).len(), MOST);
    }
    #[test] fn last_week_is_still_there_and_the_size_is_bound() {
        let d = std::env::temp_dir().join(format!("tg-sessions-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); std::fs::create_dir_all(&d).unwrap(); let mut k = Keep::open(d.clone()); let slow = T - 7 * 86_400; let running: Table = table().into_iter().map(|(i, p)| (i, Proc { start: slow - 9000 + i as u64, ..p })).collect();
        let then = |t: u64| Moment { t, l: vec![], x: notes(&[row("a1", json!({"pid": 11, "seen": t - 5, "tokens": 9000, "used": 5000})), row("b2", json!({"source": "Codex", "state": "approval", "pid": 20, "seen": t - 60}))], &running, t) };
        for t in [slow - 60, slow, slow + 60] { assert!(write(&mut k, &then(t))) } assert!(write(&mut k, &Moment { t: slow + 120, ..Default::default() })); assert!(write(&mut k, &then(T))); drop(k);
        let mut k = Keep::open(d.clone()); assert!(k.changed().is_empty()); let all = read(&mut k, slow - 3600, slow + 3600); assert_eq!(all.len(), 4, "after a restart, and only what was asked for");
        let x = at(&all, slow + 30); assert_eq!((x[0].k, x[0].e.as_str(), x[0].mb, x[1].e.as_str(), x[1].mb), (Some(9000), "tool", Some(500), "approval", Some(1000)));
        assert!(at(&all, slow + 130).is_empty(), "they had gone"); assert!(at(&all, slow - 200).is_empty() && at(&all, slow + 3000).is_empty());
        let day = serde_json::to_string(&then(T)).unwrap().len() / 2 * 5 * 60 * 10; assert!(SESSIONS.1 as usize / day >= 14, "five sessions, ten hours a day: {} days", SESSIONS.1 as usize / day);
        std::fs::remove_dir_all(d).ok();
    }
    #[test] fn limits_are_written_when_they_change() {
        let m = |u, r| vec![Mark { s: "Claude".into(), m: 300, u, r: Some(r) }]; let mut last = (0, vec![]); let end = T + 9000;
        let w: Vec<usize> = [(0, m(40, end)), (60, m(40, end + 5)), (120, m(41, end)), (180, m(41, end)), (720, m(41, end))].into_iter().map(|(s, k)| due(&mut last, T + s, k).len()).collect(); assert_eq!(w, [1, 0, 1, 0, 1]);
        let all = [Moment { t: T, l: m(40, end), ..Default::default() }, Moment { t: T + 60, ..Default::default() }]; assert_eq!(limits_at(&all, T + 90)[0].u, 40); assert!(limits_at(&all, T + 700).is_empty() && limits_at(&all, T - 1).is_empty());
        assert!(limits_at(&[Moment { t: T, l: m(40, T + 30), ..Default::default() }], T + 60).is_empty(), "it has started again since");
        assert_eq!(serde_json::from_str::<Moment>("{\"t\":5,\"x\":[]}").unwrap(), Moment { t: 5, ..Default::default() }, "lines from before are still read"); assert!(!serde_json::to_string(&all[1]).unwrap().contains("\"l\""));
        let l = |used| crate::insight::Limit { source: "Claude".into(), minutes: 300, used, resets: None, seen: T, runs_out: None }; assert_eq!(marks(&[l(99.9), l(100.0)]).iter().map(|k| k.u).collect::<Vec<_>>(), [99, 100]);
    }
    #[test] fn this_program_is_measured() { let t = super::table(); let me = std::process::id(); let now = crate::now(); let x = notes(&[row("a1", json!({"pid": me, "seen": now}))], &t, now); assert!(x[0].mb.is_some_and(|m| m > 0), "{x:?}"); }
}
