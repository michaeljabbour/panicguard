//! Claims from the command line, for scripts and for work that would keep an agent too busy to renew.
//! `--claim <mb> -- <command>` waits for its turn, runs the command, keeps the claim alive and gives it back. `Sources/TheGuard/App/DirectBackend.swift` does the same.
use crate::{files, line, NOT_RUNNING};
use serde_json::{json, Value};
use std::{process::{Command, ExitStatus}, thread::sleep, time::{Duration, Instant}};

/// Not now. Nothing was started.
const LATER: i32 = 75;

pub fn turn(q: &Value) -> Value {
    match line::send(q, 10) { None => json!({"answer": "none", "status": "not_running", "message": NOT_RUNNING}), Some(Value::Null) => json!({"answer": "none", "status": "no_answer", "message": "TheGuard didn't answer. Try again in a few seconds."}), Some(r) => r }
}
/// Says so when some paths could not be checked, so silence is never taken for "nobody else is there".
pub fn noted(mut r: Value, missed: usize) -> Value {
    if missed > 0 { let k = if r["claim"].is_number() { "warning" } else if r["status"] == "invalid" { "message" } else { return r }; r[k] = json!(r[k].as_str().map(|w| format!("{w} ")).unwrap_or_default() + &files::missed(missed)) } r
}

/// What to exit with, if this was about a claim. Anything after `--` belongs to the command.
pub fn cli(a: &[String]) -> Option<i32> {
    let (own, command) = match a.iter().position(|x| x == "--") { Some(i) => (&a[..i], &a[i + 1..]), None => (a, &a[..0]) };
    let has = |f: &str| own.iter().any(|x| x == f); let after = |f: &str| own.iter().position(|x| x == f).and_then(|i| own.get(i + 1)).map(|s| s.as_str()); let show = |r: &Value, fine: &[&str]| { println!("{r}"); Some(!fine.contains(&r["answer"].as_str().unwrap_or("")) as i32) };
    if has("--claim") {
        let Some(mb) = after("--claim").and_then(|m| m.parse::<u64>().ok()) else { eprintln!("Say how much memory, in MB: --claim 4000 -- <command>"); return Some(2) };
        let (q, missed) = asked(mb, after, has("--preview")); if !command.is_empty() && !has("--preview") { return Some(run(command, &q, missed)) } return show(&noted(turn(&q), missed), &["go", "preview"])
    }
    for v in ["renew", "release"] { if has(&format!("--{v}")) {
        let Some(id) = after(&format!("--{v}")).and_then(|i| i.parse::<u32>().ok()) else { eprintln!("Say which claim: --{v} <number>"); return Some(2) }; return show(&turn(&json!({"call": v, "claim": id, "outcome": after("--outcome")})), &["go", "wait", "released"])
    } }
    if has("--turns") { let mut r = turn(&json!({"call": "status"})); if r["turns"].is_array() && !crate::keep::settings().agents_share { r = json!({"answer": "none", "status": "off", "message": crate::OFF}) } println!("{r:#}"); return Some(!r["turns"].is_array() as i32) } None
}
fn asked<'a>(mb: u64, after: impl Fn(&str) -> Option<&'a str>, preview: bool) -> (Value, usize) {
    let list = |f: &str| after(f).map(|s| s.split(',').map(str::trim).filter(|x| !x.is_empty()).collect::<Vec<_>>()); let whole = |f: &str| after(f).and_then(|s| s.parse::<f64>().ok()).filter(|x| x.is_finite() && *x > 0.0);
    let mut q = json!({"call": "claim", "mb": mb, "why": after("--reason").unwrap_or(""), "preview": preview}); for (k, v) in [("least_mb", whole("--least")), ("minutes", whole("--minutes").map(f64::ceil)), ("bid", whole("--bid"))] { if let Some(v) = v { q[k] = json!(v as u64) } }
    if let Some(u) = list("--uses") { q["uses"] = json!(u) } for k in ["provider", "slot", "bucket"] { if let Some(v) = after(&format!("--{k}")) { q[k] = json!(v) } }
    let here = std::env::current_dir().unwrap_or_default(); let paths = list("--paths").unwrap_or_default(); let tree = after("--worktree").map(|t| if t.starts_with('~') { t.into() } else { here.join(t) }).or((!paths.is_empty()).then_some(here));
    let (found, missed) = files::find(&json!({"worktree": tree, "paths": paths})); q["files"] = found; (q, missed)
}

