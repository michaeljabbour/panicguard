//! The AI tools on this computer, and connecting them to TheGuard. The work is done by `scripts/connect-agents.py`, which is inside this program.
//! It reads each tool's own settings file for TheGuard's entry and nothing else, and changes one only after the person said so.
use crate::budgets::{finish, python, quiet};
use serde::{Deserialize, Serialize};
use std::{ffi::OsString, io::Write, path::Path, process::{Command, Stdio}, sync::Mutex, time::{Duration, Instant}};

const SCRIPT: &str = include_str!("../../scripts/connect-agents.py");

/// A tool that has a settings file here. `managed`: the entry is exactly what TheGuard writes, so it can be taken out again.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)] #[serde(default)]
pub struct Tool { pub name: String, pub status: String, pub managed: bool, /** What tells its agents when to ask: Installed, Missing, Old or Custom. */ pub skill: String, /** When it last loaded TheGuard's tools, or that nobody has seen it do so. */ pub proof: String }
impl Tool {
    pub fn ready(&self) -> bool { self.status == "Ready" }
    /// Set up, but nothing tells its agents when to ask. So it was up to 0.6.3.
    pub fn untold(&self) -> bool { self.status == "Registered" && self.skill == "Missing" }
    /// The inventory's word for it, in the person's. An entry in a settings file is not yet a connection.
    pub fn says(&self) -> &str { if self.untold() { return "Set up, but not told when to ask" } match self.status.as_str() { "Registered" => if self.proof.is_empty() { "Set up" } else { &self.proof }, "Ready" => "Not connected", "Other command" => "Set up for another copy", "Custom entry" => "Set up by hand", "Disabled" => "Turned off there", "Check profile" => "Its settings can\u{2019}t be read", s => s } }
}
/// `known` is false until somebody has looked.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)] #[serde(default)]
pub struct Tools { pub known: bool, pub busy: bool, pub all: Vec<Tool>, pub said: String }
impl Tools { pub fn ready(&self) -> Vec<&str> { self.all.iter().filter(|t| t.ready()).map(|t| t.name.as_str()).collect() } pub fn untold(&self) -> Vec<&str> { self.all.iter().filter(|t| t.untold()).map(|t| t.name.as_str()).collect() } }

#[derive(Clone, Debug, PartialEq)] pub enum Job { Look, Connect(Option<String>), Remove(String), /** Looks at every connection and puts right what TheGuard wrote. */ Repair }
/// What is known, when somebody last looked, and what the person asked for meanwhile.
type State = (Tools, Option<Instant>, Vec<Job>);
static NOW: Mutex<State> = Mutex::new((Tools { known: false, busy: false, all: vec![], said: String::new() }, None, vec![]));
fn hold() -> std::sync::MutexGuard<'static, State> { NOW.lock().unwrap_or_else(|e| e.into_inner()) }
pub fn now() -> Tools { hold().0.clone() }

