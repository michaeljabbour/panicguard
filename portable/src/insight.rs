//! What the reports of agent sessions add up to: who waits for a person, what is nearly used up, what each session started, and what happened while nobody looked.
//! The same rules are in `Sources/TheGuardCore/Agents/Insight.swift`. The functions at the end look at the computer; the rest only counts.
#![allow(dead_code)]      // the guard uses a few of these, and the windows the rest
use crate::{sessions::{self, Moment}, state::{AgentTurn, Sample, Turn}};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::{Path, PathBuf};

/// 45 s, 12 min, 3 h 5 min, 2 days
pub fn span(s: u64) -> String { if s < 60 { format!("{s} s") } else if s < 3600 { format!("{} min", s / 60) } else if s < 2 * 86_400 { let m = s % 3600 / 60; if m == 0 || s >= 86_400 { format!("{} h", s / 3600) } else { format!("{} h {m} min", s / 3600) } } else { format!("{} days", s / 86_400) } }
/// The name of a folder, as an adapter saved it. Never a path.
pub fn folder(s: Option<&str>) -> Option<String> {
    let hidden = |c: char| c.is_control() || matches!(c, '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{feff}' | '\u{ad}');
    let k: String = s?.chars().filter(|c| !hidden(*c)).take(48).collect(); let k = k.trim(); (!k.is_empty() && !k.contains(['/', '\\'])).then(|| k.to_string())
}
fn size(mb: u64) -> String { crate::ui::finish::size(mb) }
pub fn list(v: &[String]) -> String { match v { [] => String::new(), [a] => a.clone(), [a @ .., z] => format!("{} and {z}", a.join(", ")) } }
fn small(s: &str) -> String { let mut c = s.chars(); c.next().map_or(String::new(), |f| f.to_lowercase().collect::<String>() + c.as_str()) }
fn capital(s: String) -> String { let mut c = s.chars(); c.next().map_or(String::new(), |f| f.to_uppercase().collect::<String>() + c.as_str()) }

// ---- the subscription

/// One limit of a subscription, as its provider last reported it. `source` is "Claude", or "Codex · work · spark" when an account or a group of models has a limit of its own. `minutes` is 0 when the provider didn't say how long it runs.
#[derive(Clone, Debug, PartialEq)] pub struct Limit { pub source: String, pub minutes: u64, pub used: f64, pub resets: Option<u64>, pub seen: u64, pub runs_out: Option<u64> }
/// What a limit that runs for so many minutes is called.
pub fn term(minutes: u64) -> String { match minutes { 0 => "Current limit".into(), 300 => "5-hour limit".into(), 1440 => "Daily limit".into(), 10_080 => "Weekly limit".into(), 40_320..=44_640 => "Monthly limit".into(), m => format!("{} limit", span(m * 60)) } }
impl Limit {
    pub fn title(&self) -> String { term(self.minutes) }
    /// How much of its time has gone, 0 to 1. None when the provider didn't say when it starts again, or how long it runs.
    pub fn elapsed(&self, now: u64) -> Option<f64> { if self.minutes == 0 { return None } self.resets.map(|r| (1.0 - (r as f64 - now as f64) / (self.minutes * 60) as f64).clamp(0.0, 1.0)) }
    /// Used faster than its time is passing, by enough to matter.
    pub fn ahead(&self, now: u64) -> bool { self.runs_out.is_some_and(|t| t > now) || self.elapsed(now).is_some_and(|e| self.used >= 25.0 && self.used > e * 100.0 + 10.0) }
    pub fn words(&self, now: u64) -> String {
        let age = now.saturating_sub(self.seen); let old = if age > 3600 { format!(", reported {} ago", span(age)) } else { String::new() }; let Some(r) = self.resets else { return format!("Reset time not reported{old}") };
        let pace = match self.runs_out.filter(|t| *t > now) { Some(t) => format!(", may run out in {}", span(t - now)), None if self.ahead(now) => ", going faster than the time".into(), None => String::new() }; format!("Resets in {}{pace}{old}", span(r.saturating_sub(now)))
    }
}
/// A limit belongs to the account, so the newest report stands for every session. One that has started again since is dropped, because nothing is known about the new one.
pub fn latest(all: Vec<Limit>, now: u64) -> Vec<Limit> {
    let mut best: BTreeMap<(String, u64), Limit> = BTreeMap::new();
    for l in all { if !l.used.is_finite() || l.used < 0.0 || l.seen > now + 60 { continue } if match l.resets { Some(r) => r <= now || l.minutes > 0 && r > now + l.minutes * 60 + 3600, None => now.saturating_sub(l.seen) > 3600 } { continue }
        let k = (l.source.clone(), l.minutes); if best.get(&k).is_none_or(|b| b.seen < l.seen) { best.insert(k, l); } }
    best.into_values().collect()
}

// ---- the sessions as they are now

