//! Read the same private snapshots as the Mac client. Never launch a provider from MCP.
use crate::insight::{latest, Limit};
use serde_json::{json, Value};

pub fn rows() -> Option<Vec<Value>> {
    let base = std::env::home_dir()?.join(".theguard-health");
    if base.is_symlink() { return None; }
    let path = base.join("budgets.json");
    let info = path.symlink_metadata().ok()?;
    if !info.is_file() || info.len() > 262144 { return None; }
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn known(v: &Value) -> bool {
    matches!(v["provider"].as_str(), Some("Codex" | "Antigravity" | "Claude" | "Copilot" | "Gemini"))
        && matches!(v["slot"].as_str(), Some("personal" | "work" | "default"))
}

fn valid(v: &Value, now: u64) -> bool {
    known(v)
        && v["seen"].as_u64().is_some_and(|t| (now.saturating_sub(3600)..=now+60).contains(&t))
        && (v["reset"].is_null() || v["reset"].as_u64().is_some_and(|t| t > now && t <= 4102444800))
        && v["remaining"].as_f64().is_some_and(|r| (0.0..=100.0).contains(&r))
}

/// What each provider reported, as limits. One that only counts credits has no end to measure against, so it isn't here.
pub fn limits(all: &[Value], now: u64) -> Vec<Limit> {
    latest(all.iter().take(96).filter(|v| known(v)).filter_map(|v| {
        let left = v["remaining"].as_f64().filter(|r| (0.0..=100.0).contains(r))?;
        let (provider, slot, bucket) = (v["provider"].as_str()?, v["slot"].as_str()?, v["bucket"].as_str()?);
        if bucket.len() > 64 || !bucket.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b"_-".contains(&b)) { return None; }
        let mut source = provider.to_string();
        if slot != "default" { source += &format!(" \u{b7} {slot}"); }
        if bucket != provider.to_lowercase() && bucket != "default" { source += &format!(" \u{b7} {}", bucket.replace('_', " ")); }
        Some(Limit { source, minutes: v["minutes"].as_u64().filter(|m| *m <= 525_600)?, used: 100.0 - left, resets: v["reset"].as_u64(), seen: v["seen"].as_u64()?, runs_out: runs_out(v, left) })
    }).collect(), now)
}

/// Three falling readings over at least twenty minutes are needed before a pace is worth telling.
fn runs_out(v: &Value, left: f64) -> Option<u64> {
    let (seen, reset, history) = (v["seen"].as_f64()?, v["reset"].as_f64()?, v["history"].as_array()?);
    if left <= 0. || history.len() < 2 || history.len() > 24 { return None; }
    let (mut last, mut value) = (seen, left);
    for point in history {
        let (t, x) = (point[0].as_f64()?, point[1].as_f64()?);
        if t >= last || t < seen - 86400. || x < value || x > 100. { return None; }
        (last, value) = (t, x);
    }
    if value - left < 2. || seen - last < 1200. { return None; }
    let end = seen + left * (seen - last) / (value - left);
    (end < reset).then_some(end as u64)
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

#[test]
fn a_report_becomes_a_limit() {
    let r = json!({"provider":"Codex","slot":"work","bucket":"spark","minutes":10080,"remaining":20,"reset":2_400_000,"seen":2_000_000,"history":[[1_998_800,30],[1_997_600,40]]});
    let l = limits(std::slice::from_ref(&r), 2_000_000);
    assert_eq!((l[0].source.as_str(), l[0].used, l[0].runs_out), ("Codex \u{b7} work \u{b7} spark", 80., Some(2_002_400)));
    assert!(limits(std::slice::from_ref(&r), 2_400_001).is_empty());
    for (k, bad) in [("provider", json!("Other")), ("bucket", json!("../x")), ("remaining", json!(null)), ("minutes", json!(-4)), ("seen", json!("now"))] { let mut v = r.clone(); v[k] = bad; assert!(limits(&[v], 2_000_000).is_empty(), "{k}"); }
}