/// Looks at most every ten minutes. What a person asked for is done at once, on a thread of its own, or right after what is going on.
pub fn run(job: Job) {
    if !starts(&mut hold(), &job) { return }
    std::thread::spawn(move || {
        let (said, all) = match (python(), std::env::current_exe()) { (Some(py), Ok(exe)) => work(&py, &exe, &job, None), _ => (if job == Job::Look { String::new() } else { "Python 3.9 or later is needed for this.".into() }, None) };
        // The skill names this program's place and version. One that nobody changed is kept up to date, for tools that are connected already. Once each, so a folder that can't be written isn't tried forever.
        static RENEWED: Mutex<Vec<String>> = Mutex::new(vec![]); let old: Vec<Job> = { let mut r = RENEWED.lock().unwrap_or_else(|e| e.into_inner()); all.iter().flatten().filter(|t| t.status == "Registered" && t.skill == "Old").filter_map(|t| (!r.contains(&t.name)).then(|| { r.push(t.name.clone()); Job::Connect(Some(t.name.clone())) })).collect() };
        { let mut n = hold(); n.2.extend(old); n.0 = Tools { known: all.is_some() || n.0.known, busy: false, all: all.unwrap_or_else(|| n.0.all.clone()), said }; }
        let next = { let mut n = hold(); if n.0.busy || n.2.is_empty() { None } else { Some(n.2.remove(0)) } }; if let Some(j) = next { run(j) }
    });
}
fn starts(n: &mut State, job: &Job) -> bool {
    if n.0.busy { if *job != Job::Look && !n.2.contains(job) { n.2.push(job.clone()) } return false }
    if *job == Job::Look && n.1.is_some_and(|t| t.elapsed() < Duration::from_secs(600)) { return false } n.0.busy = true; n.1 = Some(Instant::now()); true
}
fn work(py: &[OsString], exe: &Path, job: &Job, home: Option<&Path>) -> (String, Option<Vec<Tool>>) {
    let look = || serde_json::from_str::<Vec<Tool>>(call(py, exe, &["--inventory"], home).trim()).ok();
    let said = match job {
        Job::Look => String::new(),
        Job::Repair => { let s = call(py, exe, &["--repair"], home); if s.trim().is_empty() { "The check didn\u{2019}t finish. Try again in a moment.".into() } else { s.lines().collect::<Vec<_>>().join(" ") } }
        Job::Connect(one) => { let mut a = vec!["--apply"]; if let Some(n) = one { a.extend(["--client", n.as_str()]) } connected(&call(py, exe, &a, home)) }
        Job::Remove(n) => if call(py, exe, &["--apply", "--remove", "--client", n], home).contains(" \u{b7} Removed") { format!("{n} is no longer connected. Restart it to finish.") } else { format!("{n} was left as it is. Its entry isn\u{2019}t the one TheGuard writes.") },
    };
    (said, look())
}
/// The tools that can be set up here, by the names they give themselves. Anybody else stays unknown.
pub fn client(raw: &str) -> Option<&'static str> {
    Some(match raw.to_lowercase().as_str() {
        "codex" | "codex-cli" | "codex-mcp-client" | "codex_cli_rs" => "Codex", "claude-code" | "claude code" => "Claude Code", "amplifier" => "Amplifier",
        "antigravity" | "antigravity ide" | "antigravity-ide" | "antigravity-cli" | "google antigravity" | "agy" => "Antigravity", "gemini-cli" | "gemini cli" | "gemini-cli-mcp-client" => "Gemini CLI", "qwen-code" | "qwen code" => "Qwen Code",
        "cursor" | "cursor-vscode" => "Cursor", "copilot-cli" | "copilot cli" => "Copilot CLI", "opencode" => "OpenCode", s if s.starts_with("qwen-cli-mcp-client") => "Qwen Code", _ => return None,
    })
}
/// Writes down that a tool has loaded TheGuard's tools: its name, when, and which copy it reached. This is the only thing that makes "connected" true.
pub fn saw(client: &str) {
    let (Some(d), Ok(exe)) = (crate::state_file().parent().map(|d| d.join("seen")), std::env::current_exe()) else { return }; std::fs::create_dir_all(&d).ok();
    let part = d.join(format!("{}.part", std::process::id())); let note = serde_json::json!({"at": crate::now(), "program": exe}).to_string(); if std::fs::write(&part, note).is_err() || std::fs::rename(&part, d.join(format!("{client}.json"))).is_err() { std::fs::remove_file(&part).ok(); }
}
const AGAIN: &str = "Reopen sessions that are already open, and allow the tools if they ask.";
/// "Claude Code · Registered" on each line.
fn connected(out: &str) -> String {
    let (yes, no): (Vec<_>, Vec<_>) = out.lines().filter_map(|l| l.split_once(" \u{b7} ")).filter(|l| l.0 != "Antigravity guidance" && !l.0.ends_with(" skill")).partition(|l| l.1 == "Registered"); let names = |l: &[(&str, &str)]| l.iter().map(|x| x.0).collect::<Vec<_>>().join(", ");
    match (yes.is_empty(), no.is_empty()) { (true, true) => "No AI tool with a settings file was found.".into(), (true, false) => format!("Not changed: {}.", names(&no)), (false, true) => format!("Set up: {}. {AGAIN}", names(&yes)), _ => format!("Set up: {}. Not changed: {}. {AGAIN}", names(&yes), names(&no)) }
}
/// Hands the script over directly instead of from a file someone could change. `home` is for tests.
fn call(py: &[OsString], exe: &Path, more: &[&str], home: Option<&Path>) -> String {
    let mut c = Command::new(&py[0]); c.args(&py[1..]).args(["-I", "-B", "-X", "utf8", "-", "--binary"]).arg(exe).args(more).stdin(Stdio::piped()).stdout(Stdio::piped());
    if let Some(h) = home { c.env("HOME", h).env("USERPROFILE", h).env_remove("CODEX_HOME").env_remove("XDG_CONFIG_HOME").env("THEGUARD_FOLDER", h.join("records")); }
    let Ok(mut child) = quiet(&mut c).spawn() else { return String::new() }; if let Some(mut i) = child.stdin.take() { i.write_all(SCRIPT.as_bytes()).ok(); } finish(child, Duration::from_secs(30))
}

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn tools_are_found_connected_and_put_back() {
        let Some(py) = python() else { return }; let d = std::env::temp_dir().join(format!("tt-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); std::fs::create_dir_all(d.join(".cursor")).unwrap(); let exe = std::env::current_exe().unwrap();
        std::fs::write(d.join(".claude.json"), "{\n  \"theme\": \"dark\"\n}\n").unwrap(); std::fs::write(d.join(".cursor/mcp.json"), "{\"mcpServers\": {\"theguard\": {\"command\": \"mine\"}}}").unwrap(); let status = |t: &Option<Vec<Tool>>| t.as_ref().unwrap().iter().map(|t| format!("{} {}", t.name, t.status)).collect::<Vec<_>>();
        let (said, t) = work(&py, &exe, &Job::Look, Some(&d)); assert!(said.is_empty()); assert_eq!(status(&t), ["Claude Code Ready", "Cursor Custom entry"]); assert_eq!(std::fs::read_to_string(d.join(".claude.json")).unwrap(), "{\n  \"theme\": \"dark\"\n}\n", "looking changes nothing");
        let (said, t) = work(&py, &exe, &Job::Connect(None), Some(&d)); assert_eq!(said, "Set up: Claude Code. Not changed: Cursor. Reopen sessions that are already open, and allow the tools if they ask."); let t = t.unwrap(); assert!(t[0].managed && !t[1].managed && t[0].says() == t[0].proof && !t[0].says().contains("onnected "), "{:?}", t[0]); assert_eq!(t[0].skill, "Installed");
        let skill = d.join(".claude/skills/theguard/SKILL.md"); assert!(std::fs::read_to_string(&skill).unwrap().contains(&*exe.file_name().unwrap().to_string_lossy())); std::fs::remove_file(&skill).unwrap(); let t = work(&py, &exe, &Job::Look, Some(&d)).1.unwrap(); assert!(t[0].untold(), "as it was up to 0.6.3"); assert_eq!(t[0].says(), "Set up, but not told when to ask"); work(&py, &exe, &Job::Connect(Some("Claude Code".into())), Some(&d)); assert!(skill.exists());
        let (said, t) = work(&py, &exe, &Job::Remove("Claude Code".into()), Some(&d)); assert!(said.contains("no longer") && !skill.exists()); assert_eq!(status(&t)[0], "Claude Code Ready"); assert!(std::fs::read_to_string(d.join(".claude.json")).unwrap().contains("\"theme\": \"dark\"")); std::fs::remove_dir_all(d).unwrap();
    }
    #[test] fn a_check_repairs_what_is_ours() {
        let Some(py) = python() else { return }; let d = std::env::temp_dir().join(format!("tr-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); std::fs::create_dir_all(d.join(".cursor")).unwrap(); let exe = std::env::current_exe().unwrap();
        std::fs::write(d.join(".claude.json"), "{\"mcpServers\": {\"theguard\": {\"command\": \"/gone/theguard\", \"args\": [\"--mcp-resources\"]}}}").unwrap(); std::fs::write(d.join(".cursor/mcp.json"), "{}").unwrap();
        let (said, t) = work(&py, &exe, &Job::Repair, Some(&d)); let t = t.unwrap(); assert!(said.starts_with("TheGuard didn\u{2019}t answer a test request."), "this test's own program is no server: {said}"); assert!(said.contains("until that is put right: Claude Code. Not connected: Cursor.") && !said.contains('\n') && !said.contains("Repaired"), "{said}"); assert!(t[0].managed && t[0].skill == "Installed" && t[1].ready());
        for n in ["claude", "claude.cmd"] { let f = d.join(".local/bin").join(n); std::fs::create_dir_all(f.parent().unwrap()).unwrap(); std::fs::write(&f, "").unwrap(); #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; std::fs::set_permissions(&f, std::fs::Permissions::from_mode(0o700)).unwrap(); } }
        let seen = |program: &Path| { std::fs::create_dir_all(d.join("records/seen")).unwrap(); std::fs::write(d.join("records/seen/Claude Code.json"), serde_json::json!({"at": crate::now(), "program": program}).to_string()).unwrap(); work(&py, &exe, &Job::Look, Some(&d)).1.unwrap()[0].says().to_string() };
        assert!(seen(&exe).starts_with("Last connected today at ")); assert!(!seen(Path::new("/gone/theguard")).starts_with("Last"), "another copy's proof is not ours"); std::fs::remove_dir_all(d).unwrap();
    }
    #[test] fn what_a_person_asks_for_waits_for_a_look() {
        let mut n: State = Default::default(); let all = Job::Connect(None); assert!(starts(&mut n, &Job::Look)); assert!(!starts(&mut n, &all) && !starts(&mut n, &all) && !starts(&mut n, &Job::Look)); assert_eq!(n.2, [all.clone()], "asked once, and not forgotten");
        n.0.busy = false; assert!(!starts(&mut n, &Job::Look), "looked just now"); let j = n.2.remove(0); assert!(starts(&mut n, &j));
    }
    #[test] fn nothing_found_is_said() { assert_eq!(connected(""), "No AI tool with a settings file was found."); assert_eq!(connected("Codex \u{b7} Existing entry kept\n"), "Not changed: Codex.") }
}
