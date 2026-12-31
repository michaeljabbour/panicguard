//! Read the same private snapshots as the Mac client. Never launch a provider from MCP.
//! Asking a provider goes through its own command, on this computer, and only once the person has allowed it.
use crate::{insight::{latest, Limit}, state::{Check, Settings}};
use serde_json::{json, Value};
use std::{collections::{BTreeMap, HashMap, HashSet}, ffi::OsString, io::{Read, Write}, path::{Path, PathBuf}, process::{Child, Command, Stdio}, sync::{LazyLock, Mutex, MutexGuard}, time::{Duration, Instant}};

pub const PROVIDERS: [&str; 5] = ["Claude", "Codex", "Antigravity", "Gemini", "Copilot"];

pub fn rows() -> Option<Vec<Value>> {
    let base = std::env::home_dir()?.join(".theguard-health");
    if base.is_symlink() { return None; }
    let path = base.join("budgets.json");
    let info = path.symlink_metadata().ok()?;
    if !info.is_file() || info.len() > 262144 { return None; }
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn known(v: &Value) -> bool {
    v["provider"].as_str().is_some_and(|p| PROVIDERS.contains(&p))
        && matches!(v["slot"].as_str(), Some("personal" | "work" | "default"))
}

/// Recent enough to weigh a bid with. One that only counts credits has nothing remaining to tell.
fn fresh(v: &Value, now: u64) -> bool {
    known(v)
        && v["seen"].as_u64().is_some_and(|t| (now.saturating_sub(3600)..=now+60).contains(&t))
        && (v["reset"].is_null() || v["reset"].as_u64().is_some_and(|t| t > now && t <= 4102444800))
        && (v["remaining"].is_null() || v["remaining"].as_f64().is_some_and(|r| (0.0..=100.0).contains(&r)))
}

/// What each provider reported, as limits. One that only counts credits has no end to measure against, so it isn't here.
pub fn limits(all: &[Value], now: u64) -> Vec<Limit> {
    latest(all.iter().take(96).filter(|v| known(v)).filter_map(|v| {
        let left = v["remaining"].as_f64().filter(|r| (0.0..=100.0).contains(r))?;
        let (provider, slot, bucket) = (v["provider"].as_str()?, v["slot"].as_str()?, v["bucket"].as_str()?);
        if bucket.len() > 64 || !bucket.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b"_-".contains(&b)) { return None; }
        let mut source = provider.to_string();
        if slot != "default" { source += &format!(" \u{b7} {slot}"); }
        if bucket != provider.to_lowercase() && bucket != "default" { source += &format!(" \u{b7} {}", bucket.replace('_', " ")); }
        Some(Limit { source, minutes: v["minutes"].as_u64().filter(|m| *m <= 525_600)?, used: 100.0 - left, resets: v["reset"].as_u64(), seen: v["seen"].as_u64()?, runs_out: runs_out(v, left) })
    }).collect(), now)
}

/// Three falling readings over at least twenty minutes are needed before a pace is worth telling.
fn runs_out(v: &Value, left: f64) -> Option<u64> {
    let (seen, reset, history) = (v["seen"].as_f64()?, v["reset"].as_f64()?, v["history"].as_array()?);
    if left <= 0. || history.len() < 2 || history.len() > 24 { return None; }
    let (mut last, mut value) = (seen, left);
    for point in history {
        let (t, x) = (point[0].as_f64()?, point[1].as_f64()?);
        if t >= last || t < seen - 86400. || x < value || x > 100. { return None; }
        (last, value) = (t, x);
    }
    if value - left < 2. || seen - last < 1200. { return None; }
    let end = seen + left * (seen - last) / (value - left);
    (end < reset).then_some(end as u64)
}

/// What the person lets agents know, and what it may do to their bids.
pub fn advice(q: &Value, bid: u32, now: u64, set: &Settings) -> Value {
    decide(&rows().unwrap_or_default(), q, bid, now, set.usage_reserve, &set.consider)
}

