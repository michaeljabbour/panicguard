//! Runs the real program against a real process, on whichever system this is.
#![cfg(feature = "unattended")]
use serde_json::Value;
use std::{io::Write, process::{Child, Command, Stdio}, thread::sleep, time::Duration};
const PG: &str = env!("CARGO_BIN_EXE_theguard");

fn run(a: &[&str]) -> (bool, Value) {
    let o = Command::new(PG).args(a).output().unwrap();
    (o.status.success(), serde_json::from_slice(&o.stdout).unwrap_or_else(|_| panic!("not JSON: {}", String::from_utf8_lossy(&o.stdout))))
}
/// A copy of this test program under its own name, writing a growing file, so being frozen can be seen from outside.
#[test] fn helper() {
    let Ok(f) = std::env::var("PG_TICK") else { return };
    for i in 0..3000u32 { std::fs::write(&f, i.to_string()).ok(); sleep(Duration::from_millis(20)); }
}
/// Each test gets its own records, so they can't disturb each other.
fn at(d: &std::path::Path, a: &[&str]) -> Command { let mut c = Command::new(PG); c.args(a).env("LOCALAPPDATA", d).env("XDG_STATE_HOME", d); c }
/// Killed however the test ends, so a failure can't leave anything running or frozen.
struct Kid(Child);
impl Drop for Kid { fn drop(&mut self) { self.0.kill().ok(); self.0.wait().ok(); } }
impl std::ops::Deref for Kid { type Target = Child; fn deref(&self) -> &Child { &self.0 } }
impl std::ops::DerefMut for Kid { fn deref_mut(&mut self) -> &mut Child { &mut self.0 } }
fn copy(d: &std::path::Path, n: &str) -> (Kid, std::path::PathBuf) {
    let exe = d.join(if cfg!(windows) { format!("{n}.exe") } else { n.into() }); std::fs::copy(std::env::current_exe().unwrap(), &exe).unwrap(); let tick = d.join(format!("{n}.tick"));
    let go = || Command::new(&exe).args(["--exact", "helper", "--nocapture"]).env("PG_TICK", &tick).stdout(Stdio::null()).spawn();
    let c = (0..20).find_map(|_| go().map_err(|_| sleep(Duration::from_millis(100))).ok()).expect("the helper should start"); sleep(Duration::from_millis(400)); (Kid(c), tick)
}
/// Moving within a few seconds, because a busy disk can hold up the writing. Frozen means no change for a good while.
fn alive(t: &std::path::Path) -> bool { let r = || std::fs::read_to_string(t).unwrap_or_default(); let a = r(); (0..20).any(|_| { sleep(Duration::from_millis(100)); a != r() }) }
fn frozen(t: &std::path::Path) -> bool { let r = || std::fs::read_to_string(t).unwrap_or_default(); sleep(Duration::from_millis(100)); let a = r(); sleep(Duration::from_millis(500)); a == r() }
/// What the system says, for when a test fails.
fn state(c: &Child) -> String { if cfg!(windows) { return "?".into() } String::from_utf8_lossy(&Command::new("ps").args(["-o", "state=", "-p", &c.id().to_string()]).output().unwrap().stdout).trim().into() }
fn folder(n: &str) -> std::path::PathBuf { let d = std::env::temp_dir().join(format!("tg-{n}-{}", std::process::id())); std::fs::create_dir_all(&d).unwrap(); d }

