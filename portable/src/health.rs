//! Advisory local snapshots. These never participate in claim or hold decisions.
use serde_json::Value;
/// The adapters' latest state of each session, as they wrote it.
pub fn rows() -> Option<Vec<Value>> {
    let path = std::env::home_dir()?.join(".theguard-health/health.json");
    let info = path.symlink_metadata().ok()?;
    if !info.is_file() || info.len() > 262144 {
        return None;
    }
    let mut data: Vec<Value> = serde_json::from_slice(&std::fs::read(path).ok()?).ok()?;
    data.truncate(128);
    Some(data)
}