/// The same answers as Capacity.swift. Windows of one billing pool overlap, so they are never summed: the lowest decides.
fn decide(all: &[Value], q: &Value, bid: u32, now: u64, reserve: u64, others: &[String]) -> Value {
    let reserve = reserve.min(50);
    let rows: Vec<&Value> = all.iter().take(96).filter(|r| fresh(r, now) && r["provider"] == q["provider"]
        && r["slot"] == q["slot"].as_str().unwrap_or("default")
        && (q["bucket"].is_null() || r["bucket"] == q["bucket"] || r["bucket"] == "spend")).collect();
    let plain = |status: &str| json!({"status": status, "suggested_bid": bid});
    // A provider may meter unrelated model groups, so an unclear one has to be named.
    let pools: HashSet<&str> = rows.iter().filter_map(|r| r["bucket"].as_str()).filter(|b| *b != "spend").collect();
    if q["bucket"].is_null() && pools.len() > 1 { return plain("choose_bucket"); }
    if !q["bucket"].is_null() && !rows.iter().any(|r| r["bucket"] == q["bucket"]) { return plain("unknown"); }
    let left = |r: &Value| r["remaining"].as_f64();
    let Some((least, low)) = rows.iter().filter_map(|r| Some((left(r)?, r))).min_by(|a, b| a.0.total_cmp(&b.0)) else { return plain("unknown"); };
    let status = if least == 0. { "defer" } else if least <= reserve as f64 { "conserve" }
        else if rows.iter().any(|r| left(r).is_some_and(|l| runs_out(r, l).is_some())) { "forecast_risk" } else { "available" };
    let mut result = json!({"status": status, "suggested_bid": match status { "defer" => 0, "available" => bid, _ => bid / 2 }});
    if !low["reset"].is_null() { result["reset"] = low["reset"].clone(); }
    if status != "available" {
        let ask = |p: &str| json!({"provider": p, "slot": q["slot"]});
        if let Some(p) = PROVIDERS.iter().find(|p| q["provider"] != **p && others.iter().any(|o| o == *p)
            && decide(all, &ask(p), 0, now, reserve, &[])["status"] == "available") { result["consider"] = json!(p); }
    }
    result
}

// ---- asking a provider, which only happens when the person says so

/// Who can be asked, and the signed-in command that does the asking.
pub const ASKED: [(&str, &str); 3] = [("Codex", "codex"), ("Antigravity", "agy"), ("Copilot", "gh")];
const EVERY: u64 = 1800;
/// The collector the Mac uses too. It is part of the program, so an update always brings the one that fits.
const COLLECTOR: &str = include_str!("../../integrations/budgets.py");

#[derive(Default)]
struct Asking { last: Option<BTreeMap<String, u64>>, busy: HashSet<&'static str>, said: HashMap<&'static str, (bool, String)>, agreed: Vec<&'static str> }
static ASKING: LazyLock<Mutex<Asking>> = LazyLock::new(Mutex::default);
fn asking() -> MutexGuard<'static, Asking> { ASKING.lock().unwrap_or_else(|e| e.into_inner()) }
fn times() -> PathBuf { crate::state_file().with_file_name("usage-checks.json") }

/// How each one stands, for the windows.
pub fn checks() -> Vec<Check> {
    let a = asking();
    ASKED.iter().map(|(p, _)| { let (failed, said) = a.said.get(p).cloned().unwrap_or_default(); Check { provider: p.to_string(), busy: a.busy.contains(p), failed, said } }).collect()
}

fn due(last: Option<u64>, now: u64) -> bool { last.is_none_or(|t| t > now || now - t >= EVERY) }

/// Starts the automatic checks whose time has come. Returns who the person allowed, now that a first reading has worked.
pub fn tick(set: &Settings, now: u64) -> Vec<&'static str> {
    let ready: Vec<&'static str> = {
        let mut a = asking();
        let last = a.last.get_or_insert_with(|| std::fs::read(times()).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default());
        ASKED.iter().map(|x| x.0).filter(|p| set.refresh.iter().any(|r| r == p) && due(last.get(*p).copied(), now)).collect()
    };
    for p in ready { check(p, false, now); }
    std::mem::take(&mut asking().agreed)
}

