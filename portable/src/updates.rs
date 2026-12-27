//! Asks GitHub for the newest version number, once a day. It sends nothing about you, and never installs anything.
//! It uses the curl that Windows and nearly every Linux already have, so there's no network code here at all.
use crate::state_file;
use std::process::{Command, Stdio};
pub const PAGE: &str = "https://github.com/michaeljabbour/theguard/releases/latest";

pub fn newer(a: &str, b: &str) -> bool {
    let n = |s: &str| s.trim_start_matches('v').split('.').map(|p| p.parse::<u32>().ok()).collect::<Option<Vec<_>>>();
    let (Some(mut x), Some(mut y)) = (n(a), n(b)) else { return false }; let l = x.len().max(y.len()); x.resize(l, 0); y.resize(l, 0); x > y
}
fn off() -> std::path::PathBuf { state_file().with_file_name("no-updates") }
pub fn on() -> bool { !off().exists() }
pub fn toggle() { if on() { std::fs::write(off(), "").ok(); } else { std::fs::remove_file(off()).ok(); } }
pub fn check() -> Option<String> {
    let o = Command::new("curl").args(["-sfL", "-m", "15", "-A", "TheGuard", "https://api.github.com/repos/michaeljabbour/theguard/releases/latest"]).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    let v: serde_json::Value = serde_json::from_slice(&o.stdout).ok()?; let t = v["tag_name"].as_str()?.trim_start_matches('v'); newer(t, env!("CARGO_PKG_VERSION")).then(|| t.to_string())
}
pub fn open() { if cfg!(windows) { Command::new("explorer").arg(PAGE).spawn().ok(); } else { Command::new("xdg-open").arg(PAGE).spawn().ok(); } }
#[cfg(test)] mod tests { use super::newer; #[test] fn versions() { assert!(newer("v0.10.0", "0.9.9") && !newer("0.4", "0.4.0") && !newer("<b>", "0.1") && !newer("0.3.0", "0.4.0")); } }
