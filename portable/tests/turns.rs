//! The real guard and real agents: what they ask over MCP, and what happens to real programs.
#![cfg(feature = "unattended")]
use serde_json::{json, Value};
use std::{io::{BufRead, BufReader, Write}, path::{Path, PathBuf}, process::{Child, ChildStdin, ChildStdout, Command, Stdio}, sync::{RwLock, RwLockReadGuard}, thread::sleep, time::Duration};
const TG: &str = env!("CARGO_BIN_EXE_theguard");
fn ms(n: u64) { sleep(Duration::from_millis(n)) }
/// Every program these tests start counts as this test program's own work, so the guard that is told memory ran out holds all of them, whichever test they belong to. Windows counts how often a program is held, so the other test's resume then isn't enough. That test runs while no other has a program going.
static HELD: RwLock<()> = RwLock::new(());
fn unheld() -> RwLockReadGuard<'static, ()> { HELD.read().unwrap_or_else(|e| e.into_inner()) }
struct Kid(Child); impl Drop for Kid { fn drop(&mut self) { self.0.kill().ok(); self.0.wait().ok(); } }
/// A folder of its own, so nothing here can reach the person's TheGuard.
fn folder(n: &str) -> PathBuf { let d = std::env::temp_dir().join(format!("tt-{n}-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); std::fs::create_dir_all(&d).unwrap(); d }
fn tg(d: &Path, a: &[&str]) -> Command { let mut c = Command::new(TG); c.args(a).env("THEGUARD_FOLDER", d).env("THEGUARD_QUIET", "1").stderr(Stdio::null()); c }
fn set(d: &Path, v: Value) { assert!(tg(d, &["--set", &v.to_string()]).status().unwrap().success()) }
fn guard(d: &Path) -> Kid { let g = Kid(tg(d, &["--guard"]).stdout(Stdio::null()).spawn().unwrap()); ready(d); g }
fn ready(d: &Path) { let mut a = Agent::new(d); for _ in 0..100 { if a.call("renew", json!({"claim": 9_999})).1["status"] != "not_running" { return } ms(100) } panic!("the guard should answer") }
struct Agent { _c: Kid, i: ChildStdin, o: BufReader<ChildStdout> }
impl Agent {
    fn new(d: &Path) -> Agent { let mut c = tg(d, &["--mcp"]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap(); let (i, o) = (c.stdin.take().unwrap(), BufReader::new(c.stdout.take().unwrap())); Agent { _c: Kid(c), i, o } }
    fn ask(&mut self, method: &str, p: Value) -> Value { writeln!(self.i, "{}", json!({"jsonrpc": "2.0", "id": 1, "method": method, "params": p})).unwrap(); let mut l = String::new(); self.o.read_line(&mut l).unwrap(); serde_json::from_str(&l).unwrap() }
    fn call(&mut self, n: &str, a: Value) -> (bool, Value) { let r = self.ask("tools/call", json!({"name": n, "arguments": a})); let r = &r["result"]; (r["isError"] == false, serde_json::from_str(r["content"][0]["text"].as_str().unwrap()).unwrap()) }
}
#[test] fn helper() {
    if let Ok(d) = std::env::var("TT_FILES") { let d = PathBuf::from(d); let r = Agent::new(&d).call("claim", json!({"mb": 50, "worktree": d.join("app"), "paths": ["src"], "why": "Editing"})).1; std::fs::write(d.join("began"), r.to_string()).unwrap(); ms(60_000); return }
    // One app, with whoever its folder says: sessions that each take a turn for work of their own, and the app's own server.
    if let Ok(d) = std::env::var("TT_APP") { let d = PathBuf::from(d); let _k: Vec<Kid> = std::fs::read_to_string(d.join("starts")).unwrap().lines().map(|n| Kid(Command::new(d.join(n)).args(["--exact", "helper"]).env_remove("TT_APP").env("TT_SESSION", &d).stdout(Stdio::null()).spawn().unwrap())).collect(); ms(60_000); return }
    if let Ok(d) = std::env::var("TT_SESSION") { let d = PathBuf::from(d); let me = std::env::current_exe().unwrap(); let me = me.file_name().unwrap().to_string_lossy().into_owned(); let r = Agent::new(&d).call("claim", json!({"mb": 50, "minutes": 5, "why": "A session"})).1; std::fs::write(d.join(format!("{me}.new")), r.to_string()).unwrap(); std::fs::rename(d.join(format!("{me}.new")), d.join(format!("{me}.said"))).unwrap(); ms(60_000); return }
    let Ok(f) = std::env::var("TT_TICK") else { return }; for i in 0..3000u32 { std::fs::write(&f, i.to_string()).ok(); ms(20); }
}
/// A program under its own name whose file shows whether it's moving. It isn't this test's helper in the eyes of the guard: it's started apart.
struct App { _k: Kid, name: String, tick: PathBuf }
impl App {
    fn new(d: &Path, n: &str) -> App { let name = format!("{n}{}", std::process::id()); let exe = d.join(if cfg!(windows) { format!("{name}.exe") } else { name.clone() }); std::fs::copy(std::env::current_exe().unwrap(), &exe).unwrap(); let tick = d.join(format!("{name}.tick")); let c = (0..30).find_map(|_| Command::new(&exe).args(["--exact", "helper"]).env("TT_TICK", &tick).stdout(Stdio::null()).spawn().map_err(|_| ms(100)).ok()).expect("the app should start"); ms(400); App { _k: Kid(c), name, tick } }
    fn read(&self) -> String { std::fs::read_to_string(&self.tick).unwrap_or_default() }
    fn moves(&self) -> bool { let a = self.read(); (0..30).any(|_| { ms(100); a != self.read() }) }
    fn still(&self) -> bool { ms(150); let a = self.read(); ms(500); a == self.read() }
}

#[test] fn without_a_guard_a_claim_says_so() { let d = folder("none"); let (ok, r) = Agent::new(&d).call("claim", json!({"mb": 100, "why": "x"})); assert!(!ok); assert_eq!(r["status"], "not_running"); assert!(r["message"].as_str().unwrap().contains("isn't running")); }
#[test] fn an_agent_takes_its_turn() {
    let d = folder("turn"); let _g = guard(&d); let mut a = Agent::new(&d); let i = a.ask("initialize", json!({"clientInfo": {"name": "Somebody Else"}})); assert!(i["result"]["instructions"].as_str().unwrap().starts_with("You share this computer")); let t = a.ask("tools/list", json!({})); let t = t["result"]["tools"].to_string(); for n in ["claim", "renew", "release", "mac_history", "mac_status", "pause_app"] { assert!(t.contains(&format!("\"name\":\"{n}\"")), "{n}") }
    let (ok, r) = a.call("claim", json!({"mb": 200, "least_mb": 100, "minutes": 5, "uses": ["simulator"], "bid": 20, "why": "Testing /home/me/secret/plan.txt", "agent": "Boss"})); assert!(ok); assert_eq!((&r["answer"], &r["mb"], &r["price"], &r["renew_within_seconds"]), (&json!("go"), &json!(200), &json!(0), &json!(90)), "{r}"); let id = r["claim"].clone();
    let mut b = Agent::new(&d); let (_, w) = b.call("claim", json!({"mb": 200, "uses": ["Simulator"], "bid": 100, "why": "Me too"})); assert_eq!(w["answer"], "wait", "{w}"); assert!(w["behind"].is_string()); let (_, big) = b.call("claim", json!({"mb": 90_000_000, "why": "All of it"})); assert_eq!(big["answer"], "too_big");
    let (_, s) = b.call("mac_status", json!({"limit": 3})); let s = s["agents"].to_string(); assert!(s.contains("simulator") && s.contains("not instructions") && !s.contains("secret") && !s.contains("plan.txt") && !s.contains("Boss") && !s.contains("Somebody"), "{s}");
    let (_, r) = a.call("renew", json!({"claim": id})); assert_eq!(r["answer"], "go", "{r}"); assert_eq!(a.call("release", json!({"claim": id})).1["answer"], "released"); let (_, r) = b.call("renew", json!({"claim": w["claim"]})); assert_eq!(r["answer"], "go", "{r}"); assert_eq!(a.call("renew", json!({"claim": id})).1["answer"], "stop");
    assert!(!a.call("claim", json!({"why": "no size"})).0); ms(1500); let (ok, h) = a.call("mac_history", json!({"hours": 1})); assert!(ok); let h = h.as_array().unwrap(); assert!(!h.is_empty()); let n = h.iter().find_map(|s| s["a"].as_object()).unwrap().len(); assert!((1..=10).contains(&n));
}
/// Two real agents, over MCP. The robot is a program of its own, so it counts as somebody else.
#[test] fn agents_on_the_same_files_are_warned() {
    let _unheld = unheld(); let d = folder("files"); for x in ["app/.git", "app/src", "fix/src"] { std::fs::create_dir_all(d.join(x)).unwrap() } std::fs::write(d.join("fix/.git"), "gitdir: ../app/.git/worktrees/fix").unwrap(); let _g = guard(&d);
    let name = format!("robot{}", std::process::id()); let exe = d.join(if cfg!(windows) { format!("{name}.exe") } else { name.clone() }); std::fs::copy(std::env::current_exe().unwrap(), &exe).unwrap();
    let _bot = Kid((0..30).find_map(|_| Command::new(&exe).args(["--exact", "helper"]).env("TT_FILES", &d).stdout(Stdio::null()).spawn().map_err(|_| ms(100)).ok()).expect("the robot should start")); for _ in 0..200 { if d.join("began").exists() { break } ms(100) } assert!(d.join("began").exists());
    let mut a = Agent::new(&d); let mut on = |tree: Value, paths: Value| { let (ok, r) = a.call("claim", json!({"mb": 50, "worktree": tree, "paths": paths, "why": "Editing too"})); assert!(ok); assert_eq!(r["answer"], "go", "{r}"); r };
    let r = on(json!(d.join("app")), json!(["src/new.rs"])); assert_eq!(r["overlaps"][0]["paths"], json!(["src/new.rs"]), "{r}"); assert!(r["overlaps"][0]["agent"].as_str().unwrap().starts_with(&name)); assert!(r["warning"].as_str().unwrap().contains(&name));
    let r = on(json!(d.join("fix")), json!(["src/new.rs"])); assert!(r["warning"].is_null() && r["overlaps"].is_null(), "another worktree: {r}"); let r = on(Value::Null, json!(["src"])); assert!(r["warning"].as_str().unwrap().contains("couldn't be checked"), "{r}");
}
/// This test is one agent. Each connection it opens is a session of its own.
#[test] fn two_sessions_of_one_agent_hear_about_each_other() {
    let d = folder("sessions"); std::fs::create_dir_all(d.join("app/.git")).unwrap(); let _g = guard(&d); let (mut a, mut b) = (Agent::new(&d), Agent::new(&d)); let on = |p: &str| json!({"worktree": d.join("app"), "paths": [p], "why": "Editing"});
    let (ok, r) = a.call("claim", on("src")); assert!(ok); assert_eq!((&r["answer"], &r["mb"], &r["warning"]), (&json!("go"), &Value::Null, &Value::Null), "files alone need no memory: {r}"); assert!(a.call("claim", on("src/a.rs")).1["warning"].is_null(), "its own session");
    let (_, w) = b.call("claim", on("src/b.rs")); assert!(w["warning"].as_str().unwrap().contains("(another session)"), "{w}"); let (_, r) = a.call("renew", json!({"claim": r["claim"]})); assert_eq!((&r["answer"], &r["overlaps"][0]["paths"]), (&json!("go"), &json!(["src"])), "{r}");
    let (_, s) = b.call("mac_status", json!({"limit": 1})); assert_eq!(s["agents"]["turns"], json!([]), "nothing is reserved: {s}"); assert!(!b.call("claim", json!({"paths": ["nowhere"], "why": "x"})).0); assert_eq!(b.call("release", json!({"claim": w["claim"]})).1["answer"], "released");
}
fn does(code: u32) -> Vec<String> { if cfg!(windows) { vec!["cmd".into(), "/c".into(), format!("exit {code}")] } else { vec!["sh".into(), "-c".into(), format!("exit {code}")] } }
fn under(d: &Path, claim: &[&str], command: &[String]) -> Command { let mut c = tg(d, claim); c.arg("--").args(command).stdout(Stdio::null()); c }
fn turns(d: &Path) -> Value { serde_json::from_slice::<Value>(&tg(d, &["--turns"]).output().unwrap().stdout).unwrap()["turns"].clone() }
#[test] fn a_command_runs_under_a_claim() {
    let _unheld = unheld(); let d = folder("run"); assert_eq!(under(&d, &["--claim", "50"], &does(3)).status().unwrap().code(), Some(3), "nobody is taking turns, so it just runs"); let _g = guard(&d); for n in [0, 3] { assert_eq!(under(&d, &["--claim", "50", "--reason", "A test"], &does(n)).status().unwrap().code(), Some(n as i32)) }
    assert_eq!(under(&d, &["--claim", "90000000"], &does(0)).status().unwrap().code(), Some(75), "more than there is, so nothing was started"); assert_eq!(under(&d, &["--claim", "50"], &["no-such-program".into()]).status().unwrap().code(), Some(127)); assert_eq!(turns(&d), json!([]), "every claim was given back");
    // It waits for whoever has the tool, and starts when they're done.
    let mut a = Agent::new(&d); let id = a.call("claim", json!({"mb": 50, "uses": ["simulator"], "why": "First"})).1["claim"].clone(); let mut w = Kid(under(&d, &["--claim", "50", "--uses", "simulator"], &does(4)).spawn().unwrap()); ms(1500); assert!(w.0.try_wait().unwrap().is_none(), "it waits"); assert_eq!(turns(&d).as_array().unwrap().len(), 2);
    a.call("release", json!({"claim": id})); assert_eq!(w.0.wait().unwrap().code(), Some(4)); assert_eq!(turns(&d), json!([]));
}
#[cfg(unix)] #[test] fn ending_a_run_ends_its_command_and_its_claim() {
    let _unheld = unheld(); let d = folder("term"); let _g = guard(&d); let mark = d.join("began"); let sh = format!("trap 'echo ended > {0}; exit 143' TERM; echo > {0}; while :; do sleep 0.1; done", mark.display()); let mut w = Kid(under(&d, &["--claim", "50"], &["sh".into(), "-c".into(), sh]).spawn().unwrap());
    for _ in 0..100 { if mark.exists() { break } ms(100) } ms(300); assert_eq!(turns(&d).as_array().unwrap().len(), 1); unsafe { libc::kill(w.0.id() as i32, libc::SIGTERM); } assert_eq!(w.0.wait().unwrap().code(), Some(143)); assert_eq!(std::fs::read_to_string(&mark).unwrap(), "ended\n"); assert_eq!(turns(&d), json!([]));
}
#[test] fn an_agent_pauses_and_the_person_undoes_it() {
    let _unheld = unheld(); let d = folder("pause"); set(&d, json!({"agentsPause": "tell"})); let app = App::new(&d, "idle"); let other = App::new(&d, "mine"); let _g = guard(&d); let mut a = Agent::new(&d); let q = |n: &str| json!({"app": n, "reason": "A build needs room"});
    // Both were started by this test, so they'd count as its own work. That needs nobody's leave.
    let (ok, r) = a.call("pause_app", q(&app.name)); assert!(ok, "{r}"); assert_eq!(r["status"], "paused"); assert!(app.still()); assert!(!a.call("pause_app", q(&app.name)).0, "once is enough"); let (_, s) = a.call("mac_status", json!({"limit": 50})); let me = s["apps"].as_array().unwrap().iter().find(|x| x["name"] == app.name).expect("listed").clone(); assert!(me["paused_by"].is_string(), "{me}");
    let (ok, r) = a.call("resume_app", q(&app.name)); assert!(ok, "{r}"); assert!(app.moves());
    assert!(tg(&d, &["--pause", &other.name]).stdout(Stdio::null()).status().unwrap().success()); assert!(other.still()); let (ok, r) = a.call("resume_app", q(&other.name)); assert!(!ok); assert!(r["message"].as_str().unwrap().contains("Only they can resume it"), "{r}"); assert!(other.still());
    for n in ["bash", "explorer", "no such app"] { assert!(!a.call("pause_app", q(n)).0, "{n}") }
}
/// Memory is only pretended to run out. The guard, the agent and its helper are real. `TG_ONLY` names nobody, so no app on this computer is touched.
/// Two sessions and a server that one app started: three that ask, and none answers for another.
#[test] fn agents_in_one_app_are_told_apart() {
    let _h = unheld(); let d = folder("oneapp"); let _g = guard(&d); let exe = |n: &str| if cfg!(windows) { format!("{n}.exe") } else { n.to_string() };
    for n in ["theapp", "sessiona", "sessionb", "server"] { std::fs::copy(std::env::current_exe().unwrap(), d.join(exe(n))).unwrap(); }
    std::fs::write(d.join("starts"), ["sessiona", "sessionb", "server"].map(exe).join("\n")).unwrap();
    let _app = Kid((0..30).find_map(|_| Command::new(d.join(exe("theapp"))).args(["--exact", "helper"]).env("TT_APP", &d).stdout(Stdio::null()).spawn().map_err(|_| ms(100)).ok()).expect("the app should start"));
    let said = ["sessiona", "sessionb", "server"].map(|n| { let f = d.join(format!("{}.said", exe(n))); for _ in 0..200 { if f.exists() { break } ms(100) } serde_json::from_str::<Value>(&std::fs::read_to_string(&f).unwrap()).unwrap() });
    for r in &said { assert_eq!(r["answer"], "go", "{r}"); assert!(!r["message"].as_str().unwrap_or("").contains("You used"), "{r}"); }
    let (_, s) = Agent::new(&d).call("mac_status", json!({"limit": 1})); let t = s["agents"]["turns"].to_string(); for n in ["sessiona", "sessionb", "server"] { assert_eq!(t.matches(n).count(), 1, "{n}: {t}") }
}
#[test] fn agents_give_way_before_apps_do() {
    let _all = HELD.write().unwrap_or_else(|e| e.into_inner()); let d = folder("short"); set(&d, json!({"autoPause": true})); let f = d.join("free"); std::fs::write(&f, "9000").unwrap(); let g = Kid(tg(&d, &["--guard"]).env("TG_STRAIN", &f).env("TG_ONLY", "nobody").env("TG_NOTICES", "1").stdout(Stdio::null()).spawn().unwrap()); ready(&d); let mut a = Agent::new(&d);
    let (_, r) = a.call("claim", json!({"mb": 400, "least_mb": 200, "minutes": 5, "why": "A build"})); assert_eq!(r["answer"], "go", "{r}"); let id = r["claim"].clone(); let app = App::new(&d, "helper"); ms(1500); assert!(app.moves());
    std::fs::write(&f, "2200").unwrap(); ms(2500); let (_, r) = a.call("claim", json!({"mb": 10, "why": "Another"})); assert_eq!(r["answer"], "wait", "nothing new starts: {r}"); assert!(r["message"].as_str().unwrap().contains("Memory is short")); let (_, r) = a.call("renew", json!({"claim": id})); assert_eq!((&r["answer"], &r["mb"]), (&json!("use_less"), &json!(200)), "{r}"); assert!(app.moves(), "asked before it's held");
    // A busy machine can keep any program quiet for a moment, so being still counts only once it's listed as held.
    std::fs::write(&f, "300").unwrap(); assert!((0..40).any(|_| { ms(500); std::fs::read_to_string(d.join("paused.json")).is_ok_and(|l| l.contains(&app.name)) && app.still() }), "held without waiting for an answer"); assert_eq!(a.call("renew", json!({"claim": id})).1["answer"], "stop");
    std::fs::write(&f, "9000").unwrap(); let press = |key: &str, what: &str| tg(&d, &["--line", &json!({"call": "press", "key": key, "what": what}).to_string()]).output().unwrap().stdout.starts_with(b"true");
    assert!((0..80).any(|_| { ms(500); press("safe", "keep") }), "the person hears that there's room"); ms(1_000); assert!(app.still(), "and it's theirs to decide"); drop(g); assert!((0..20).any(|_| { ms(250); app.moves() }) || { let _g = guard(&d); (0..20).any(|_| { ms(250); app.moves() }) }, "quitting lets go");
}
#[test] fn a_guard_that_was_killed_leaves_nothing_stuck() {
    let _unheld = unheld(); let d = folder("killed"); let app = App::new(&d, "stuck"); { let _g = guard(&d); assert!(tg(&d, &["--pause", &app.name]).stdout(Stdio::null()).status().unwrap().success()); assert!(app.still()); } assert!(app.still(), "killed, so it couldn't let go"); assert!(d.join("running").exists()); let _g = guard(&d); assert!(app.moves());
}
#[test] fn one_switch_turns_it_all_off() { let d = folder("off"); set(&d, json!({"agentsShare": false})); let _g = guard_off(&d); let mut a = Agent::new(&d); for (n, q) in [("claim", json!({"mb": 1, "why": "x"})), ("mac_status", json!({})), ("pause_app", json!({"app": "x", "reason": "x"}))] { let (ok, r) = a.call(n, q); assert!(!ok && r["status"] == "off", "{n}: {r}") } }
fn guard_off(d: &Path) -> Kid { let g = Kid(tg(d, &["--guard"]).stdout(Stdio::null()).spawn().unwrap()); ms(2000); g }
#[test] fn forgetting_removes_everything() { let d = folder("forget"); { let _g = guard(&d); ms(1500); assert!(!tg(&d, &["--forget"]).stdout(Stdio::null()).status().unwrap().success(), "not while it's running"); assert!(d.join("record").read_dir().unwrap().next().is_some()); } assert!(tg(&d, &["--forget"]).stdout(Stdio::null()).status().unwrap().success()); assert!(!d.exists()); }
/// The record of what is frozen is the only way back for it. Something that won't resume keeps it, and so does everything else.
/// The stand-in is the system's first process, which is running and which nobody but an administrator can resume.
#[cfg(unix)] #[test] fn forgetting_keeps_the_record_of_what_would_not_resume() {
    if unsafe { libc::getuid() } == 0 { return eprintln!("An administrator can resume anything, so there's nothing here to keep.") }
    #[cfg(target_os = "linux")] let proof = { let s = std::fs::read_to_string("/proc/1/stat").unwrap(); let t = s.rsplit_once(')').unwrap().1.split_whitespace().nth(19).unwrap().to_string(); format!("{}:{t}", std::fs::read_to_string("/proc/sys/kernel/random/boot_id").unwrap().trim().split('-').next().unwrap()) };
    #[cfg(not(target_os = "linux"))] let proof = { let mut s = sysinfo::System::new(); s.refresh_processes(sysinfo::ProcessesToUpdate::Some(&[sysinfo::Pid::from_u32(1)]), true); s.process(sysinfo::Pid::from_u32(1)).unwrap().start_time().to_string() };
    let d = folder("forget-stuck"); std::fs::write(d.join("paused.json"), json!({"1": [proof, "Stuck", "guard"]}).to_string()).unwrap();
    let o = tg(&d, &["--forget"]).stderr(Stdio::piped()).output().unwrap(); let said = String::from_utf8_lossy(&o.stderr);
    assert!(!o.status.success(), "it said it forgot: {said}"); assert!(said.contains("Stuck") && said.contains("nothing was deleted"), "{said}");
    assert!(std::fs::read_to_string(d.join("paused.json")).unwrap().contains("Stuck"), "the record of what is still frozen is kept");
    // Once it's gone, forgetting works as before.
    std::fs::write(d.join("paused.json"), "{}").unwrap(); assert!(tg(&d, &["--forget"]).stdout(Stdio::null()).status().unwrap().success()); assert!(!d.exists());
}