fn say(s: &str) { eprintln!("TheGuard: {s}") }
fn text<'a>(r: &'a Value, k: &str) -> &'a str { r[k].as_str().unwrap_or("") }
/// Why it is waiting, in words.
fn waiting(r: &Value) -> String {
    let m = match (text(r, "message"), text(r, "behind")) { ("", "") => "There isn't room yet.".into(), ("", b) => format!("Waiting for {b}."), (m, _) => m.to_string() }; r["about_seconds"].as_u64().map_or(m.clone(), |s| format!("{m} About {s} seconds."))
}
fn run(command: &[String], q: &Value, missed: usize) -> i32 {
    let mut warned = String::new(); let mut warn = |r: &Value| { let w = text(r, "warning"); if w != warned { warned = w.into(); if !w.is_empty() { say(w) } } };      // once for each warning, not at every renewal
    let mut r = turn(q); warn(&r); if missed > 0 { say(&files::missed(missed)) } let mut waited = 0;
    while matches!(text(&r, "answer"), "wait" | "stop") {
        let id = r["claim"].clone(); if waited % 60 == 0 { say(&waiting(&r)) } sleep(Duration::from_secs(5)); waited += 5; r = turn(&json!({"call": "renew", "claim": id})); if r["answer"] == "stop" && text(&r, "message").contains("has ended") { r = turn(q) } warn(&r);
    }
    if let Some(s) = r["advice"]["status"].as_str() { say(&format!("Subscription: {s}")) }
    match (text(&r, "answer"), text(&r, "status")) {
        ("go", _) => {}
        (_, "not_running") => say("It isn't running, so nobody is taking turns. Starting anyway."), (_, "off") => say(&format!("{} Starting anyway.", text(&r, "message"))),
        ("defer", _) => { say("Nothing was started. Wait for a fresh allowance, then try again."); return LATER } ("too_big", _) => { say(&format!("Nothing was started. The most this computer can give is {} MB.", r["most_mb"])); return LATER }
        _ => { say(&format!("Nothing was started. {}", text(&r, "message"))); return LATER }
    }
    let id = r["claim"].as_u64(); let release = |how: &str| if let Some(id) = id { turn(&json!({"call": "release", "claim": id, "outcome": how})); };
    let mut child = match Command::new(program(&command[0])).args(&command[1..]).spawn() { Ok(c) => c, Err(e) => { say(&format!("Couldn't start {}: {e}", command[0])); release("failed"); return 127 } }; signals::pass_to(child.id());
    let (mut next, mut last) = (Instant::now() + Duration::from_secs(30), "go".to_string());
    let code = loop {
        match child.try_wait() { Ok(Some(s)) => break code(s), Ok(None) => {} Err(_) => break 1 } sleep(Duration::from_millis(100)); let Some(id) = id.filter(|_| Instant::now() >= next) else { continue }; next = Instant::now() + Duration::from_secs(30);
        let r = turn(&json!({"call": "renew", "claim": id})); if r["claim"].is_number() { warn(&r) } let now = text(&r, "answer"); if now != last { match now { "use_less" => say(&format!("Memory is needed elsewhere. Go down to {} MB.", r["mb"])), "stop" => say(text(&r, "message")), _ => {} } last = now.into() }
    };
    release(if code == 0 { "succeeded" } else if cancelled(code) { "cancelled" } else { "failed" }); code
}
/// 0xC000013A is how Windows says Control-C.
fn cancelled(code: i32) -> bool { matches!(code, 129 | 130 | 143) || cfg!(windows) && code as u32 == 0xC000_013A }
fn code(s: ExitStatus) -> i32 { #[cfg(unix)] { use std::os::unix::process::ExitStatusExt; if let Some(n) = s.signal() { return 128 + n } } s.code().unwrap_or(1) }

/// Windows starts only `.exe` files by a bare name, but npm and many others are `.cmd` files.
#[cfg(windows)] fn program(name: &str) -> std::ffi::OsString {
    let p = std::path::Path::new(name); if p.extension().is_some() || p.components().count() != 1 { return name.into() }
    std::env::var_os("PATH").iter().flat_map(std::env::split_paths).flat_map(|d| ["exe", "com", "cmd", "bat"].map(|e| d.join(format!("{name}.{e}")))).find(|f| f.is_file()).map_or(name.into(), |f| f.into_os_string())
}
#[cfg(not(windows))] fn program(name: &str) -> &str { name }

/// The command is asked to end, and this stays until it has, so the claim is always given back. Control-C reaches the command by itself.
#[cfg(unix)] mod signals {
    use std::sync::atomic::{AtomicI32, Ordering::SeqCst};
    static CHILD: AtomicI32 = AtomicI32::new(0);
    extern "C" fn pass(s: libc::c_int) { let c = CHILD.load(SeqCst); if s != libc::SIGINT && c > 0 { unsafe { libc::kill(c, s); } } }
    pub fn pass_to(pid: u32) { CHILD.store(pid as i32, SeqCst); for s in [libc::SIGTERM, libc::SIGINT, libc::SIGHUP] { unsafe { libc::signal(s, pass as *const () as libc::sighandler_t); } } }
}
#[cfg(windows)] mod signals {
    unsafe extern "system" fn stay(_: u32) -> i32 { 1 }
    pub fn pass_to(_: u32) { unsafe { windows_sys::Win32::System::Console::SetConsoleCtrlHandler(Some(stay), 1); } }
}
#[cfg(not(any(unix, windows)))] mod signals { pub fn pass_to(_: u32) {} }

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn what_was_typed_is_what_is_asked() {
        let a = |k: &str| match k { "--least" => Some("500"), "--minutes" => Some("1.5"), "--uses" => Some("simulator, blender"), "--reason" => Some("A build"), "--paths" => Some("src,docs"), "--bid" => Some("nan"), _ => None };
        let (q, missed) = asked(4_000, a, false); assert_eq!((&q["mb"], &q["least_mb"], &q["minutes"], &q["uses"], &q["why"], &q["bid"], missed), (&json!(4000), &json!(500), &json!(2), &json!(["simulator", "blender"]), &json!("A build"), &Value::Null, 0));
        assert_eq!(q["files"].as_array().unwrap().len(), 2, "beside where it was typed"); assert_eq!(asked(1, |_| None, false).0["files"], json!([]), "nobody is told about files nobody named");
        assert_eq!(cli(&["--status".into(), "--".into(), "--claim".into()]), None, "what follows -- belongs to the command"); assert_eq!(cli(&["--claim".into(), "lots".into()]), Some(2));
    }
    #[test] fn unchecked_paths_are_said_aloud() { assert!(noted(json!({"claim": 1, "warning": "A."}), 2)["warning"].as_str().unwrap().starts_with("A. 2 of")); assert!(noted(json!({"claim": null, "status": "invalid", "message": "B."}), 1)["message"].as_str().unwrap().starts_with("B. 1 of")); assert_eq!(noted(json!({"claim": 1}), 0), json!({"claim": 1})); }
}
