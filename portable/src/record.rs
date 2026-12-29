//! The record: a reading a minute with the ten biggest apps, and what agents did. It stays on this computer, so a crash can be explained and new rules can be tried.
use crate::{clean, keep::{Keep, RECORD, TURNS}, rubric::{Measured, Minute}, state::{AgentDecision, Sample, View}};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// One line about agents: a decision in words, or what was measured in a minute and whether it turned out to matter.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Entry {
    pub t: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub say: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub agent: Option<String>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")] pub seen: BTreeMap<String, f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub harm: Option<bool>,
}
pub fn sample(v: &View) -> Sample {
    let mut a: Vec<_> = v.apps.iter().map(|a| (a.name.clone(), a.memory_mb)).collect(); a.sort_by_key(|x| std::cmp::Reverse(x.1)); a.truncate(10); let n = &v.now;
    Sample { t: v.time, m: n.memory_percent, p: match n.pressure { "critical" => 4, "warning" => 2, _ => 1 }, s: n.swap_mb, c: n.cpu_percent, g: n.gpu_percent.unwrap_or(0), h: match n.heat { "critical" => 3, "hot" => 2, "warm" => 1, _ => 0 }, a: Some(a.into_iter().map(|(n, m)| (clean(&n), m)).collect()), e: None }
}

#[derive(Default)] pub struct Record { samples: Vec<Sample>, entries: Vec<Entry>, last: Sample }      // waiting to be written, together, once a minute, so the disk can rest
impl Record {
    pub fn add(&mut self, s: Sample) { self.last = Sample { a: None, ..s.clone() }; self.samples.push(s) }
    pub fn event(&mut self, t: u64, e: &str) { self.samples.push(Sample { t, e: Some(e.into()), ..self.last.clone() }) }
    pub fn note(&mut self, e: Entry) { self.entries.push(e) }
    /// What is waiting, for whoever writes it down.
    pub fn take(&mut self) -> Record { Record { samples: std::mem::take(&mut self.samples), entries: std::mem::take(&mut self.entries), last: Sample::default() } }
    /// False if part of it couldn't be written. What couldn't be is dropped: it must not pile up in memory.
    pub fn flush(&mut self, k: &mut Keep) -> bool {
        fn text<T: Serialize>(v: &[T]) -> String { v.iter().filter_map(|x| serde_json::to_string(x).ok()).map(|l| l + "\n").collect() }
        let (a, b) = (self.samples.last().map(|s| s.t), self.entries.last().map(|e| e.t));
        let ok = a.is_none_or(|t| k.line(RECORD, t, &text(&self.samples))) & b.is_none_or(|t| k.line(TURNS, t, &text(&self.entries))); self.samples.clear(); self.entries.clear(); ok
    }
}
pub fn samples(k: &mut Keep, from: u64, to: u64) -> Vec<Sample> { k.lines(RECORD.0, from).iter().filter_map(|l| serde_json::from_str::<Sample>(l).ok()).filter(|s| (from..=to).contains(&s.t)).collect() }
fn entries(k: &mut Keep, from: u64) -> Vec<Entry> { k.lines(TURNS.0, from).iter().filter_map(|l| serde_json::from_str::<Entry>(l).ok()).filter(|e| e.t >= from).collect() }
pub fn decisions(k: &mut Keep, from: u64) -> Vec<AgentDecision> { entries(k, from).into_iter().filter_map(|e| Some(AgentDecision { t: e.t, text: e.say? })).collect() }
/// What new rules are tried on.
pub fn minutes(k: &mut Keep, from: u64) -> Vec<Minute> { entries(k, from).into_iter().filter_map(|e| Some(Minute { agent: e.agent?, seen: e.seen.into_iter().collect::<Measured>(), harm: e.harm })).collect() }

/// If the computer went down short of memory, and nobody closed TheGuard, then what agents were doing just before did matter.
pub fn settle(k: &mut Keep, boot: u64) -> Vec<Entry> {
    let s = samples(k, boot.saturating_sub(900), boot); let Some(last) = s.last() else { return vec![] };
    if last.e.as_deref() == Some(STOPPED) || s.iter().rev().find(|x| x.e.is_none()).is_none_or(|x| x.p < 2) { return vec![] } let end = last.t;
    entries(k, end.saturating_sub(180)).into_iter().filter(|e| e.agent.is_some() && e.harm.is_none() && e.t <= boot).map(|e| Entry { harm: Some(true), ..e }).collect()
}
pub const STOPPED: &str = "TheGuard was closed.";