const RUNTIMES: [&str; 2] = ["Ollama", "llama.cpp"];
/// What one session last reported. Any program of this person's can write that file, so nothing in it is taken on trust.
#[derive(Clone, Debug, PartialEq)] pub struct Live { pub id: String, pub source: String, pub name: String, pub state: String, pub status: String, pub seen: u64, progress: u64, since: Option<u64>, pub pid: Option<u32>, pub told: u64, pub context: Option<f64>, pub detail: String }
pub fn live(rows: &[Value], now: u64) -> Vec<Live> {
    let mut out: Vec<Live> = rows.iter().filter_map(|v| {
        let source = v["source"].as_str().filter(|s| ["Claude", "Codex", "Amplifier", "Generic", "Ollama", "llama.cpp"].contains(s))?; let id = v["id"].as_str()?; let state = v["state"].as_str()?; let n = |k: &str| v[k].as_f64().filter(|x| x.is_finite() && *x >= 0.0); let i = |k: &str| n(k).map(|x| x as u64);
        let seen = i("seen")?; if state == "online" || now.saturating_sub(seen) > 86_400 { return None } let runtime = RUNTIMES.contains(&source); let stale = seen > now + 60 || now.saturating_sub(seen) > if runtime { 45 } else { 900 }; let progress = i("progress").unwrap_or(seen);
        let at = i("context_seen").unwrap_or(seen); let context = (!runtime && !["closed", "done", "unavailable", "unloaded"].contains(&state) && at <= now + 60 && now.saturating_sub(at) <= 900).then(|| n("percent").or_else(|| Some(n("used")? / n("window").filter(|w| *w > 0.0)? * 100.0))).flatten().map(|x| x.min(100.0));
        let status = match state { "closed" | "done" => "Finished", _ if stale => "Quiet", "approval" => "Needs approval", "limited" => "Rate limited", "empty" => "No models loaded", "unavailable" => "Runtime unavailable", "loaded" => "In memory", "unknown" if context.is_some() => "Context reported",
            _ if i("failures").unwrap_or(0) >= 3 => "Repeated failures or retries", "working" | "tool" if i("started").is_some_and(|s| now.saturating_sub(s) > 600) && now.saturating_sub(progress) > 600 => "Possible stall", "tool" => "Running a tool", s => &capital(s.to_string()) };
        Some(build(v, id, source, state, status.into(), seen, progress, context, now))
    }).collect();
    let rank = |l: &Live| match l.need() { Some(n) => (n.kind as u8, n.since), None if l.over() => (9, u64::MAX - l.seen), None => (5, u64::MAX - l.context.unwrap_or(0.0) as u64) }; out.sort_by(|a, b| rank(a).cmp(&rank(b)).then(a.id.cmp(&b.id))); out
}
#[allow(clippy::too_many_arguments)] fn build(v: &Value, id: &str, source: &str, state: &str, status: String, seen: u64, progress: u64, context: Option<f64>, now: u64) -> Live {
    let n = |k: &str| v[k].as_f64().filter(|x| x.is_finite() && *x >= 0.0); let i = |k: &str| n(k).map(|x| x as u64); let clean = |s: &str| s.chars().filter(|c| c.is_ascii_alphanumeric() || "_.:/-".contains(*c)).take(64).collect::<String>();
    let name = match folder(v["folder"].as_str()) { Some(f) => format!("{f} \u{b7} {source}"), None => format!("{source} \u{b7} {}", v["model"].as_str().map(clean).filter(|m| !m.is_empty()).unwrap_or_else(|| clean(id).chars().take(6).collect())) };
    let mut d = vec![format!("Updated {} ago", span(now.saturating_sub(seen)))]; if !RUNTIMES.contains(&source) && state != "unknown" { d.push(format!("progress {} ago", span(now.saturating_sub(progress)))) }
    if let Some(m) = v["model"].as_str().map(clean).filter(|m| !m.is_empty() && !name.ends_with(m.as_str())) { d.insert(0, m) }
    match (i("used"), i("window")) { (Some(u), Some(w)) => d.push(format!("{} of {} tokens in context", sessions::short(u), sessions::short(w))), (Some(u), None) => d.push(format!("{} tokens in context, window unknown", sessions::short(u))), _ => {} }
    if let Some(g) = v["growth"].as_f64() { d.push(format!("{g:+.0} tokens a minute")) } if let Some(c) = i("compactions").filter(|c| *c > 0) { let r = v["compact_times"].as_array().map_or(0, |t| t.iter().filter(|t| t.as_u64().unwrap_or(0) > now.saturating_sub(3600)).count()); d.push(format!("{c} compactions, {r} in the last hour")) }
    if let Some(f) = i("failures").filter(|f| *f > 0) { d.push(format!("{f} failures or retries")) } if let Some(t) = i("tokens") { d.push(format!("{} {}tokens so far", sessions::short(t), if source == "Claude" { "input " } else { "" })) } if let Some(o) = i("output") { d.push(format!("{} output tokens", sessions::short(o))) } if let Some(c) = n("cost") { d.push(format!("${c:.2} estimated")) }
    for (k, w) in [("bytes", "in memory"), ("vram", "on the graphics card")] { if let Some(b) = i(k) { d.push(format!("{} {w}", size(b >> 20))) } } if let Some(t) = n("tps") { d.push(format!("{t:.0} tokens a second")) } if let Some(q) = i("queue") { d.push(format!("{q} queued")) }
    Live { id: id.into(), source: source.into(), name, state: state.into(), status, seen, progress, since: i("since"), pid: i("pid").and_then(|p| u32::try_from(p).ok()).filter(|p| *p > 1), told: i("pid_seen").unwrap_or(seen).min(seen), context, detail: d.join(", ") }
}
impl Live {
    /// The folder it works in, when it said.
    pub fn folder(&self) -> Option<&str> { self.name.strip_suffix(&format!(" \u{b7} {}", self.source)) }
    pub fn over(&self) -> bool { self.status == "Finished" || self.status == "Quiet" }
    pub fn need(&self) -> Option<Need> {
        if RUNTIMES.contains(&self.source.as_str()) { return None } let kind = match self.status.as_str() { "Needs approval" => Why::Approval, "Possible stall" => Why::Stall, "Repeated failures or retries" => Why::Failures, _ => return None };
        Some(Need { id: self.id.clone(), name: self.name.clone(), kind, since: if kind == Why::Stall { self.progress } else { self.since.unwrap_or(self.progress) } })
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)] pub enum Why { Approval, Stall, Failures }
/// A session that can't go on without a person, or doesn't seem to be getting anywhere.
#[derive(Clone, Debug, PartialEq)] pub struct Need { pub id: String, pub name: String, pub kind: Why, pub since: u64 }
impl Need {
    pub fn words(&self, now: u64) -> String { let t = span(now.saturating_sub(self.since)); match self.kind { Why::Approval => format!("Waited {t} for approval"), Why::Stall => format!("No progress for {t}"), Why::Failures => "Keeps failing or retrying".into() } }
}
pub fn needs(all: &[Live]) -> Vec<Need> { let mut v: Vec<Need> = all.iter().filter_map(Live::need).collect(); v.sort_by(|a, b| (a.kind, a.since, &a.id).cmp(&(b.kind, b.since, &b.id))); v }
pub fn waiting(n: usize) -> String { if n == 1 { "1 agent needs you".into() } else { format!("{n} agents need you") } }

/// Whether trouble is with one session or with the provider behind several.
#[derive(Clone, Debug, PartialEq)] pub struct Provider { pub source: String, pub sessions: usize, pub struggling: usize }
/// A failed tool is not the provider's doing, so only throttling and retries count.
pub fn providers(all: &[Live]) -> Vec<Provider> {
    let mut by: BTreeMap<&str, (usize, usize)> = BTreeMap::new(); for l in all.iter().filter(|l| !l.over() && l.state != "unknown" && ["Claude", "Codex", "Amplifier"].contains(&l.source.as_str())) { let e = by.entry(&l.source).or_default(); e.0 += 1; if ["limited", "retry"].contains(&l.state.as_str()) { e.1 += 1 } }
    let mut v: Vec<Provider> = by.into_iter().map(|(s, (n, k))| Provider { source: s.into(), sessions: n, struggling: k }).collect(); v.sort_by_key(|p| std::cmp::Reverse(p.struggling)); v
}
impl Provider {
    pub fn trouble(&self) -> bool { self.struggling >= 2 }
    pub fn words(&self) -> String {
        let (n, k) = (self.sessions, self.struggling); if self.trouble() { return format!("{k} of {n} sessions are throttled or retrying at once. That points to the provider or your limit, not to one session.") }
        if k == 1 { return if n == 1 { "Its only session is throttled or retrying. One session can\u{2019}t tell a provider problem from its own.".into() } else { format!("1 of {n} sessions is throttled or retrying. The others are fine, so it is probably that session.") } }
        format!("{}, no throttling or retries reported.", if n == 1 { "1 session".into() } else { format!("{n} sessions") })
    }
}

// ---- what happened while nobody looked

