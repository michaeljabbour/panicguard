//! Who used the camera, microphone or screen. The day's list starts afresh at midnight. The stretches stay for a week, as far back as the time record goes.
use crate::{now, privacy, state::Stretch, state_file};
use serde_json::{json, Value};
use std::{collections::HashMap, fs};

/// Seconds to add to get local time.
#[cfg(unix)] fn offset() -> i64 { unsafe { let t = now() as libc::time_t; let mut m: libc::tm = std::mem::zeroed(); libc::localtime_r(&t, &mut m); m.tm_gmtoff as i64 } }
#[cfg(windows)] fn offset() -> i64 {
    use windows_sys::Win32::System::Time::{GetTimeZoneInformation, TIME_ZONE_INFORMATION};
    unsafe { let mut z: TIME_ZONE_INFORMATION = std::mem::zeroed(); let r = GetTimeZoneInformation(&mut z); -60 * (z.Bias + match r { 1 => z.StandardBias, 2 => z.DaylightBias, _ => 0 }) as i64 }
}
pub fn day(t: u64) -> i64 { (t as i64 + offset()).div_euclid(86_400) }
pub fn clock(t: u64) -> String { let s = (t as i64 + offset()).rem_euclid(86_400); format!("{:02}:{:02}", s / 3600, s % 3600 / 60) }

/// What the guard has written down, if it was today.
pub fn saved() -> Option<Value> { serde_json::from_slice::<Value>(&fs::read(state_file().with_file_name("today.json")).ok()?).ok().filter(|v| v["day"].as_i64() == Some(day(now()))).map(|v| v["items"].clone()) }