#[test] fn two_pauses_at_once_are_both_remembered() {
    let d = folder("race"); let (mut a, ta) = copy(&d, "racea"); let (mut b, tb) = copy(&d, "raceb");
    for i in 0..6 {
        let x = at(&d, &["--pause", "racea"]).stdout(Stdio::null()).spawn().unwrap(); let y = at(&d, &["--pause", "raceb"]).stdout(Stdio::null()).spawn().unwrap();
        for mut c in [x, y] { assert!(c.wait().unwrap().success()) } assert!(frozen(&ta) && frozen(&tb), "round {i}");
        for n in ["racea", "raceb"] { assert!(at(&d, &["--resume", n]).stdout(Stdio::null()).status().unwrap().success(), "round {i}: {n} was forgotten") } assert!(alive(&ta) && alive(&tb), "round {i}: resumed but still, states {} {}", state(&a), state(&b));
    }
    for c in [&mut a, &mut b] { c.kill().ok(); c.wait().ok(); }
}
#[cfg(unix)] #[test] fn told_to_stop_it_lets_go_first() {
    let d = folder("stop"); let (mut a, t) = copy(&d, "stopa"); let mut g = Kid(at(&d, &["--guard"]).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap()); sleep(Duration::from_secs(2));
    assert!(at(&d, &["--pause", "stopa"]).stdout(Stdio::null()).status().unwrap().success()); assert!(frozen(&t));
    Command::new("kill").args(["-TERM", &g.id().to_string()]).status().unwrap(); g.wait().unwrap(); assert!(alive(&t), "left frozen after the guard was stopped"); a.kill().ok(); a.wait().ok();
}
#[test] fn a_crash_then_a_restart_lets_go() {
    let d = folder("crash"); let (mut a, t) = copy(&d, "crasha"); assert!(at(&d, &["--pause", "crasha"]).stdout(Stdio::null()).status().unwrap().success()); assert!(frozen(&t));
    at(&d, &["--guard", "--for", "1"]).stdout(Stdio::null()).stderr(Stdio::null()).status().unwrap(); assert!(alive(&t)); a.kill().ok(); a.wait().ok();
}
#[test] fn same_name_isnt_the_same_app() {
    let (d, e) = (folder("twin1"), folder("twin2")); let (mut a, ta) = copy(&d, "twin"); let (mut b, tb) = copy(&e, "twin");
    let o = at(&d, &["--pause", "twin", "--json"]).output().unwrap(); let r: Value = serde_json::from_slice(&o.stdout).unwrap(); assert_eq!(r["status"], "refused"); assert!(r["message"].as_str().unwrap().contains("Say which"), "{r}");
    let n = format!("twin ({})", a.id()); assert!(at(&d, &["--pause", &n]).stdout(Stdio::null()).status().unwrap().success(), "{n}"); assert!(frozen(&ta) && alive(&tb), "only the one asked for");
    assert!(at(&d, &["--resume", &n]).stdout(Stdio::null()).status().unwrap().success()); assert!(alive(&ta)); for c in [&mut a, &mut b] { c.kill().ok(); c.wait().ok(); }
}
struct Dummy(Child, std::path::PathBuf, std::path::PathBuf);
impl Drop for Dummy { fn drop(&mut self) { run(&["--resume", "pgdummy", "--json"]); self.0.kill().ok(); self.0.wait().ok(); std::fs::remove_file(&self.1).ok(); } }
fn dummy() -> Dummy {
    let d = std::env::temp_dir().join(format!("pg-{}", std::process::id())); std::fs::create_dir_all(&d).unwrap();
    let exe = d.join(if cfg!(windows) { "pgdummy.exe" } else { "pgdummy" }); std::fs::copy(std::env::current_exe().unwrap(), &exe).unwrap();
    let tick = d.join("tick"); // Linux says "text file busy" if another test forks while the copy is still open, so try again.
    let go = || Command::new(&exe).args(["--exact", "helper", "--nocapture"]).env("PG_TICK", &tick).stdout(Stdio::null()).spawn();
    let c = (0..20).find_map(|_| go().map_err(|_| sleep(Duration::from_millis(100))).ok()).expect("the helper should start");
    sleep(Duration::from_millis(600)); Dummy(c, exe, tick)
}
fn moving(d: &Dummy) -> bool { let r = || std::fs::read_to_string(&d.2).unwrap_or_default(); let a = r(); sleep(Duration::from_millis(500)); a != r() }