/// One session over a stretch of the record: what it got done, and what held it up.
#[derive(Clone, Debug, PartialEq)] pub struct Story { pub id: String, pub name: String, pub from: u64, pub to: u64, pub turns: u64, pub failures: u64, pub waits: u64, pub waited: u64, pub tokens: u64, pub peak: Option<u64> }
/// The record has one look a minute, so what came and went between two looks isn't counted.
pub fn stories(all: &[Moment]) -> Vec<Story> {
    let mut out: HashMap<&str, Story> = HashMap::new(); let mut before: HashMap<&str, (u64, &sessions::Note)> = HashMap::new();
    for m in all { for n in m.x.iter().filter(|n| !RUNTIMES.contains(&n.s.as_str())) {
        let s = out.entry(&n.i).or_insert_with(|| Story { id: n.i.clone(), name: n.name(), from: m.t, to: m.t, turns: 0, failures: 0, waits: 0, waited: 0, tokens: 0, peak: None }); let was = before.get(n.i.as_str()).filter(|w| m.t.saturating_sub(w.0) <= 150).copied(); let new = was.is_none_or(|w| w.1.e != n.e);
        s.name = n.name(); s.to = m.t; s.peak = s.peak.max(n.mb); if n.e == "done" && new { s.turns += 1 } if ["failure", "retry", "limited"].contains(&n.e.as_str()) && new { s.failures += 1 }
        if n.e == "approval" { if new { s.waits += 1 } else if let Some(w) = was { s.waited += m.t - w.0 } } if let Some((a, b)) = was.and_then(|w| w.1.k).zip(n.k) { s.tokens += b.saturating_sub(a) } before.insert(&n.i, (m.t, n));
    } }
    let mut v: Vec<Story> = out.into_values().collect(); v.sort_by(|a, b| b.to.cmp(&a.to).then(a.id.cmp(&b.id))); v
}
impl Story {
    pub fn words(&self) -> String {
        let mut w = vec![]; let n = |n: u64, a: &str, b: &str| if n == 1 { format!("1 {a}") } else { format!("{n} {b}") }; if self.turns > 0 { w.push(n(self.turns, "turn finished", "turns finished")) } if self.waits > 0 { w.push(if self.waited >= 60 { format!("waited {} for you", span(self.waited)) } else { "asked for approval".into() }) }
        if self.failures > 0 { w.push(n(self.failures, "failure or retry", "failures or retries")) } if self.tokens > 0 { w.push(format!("{} tokens", sessions::short(self.tokens))) } if let Some(p) = self.peak { w.push(format!("up to {}", size(p))) } if w.is_empty() { "Seen, nothing finished".into() } else { capital(w.join(", ")) }
    }
}
/// One limit over a stretch of the record: when it was used up and starts again, or how close it came.
#[derive(Clone, Debug, PartialEq)] pub struct Ceiling { pub source: String, pub minutes: u64, pub peak: u64, pub full: Option<u64>, pub resets: Option<u64>, pub held: usize, from: u64, to: u64 }
/// Every time a limit was used up, the newest first. Then the highest point of each one that wasn't.
pub fn ceilings(all: &[Moment]) -> Vec<Ceiling> {
    let mut v: Vec<Ceiling> = vec![];
    for m in all { for k in &m.l {
        let same = |c: &Ceiling| match (c.resets, k.r) { (Some(a), Some(b)) => a > m.t && a.abs_diff(b) <= 600, (None, None) => k.u + 20 >= c.peak, _ => false };
        let i = match v.iter().rposition(|c| c.source == k.s && c.minutes == k.m).filter(|i| same(&v[*i])) { Some(i) => i, None => { v.push(Ceiling { source: k.s.clone(), minutes: k.m, peak: 0, full: None, resets: k.r, held: 0, from: m.t, to: m.t }); v.len() - 1 } };
        let c = &mut v[i]; c.peak = c.peak.max(k.u); c.resets = k.r; c.to = m.t; if k.u >= 100 { c.full.get_or_insert(m.t); }
    } }
    for c in v.iter_mut() { let Some(full) = c.full else { continue }; let end = c.resets.unwrap_or(c.to); let from = full.saturating_sub(600);
        c.held = all.iter().filter(|m| (from..=end).contains(&m.t)).flat_map(|m| &m.x).filter(|n| n.e == "limited" && c.source.split(" \u{b7} ").next() == Some(n.s.as_str())).map(|n| n.i.as_str()).collect::<HashSet<_>>().len() }
    let ran: HashSet<(String, u64)> = v.iter().filter(|c| c.full.is_some()).map(|c| (c.source.clone(), c.minutes)).collect(); let (mut out, rest): (Vec<_>, Vec<_>) = v.into_iter().partition(|c| c.full.is_some()); out.sort_by_key(|c| std::cmp::Reverse(c.full));
    let mut best: BTreeMap<(String, u64), Ceiling> = BTreeMap::new(); for c in rest { let k = (c.source.clone(), c.minutes); if !ran.contains(&k) && best.get(&k).is_none_or(|b| b.peak < c.peak) { best.insert(k, c); } }
    let mut rest: Vec<Ceiling> = best.into_values().collect(); rest.sort_by_key(|c| std::cmp::Reverse(c.peak)); out.extend(rest); out
}
impl Ceiling {
    pub fn title(&self) -> String { format!("{} \u{b7} {}", self.source, term(self.minutes)) }
    /// `clock` writes a time the way the window does.
    pub fn words(&self, now: u64, clock: impl Fn(u64) -> String) -> String {
        let Some(full) = self.full else { return format!("Highest recorded use was {}%.", self.peak) }; let mut w = format!("Used up by {}.", clock(full));
        if let Some(r) = self.resets { w += &format!(" {} at {}.", if r <= now { "Started again" } else { "Starts again" }, clock(r)) } match self.held { 0 => {} 1 => w += " 1 session was rate limited meanwhile.", n => w += &format!(" {n} sessions were rate limited meanwhile.") } w
    }
}
pub fn summary(all: &[Story], limits: &[Ceiling], crashes: u64) -> String {
    if all.is_empty() && crashes == 0 { return "No agent session reported in this time.".into() } let mut w = vec![]; let turns: u64 = all.iter().map(|s| s.turns).sum(); let held: Vec<&Story> = all.iter().filter(|s| s.waited >= 600).collect(); let failed = all.iter().filter(|s| s.failures > 0).count();
    if !all.is_empty() { w.push(format!("{}{}.", if all.len() == 1 { "1 session worked".into() } else { format!("{} sessions worked", all.len()) }, match turns { 0 => String::new(), 1 => " and finished 1 turn".into(), n => format!(" and finished {n} turns") })) }
    if let Some(x) = held.iter().max_by_key(|s| s.waited) { w.push(if held.len() == 1 { format!("{} waited {} for you.", x.name, span(x.waited)) } else { format!("{} waited for you, {} the longest at {}.", held.len(), x.name, span(x.waited)) }) }
    let ran: Vec<&Ceiling> = limits.iter().filter(|c| c.full.is_some()).collect(); match ran.as_slice() { [] => {} [c] => w.push(format!("The {} {} was used up.", c.source, small(&term(c.minutes)))), v => w.push(format!("Subscription limits were used up {} times.", v.len())) }
    if failed > 0 { w.push(if failed == 1 { "1 reported failures or retries.".into() } else { format!("{failed} reported failures or retries.") }) } if crashes > 0 { w.push(if crashes == 1 { "1 crash was recorded.".into() } else { format!("{crashes} crashes were recorded.") }) } w.join(" ")
}
/// A stretch when the computer was short of memory or flat out, and what changed most just before.
#[derive(Clone, Debug, PartialEq)] pub struct Slowdown { pub from: u64, pub to: u64, pub memory: bool, pub title: String, pub detail: String }
pub fn slowdowns(samples: &[Sample], all: &[Moment]) -> Vec<Slowdown> {
    let v: Vec<&Sample> = samples.iter().filter(|s| s.e.is_none()).collect();
    let find = |hot: fn(&Sample) -> bool, least: u64| { let mut r: Vec<(u64, u64)> = vec![]; let mut open = false; for s in &v { if !hot(s) { open = false; continue } match r.last_mut() { Some(l) if open && s.t.saturating_sub(l.1) <= 180 => l.1 = s.t, _ => r.push((s.t, s.t)) } open = true } r.retain(|r| r.1 - r.0 >= least); r };
    let low = find(|s| s.m >= 85 || s.p >= 2, 30); let mut busy = find(|s| s.c >= 90, 120); busy.retain(|b| !low.iter().any(|l| l.0 <= b.1 && b.0 <= l.1));
    let mut out: Vec<Slowdown> = low.into_iter().map(|r| (r, true)).chain(busy.into_iter().map(|r| (r, false))).map(|((a, b), memory)| Slowdown { from: a, to: b, memory, title: format!("{}{}", if memory { "Memory ran low for " } else { "The processor was flat out for " }, span((b - a).max(60))), detail: cause(a, b, &v, all) }).collect();
    out.sort_by_key(|s| std::cmp::Reverse(s.from)); out.truncate(5); out
}
/// Growth is measured, but that it was the reason is not, so the words never claim it.
fn cause(a: u64, b: u64, v: &[&Sample], all: &[Moment]) -> String {
    let then = sessions::at(all, a.saturating_sub(600)); let top = b.min(a + 120); let mut best: Option<(&sessions::Note, u64, bool)> = None;
    for n in sessions::at(all, top) { let Some(mb) = n.mb else { continue }; let old = then.iter().find(|o| o.i == n.i).and_then(|o| o.mb); let by = mb.saturating_sub(old.unwrap_or(0)); if by > best.map_or(0, |b| b.1) { best = Some((n, by, old.is_none())) } }
    if let Some((n, by, new)) = best.filter(|b| b.1 >= 256) { return format!("{} changed most in the ten minutes before: {}{}.", n.name(), if new { format!("it appeared, with {}", size(by)) } else { format!("up {}", size(by)) }, match n.e.as_str() { "tool" => ", while running a tool", "approval" => ", while waiting for approval", _ => "" }) }
    let apps = |from: u64, to: u64| v.iter().rev().find(|s| s.a.is_some() && s.t <= to && s.t > from).and_then(|s| s.a.as_ref()); let early = a.saturating_sub(600);
    if let (Some(now), Some(old)) = (apps(0, top), apps(early.saturating_sub(900), early)) { let mut best = ("", 0); for (n, mb) in now { let d = mb.saturating_sub(old.get(n).copied().unwrap_or(0)); if d > best.1 { best = (n, d) } } if best.1 >= 256 { return format!("No session stood out. The app {} grew by {} in the ten minutes before.", best.0, size(best.1)) } }
    "Nothing in the record grew much in the ten minutes before.".into()
}

