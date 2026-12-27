//! Runs the real program against a real process, on whichever system this is.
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
    let d = dummy(); assert!(moving(&d));
    let (ok, r) = run(&["--pause", "pgdummy", "--json"]); assert!(ok, "{r}"); assert_eq!(r["status"], "paused");
    sleep(Duration::from_millis(100)); assert!(!moving(&d), "it should be frozen");
    let (_, s) = run(&["--json"]); let me = s["apps"].as_array().unwrap().iter().find(|a| a["name"] == "pgdummy").expect("paused apps are always listed");
    assert_eq!(me["paused"], true); assert_eq!(me["can_pause"], false);
    assert_eq!(run(&["--pause", "pgdummy", "--json"]).1["status"], "refused");
    let (ok, r) = run(&["--resume", "pgdummy", "--json"]); assert!(ok, "{r}"); assert!(moving(&d), "it should be running again");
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
