//! Who is using the camera and microphone right now, from what the system itself records.
use serde_json::{json, Value};

const MODELS: &[&str] = &["claude", "anthropic", "chatgpt", "openai", "codex", "gemini", "antigravity", "copilot", "cursor", "windsurf", "perplexity", "comet", "grok", "wispr", "ollama", "lmstudio", "granola", "otter", "fireflies", "opencode", "qwen", "goose", "aider", "deepseek", "mistral", "manus", "screenpipe", "limitless"];
pub fn is_ai(n: &str) -> bool { let l = n.to_lowercase(); l.split(|c: char| !c.is_alphanumeric()).any(|w| MODELS.iter().any(|m| w == *m || m.len() > 5 && w.starts_with(m))) }

/// None when it can't be known, which is not the same as nobody.
pub fn now() -> Option<Vec<Value>> {
    let mut v = uses()?; v.sort(); v.dedup();
    Some(v.into_iter().map(|(app, uses)| json!({"ai": is_ai(&app), "app": app, "uses": uses, "since": crate::now()})).collect())
}

/// Uses that began and ended between looks, from when to when. Only Windows keeps these.
#[cfg(windows)] pub fn past() -> Vec<(String, &'static str, u64, u64)> {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey}; let mut out = vec![];
    let Ok(base) = RegKey::predef(HKEY_CURRENT_USER).open_subkey(r"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore") else { return out };
    for (key, name) in [("webcam", "camera"), ("microphone", "microphone"), ("graphicsCaptureProgrammatic", "screen")] {
        let Ok(k) = base.open_subkey(key) else { continue }; let n = k.open_subkey("NonPackaged").ok();
        for (r, id) in k.enum_keys().flatten().filter(|i| i != "NonPackaged").map(|i| (&k, i)).chain(n.iter().flat_map(|n| n.enum_keys().flatten().map(move |i| (n, i)))) {
            // Counted in ten-millionths of a second since 1601.
            let Ok(x) = r.open_subkey(&id) else { continue }; let at = |k: &str| x.get_value::<u64, _>(k).ok().filter(|t| *t > 116_444_736_000_000_000).map(|t| (t - 116_444_736_000_000_000) / 10_000_000);
            if let Some(t) = at("LastUsedTimeStop") { out.push((tidy(&id), name, at("LastUsedTimeStart").filter(|s| *s <= t).unwrap_or(t), t)) }
        }
    }
    out
}
#[cfg(not(windows))] pub fn past() -> Vec<(String, &'static str, u64, u64)> { vec![] }

