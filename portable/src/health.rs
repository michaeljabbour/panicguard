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
pub fn read() -> Option<Vec<String>> {
    Some(
        rows()?
            .iter()
            .filter_map(|v| row(v, crate::now()))
            .collect(),
    )
}
fn row(v: &Value, now: u64) -> Option<String> {
    let source = v["source"].as_str()?;
    let name = v["model"].as_str().or_else(|| v["id"].as_str()?.get(..6))?;
    let state = v["state"].as_str()?;
    let seen = v["seen"].as_u64()?;
    let age = now.saturating_sub(seen);
    if age > 86400 || state == "online" {
        return None;
    }
    let since = |k: &str| now.saturating_sub(v[k].as_u64().unwrap_or(now));
    let status = match state {
        "closed" | "done" => "Finished",
        _ if seen > now + 60
            || age
                > if matches!(source, "Ollama" | "llama.cpp") {
                    45
                } else {
                    900
                } =>
        {
            "Stale"
        }
        "approval" => "Needs approval",
        "limited" => "Rate limited",
        "empty" => "No models loaded",
        "loaded" => "In memory",
        _ if v["failures"].as_u64().unwrap_or(0) >= 3 => "Repeated failures or retries",
        "working" | "tool" if since("started") > 600 && since("progress") > 600 => "Possible stall",
        _ => state,
    };
    let mut parts = vec![format!("{source} · {name} · {status} · updated {age}s ago")];
    if !matches!(source, "Ollama" | "llama.cpp") {
        parts.push(format!("last progress {}s ago", since("progress")));
    }
    if matches!(state, "unloaded" | "unavailable") {
        return Some(parts.join(" · "));
    }
    if let Some(times) = v["compact_times"].as_array() {
        parts.push(format!(
            "{} compactions in the last hour",
            times
                .iter()
                .filter(|t| t.as_u64().unwrap_or(0) > now.saturating_sub(3600))
                .count()
        ));
    }
    for key in [
        "since_success",
        "reloads",
        "percent",
        "window",
        "used",
        "tokens",
        "output",
        "growth",
        "cached",
        "compactions",
        "failures",
        "quota",
        "cost",
        "bytes",
        "vram",
        "expiry",
        "tps",
        "first_ms",
        "load_ms",
        "queue",
        "requests",
        "kv",
    ] {
        if let Some(x) = v[key].as_f64() {
            parts.push(match key {
                "bytes" | "vram" => format!("{key} {:.0} MB", x / 1048576.),
                "growth" => format!("{x:+} tokens/min"),
                "percent" => format!("{x}% context budget"),
                "cost" => format!("${x:.2} estimated"),
                "expiry" => format!("expiry in {:.0}s", (x - now as f64).max(0.)),
                _ => format!("{key} {x}"),
            })
        }
    }
    if let (Some(w), Some(u)) = (v["window"].as_u64(), v["used"].as_u64()) {
        parts.push(format!("{} tokens remaining", w.saturating_sub(u)))
    }
    Some(parts.join(" · "))
}

#[test]
fn stale_or_blocked_is_not_a_stall() {
    let mut v = serde_json::json!({"source":"Generic","id":"abcdef","state":"approval","started":1,"progress":1,"seen":999});
    assert!(row(&v, 1000).unwrap().contains("Needs approval"));
    v["state"] = "tool".into();
    assert!(row(&v, 1000).unwrap().contains("Possible stall"));
    assert!(row(&v, 3000).unwrap().contains("Stale"));
    assert!(row(&v, 100000).is_none());
}

#[test]
fn a_client_shows_its_model_tokens_and_cost() {
    let v = serde_json::json!({"source":"Codex","id":"abcdef","model":"gpt-test","state":"working","progress":999,"seen":999,
        "tokens":2100,"output":100,"cost":0.0125,"sums":{"tokens":2100},"told":["used"],"hooks":true});
    let said = row(&v, 1000).unwrap();
    for part in ["Codex · gpt-test", "tokens 2100", "output 100", "$0.01 estimated"] {
        assert!(said.contains(part), "{part} is missing from {said}");
    }
}
