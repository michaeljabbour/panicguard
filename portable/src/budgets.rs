//! Read the same private snapshots as the Mac client. Never launch a provider from MCP.
use serde_json::{json, Value};

fn rows() -> Option<Vec<Value>> {
    let base = std::env::home_dir()?.join(".theguard-health");
    if base.is_symlink() { return None; }
    let path = base.join("budgets.json");
    let info = path.symlink_metadata().ok()?;
    if !info.is_file() || info.len() > 262144 { return None; }
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn valid(v: &Value, now: u64) -> bool {
    matches!(v["provider"].as_str(), Some("Codex" | "Antigravity" | "Claude" | "Copilot" | "Gemini"))
        && matches!(v["slot"].as_str(), Some("personal" | "work" | "default"))
        && v["seen"].as_u64().is_some_and(|t| (now.saturating_sub(3600)..=now+60).contains(&t))
        && (v["reset"].is_null() || v["reset"].as_u64().is_some_and(|t| t > now && t <= 4102444800))
        && v["remaining"].as_f64().is_some_and(|r| (0.0..=100.0).contains(&r))
}

pub fn summary(now: u64) -> Vec<String> {
    rows().unwrap_or_default().iter().take(96).filter(|v| valid(v, now)).map(|r|
        format!("{} · {} · {} min · {:.1}% remaining", r["provider"].as_str().unwrap(),
            r["slot"].as_str().unwrap(), r["minutes"].as_u64().unwrap_or(0), r["remaining"].as_f64().unwrap())).collect()
}

pub fn advice(q: &Value, bid: u32, now: u64) -> Value {
    decide(&rows().unwrap_or_default(), q, bid, now)
}

fn decide(all: &[Value], q: &Value, bid: u32, now: u64) -> Value {
    let mut pool = None;
    let mut result = json!({"status":"unknown","suggested_bid":bid});
    let mut least = 101.;
    for r in all.iter().take(96).filter(|r| valid(r, now) && r["provider"] == q["provider"]
        && r["slot"] == q["slot"].as_str().unwrap_or("default")) {
        if r["bucket"] != "spend" {
            if !q["bucket"].is_null() && q["bucket"] != r["bucket"] { continue; }
            if pool.is_some_and(|b: &Value| b != &r["bucket"]) {
                return json!({"status":"choose_bucket","suggested_bid":bid});
            }
            pool = Some(&r["bucket"]);
        }
        let left = r["remaining"].as_f64().unwrap();
        if left >= least { continue; }
        least = left;
        let (status, suggested) = if left == 0. { ("defer",0) } else if left <= 10. {
            ("conserve", bid/2)
        } else { ("available",bid) };
        result = json!({"status":status,"suggested_bid":suggested,"reset":r["reset"]});
    }
    result
}

#[test]
fn quota_scoped_and_expiring() {
    let r = json!({"provider":"Codex","slot":"default","bucket":"codex","remaining":8,"reset":5000,"seen":4000});
    let q = json!({"provider":"Codex"});
    assert_eq!(decide(std::slice::from_ref(&r), &q, 80, 4500)["suggested_bid"],40);
    assert_eq!(decide(std::slice::from_ref(&r), &q, 80, 5000)["status"],"unknown");
    assert_eq!(decide(&[r], &json!({"provider":"Claude"}), 80, 4500)["status"],"unknown");
}