/// Windows writes down when each app starts and stops. A stop time of zero means it hasn't stopped.
#[cfg(windows)] fn uses() -> Option<Vec<(String, &'static str)>> {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    let base = RegKey::predef(HKEY_CURRENT_USER).open_subkey(r"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore").ok()?;
    let mut out = vec![]; let mut here: Option<Vec<String>> = None;
    for (key, name) in [("webcam", "camera"), ("microphone", "microphone"), ("graphicsCaptureProgrammatic", "screen"), ("graphicsCaptureWithoutBorder", "screen")] {
        let Ok(k) = base.open_subkey(key) else { continue };
        let mut check = |k: &RegKey, id: &str| if let Ok(x) = k.open_subkey(id) {
            // Most records are old, so look at the times first and only then for the program.
            if x.get_value::<u64, _>("LastUsedTimeStart").unwrap_or(0) > 0 && x.get_value::<u64, _>("LastUsedTimeStop").unwrap_or(1) == 0 && here.get_or_insert_with(programs).iter().any(|e| is_it(id, e)) { out.push((tidy(id), name)) }
        };
        for id in k.enum_keys().flatten().filter(|i| i != "NonPackaged") { check(&k, &id) }
        if let Ok(n) = k.open_subkey("NonPackaged") { for id in n.enum_keys().flatten() { check(&n, &id) } }
    }
    Some(out)
}
/// Every program running now, looked up once at most.
#[cfg(windows)] fn programs() -> Vec<String> {
    let mut s = sysinfo::System::new(); s.refresh_processes_specifics(sysinfo::ProcessesToUpdate::All, true, sysinfo::ProcessRefreshKind::nothing().with_exe(sysinfo::UpdateKind::Always));
    s.processes().values().filter_map(|p| p.exe()).map(|e| e.to_string_lossy().to_lowercase()).collect()
}
/// An app that crashed never gets a stop time, so its record only counts while it's running. Store apps live in a folder named after them.
#[cfg_attr(not(windows), allow(dead_code))]
fn is_it(id: &str, exe: &str) -> bool {
    if id.contains('#') { return exe == id.replace('#', "\\").to_lowercase() }
    let (n, maker) = id.split_once('_').unwrap_or((id, "")); let (n, maker) = (n.to_lowercase(), maker.to_lowercase());
    exe.split('\\').any(|d| d.starts_with(&format!("{n}_")) && d.ends_with(&maker)) || exe.contains("\\systemapps\\") && exe.contains(&n)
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
            // Modern apps reach the camera through PipeWire, which is then the only one holding it. In use by whom, it doesn't say.
            if n == "pipewire" { out.push(("An app".into(), "camera")) } else if n != "wireplumber" && n != "theguard" { out.push((n, "camera")) }
        }
    }
    // Without the sound server's answer the microphone is unknown, and silence would read as "nobody".
    match std::process::Command::new("pactl").args(["-f", "json", "list", "source-outputs"]).stderr(std::process::Stdio::null()).output() {
        Ok(o) if o.status.success() => { out.extend(recording(&o.stdout)); Some(out) } _ if out.is_empty() => None, _ => Some(out)
    }
}
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn recording(json: &[u8]) -> Vec<(String, &'static str)> {
    serde_json::from_slice::<Value>(json).ok().and_then(|v| v.as_array().cloned()).unwrap_or_default().iter()
        .filter(|s| s["corked"] != true && s["resample_method"] != "peaks")      // volume meters only get levels. The server sets this, so an app can't claim it by name
        .filter_map(|s| s["properties"]["application.name"].as_str().or(s["properties"]["application.process.binary"].as_str()).map(|n| (n.to_string(), "microphone"))).collect()
}
#[cfg(not(any(windows, target_os = "linux")))] fn uses() -> Option<Vec<(String, &'static str)>> { None }

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn names() { assert_eq!(tidy("C:#Program Files#Zoom#bin#Zoom.exe"), "Zoom"); assert_eq!(tidy("Microsoft.WindowsCamera_8wekyb3d8bbwe"), "WindowsCamera"); }
    #[test] fn finds_the_program_behind_a_record() {
        assert!(is_it("C:#Tools#Claude.exe", r"c:\tools\claude.exe") && !is_it("C:#Tools#Claude.exe", r"c:\other\claude.exe"));
        let e = r"c:\program files\windowsapps\microsoft.windowscamera_2026.1.0_x64__8wekyb3d8bbwe\camera.exe"; assert!(is_it("Microsoft.WindowsCamera_8wekyb3d8bbwe", e) && !is_it("Microsoft.Other_8wekyb3d8bbwe", e));
    }
    #[test] fn ai() { assert!(is_ai("Claude")); assert!(is_ai("wispr-flow")); assert!(!is_ai("Museum")); assert!(!is_ai("firefox")); }
    #[test] fn who_is_recording() {
        let j = br#"[{"corked":false,"properties":{"application.name":"Zoom","media.name":"Record"}},{"corked":true,"properties":{"application.name":"Idle"}},{"corked":false,"properties":{"application.name":"Volume"},"resample_method":"peaks"},{"corked":false,"properties":{"application.name":"Sneaky","media.name":"Peak detect"},"resample_method":"copy"}]"#;
        assert_eq!(recording(j), vec![("Zoom".to_string(), "microphone"), ("Sneaky".to_string(), "microphone")]); assert!(recording(b"nope").is_empty());
    }
}
