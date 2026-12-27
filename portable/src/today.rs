//! Who used the camera, microphone or screen today. Starts afresh at midnight.
use crate::{now, privacy, state_file};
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

#[derive(Clone, Default)] pub struct Today { day: i64, items: HashMap<(String, String), (u64, u64)>, on: Vec<(String, String)> } // (app, use) to (times, last)
impl Today {
    pub fn load() -> Today {
        let mut t = Today { day: day(now()), ..Default::default() };
        for i in saved().and_then(|v| v.as_array().cloned()).unwrap_or_default() { t.items.insert((i["app"].as_str().unwrap_or("").into(), i["uses"].as_str().unwrap_or("").into()), (i["count"].as_u64().unwrap_or(1), i["last"].as_u64().unwrap_or(0))); }
        t
    }
    /// Takes in what is happening now, and anything the system remembers from between looks. True if something changed.
    pub fn see(&mut self, using: Option<&Vec<Value>>, past: Vec<(String, &'static str, u64)>, at: u64) -> bool {
        let d = day(at); let mut new = false; if d != self.day { *self = Today { day: d, ..Default::default() }; new = true }
        let cur: Vec<(String, String)> = using.into_iter().flatten().map(|a| (a["app"].as_str().unwrap_or("").into(), a["uses"].as_str().unwrap_or("").into())).collect();
        for k in &cur { let e = self.items.entry(k.clone()).or_insert((0, at)); if !self.on.contains(k) { e.0 += 1; new = true } e.1 = at }
        for (a, u, t) in past { if day(t) == d { let e = self.items.entry((a, u.into())).or_insert((0, 0)); if t > e.1 { e.0 += 1; e.1 = t; new = true } } }
        new |= cur != self.on; self.on = cur; new
    }
    pub fn save(&self) { let v: Vec<Value> = self.items.iter().map(|((a, u), (n, t))| json!({"app": a, "uses": u, "ai": privacy::is_ai(a), "count": n, "last": t})).collect(); fs::write(state_file().with_file_name("today.json"), json!({"day": self.day, "items": v}).to_string()).ok(); }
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
        assert!(d.see(Some(&vec![]), vec![("Claude".into(), "microphone", t)], t)); assert!(d.lines(true)[0].starts_with("Microphone: Claude (AI), "));
        assert!(d.see(None, vec![], t + 86_400)); assert_eq!(d.lines(false)[0], "Microphone: can't tell on this computer");
    }
}