/// Asks once, on a thread of its own. `keep`: go on asking every half hour if this works.
pub fn check(provider: &str, keep: bool, now: u64) {
    let Some((p, cli)) = ASKED.iter().find(|x| x.0 == provider).copied() else { return };
    {
        let mut a = asking();
        if !a.busy.insert(p) { return; }
        // Written before it starts, so a restart can't turn into asking again and again.
        let last = a.last.get_or_insert_with(|| std::fs::read(times()).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default());
        last.insert(p.into(), now);
        crate::keep::whole(&times(), &serde_json::to_vec(last).unwrap_or_default());
    }
    std::thread::spawn(move || {
        let (ok, said) = match python() { Some(py) => words(&collect(&py, p, None), cli), None => (false, "Python 3.9 or later is needed.".into()) };
        let mut a = asking();
        a.busy.remove(p);
        a.said.insert(p, (!ok, said));
        if ok && keep { a.agreed.push(p); }
    });
}

/// The collector's answer, for the person.
fn words(out: &str, cli: &str) -> (bool, String) {
    match out.trim() {
        "Updated" => (true, "Reading received.".into()),
        "No supported quota reported" => (false, "It reported no limit.".into()),
        "CLI unavailable" => (false, match cli { "agy" => "Install Antigravity\u{2019}s command, agy. It uses the app\u{2019}s sign-in.".into(), "gh" => "Install GitHub\u{2019}s command, gh, and sign in.".into(), _ => format!("The {cli} command wasn\u{2019}t found.") }),
        s if s.starts_with("Needs permission. ") || s.starts_with("Signed in. ") || s.starts_with("Took too long") => (false, s.into()),
        _ => (false, format!("No reading. Check that {cli} is signed in.")),
    }
}

pub(crate) fn quiet(c: &mut Command) -> &mut Command {
    #[cfg(windows)] { use std::os::windows::process::CommandExt; c.creation_flags(0x0800_0000 /* no console window */); }
    c.stderr(Stdio::null())
}

/// Waits, but not for ever. What it printed, or nothing.
pub(crate) fn finish(mut child: Child, most: Duration) -> String {
    let begun = Instant::now();
    loop {
        match child.try_wait() { Ok(Some(_)) => break, Ok(None) if begun.elapsed() < most => std::thread::sleep(Duration::from_millis(50)), _ => { child.kill().ok(); child.wait().ok(); return String::new() } }
    }
    let mut s = String::new();
    if let Some(o) = child.stdout.take() { o.take(4096).read_to_string(&mut s).ok(); }
    s
}

/// A Python that is new enough. Windows has a `python` that only opens the Store, so each has to answer first.
pub(crate) fn python() -> Option<Vec<OsString>> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    let names: &[(&str, &[&str])] = if cfg!(windows) { &[("py.exe", &["-3"]), ("python3.exe", &[]), ("python.exe", &[])] } else { &[("python3", &[])] };
    let dirs: Vec<PathBuf> = std::env::split_paths(&path).chain(if cfg!(windows) { vec![] } else { vec!["/usr/bin".into(), "/usr/local/bin".into()] }).filter(|d| d.is_absolute()).collect();
    names.iter().flat_map(|(n, more)| dirs.iter().map(move |d| (d.join(n), *more))).filter(|(f, _)| f.is_file()).take(8).find_map(|(f, more)| {
        let mut c = Command::new(&f);
        c.args(more).args(["-I", "-c", "import sys; print(sys.version_info >= (3, 9))"]).stdin(Stdio::null()).stdout(Stdio::piped());
        let out = finish(quiet(&mut c).spawn().ok()?, Duration::from_secs(10));
        (out.trim() == "True").then(|| std::iter::once(f.into_os_string()).chain(more.iter().map(OsString::from)).collect())
    })
}

/// Runs the collector, handing it over directly instead of from a file someone could change. `home` is for tests.
fn collect(python: &[OsString], provider: &str, home: Option<&Path>) -> String {
    let mut c = Command::new(&python[0]);
    c.args(&python[1..]).args(["-I", "-B", "-", provider, "--refresh"]).stdin(Stdio::piped()).stdout(Stdio::piped());
    if let Some(h) = home { c.env("HOME", h).env("USERPROFILE", h); }
    let Ok(mut child) = quiet(&mut c).spawn() else { return String::new() };
    if let Some(mut i) = child.stdin.take() { i.write_all(COLLECTOR.as_bytes()).ok(); }
    finish(child, Duration::from_secs(45))
}