#[derive(Clone, Default)] pub struct Today { day: i64, items: HashMap<(String, String), (u64, u64)>, on: Vec<(String, String)>, pub spans: Vec<Stretch> } // (app, use) to (times, last)
const KEPT: u64 = 7 * 86_400;
const MOST: usize = 500;
impl Today {
    /// Close together counts as one. True if it wasn't known. Each sense has its own limit, so a week of screenshots can't push out the one time the camera was on.
    fn mark(&mut self, app: &str, uses: &str, from: u64, to: u64) -> bool {
        if let Some(s) = self.spans.iter_mut().rev().find(|s| s.app == app && s.uses == uses && from <= s.to + 90 && s.from <= to + 90) { let new = from < s.from || to > s.to; s.from = s.from.min(from); s.to = s.to.max(to); return new }
        self.spans.push(Stretch { app: app.into(), uses: uses.into(), from, to });
        if self.spans.iter().filter(|s| s.uses == uses).count() > MOST { let i = (0..self.spans.len()).filter(|i| self.spans[*i].uses == uses).min_by_key(|i| self.spans[*i].to).unwrap(); self.spans.remove(i); }
        true
    }
    pub fn load() -> Today {
        let mut t = Today { day: day(now()), ..Default::default() };
        t.spans = fs::read(state_file().with_file_name("today.json")).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()).and_then(|v| serde_json::from_value(v["spans"].clone()).ok()).unwrap_or_default(); t.spans.retain(|s| s.to + KEPT >= now());
        for i in saved().and_then(|v| v.as_array().cloned()).unwrap_or_default() { t.items.insert((i["app"].as_str().unwrap_or("").into(), i["uses"].as_str().unwrap_or("").into()), (i["count"].as_u64().unwrap_or(1), i["last"].as_u64().unwrap_or(0))); }
        t
    }
    /// Takes in what is happening now, and anything the system remembers from between looks. True if something changed.
    pub fn see(&mut self, using: Option<&Vec<Value>>, past: Vec<(String, &'static str, u64, u64)>, at: u64) -> bool {
        let d = day(at); let mut new = false; if d != self.day { let mut spans = std::mem::take(&mut self.spans); spans.retain(|s| s.to + KEPT >= at); *self = Today { day: d, spans, ..Default::default() }; new = true }
        let cur: Vec<(String, String)> = using.into_iter().flatten().map(|a| (a["app"].as_str().unwrap_or("").into(), a["uses"].as_str().unwrap_or("").into())).collect();
        for k in &cur { let e = self.items.entry(k.clone()).or_insert((0, at)); if !self.on.contains(k) { e.0 += 1; new = true } e.1 = at; self.mark(&k.0, &k.1, at, at); }
        for (a, u, from, t) in past { if t + KEPT >= at && t <= at { new |= self.mark(&a, u, from.min(t), t) } if day(t) == d { let e = self.items.entry((a, u.into())).or_insert((0, 0)); if t > e.1 { e.0 += 1; e.1 = t; new = true } } }
        new |= cur != self.on; self.on = cur; new
    }
    pub fn save(&self) { let v: Vec<Value> = self.items.iter().map(|((a, u), (n, t))| json!({"app": a, "uses": u, "ai": privacy::is_ai(a), "count": n, "last": t})).collect(); fs::write(state_file().with_file_name("today.json"), json!({"day": self.day, "items": v, "spans": self.spans}).to_string()).ok(); }
    pub fn used(&self) -> Vec<crate::state::Used> { let mut v: Vec<_> = self.items.iter().map(|((a, u), (n, t))| crate::state::Used { app: a.clone(), uses: u.clone(), ai: privacy::is_ai(a), count: *n, last: *t }).collect(); v.sort_by(|a, b| b.last.cmp(&a.last).then(a.app.cmp(&b.app))); v }
    /// One line for each, so a glance is enough: who has it now, or who had it last.
    pub fn lines(&self, known: bool) -> Vec<String> {
        let all: &[(&str, &str)] = if cfg!(windows) { &[("microphone", "Microphone"), ("camera", "Camera"), ("screen", "Screen")] } else { &[("microphone", "Microphone"), ("camera", "Camera")] };
        all.iter().map(|(u, name)| {
            let ai = |a: &str| if privacy::is_ai(a) { " (AI)" } else { "" };
            if let Some((a, _)) = self.on.iter().find(|k| k.1 == *u) { return format!("{name}: {a}{}, now", ai(a)) }
            match self.items.iter().filter(|(k, _)| k.1 == *u).max_by_key(|(_, v)| v.1) { Some(((a, _), (_, t))) => format!("{name}: {a}{}, {}", ai(a), clock(*t)), // Linux shows who has the camera open even when there's no sound server to ask about the microphone.
                None if known || cfg!(target_os = "linux") && *u == "camera" => format!("{name}: not used today"), None => format!("{name}: can't tell on this computer") }
        }).collect()
    }
}
#[cfg(test)] mod tests {
    use super::*;
    fn use_(a: &str, u: &str) -> Value { json!({"app": a, "uses": u}) }
    #[test] fn the_last_use_stays() {
        let t = now(); let mut d = Today { day: day(t), ..Default::default() }; assert!(d.see(Some(&vec![use_("Zoom", "camera")]), vec![], t)); assert!(!d.see(Some(&vec![use_("Zoom", "camera")]), vec![], t)); assert!(d.lines(true)[1].ends_with("Zoom, now"));
        assert!(d.see(Some(&vec![]), vec![], t)); assert_eq!(d.lines(true)[1], format!("Camera: Zoom, {}", clock(t))); assert_eq!(d.lines(true)[0], "Microphone: not used today");
        assert!(d.see(Some(&vec![]), vec![("Claude".into(), "microphone", t - 60, t)], t)); assert!(d.lines(true)[0].starts_with("Microphone: Claude (AI), "));
        assert!(d.see(None, vec![], t + 86_400)); assert_eq!(d.lines(false)[0], "Microphone: can't tell on this computer");
    }
    #[test] fn every_use_stays_for_a_week() {
        let t = now(); let mut d = Today { day: day(t), ..Default::default() }; let span = |a: &str, u: &str, from, to| Stretch { app: a.into(), uses: u.into(), from, to };
        for i in 0..4 { d.see(Some(&vec![use_("Zoom", "camera")]), vec![], t + i * 5); } d.see(Some(&vec![]), vec![], t + 20); assert_eq!(d.spans, [span("Zoom", "camera", t, t + 15)]);
        // Windows remembers the last use of each app, and says so at every look.
        let past = || vec![("Claude".to_string(), "screen", t - 90_000, t - 89_000), ("Old".to_string(), "camera", t - 9 * 86_400, t - 9 * 86_400 + 5)]; assert!(d.see(Some(&vec![]), past(), t + 25)); assert!(!d.see(Some(&vec![]), past(), t + 30)); assert_eq!(d.spans[1..], [span("Claude", "screen", t - 90_000, t - 89_000)]);
        d.see(None, vec![], t + 86_400); assert!(d.items.is_empty()); assert_eq!(d.spans.len(), 2); d.see(None, vec![], t + 9 * 86_400); assert!(d.spans.is_empty());
    }
    #[test] fn many_screenshots_leave_the_camera_alone() { let mut d = Today::default(); d.mark("Zoom", "camera", 1000, 1000); for i in 0..MOST as u64 + 50 { d.mark("Claude", "screen", 2000 + i * 200, 2000 + i * 200); } assert_eq!(d.spans.iter().filter(|s| s.uses == "screen").count(), MOST); assert!(d.spans.iter().any(|s| s.uses == "camera")); }
}