// ---- what the sessions run

/// A program and what started it.
#[derive(Clone, Debug, Default)] pub struct Running { pub pid: u32, pub up: u32, pub name: String, pub bytes: u64, pub start: u64, pub args: Vec<String> }
type By<'a> = HashMap<u32, &'a Running>;
fn above<'a>(p: &Running, by: &By<'a>) -> Option<&'a Running> { by.get(&p.up).copied().filter(|u| u.pid != p.pid && u.start <= p.start) }
/// Which session a program came from: the nearest one above it.
fn root(pid: u32, roots: &HashSet<u32>, by: &By) -> Option<u32> { let mut at = *by.get(&pid)?; for _ in 0..64 { if roots.contains(&at.pid) { return Some(at.pid) } at = above(at, by)? } None }

#[derive(Clone, Debug, PartialEq)] pub struct Tree { pub pid: u32, pub name: String, pub own: u64, pub kinds: Vec<(String, usize, u64)>, pub grew: Option<i64> }
impl Tree { pub fn total(&self) -> u64 { self.own + self.kinds.iter().map(|k| k.2).sum::<u64>() }
    pub fn words(&self) -> String { if self.kinds.is_empty() { return "Started nothing that is still running".into() } let mut s = self.kinds.iter().take(5).map(|(n, c, mb)| format!("{}{n} {}", if *c > 1 { format!("{c} \u{d7} ") } else { String::new() }, size(*mb))).collect::<Vec<_>>().join(", "); if self.kinds.len() > 5 { s += &format!(" and {} more", self.kinds.len() - 5) } s } }
