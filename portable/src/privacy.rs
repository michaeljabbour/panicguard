//! Who is using the camera and microphone right now, from what the system itself records.
use serde_json::{json, Value};

const MODELS: &[&str] = &["claude", "anthropic", "chatgpt", "openai", "codex", "gemini", "antigravity", "copilot", "cursor", "windsurf", "perplexity", "comet", "grok", "wispr", "ollama", "lmstudio", "granola", "otter", "fireflies", "opencode", "qwen", "goose", "aider", "deepseek", "mistral", "manus", "screenpipe", "limitless"];
pub fn is_ai(n: &str) -> bool { let l = n.to_lowercase(); l.split(|c: char| !c.is_alphanumeric()).any(|w| MODELS.iter().any(|m| w == *m || m.len() > 5 && w.starts_with(m))) }

/// None when it can't be known, which is not the same as nobody.
pub fn now() -> Option<Vec<Value>> {
    let mut v = uses()?; v.sort(); v.dedup();
    Some(v.into_iter().map(|(app, uses)| json!({"ai": is_ai(&app), "app": app, "uses": uses, "since": crate::now()})).collect())
}

/// Windows writes down when each app starts and stops. A stop time of zero means it hasn't stopped.
#[cfg(windows)] fn uses() -> Option<Vec<(String, &'static str)>> {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    let base = RegKey::predef(HKEY_CURRENT_USER).open_subkey(r"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore").ok()?;
    let mut out = vec![];
    for (key, name) in [("webcam", "camera"), ("microphone", "microphone"), ("graphicsCaptureProgrammatic", "screen"), ("graphicsCaptureWithoutBorder", "screen")] {
        let Ok(k) = base.open_subkey(key) else { continue };
        let mut check = |k: &RegKey, id: &str| if let Ok(x) = k.open_subkey(id) {
            if x.get_value::<u64, _>("LastUsedTimeStart").unwrap_or(0) > 0 && x.get_value::<u64, _>("LastUsedTimeStop").unwrap_or(1) == 0 { out.push((tidy(id), name)) }
        };
        for id in k.enum_keys().flatten().filter(|i| i != "NonPackaged") { check(&k, &id) }
        if let Ok(n) = k.open_subkey("NonPackaged") { for id in n.enum_keys().flatten() { check(&n, &id) } }
    }
    Some(out)
}
/// "C:#Program Files#App#app.exe" and "Maker.App_8wekyb3d8bbwe" both become "App".
#[cfg_attr(not(windows), allow(dead_code))]
fn tidy(id: &str) -> String {
    if let Some(f) = id.rsplit('#').next().filter(|_| id.contains('#')) { return f.trim_end_matches(".exe").into() }
    id.split('_').next().unwrap_or(id).rsplit('.').next().unwrap_or(id).into()
}

/// On Linux an app using the camera has its device open. The sound server knows who is recording.
#[cfg(target_os = "linux")] fn uses() -> Option<Vec<(String, &'static str)>> {
    let mut out = vec![];
    for p in std::fs::read_dir("/proc").ok()?.flatten().filter(|e| e.file_name().to_string_lossy().bytes().all(|b| b.is_ascii_digit())) {
        let Ok(d) = std::fs::read_dir(p.path().join("fd")) else { continue };
        if d.flatten().filter_map(|f| std::fs::read_link(f.path()).ok()).any(|l| l.to_string_lossy().starts_with("/dev/video")) {
            let n = std::fs::read_to_string(p.path().join("comm")).unwrap_or_default().trim().to_string();
            if !["pipewire", "wireplumber", "theguard"].contains(&n.as_str()) { out.push((n, "camera")) }
        }
    }
    if let Ok(o) = std::process::Command::new("pactl").args(["-f", "json", "list", "source-outputs"]).stderr(std::process::Stdio::null()).output() { out.extend(recording(&o.stdout)) }
    Some(out)
}
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn recording(json: &[u8]) -> Vec<(String, &'static str)> {
    serde_json::from_slice::<Value>(json).ok().and_then(|v| v.as_array().cloned()).unwrap_or_default().iter()
        .filter(|s| s["corked"] != true && !s["properties"]["media.name"].as_str().unwrap_or("").to_lowercase().contains("peak detect"))      // volume meters don't listen
        .filter_map(|s| s["properties"]["application.name"].as_str().or(s["properties"]["application.process.binary"].as_str()).map(|n| (n.to_string(), "microphone"))).collect()
}
#[cfg(not(any(windows, target_os = "linux")))] fn uses() -> Option<Vec<(String, &'static str)>> { None }

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn names() { assert_eq!(tidy("C:#Program Files#Zoom#bin#Zoom.exe"), "Zoom"); assert_eq!(tidy("Microsoft.WindowsCamera_8wekyb3d8bbwe"), "WindowsCamera"); }
    #[test] fn ai() { assert!(is_ai("Claude")); assert!(is_ai("wispr-flow")); assert!(!is_ai("Museum")); assert!(!is_ai("firefox")); }
    #[test] fn who_is_recording() {
        let j = br#"[{"corked":false,"properties":{"application.name":"Zoom","media.name":"Record"}},{"corked":true,"properties":{"application.name":"Idle"}},{"corked":false,"properties":{"application.name":"Volume","media.name":"Peak detect"}}]"#;
        assert_eq!(recording(j), vec![("Zoom".to_string(), "microphone")]); assert!(recording(b"nope").is_empty());
    }
}