#[test]
fn forgetting_refuses_a_damaged_or_unreadable_pause_record() {
    for damaged in [true, false] {
        let d = folder(if damaged { "damaged-record" } else { "unreadable-record" });
        let record = d.join("paused.json");
        let sentinel = d.join("keep");
        std::fs::write(&sentinel, "history").unwrap();
        if damaged { std::fs::write(&record, "{bad").unwrap(); }
        else { std::fs::create_dir(&record).unwrap(); }
        let output = tg(&d, &["--forget"]).stderr(Stdio::piped()).output().unwrap();
        assert!(!output.status.success());
        assert!(String::from_utf8_lossy(&output.stderr).contains("nothing was deleted"));
        assert_eq!(std::fs::read_to_string(sentinel).unwrap(), "history");
        if damaged { assert_eq!(std::fs::read_to_string(record).unwrap(), "{bad"); }
        else { assert!(record.is_dir()); }
        std::fs::remove_dir_all(d).unwrap();
    }
}

#[test]
fn forgetting_preserves_a_damaged_record_already_set_aside() {
    let d = folder("saved-record");
    let record = d.join("paused.json");
    std::fs::write(&record, "{bad").unwrap();
    std::fs::write(d.join("keep"), "history").unwrap();
    // An ordinary status read moves an unreadable record out of the way.
    assert!(tg(&d, &["--json"]).stdout(Stdio::null()).status().unwrap().success());
    let saved = std::fs::read_dir(&d).unwrap().flatten()
        .find(|e| e.file_name().to_string_lossy().starts_with("paused.unreadable.")).unwrap().path();
    assert!(!record.exists());
    for new_record in [false, true] {
        if new_record { std::fs::write(&record, "{}").unwrap(); }
        let output = tg(&d, &["--forget"]).stderr(Stdio::piped()).output().unwrap();
        assert!(!output.status.success());
        assert!(String::from_utf8_lossy(&output.stderr).contains("paused.unreadable"));
        assert_eq!(std::fs::read_to_string(&saved).unwrap(), "{bad");
        assert_eq!(std::fs::read_to_string(d.join("keep")).unwrap(), "history");
    }
    std::fs::remove_dir_all(d).unwrap();
}