#[test]
fn quota_scoped_and_expiring() {
    let r = json!({"provider":"Codex","slot":"default","bucket":"codex","remaining":8,"reset":5000,"seen":4000});
    let q = json!({"provider":"Codex"});
    assert_eq!(decide(std::slice::from_ref(&r), &q, 80, 4500, 10, &[])["suggested_bid"],40);
    assert_eq!(decide(std::slice::from_ref(&r), &q, 80, 5000, 10, &[])["status"],"unknown");
    assert_eq!(decide(&[r], &json!({"provider":"Claude"}), 80, 4500, 10, &[])["status"],"unknown");
}

#[test]
fn a_missing_permission_is_said() {
    let s = "Needs permission. Run: gh auth refresh -h github.com -s user";
    assert!(COLLECTOR.contains(s)); assert_eq!(words(&format!("{s}\n"), "gh"), (false, s.into()));
}

#[test]
fn a_report_becomes_a_limit() {
    let r = json!({"provider":"Codex","slot":"work","bucket":"spark","minutes":10080,"remaining":20,"reset":2_400_000,"seen":2_000_000,"history":[[1_998_800,30],[1_997_600,40]]});
    let l = limits(std::slice::from_ref(&r), 2_000_000);
    assert_eq!((l[0].source.as_str(), l[0].used, l[0].runs_out), ("Codex \u{b7} work \u{b7} spark", 80., Some(2_002_400)));
    assert!(limits(std::slice::from_ref(&r), 2_400_001).is_empty());
    for (k, bad) in [("provider", json!("Other")), ("bucket", json!("../x")), ("remaining", json!(null)), ("minutes", json!(-4)), ("seen", json!("now"))] { let mut v = r.clone(); v[k] = bad; assert!(limits(&[v], 2_000_000).is_empty(), "{k}"); }
}

#[cfg(test)]
fn row(provider: &str, left: f64, bucket: &str, slot: &str) -> Value { json!({"provider": provider, "slot": slot, "bucket": bucket, "minutes": 300, "remaining": left, "reset": 20_000, "seen": 10_000, "history": []}) }

/// The same cases as CapacityTests.swift.
#[test]
fn advice_matches_the_mac() {
    let ask = |all: &[Value], q: Value, bid, reserve, others: &[&str]| decide(all, &q, bid, 10_000, reserve, &others.iter().map(|s| s.to_string()).collect::<Vec<_>>());
    let all = [row("Antigravity", 4., "claude", "default"), row("Antigravity", 60., "gemini", "default"), row("Claude", 90., "default", "default"), row("Claude", 0., "default", "work")];
    let a = ask(&all, json!({"provider": "Antigravity", "bucket": "claude"}), 76, 10, &["Claude"]);
    assert_eq!((&a["status"], &a["suggested_bid"], &a["consider"], &a["reset"]), (&json!("conserve"), &json!(38), &json!("Claude"), &json!(20_000)));
    assert!(ask(&all, json!({"provider": "Antigravity", "bucket": "claude"}), 76, 10, &[])["consider"].is_null(), "only what the person chose");
    assert_eq!(ask(&all, json!({"provider": "Antigravity"}), 76, 10, &[])["status"], "choose_bucket");
    assert_eq!(ask(&all, json!({"provider": "Antigravity", "bucket": "gpt"}), 76, 10, &[])["status"], "unknown");
    assert_eq!(ask(&all, json!({"provider": "Claude", "slot": "work"}), 76, 10, &["Claude"]), json!({"status": "defer", "suggested_bid": 0, "reset": 20_000}));
    assert_eq!(ask(&all, json!({"provider": "Claude"}), 76, 10, &[])["suggested_bid"], 76);
    // The reserve is the person's to set.
    let r = [row("Codex", 25., "codex", "default")];
    assert_eq!((&ask(&r, json!({"provider": "Codex"}), 80, 10, &[])["status"], &ask(&r, json!({"provider": "Codex"}), 80, 30, &[])["status"]), (&json!("available"), &json!("conserve")));
    // Running out before the reset halves a bid too. A pace that goes back up, or lasts past the reset, doesn't.
    for (history, reset, is, bid) in [(json!([[9400, 60], [8800, 70]]), 20_000, "forecast_risk", 40), (json!([[9400, 60], [8800, 56]]), 20_000, "available", 80), (json!([[9400, 60]]), 20_000, "available", 80), (json!([[9400, 60], [8800, 70]]), 10_100, "available", 80)] {
        let mut v = row("Claude", 50., "claude", "default"); v["history"] = history; v["reset"] = json!(reset);
        let a = ask(&[v], json!({"provider": "Claude"}), 80, 10, &[]); assert_eq!((&a["status"], &a["suggested_bid"]), (&json!(is), &json!(bid)));
    }
    // Old, over, or from the future: a bid is never lowered for it.
    for (k, x) in [("seen", 6000), ("reset", 10_000), ("seen", 11_000)] { let mut v = row("Claude", 0., "claude", "default"); v[k] = json!(x); let a = ask(&[v], json!({"provider": "Claude"}), 73, 10, &[]); assert_eq!((&a["status"], &a["suggested_bid"]), (&json!("unknown"), &json!(73))); }
}