pub fn trees(sessions: &[(u32, String)], all: &[Running], before: &HashMap<u32, u64>) -> Vec<Tree> {
    let by: By = all.iter().map(|r| (r.pid, r)).collect(); let roots: HashSet<u32> = sessions.iter().map(|s| s.0).collect(); let mut kids: HashMap<u32, BTreeMap<&str, (usize, u64)>> = HashMap::new();
    for r in all.iter().filter(|r| !roots.contains(&r.pid)) { if let Some(x) = root(r.pid, &roots, &by) { let e = kids.entry(x).or_default().entry(&r.name).or_default(); e.0 += 1; e.1 += r.bytes } }
    let mut seen = HashSet::new(); let mut v: Vec<Tree> = sessions.iter().filter_map(|(pid, name)| { let me = by.get(pid)?; if !seen.insert(*pid) { return None } let same = sessions.iter().filter(|s| s.0 == *pid).count();
        let mut kinds: Vec<_> = kids.remove(pid).unwrap_or_default().into_iter().map(|(n, (c, b))| (n.to_string(), c, b >> 20)).collect(); kinds.sort_by_key(|k| std::cmp::Reverse(k.2)); let mut t = Tree { pid: *pid, name: if same > 1 { format!("{name} and {} more", same - 1) } else { name.clone() }, own: me.bytes >> 20, kinds, grew: None }; t.grew = before.get(pid).map(|b| t.total() as i64 - *b as i64); Some(t) }).collect();
    v.sort_by_key(|t| std::cmp::Reverse(t.total())); v
}
/// A tool server that several sessions each started for themselves.
#[derive(Clone, Debug, PartialEq)] pub struct Server { pub name: String, pub copies: usize, pub mb: u64, pub spare: u64, pub users: Vec<String> }
impl Server { pub fn words(&self) -> String { let mut s = if self.copies == 1 { "1 copy".to_string() } else { format!("{} copies", self.copies) }; if self.spare > 0 { s += &format!(", about {} more than one would need", size(self.spare)) } if !self.users.is_empty() { s += &format!(". Started by {}", list(&self.users)) } s } }
/// The package or script a command runs, if it says it is an MCP server. Anything that could hold a secret is passed over, and nothing else of the command is kept.
pub fn server(args: &[String]) -> Option<String> {
    let plain = |s: &str| { let k: String = s.chars().filter(|c| c.is_ascii_alphanumeric() || "@/_.-".contains(*c)).take(60).collect(); (!k.is_empty()).then_some(k) }; let last = |s: &str| s.rsplit('/').next().unwrap_or("").to_string();
    for (i, a) in args.iter().take(12).enumerate() {
        if a.starts_with("--mcp") && !a.contains('=') && i > 0 { return plain(last(&args[0].replace('\\', "/")).trim_end_matches(".exe")) } if a.starts_with('-') || a.len() > 400 || a.contains(['=', ' ']) && !a.contains('\\') || a.contains('=') || a.contains("://") { continue }
        let n = a.replace('\\', "/"); let mut n = if let Some((_, r)) = n.rsplit_once("/node_modules/") { let mut p = r.split('/'); match p.next() { Some(".bin") => p.next().unwrap_or("").to_string(), Some(f) if f.starts_with('@') => format!("{f}/{}", p.next().unwrap_or("")), Some(f) => f.to_string(), None => continue } } else if n.starts_with('@') { n } else { last(&n) };
        let l = n.to_lowercase(); if !l.contains("mcp") && !l.contains("modelcontextprotocol") { continue } for e in [".js", ".mjs", ".cjs", ".py", ".ts", ".exe", ".cmd"] { if l.ends_with(e) { n.truncate(n.len() - e.len()) } } if let Some(v) = n.char_indices().skip(1).find(|c| c.1 == '@').map(|c| c.0) { n.truncate(v) } return plain(&n)
    }
    None
}
pub fn servers(all: &[Running], sessions: &[(u32, String)]) -> Vec<Server> {
    let by: By = all.iter().map(|r| (r.pid, r)).collect(); let roots: HashSet<u32> = sessions.iter().map(|s| s.0).collect(); let named: HashMap<u32, String> = all.iter().filter_map(|r| Some((r.pid, server(&r.args)?))).collect(); let mut heads: HashMap<u32, u64> = HashMap::new();
    // npx starts node, which starts the server. All of that is one copy.
    for r in all.iter().filter(|r| !roots.contains(&r.pid)) { let mut at = r; let mut found = named.contains_key(&r.pid).then_some(r.pid); for _ in 0..64 { if roots.contains(&at.pid) { break } let Some(u) = above(at, &by) else { break }; at = u; if let Some(x) = named.get(&at.pid) { if found.is_none_or(|f| &named[&f] == x) { found = Some(at.pid) } } } if let Some(h) = found { *heads.entry(h).or_default() += r.bytes } }
    let mut group: BTreeMap<&str, Vec<(u32, u64)>> = BTreeMap::new(); for (p, b) in &heads { group.entry(&named[p]).or_default().push((*p, b >> 20)) }
    let mut v: Vec<Server> = group.into_iter().map(|(n, l)| { let mb: u64 = l.iter().map(|x| x.1).sum(); let who: BTreeSet<String> = l.iter().filter_map(|x| root(x.0, &roots, &by)).filter_map(|r| sessions.iter().find(|s| s.0 == r)).map(|s| s.1.clone()).collect(); Server { name: n.into(), copies: l.len(), mb, spare: mb - l.iter().map(|x| x.1).max().unwrap_or(0), users: who.into_iter().collect() } }).collect();
    v.sort_by_key(|s| std::cmp::Reverse((s.spare, s.mb))); v
}
/// Something only one can use well at a time, who has it, and who asked for it.
#[derive(Clone, Debug, PartialEq)] pub struct Shared { pub name: &'static str, pub users: Vec<String>, pub holders: Vec<String>, pub waiting: Vec<String> }
impl Shared {
    pub fn outside(&self) -> bool { !self.users.is_empty() && (!self.holders.is_empty() || !self.waiting.is_empty()) && self.users.iter().any(|u| { let u = u.to_lowercase(); !self.holders.iter().any(|h| { let h = h.to_lowercase(); u.contains(&h) || u.rsplit(" \u{b7} ").next().is_some_and(|s| h.contains(s)) }) }) }
    pub fn words(&self) -> String { let mut s = if self.users.is_empty() { "Nothing is using it.".to_string() } else { format!("In use: {}.", self.users.join("; ")) }; if !self.holders.is_empty() { s += &format!(" Reserved by {}.", list(&self.holders)) } else if !self.users.is_empty() { s += " Nobody reserved it." } if !self.waiting.is_empty() { s += &format!(" {} {} waiting.", list(&self.waiting), if self.waiting.len() == 1 { "is" } else { "are" }) } s }
}
/// `gpu` is each app's share in percent.
pub fn shared(all: &[Running], gpu: &[(String, u64)], sessions: &[(u32, String)], turns: &[AgentTurn]) -> Vec<Shared> {
    let by: By = all.iter().map(|r| (r.pid, r)).collect(); let roots: HashSet<u32> = sessions.iter().map(|s| s.0).collect(); let asked = |words: &[&str], s: Turn| { let mut v: Vec<String> = vec![]; for t in turns.iter().filter(|t| t.state == s && t.tools.iter().any(|x| words.iter().any(|w| x.to_lowercase().contains(w)))) { if !v.contains(&t.agent) { v.push(t.agent.clone()) } } v };
    let mut sims: Vec<String> = vec![]; for r in all.iter().filter(|r| r.name == "Emulator" || r.name.starts_with("qemu-system")) { let s = root(r.pid, &roots, &by).and_then(|x| sessions.iter().find(|s| s.0 == x)).map_or("Emulator".to_string(), |s| format!("Emulator, started by {}", s.1)); if !sims.contains(&s) { sims.push(s) } } sims.truncate(3);
    let mut g: Vec<&(String, u64)> = gpu.iter().filter(|g| g.1 >= 5).collect(); g.sort_by_key(|g| std::cmp::Reverse(g.1)); let e = ["simulator", "emulator"]; let k = ["gpu", "graphics"];
    vec![Shared { name: "Emulator", users: sims, holders: asked(&e, Turn::Running), waiting: asked(&e, Turn::Waiting) }, Shared { name: "Graphics processor", users: g.iter().take(3).map(|g| format!("{} ({}%)", g.0, g.1.min(100))).collect(), holders: asked(&k, Turn::Running), waiting: asked(&k, Turn::Waiting) }]
}
/// A port something is listening on: who, by name and number, and whether only this computer can reach it.
#[derive(Clone, Debug, PartialEq)] pub struct Port { pub port: u16, pub owners: Vec<(u32, String)>, pub local: bool }
impl Port { /** One has it on every address and the other on a single one, so which of them answers depends on how it is asked. */ pub fn clash(&self) -> bool { self.owners.len() > 1 }
    pub fn words(&self) -> String { format!("{}{}", self.owners.iter().map(|(p, n)| format!("{n} ({p})")).collect::<Vec<_>>().join(" and "), if self.local { ", this computer only" } else { "" }) } }
/// From each listening socket: port, whether its address is this computer's own, and the program.
pub fn ports(sockets: &[(u16, bool, u32)], name: impl Fn(u32) -> String) -> Vec<Port> {
    let mut by: BTreeMap<u16, Port> = BTreeMap::new(); for (port, local, pid) in sockets { let p = by.entry(*port).or_insert(Port { port: *port, owners: vec![], local: true }); p.local &= local; if !p.owners.iter().any(|o| o.0 == *pid) { p.owners.push((*pid, name(*pid))) } }
    let mut v: Vec<Port> = by.into_values().collect(); v.sort_by_key(|p| (!p.clash(), p.port)); v
}
/// `netstat -ano -p TCP` on Windows. Its words are translated there, so a listening socket is known by its far end: nobody.
pub fn netstat(text: &str) -> Vec<(u16, bool, u32)> { text.lines().filter_map(|l| { let v: Vec<&str> = l.split_whitespace().collect(); if v.len() < 4 || !v[0].starts_with("TCP") || !(v[2].ends_with(":0")) { return None } let (a, p) = v[1].rsplit_once(':')?; Some((p.parse().ok()?, a.starts_with("127.") || a == "[::1]", v.last()?.parse().ok()?)) }).collect() }
/// `/proc/net/tcp` and `tcp6` on Linux: port, whether local, and the socket's number.
pub fn proc_net(text: &str) -> Vec<(u16, bool, u64)> { text.lines().skip(1).filter_map(|l| { let v: Vec<&str> = l.split_whitespace().collect(); if v.get(3) != Some(&"0A") { return None } let (a, p) = v[1].split_once(':')?; Some((u16::from_str_radix(p, 16).ok()?, a.len() == 8 && a.ends_with("7F") || a == "00000000000000000000000001000000", v.get(9)?.parse().ok()?)) }).collect() }