#[test] fn pauses_and_resumes_a_real_program() {
    let d = dummy(); assert!((0..10).any(|_| moving(&d)), "it should be running");
    let (ok, r) = run(&["--pause", "pgdummy", "--json"]); assert!(ok, "{r}"); assert_eq!(r["status"], "paused");
    sleep(Duration::from_millis(100)); assert!(!moving(&d), "it should be frozen");
    let (_, s) = run(&["--json"]); let me = s["apps"].as_array().unwrap().iter().find(|a| a["name"] == "pgdummy").expect("paused apps are always listed");
    assert_eq!(me["paused"], true); assert_eq!(me["can_pause"], false);
    assert_eq!(run(&["--pause", "pgdummy", "--json"]).1["status"], "refused");
    let (ok, r) = run(&["--resume", "pgdummy", "--json"]); assert!(ok, "{r}"); assert!((0..10).any(|_| moving(&d)), "it should be running again");
}
#[test] fn refuses_what_it_should() {
    for n in ["no such app", "bash", "explorer", "systemd", "lsass"] { let (ok, r) = run(&["--pause", n, "--json"]); assert!(!ok); assert_eq!(r["status"], "refused", "{n}"); }
    let me = std::env::current_exe().unwrap(); let (ok, r) = run(&["--pause", me.file_stem().unwrap().to_str().unwrap(), "--json"]); assert!(!ok, "never freezes whoever is running it: {r}");
}
#[test] fn status_follows_the_contract() {
    let (ok, s) = run(&["--json"]); assert!(ok);
    for k in ["schema", "time", "rag", "summary", "memory_percent", "memory_pressure", "swap_mb", "cpu_percent", "gpu_percent", "heat", "apps"] { assert!(!s[k].is_null(), "{k}"); }
    assert!((1..=100).contains(&s["memory_percent"].as_u64().unwrap()));
    let a = &s["apps"].as_array().unwrap()[0]; for k in ["name", "rag", "memory_mb", "memory_percent", "cpu_percent", "gpu_percent", "paused", "can_pause"] { assert!(!a[k].is_null(), "{k}"); }
}
#[test] fn speaks_to_agents() {
    let mut c = Command::new(PG).arg("--mcp").stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    c.stdin.take().unwrap().write_all(b"{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{}}\n{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"mac_status\",\"arguments\":{\"limit\":3}}}\n{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"pause_app\"}}\nnonsense\n").unwrap();
    let o = c.wait_with_output().unwrap(); let l: Vec<Value> = String::from_utf8(o.stdout).unwrap().lines().map(|x| serde_json::from_str(x).unwrap()).collect();
    assert_eq!(l.len(), 4); assert_eq!(l[0]["result"]["serverInfo"]["name"], "theguard");
    let s: Value = serde_json::from_str(l[1]["result"]["content"][0]["text"].as_str().unwrap()).unwrap(); assert_eq!(s["apps"].as_array().unwrap().len(), 3);
    assert_eq!(l[2]["result"]["isError"], true, "it must say which app"); assert!(l[3]["error"].is_object());
}
#[test] fn the_guard_runs_and_leaves_nothing_behind() {
    // Its own folder, because a guard releases everything when it starts and stops.
    let d = std::env::temp_dir().join(format!("tg-guard-{}", std::process::id())); std::fs::create_dir_all(&d).unwrap();
    let guard = |n: &str| { let mut c = Command::new(PG); c.args(["--guard", "--for", n]).env("LOCALAPPDATA", &d).env("XDG_STATE_HOME", &d); c };
    let first = guard("7").stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap(); sleep(Duration::from_secs(3));
    let second = guard("1").output().unwrap(); assert!(String::from_utf8_lossy(&second.stdout).contains("already running"));
    let o = first.wait_with_output().unwrap();
    let out = String::from_utf8_lossy(&o.stdout).to_string() + &String::from_utf8_lossy(&o.stderr);
    println!("{out}"); assert!(o.status.success() && out.contains("watched for"), "{out}");
    if std::env::var_os("TG_NEED_TRAY").is_some() { assert!(out.contains("tray: true"), "{out}"); }
}
/// What an adapter reported is kept beside the reading of the same moment, with the memory of the program it came from.
#[cfg(unix)] #[test] fn sessions_are_kept_beside_the_record() {
    let d = folder("sessions"); let h = d.join(".theguard-health"); std::fs::create_dir_all(&h).unwrap(); let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs();
    std::fs::write(h.join("health.json"), serde_json::json!([{"id": "a1b2c3", "source": "Claude", "state": "tool", "seen": t, "tokens": 9000, "pid": std::process::id(), "prompt": "secret"}]).to_string()).unwrap();
    assert!(at(&d, &["--guard", "--for", "3"]).env("HOME", &d).stdout(Stdio::null()).stderr(Stdio::null()).status().unwrap().success());
    let read = |n: &str| -> Vec<Value> { std::fs::read_dir(d.join("theguard").join(n)).unwrap().flatten().flat_map(|f| std::fs::read_to_string(f.path()).unwrap().lines().map(|l| serde_json::from_str(l).unwrap()).collect::<Vec<Value>>()).collect() };
    let (s, r) = (read("sessions"), read("record")); let x = &s[0]["x"][0]; assert_eq!((&x["i"], &x["e"], &x["k"]), (&"a1b2c3".into(), &"tool".into(), &9000.into()), "{s:?}"); assert!(x["mb"].as_u64().unwrap() > 0 && !format!("{s:?}").contains("secret"));
    assert!(r.iter().any(|r| r["t"] == s[0]["t"] && r["m"].is_u64()), "at the same moment as a reading"); std::fs::remove_dir_all(d).ok();
}
/// `--export` gives raw readings, one a line, and nothing else: not the summary it used to fall through to.
#[test] fn exporting_gives_only_readings() {
    let d = std::env::temp_dir().join(format!("tg-export-{}", std::process::id())); std::fs::create_dir_all(&d).unwrap();
    let o = Command::new(PG).args(["--export", "1"]).env("THEGUARD_FOLDER", &d).output().unwrap(); std::fs::remove_dir_all(&d).ok();
    let text = String::from_utf8_lossy(&o.stdout); assert!(o.status.success());
    assert!(text.lines().all(|l| serde_json::from_str::<Value>(l).is_ok_and(|v| v["t"].is_u64())), "not readings: {text}");
}