#[test]
fn half_an_hour_between_checks() {
    assert!(due(None, 5000) && due(Some(3200), 5000) && due(Some(9000), 5000), "never, long ago, or a clock that was set back");
    assert!(!due(Some(3201), 5000));
    assert!(Settings::default().refresh.is_empty(), "no provider is asked until the person allows it");
    assert!(words("Updated\n", "gh").0 && !words("", "gh").0 && words("CLI unavailable", "agy").1.contains("agy")); assert!(words("Took too long to answer. Any earlier reading is kept.", "agy").1.starts_with("Took too long"));
    assert!(COLLECTOR.is_ascii(), "it is read from a pipe, whatever the system's own encoding");
}

/// The real collector and a real Python, with a stand-in for the provider's command.
#[test]
fn a_provider_is_asked_through_its_own_command() {
    let Some(py) = python() else { assert!(std::env::var_os("CI").is_none(), "no Python"); return };
    let home = std::env::temp_dir().join(format!("theguard-usage-{}", std::process::id())); let bin = home.join(".local/bin"); std::fs::create_dir_all(&bin).unwrap();
    let reset = crate::now() + 7200;
    std::fs::write(home.join("fake.py"), format!("import json,sys\nfor l in sys.stdin:\n    m = json.loads(l)\n    if 'id' in m:\n        print(json.dumps(dict(id=m['id'], result=dict(rateLimits=dict(primary=dict(usedPercent=35, windowDurationMins=300, resetsAt={reset}))))), flush=True)\n")).unwrap();
    let line = format!("\"{}\" {}", py[0].to_string_lossy(), py[1..].iter().map(|x| x.to_string_lossy()).collect::<Vec<_>>().join(" ")); /* Windows' launcher doesn't know a "-3" in quotes */ let fake = home.join("fake.py");
    #[cfg(windows)] std::fs::write(bin.join("codex.cmd"), format!("@{line} \"{}\"\r\n", fake.display())).unwrap();
    #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; let f = bin.join("codex"); std::fs::write(&f, format!("#!/bin/sh\nexec {line} \"{}\"\n", fake.display())).unwrap(); std::fs::set_permissions(&f, std::fs::Permissions::from_mode(0o755)).unwrap(); }
    let said = collect(&py, "Codex", Some(&home));
    if said.trim() != "Updated" { // the collector never says why, so ask its parts
        std::fs::write(home.join("collector.py"), COLLECTOR).unwrap(); let why = "import sys; sys.path.insert(0, sys.argv[1]); import collector as c; r = c.codex(); print(r); print(c.ingest('Codex', r))";
        let o = Command::new(&py[0]).args(&py[1..]).args(["-c", why]).arg(&home).env("HOME", &home).env("USERPROFILE", &home).stdin(Stdio::null()).output().unwrap(); println!("{}{}", String::from_utf8_lossy(&o.stdout), String::from_utf8_lossy(&o.stderr));
    }
    let saved = std::fs::read(home.join(".theguard-health/budgets.json")); std::fs::remove_dir_all(&home).ok();
    assert_eq!(said.trim(), "Updated"); let v: Vec<Value> = serde_json::from_slice(&saved.unwrap()).unwrap(); let l = limits(&v, crate::now());
    assert_eq!((l[0].source.as_str(), l[0].minutes, l[0].used, l[0].resets), ("Codex", 300, 35., Some(reset)));
}