/// `--export`: the raw readings, as on the Mac. Without names, what TheGuard said is left out and apps become App 1, App 2 and so on.
pub fn export(hours: f64, names: bool) -> Vec<Sample> {
    let mut k = Keep::peek(crate::state_file().parent().unwrap().into()); let t = crate::now(); let all = samples(&mut k, t.saturating_sub((hours.max(0.0) * 3600.0) as u64), t);
    if names { all } else { anonymous(all) }
}
fn anonymous(all: Vec<Sample>) -> Vec<Sample> {
    let mut ids: BTreeMap<String, String> = BTreeMap::new();
    all.into_iter().filter(|s| s.e.is_none()).map(|s| Sample { a: s.a.map(|a| a.into_iter().map(|(k, v)| { let n = ids.len() + 1; (ids.entry(k).or_insert_with(|| format!("App {n}")).clone(), v) }).collect()), ..s }).collect()
}

/// The same shape as on the Mac: readings only, at most 200.
pub fn history(hours: f64) -> Vec<Sample> {
    let mut k = Keep::peek(crate::state_file().parent().unwrap().into()); let t = crate::now(); let h = samples(&mut k, t.saturating_sub((hours * 3600.0) as u64), t); let n = h.len().div_ceil(200).max(1); h.into_iter().step_by(n).collect()
}

#[cfg(test)] mod tests {
    use super::*; use crate::state::*;
    fn at(n: &str) -> Keep { let d = std::env::temp_dir().join(format!("tg-rec-{n}-{}", std::process::id())); std::fs::remove_dir_all(&d).ok(); std::fs::create_dir_all(&d).unwrap(); Keep::open(d) }
    #[test] fn a_minute_names_the_ten_biggest() {
        let v = View { time: 5, apps: std::sync::Arc::new((0..30).map(|i| AppView { name: format!("Some App {i}"), memory_mb: i * 100, ..Default::default() }).collect()), ..Default::default() };
        let s = sample(&v); let a = s.a.as_ref().unwrap(); assert_eq!(a.len(), 10); assert!(a["Some App 29"] == 2900 && !a.contains_key("Some App 19"));
        let day = serde_json::to_string(&s).unwrap().len() * 1440; assert!(day < 1_400_000, "a quiet day is {day} bytes, so 60 MB holds six weeks");
    }
    #[test] fn it_comes_back_as_it_was() {
        let mut k = at("back"); let mut r = Record::default(); let t = crate::now(); r.add(Sample { t, m: 40, ..Default::default() }); r.event(t, "hello"); r.note(Entry { t, say: Some("Codex can start.".into()), ..Default::default() }); r.note(Entry { t, agent: Some("Codex".into()), seen: [("late_secs".to_string(), 3.0)].into(), harm: Some(false), ..Default::default() });
        assert!(r.flush(&mut k)); assert_eq!(samples(&mut k, t - 5, t).len(), 2); assert_eq!(decisions(&mut k, t - 5)[0].text, "Codex can start."); let m = minutes(&mut k, t - 5); assert!(m.len() == 1 && m[0].seen["late_secs"] == 3.0 && m[0].harm == Some(false));
    }
    #[test] fn an_export_names_no_app() {
        let s = |t, a: &[(&str, u64)], e: Option<&str>| Sample { t, a: Some(a.iter().map(|(n, m)| (n.to_string(), *m)).collect()), e: e.map(Into::into), ..Default::default() };
        let out = anonymous(vec![s(1, &[("Slack", 900), ("Chrome", 2_000)], None), s(2, &[("Chrome", 2_100)], Some("Paused Chrome.")), s(3, &[("Chrome", 2_200), ("Zoom", 50)], None)]);
        assert_eq!(out.len(), 2, "what TheGuard said names apps, so it stays home"); let text = serde_json::to_string(&out).unwrap();
        assert!(!["Slack", "Chrome", "Zoom"].iter().any(|n| text.contains(n)), "{text}"); assert_eq!(out[0].a.as_ref().unwrap()["App 1"], 2_000); assert_eq!(out[1].a.as_ref().unwrap()["App 1"], 2_200, "the same app keeps its number");
        assert_eq!(out[1].a.as_ref().unwrap()["App 3"], 50);
    }
    #[test] fn a_crash_settles_what_mattered() {
        let boot = crate::now(); for (n, closed, p, want) in [("a", false, 4, 1), ("b", true, 4, 0), ("c", false, 1, 0)] {
            let mut k = at(n); let mut r = Record::default(); r.note(Entry { t: boot - 70, agent: Some("Aider".into()), ..Default::default() }); r.add(Sample { t: boot - 60, p, ..Default::default() }); if closed { r.event(boot - 50, STOPPED) } r.flush(&mut k); assert_eq!(settle(&mut k, boot).len(), want, "{n}"); }
    }
}