/// A folder that tends to fill the disk. Only its name is shown and kept.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)] pub struct Place { pub name: String, pub kind: String, pub mb: u64, #[serde(default)] pub was: Option<u64>, #[serde(default)] pub since: Option<u64>, #[serde(default)] pub note: Option<String> }
impl Place { pub fn words(&self, now: u64) -> String { let w = self.change(now); match &self.note { Some(n) => format!("{w}. {n}"), None => w } } fn change(&self, now: u64) -> String { let (Some(was), Some(since)) = (self.was, self.since) else { return "First measurement".into() }; let d = self.mb as i64 - was as i64; let t = span(now.saturating_sub(since)); if d.abs() < 10 { format!("Unchanged in {t}") } else { format!("{} {} in {t}", if d > 0 { "Up" } else { "Down" }, size(d.unsigned_abs())) } } }
pub fn compare(new: Vec<Place>, old: &[Place], at: u64) -> Vec<Place> { let mut v: Vec<Place> = new.into_iter().filter(|n| n.mb > 0).map(|mut n| { if let Some(o) = old.iter().find(|o| o.name == n.name) { n.was = Some(o.mb); n.since = Some(at) } n }).collect(); v.sort_by_key(|p| std::cmp::Reverse(p.mb)); v }
const BUILDS: [&str; 9] = ["node_modules", "target", ".build", "build", "dist", ".next", "DerivedData", ".venv", "venv"];
pub fn places(home: &Path, folders: &[PathBuf]) -> Vec<(String, &'static str, PathBuf)> {
    let mut out: Vec<(String, &'static str, PathBuf)> = vec![]; let mut add = |n: String, k, p: PathBuf| { if p.symlink_metadata().is_ok_and(|m| m.is_dir()) && !out.iter().any(|o| o.2 == p) { let n = if out.iter().any(|o| o.0 == n) { format!("{n} ({})", out.len() + 1) } else { n }; out.push((n, k, p)) } };
    for (n, k, p) in [("Tool caches", "Caches", ".cache"), ("npm cache", "Caches", ".npm"), ("npm cache", "Caches", "AppData/Local/npm-cache"), ("pip cache", "Caches", "AppData/Local/pip"), ("Cargo downloads", "Caches", ".cargo/registry"), ("Gradle cache", "Caches", ".gradle/caches"), ("Temporary files", "Caches", "AppData/Local/Temp"), ("App logs", "Logs", ".local/state"), ("Android emulators", "Build output", ".android/avd"), ("Ollama models", "Local models", ".ollama/models"), ("LM Studio models", "Local models", ".lmstudio/models"), ("Podman", "Containers", ".local/share/containers"), ("Claude Code records", "Agent records", ".claude/projects"), ("Codex records", "Agent records", ".codex/sessions")] { add(n.into(), k, home.join(p)) }
    let roots: BTreeSet<PathBuf> = folders.iter().filter_map(|f| f.ancestors().take_while(|a| *a != home && !home.starts_with(a)).find(|a| a.join(".git").exists()).map(Into::into)).collect(); let name = |p: &Path| p.file_name().map_or(String::new(), |n| n.to_string_lossy().into_owned());
    for r in roots { for b in BUILDS { add(format!("{} \u{b7} {b}", name(&r)), "Build output", r.join(b)) } for t in worktrees(&r).into_iter().filter(|t| *t != r) { add(format!("{} \u{b7} worktree of {}", name(&t), name(&r)), "Worktrees", t) } } out
}
/// The other worktrees of the same repository, which git lists in its own folder.
fn worktrees(root: &Path) -> Vec<PathBuf> {
    let mut git = root.join(".git"); if git.is_file() { let Some(g) = std::fs::read_to_string(&git).ok().and_then(|s| s.trim().strip_prefix("gitdir: ").map(PathBuf::from)) else { return vec![] }; git = match g.parent().and_then(Path::parent) { Some(p) => p.into(), None => return vec![] } }
    let mut v: Vec<PathBuf> = std::fs::read_dir(git.join("worktrees")).into_iter().flatten().flatten().take(40).filter_map(|e| Some(Path::new(std::fs::read_to_string(e.path().join("gitdir")).ok()?.trim()).parent()?.to_path_buf())).filter(|p| p.is_absolute()).collect(); v.sort(); v
}

// ---- looking at the computer. Only while someone has the page open

/// Everything the Workload page shows.
#[derive(Clone, Debug, Default)] pub struct Work { pub trees: Vec<Tree>, pub servers: Vec<Server>, pub shared: Vec<Shared>, pub ports: Vec<Port>, pub folders: Vec<PathBuf>, pub engines: Vec<crate::containers::Engine> }
/// Each session comes with when it said which program it is: a program that started later only has the same number.
pub fn work(sessions: Vec<(u32, String, u64)>, gpu: Vec<(String, u64)>, turns: Vec<AgentTurn>, before: HashMap<u32, u64>) -> Work {
    use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind}; let mut s = System::new(); s.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_memory().without_tasks());
    let mut all: Vec<Running> = s.processes().iter().map(|(i, p)| { let n = p.name().to_string_lossy(); Running { pid: i.as_u32(), up: p.parent().map_or(0, |u| u.as_u32()), name: n.strip_suffix(".exe").unwrap_or(&n).into(), bytes: p.memory(), start: p.start_time(), args: vec![] } }).collect();
    // The words a program was started with, for the few that could be a tool server. They are looked through and let go. Its environment is never read.
    let look: Vec<sysinfo::Pid> = all.iter().filter(|r| { let n = r.name.to_lowercase(); ["node", "npm", "npx", "uv", "uvx", "bun", "deno", "docker"].contains(&n.as_str()) || n.starts_with("python") || n.contains("mcp") }).map(|r| sysinfo::Pid::from_u32(r.pid)).chain(sessions.iter().map(|s| sysinfo::Pid::from_u32(s.0))).collect();
    s.refresh_processes_specifics(ProcessesToUpdate::Some(&look), false, ProcessRefreshKind::nothing().with_cmd(UpdateKind::Always).with_cwd(UpdateKind::Always).without_tasks()); for r in &mut all { if let Some(p) = s.process(sysinfo::Pid::from_u32(r.pid)) { r.args = p.cmd().iter().take(40).map(|a| a.to_string_lossy().into_owned()).collect() } }
    let live: Vec<(u32, String)> = sessions.into_iter().filter(|x| all.iter().any(|r| r.pid == x.0 && r.start <= x.2 + 5)).map(|x| (x.0, x.1)).collect(); let folders: BTreeSet<PathBuf> = live.iter().filter_map(|x| s.process(sysinfo::Pid::from_u32(x.0))?.cwd().map(Into::into)).collect(); let homes: Vec<(PathBuf, String)> = live.iter().filter_map(|x| Some((s.process(sysinfo::Pid::from_u32(x.0))?.cwd()?.to_path_buf(), x.1.clone()))).collect();
    let mut engines = crate::containers::look(); let machine: u64 = all.iter().filter(|r| crate::containers::is_machine(&r.name)).map(|r| r.bytes).sum(); for e in &mut engines { if machine > 0 { e.held = Some(machine); e.shared = true } if let Some(h) = std::env::home_dir() { crate::containers::beside(&mut e.all, &homes, &h) } }
    let name = |p: u32| all.iter().find(|r| r.pid == p).map_or("unknown".to_string(), |r| r.name.clone());
    Work { trees: trees(&live, &all, &before), servers: servers(&all, &live), shared: shared(&all, &gpu, &live, &turns), ports: ports(&listening(), name), folders: folders.into_iter().collect(), engines }
}
#[cfg(target_os = "linux")] fn listening() -> Vec<(u16, bool, u32)> {
    let open: Vec<(u16, bool, u64)> = ["/proc/net/tcp", "/proc/net/tcp6"].iter().filter_map(|f| std::fs::read_to_string(f).ok()).flat_map(|t| proc_net(&t)).collect(); let mut out = vec![];
    for d in std::fs::read_dir("/proc").into_iter().flatten().flatten() { let Some(pid) = d.file_name().to_str().and_then(|n| n.parse::<u32>().ok()) else { continue }; for f in std::fs::read_dir(d.path().join("fd")).into_iter().flatten().flatten() { if let Some(n) = std::fs::read_link(f.path()).ok().and_then(|l| l.to_str()?.strip_prefix("socket:[")?.strip_suffix(']')?.parse::<u64>().ok()) { out.extend(open.iter().filter(|o| o.2 == n).map(|o| (o.0, o.1, pid))) } } }
    out
}
#[cfg(windows)] fn listening() -> Vec<(u16, bool, u32)> { use std::os::windows::process::CommandExt; std::process::Command::new("netstat").args(["-ano", "-p", "TCP"]).creation_flags(0x0800_0000 /* no console window */).output().map_or(vec![], |o| netstat(&String::from_utf8_lossy(&o.stdout))) }
#[cfg(not(any(windows, target_os = "linux")))] fn listening() -> Vec<(u16, bool, u32)> { vec![] }
/// How much a folder holds on the disk. Links are never followed.
fn held(p: &Path) -> u64 {
    let mut sum = 0; let mut todo = vec![p.to_path_buf()]; #[cfg(unix)] let mut seen = HashSet::new();
    while let Some(d) = todo.pop() { for e in std::fs::read_dir(&d).into_iter().flatten().flatten() { let Ok(m) = e.metadata() else { continue }; if m.is_symlink() { continue } if m.is_dir() { todo.push(e.path()); continue }
        #[cfg(unix)] { use std::os::unix::fs::MetadataExt; if m.nlink() < 2 || seen.insert((m.dev(), m.ino())) { sum += m.blocks() * 512 } } #[cfg(not(unix))] { sum += m.len() } } }
    sum
}
/// Measured when someone asks, and compared with the last time. It can take a minute.
#[derive(Clone, Debug, Default, Serialize, Deserialize)] pub struct Disk { pub at: u64, pub places: Vec<Place> }
fn disk_file() -> Option<PathBuf> { Some(crate::state_file().parent()?.join("disk.json")) }
pub fn last_disk() -> Disk { disk_file().and_then(|f| std::fs::read(f).ok()).and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default() }
pub fn measure(folders: &[PathBuf]) -> Disk {
    let old = last_disk(); let Some(home) = std::env::home_dir() else { return old }; let new = places(&home, folders).into_iter().map(|(name, kind, p)| Place { name, kind: kind.into(), mb: held(&p) >> 20, was: None, since: None, note: None }).chain(crate::containers::space()).collect();
    let d = Disk { at: crate::now(), places: compare(new, &old.places, old.at) }; if let (Some(f), Ok(b)) = (disk_file(), serde_json::to_vec(&d)) { std::fs::write(f, b).ok(); } d
}

#[cfg(test)] mod tests {
    use super::*; use crate::sessions::Note; use serde_json::json;
    const T: u64 = 1_800_000_000; const G: u64 = 1 << 30;
    fn row(id: &str, more: Value) -> Value { let mut v = json!({"id": id, "source": "Claude", "folder": "app", "state": "working", "seen": T - 5, "progress": T - 5}); v.as_object_mut().unwrap().extend(more.as_object().unwrap().clone()); v }
    fn run(pid: u32, up: u32, name: &str, mb: u64, args: &[&str]) -> Running { Running { pid, up, name: name.into(), bytes: mb << 20, start: pid as u64, args: args.iter().map(|a| a.to_string()).collect() } }

    #[test] fn the_newest_report_of_a_limit_stands() {
        let l = |minutes, used, resets, seen| Limit { source: "Claude".into(), minutes, used, resets, seen, runs_out: None }; let v = latest(vec![l(300, 40.0, Some(T + 9000), T - 600), l(300, 64.0, Some(T + 9000), T - 5), l(10_080, 38.0, Some(T + 86_400), T - 5)], T);
        assert_eq!(v.iter().map(|l| (l.title(), l.used)).collect::<Vec<_>>(), [("5-hour limit".to_string(), 64.0), ("Weekly limit".to_string(), 38.0)]); assert_eq!(v[0].words(T), "Resets in 2 h 30 min, going faster than the time"); assert!(!v[1].ahead(T));
        assert!(latest(vec![l(300, 99.0, Some(T - 1), T - 5)], T).is_empty(), "it has started again since, and nothing is known about the new one"); assert!(latest(vec![l(300, 99.0, None, T - 4000)], T).is_empty());
        let open = l(0, 30.0, Some(T + 9_000_000), T); assert_eq!((latest(vec![open.clone()], T).len(), open.title().as_str(), open.elapsed(T)), (1, "Current limit", None)); assert_eq!(Limit { runs_out: Some(T + 2400), ..l(300, 80.0, Some(T + 9000), T) }.words(T), "Resets in 2 h 30 min, may run out in 40 min");
    }
    #[test] fn whoever_waits_comes_first() {
        let v = live(&[row("d", json!({"percent": 90})), row("a", json!({"state": "retry", "failures": 4})), row("b", json!({"state": "approval", "since": T - 60})), row("c", json!({"state": "approval", "since": T - 600})), row("e", json!({"state": "tool", "started": T - 900, "progress": T - 700})), row("f", json!({"state": "closed"})), row("g", json!({"state": "limited"}))], T);
        assert_eq!(v.iter().map(|l| l.id.as_str()).collect::<Vec<_>>(), ["c", "b", "e", "a", "d", "g", "f"]); let n = needs(&v); assert_eq!((n.len(), n[0].words(T).as_str(), n[2].kind), (4, "Waited 10 min for approval", Why::Stall)); assert_eq!(waiting(1), "1 agent needs you");
        assert_eq!(live(&[row("a", json!({"folder": "/home/me/secret"}))], T)[0].name, "Claude \u{b7} a", "a path is never a name"); assert!(live(&[json!({"id": 4}), json!("x"), row("a", json!({"source": "Other"}))], T).is_empty());
    }
    #[test] fn a_client_shows_its_model_tokens_and_cost() { let v = live(&[row("a", json!({"source": "Codex", "model": "gpt-test", "tokens": 2100, "output": 100, "cost": 0.0125}))], T); for part in ["gpt-test", "2K tokens so far", "100 output tokens", "$0.01 estimated"] { assert!(v[0].detail.contains(part), "{part} is missing from {}", v[0].detail) } }
    #[test] fn one_session_is_not_a_provider_problem() {
        let p = |s: &[&str]| providers(&live(&s.iter().enumerate().map(|(i, s)| row(&i.to_string(), json!({"state": s}))).collect::<Vec<_>>(), T)); assert!(!p(&["limited", "working"])[0].trouble()); assert!(p(&["limited", "retry", "working"])[0].trouble()); assert!(p(&["failure", "failure"])[0].words().contains("no throttling"));
    }
    fn note(e: &str, k: u64, mb: u64) -> Note { Note { i: "a1".into(), s: "Claude".into(), e: e.into(), k: Some(k), mb: Some(mb), f: Some("app".into()), ..Default::default() } }
    #[test] fn a_night_in_a_sentence() {
        let m: Vec<Moment> = (0..30).map(|i| Moment { t: T + i * 60, l: vec![], x: vec![note(match i { 0..5 => "tool", 5 => "done", 6..22 => "approval", _ => "failure" }, 1000 * i, 500 + i)] }).collect(); let s = stories(&m);
        assert_eq!(s[0].words(), "1 turn finished, waited 15 min for you, 1 failure or retry, 29K tokens, up to 529 MB"); assert_eq!(summary(&s, &[], 1), "1 session worked and finished 1 turn. app \u{b7} Claude waited 15 min for you. 1 reported failures or retries. 1 crash was recorded."); assert_eq!(summary(&[], &[], 0), "No agent session reported in this time.");
    }
    #[test] fn whether_a_limit_stopped_the_work() {
        use crate::sessions::Mark; let k = |s: &str, m, u, r| Mark { s: s.into(), m, u, r: Some(r) }; let end = T + 1800;
        let m: Vec<Moment> = (0..60).map(|i| { let t = T + i * 60; let mut l = vec![k("Claude", 10_080, 40 + i / 10, T + 400_000)]; if t < end { l.push(k("Claude", 300, (80 + i * 2).min(100), end + i % 3)) } else { l.push(k("Claude", 300, 3, end + 18_000)) } if i % 2 == 1 { l.clear() }
            Moment { t, l, x: vec![note(if (11..29).contains(&i) { "limited" } else { "tool" }, 0, 1), Note { i: "b2".into(), s: "Codex".into(), e: "limited".into(), ..Default::default() }] } }).collect();
        let c = ceilings(&m); assert_eq!(c.len(), 2, "{c:?}"); assert_eq!((c[0].full, c[0].held, c[0].title().as_str()), (Some(T + 600), 1, "Claude \u{b7} 5-hour limit"), "a Codex session isn't held up by Claude's limit"); let clock = |t: u64| format!("+{}", (t - T) / 60);
        assert_eq!(c[0].words(T + 3600, clock), "Used up by +10. Started again at +30. 1 session was rate limited meanwhile."); assert!(c[0].words(T + 700, clock).contains("Starts again at")); assert_eq!((c[1].minutes, c[1].words(T, clock).as_str()), (10_080, "Highest recorded use was 45%."));
        assert!(summary(&stories(&m), &c, 0).contains("The Claude 5-hour limit was used up."), "{}", summary(&stories(&m), &c, 0)); assert!(ceilings(&[]).is_empty());
    }
    #[test] fn a_calm_reading_ends_a_slowdown_and_a_missing_one_does_not() {
        let at = |v: &[(u64, u64)]| slowdowns(&v.iter().map(|(t, m)| Sample { t: T + t, m: *m, p: 1, ..Default::default() }).collect::<Vec<_>>(), &[]).len();
        assert_eq!(at(&[(0, 95), (60, 10), (120, 95)]), 0); assert_eq!(at(&[(0, 95), (120, 95)]), 1);
    }
    #[test] fn what_grew_before_a_slowdown() {
        let s: Vec<Sample> = (0..40).map(|i| Sample { t: T + i * 60, m: if i >= 20 && i < 25 { 91 } else { 50 }, p: 1, ..Default::default() }).collect(); let m: Vec<Moment> = (0..40).map(|i| Moment { t: T + i * 60, l: vec![], x: vec![note("tool", 0, if i < 15 { 500 } else { 3572 })] }).collect();
        let d = slowdowns(&s, &m); assert_eq!((d.len(), d[0].title.as_str(), d[0].detail.as_str()), (1, "Memory ran low for 4 min", "app \u{b7} Claude changed most in the ten minutes before: up 3.0 GB, while running a tool.")); assert!(slowdowns(&s, &[])[0].detail.starts_with("Nothing in the record"));
    }
    #[test] fn work_is_traced_to_its_session() {
        let all = [run(1, 0, "init", 5, &[]), run(10, 1, "claude", 400, &[]), run(11, 10, "cc", 900, &[]), run(12, 11, "cc", 100, &[]), run(20, 1, "codex", 300, &[]), run(21, 20, "npm", 50, &["npm", "exec", "@playwright/mcp@latest"]), run(22, 21, "node", 200, &["node", "/x/node_modules/@playwright/mcp/cli.js"]), run(30, 10, "node", 240, &["node", "/y/node_modules/@playwright/mcp/cli.js"])];
        let s = [(10, "app \u{b7} Claude".to_string()), (20, "site \u{b7} Codex".to_string())]; let t = trees(&s, &all, &[(10, 640)].into()); assert_eq!((t[0].total(), t[0].grew, t[0].kinds[0].clone()), (1640, Some(1000), ("cc".into(), 2, 1000))); assert_eq!(t[1].total(), 550);
        let v = servers(&all, &s); assert_eq!((v.len(), v[0].name.as_str(), v[0].copies, v[0].mb, v[0].spare, v[0].users.len()), (1, "@playwright/mcp", 2, 490, 240, 2)); assert_eq!(server(&["node".into(), "--token=mcp-secret".into(), "https://x/mcp".into()]), None);
    }
    #[test] fn who_has_a_port() {
        let v = ports(&netstat("  TCP    0.0.0.0:3000   0.0.0.0:0   ABH\u{d6}REN   40\r\n  TCP    127.0.0.1:3000   0.0.0.0:0   LISTENING   41\n  TCP    [::1]:5432   [::]:0   LISTENING   7\n  TCP   127.0.0.1:9 127.0.0.1:80 ESTABLISHED 3"), |p| format!("p{p}"));
        assert_eq!(v.len(), 2); assert!(v[0].clash()); assert_eq!((v[0].words().as_str(), v[1].words().as_str()), ("p40 (40) and p41 (41)", "p7 (7), this computer only"));
        assert_eq!(proc_net("head\n 0: 0100007F:1F90 00000000:0000 0A 0:0 0:0 0 1000 0 777 1\n 1: 00000000:0050 0:0 01 0:0 0:0 0 0 0 5 1"), [(8080, true, 777)]);
    }
    #[test] fn the_graphics_processor_is_taken_without_asking() {
        let t = AgentTurn { id: 1, agent: "Codex".into(), why: String::new(), mb: 1, state: Turn::Waiting, starts_in: 0, lasts: 0, bid: 1, behind: None, tools: vec!["gpu".into()], first: false, may_bid: true, because: String::new(), paid: 0, waited: 0, seat: 0 }; let v = shared(&[], &[("Ollama".into(), 62)], &[], &[t]); assert!(v[1].outside() && !v[0].outside()); assert_eq!(v[1].words(), "In use: Ollama (62%). Nobody reserved it. Codex is waiting.");
    }
    #[test] fn folders_are_measured_and_compared() {
        let d = std::env::temp_dir().join(format!("tg-disk-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); let home = d.join("home"); let app = home.join("app"); std::fs::create_dir_all(app.join(".git/worktrees/fix")).unwrap(); std::fs::create_dir_all(app.join("target")).unwrap(); std::fs::create_dir_all(home.join("fix")).unwrap(); std::fs::write(app.join(".git/worktrees/fix/gitdir"), format!("{}\n", home.join("fix/.git").display())).unwrap(); std::fs::write(app.join("target/x"), vec![7u8; 3 << 20]).unwrap();
        let p = places(&home, &[app.join("src"), d.clone()]); assert_eq!(p.iter().map(|p| p.0.as_str()).collect::<Vec<_>>(), ["app \u{b7} target", "fix \u{b7} worktree of app"]); assert!(held(&p[0].2) >> 20 == 3, "{}", held(&p[0].2)); std::fs::remove_dir_all(d).ok();
        let n = |mb| Place { name: "a".into(), kind: "Caches".into(), mb, was: None, since: None, note: None }; assert_eq!(compare(vec![n(3072)], &[n(1024)], T)[0].words(T + 7200), "Up 2.0 GB in 2 h"); assert_eq!(n(5).words(T), "First measurement");
    }
    #[test] fn this_computer_can_be_looked_at() { let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap(); let me = std::process::id(); let w = work(vec![(me, "me".into(), crate::now())], vec![], vec![], HashMap::new()); assert_eq!(w.trees[0].pid, me); assert!(w.trees[0].own > 0 && w.trees[0].own < 64 * G); if cfg!(any(windows, target_os = "linux")) { let port = l.local_addr().unwrap().port(); assert!(w.ports.iter().any(|p| p.port == port && p.local && p.owners[0].0 == me), "{:?}", w.ports) } }
}
