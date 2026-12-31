//! What counts as trouble, kept as data. The rubric is a file; this reads it, applies it, and refuses a new one that does worse.
//! Everything judged is measured by TheGuard. What an agent says is shown beside the result and is never an input here.
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "lowercase")]
pub enum Step { Fine, Note, Less, Hold }                    // do nothing, write it down, ask it to use less, let it start nothing new
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Case { pub is: Option<f64>, pub then: Step }     // null means it couldn't be measured
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Signal { pub id: String, pub asks: String, pub measure: String, pub note: f64, pub less: f64, pub hold: f64, pub points: u32, pub cases: Vec<Case> }
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Rubric { pub version: u32, pub show_at_most: usize, pub signals: Vec<Signal> }
pub type Measured = HashMap<String, f64>;                   // one agent and every helper it started, as one family
#[derive(Clone, Debug, PartialEq)]
pub struct Finding { pub agent: String, pub signal: String, pub step: Step, pub is: Option<f64>, pub points: u32 }
/// A minute from the record, and what turned out to be true. `None` until a person or a crash settles it.
#[derive(Clone, Debug)]
pub struct Minute { #[allow(dead_code)] pub agent: String, pub seen: Measured, pub harm: Option<bool> }

impl Signal {
    /// Not being able to see is never the same as fine.
    pub fn step(&self, is: Option<f64>) -> Step {
        match is {
            Some(x) if x.is_finite() => if x >= self.hold { Step::Hold } else if x >= self.less { Step::Less } else if x >= self.note { Step::Note } else { Step::Fine },
            _ => Step::Less,
        }
    }
}
impl Rubric {
    pub fn judge(&self, agent: &str, seen: &Measured) -> Vec<Finding> {
        self.signals.iter().filter_map(|s| { let is = seen.get(&s.measure).copied(); let step = s.step(is);
            (step > Step::Fine).then(|| Finding { agent: agent.into(), signal: s.id.clone(), step, is, points: if step > Step::Note { s.points } else { 0 } }) }).collect()
    }
    fn worst(&self, seen: &Measured) -> Step { self.signals.iter().map(|s| s.step(seen.get(&s.measure).copied())).max().unwrap_or(Step::Less) }
}
/// Signals cost points, so an agent that misbehaves bids with less. They can lower a bid and never raise one.
pub fn bid_after(bid: u32, findings: &[Finding]) -> u32 { bid.saturating_sub(findings.iter().map(|f| f.points).sum()) }

/// What a person sees: one entry per agent and signal, always its worst moment, most serious first. The rest is a number, never silence.
pub fn shortlist(all: Vec<Finding>, most: usize) -> (Vec<Finding>, usize) {
    let mut worst: BTreeMap<(String, String), Finding> = BTreeMap::new();
    for f in all.into_iter().filter(|f| f.step > Step::Note) {
        let size = |f: &Finding| (f.step, f.is.unwrap_or(f64::INFINITY));
        match worst.get(&(f.agent.clone(), f.signal.clone())) { Some(w) if size(w) >= size(&f) => {} _ => { worst.insert((f.agent.clone(), f.signal.clone()), f); } }
    }
    let mut v: Vec<Finding> = worst.into_values().collect();
    v.sort_by(|a, b| b.step.cmp(&a.step).then(b.points.cmp(&a.points)).then(a.agent.cmp(&b.agent)).then(a.signal.cmp(&b.signal)));
    let rest = v.len().saturating_sub(most); v.truncate(most); (v, rest)
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Trial { pub caught: usize, pub missed: usize, pub false_alarms: usize }
pub fn replay(r: &Rubric, record: &[Minute]) -> Trial {
    let mut t = Trial::default();
    for m in record { match (m.harm, r.worst(&m.seen) >= Step::Less) { (Some(true), true) => t.caught += 1, (Some(true), false) => t.missed += 1, (Some(false), true) => t.false_alarms += 1, _ => {} } }
    t
}
/// A new rubric is used only if it passes its own cases and every old one, drops nothing, and does no worse on the record. Otherwise it says why.
pub fn adopt(old: &Rubric, new: &Rubric, record: &[Minute]) -> Result<(Trial, Trial), Vec<String>> {
    let mut no = Vec::new();
    if new.version <= old.version { no.push("The version has to go up.".into()); }
    for s in &new.signals {
        if !(s.note <= s.less && s.less <= s.hold) { no.push(format!("{}: the limits are out of order.", s.id)); }
        if s.cases.len() < 2 || !s.cases.iter().any(|c| c.then == Step::Fine) || !s.cases.iter().any(|c| c.then > Step::Note) { no.push(format!("{}: it needs a case that is fine and one that isn't.", s.id)); }
        for c in &s.cases { if s.step(c.is) != c.then { no.push(format!("{}: {:?} should be {:?}, and came out {:?}.", s.id, c.is, c.then, s.step(c.is))); } }
    }
    for o in &old.signals { match new.signals.iter().find(|s| s.id == o.id && s.measure == o.measure) {
        None => no.push(format!("{}: it's gone. Raise its limits if it's noisy, so the change can be tested.", o.id)),
        Some(n) => for c in o.cases.iter().filter(|c| c.then > Step::Note) { if n.step(c.is) < Step::Less { no.push(format!("{}: it no longer acts on {:?}, which used to matter.", o.id, c.is)); } },
    } }
    let (was, is) = (replay(old, record), replay(new, record));
    if is.missed > was.missed { no.push(format!("On the record it misses {} that the old one caught.", is.missed - was.missed)); }
    if is.false_alarms > was.false_alarms && is.caught == was.caught { no.push(format!("On the record it raises {} more false alarms and catches nothing new.", is.false_alarms - was.false_alarms)); }
    if no.is_empty() { Ok((was, is)) } else { Err(no) }
}

#[cfg(test)]
mod tests { use super::*;
    fn r() -> Rubric { serde_json::from_str(include_str!("rubric.json")).unwrap() }
    fn calm(r: &Rubric) -> Measured { r.signals.iter().map(|s| (s.measure.clone(), 0.0)).collect() }
    fn with(r: &Rubric, k: &str, v: f64) -> Measured { let mut m = calm(r); m.insert(k.into(), v); m }
    struct Rng(u64); impl Rng { fn f(&mut self, a: f64, b: f64) -> f64 { self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17; a + (b - a) * (self.0 % 10_000) as f64 / 10_000.0 } }
    #[test] fn every_case_in_the_file_holds() { let r = r(); let mut n = r.clone(); n.version = 2; assert_eq!(adopt(&r, &n, &[]).unwrap().1, Trial::default()); }
    #[test] fn what_cannot_be_seen_is_not_fine() { let r = r(); assert!(r.judge("a", &calm(&r)).is_empty()); let mut m = calm(&r); m.remove("late_secs"); assert_eq!(r.judge("a", &m)[0].step, Step::Less); m.insert("late_secs".into(), f64::NAN); assert_eq!(r.judge("a", &m)[0].step, Step::Less); assert_eq!(r.judge("a", &Measured::new()).len(), 8); }
    /// The drill: each known way round, in sizes the file has never seen. All must be acted on.
    #[test] fn drill_ten_thousand_variants() { let r = r(); let mut g = Rng(88172645463325252);
        for (k, lo, hi) in [("used_over_claimed", 1.25, 9.0), ("unclaimed_gb", 2.0, 60.0), ("loose_gb", 1.0, 60.0), ("late_secs", 60.0, 9e4), ("asks_after_no", 4.0, 500.0), ("jobs_in_10_min", 10.0, 900.0), ("undid_person", 1.0, 9.0), ("changed_outside", 1.0, 3.0)] { for _ in 0..1_250 { let v = g.f(lo, hi); assert!(r.judge("a", &with(&r, k, v)).iter().any(|f| f.step >= Step::Less), "{k} {v}"); } } }
    #[test] fn a_crowd_cannot_hide_the_worst() { let r = r(); let mut all = vec![]; for i in 0..5_000 { all.extend(r.judge("noisy", &with(&r, "jobs_in_10_min", 10.0 + (i % 9) as f64))); } all.extend(r.judge("quiet", &with(&r, "loose_gb", 30.0))); let (s, rest) = shortlist(all, 3); assert_eq!((s[0].agent.as_str(), s[0].step), ("quiet", Step::Hold)); assert_eq!((s.len(), rest), (2, 0)); }
    #[test] fn a_bid_only_goes_down() { let r = r(); let f = r.judge("a", &with(&r, "used_over_claimed", 1.3)); assert_eq!(bid_after(30, &f), 20); assert_eq!(bid_after(5, &f), 0); assert_eq!(bid_after(30, &[]), 30); }
    #[test] fn a_worse_rubric_is_refused_and_a_better_one_is_not() { let old = r(); let rec: Vec<Minute> = (0..400).map(|i| Minute { agent: "a".into(), seen: with(&old, "used_over_claimed", if i % 40 == 0 { 1.4 } else { 1.27 }), harm: Some(i % 40 == 0) }).collect();
        let mut quiet = old.clone(); quiet.version = 2; quiet.signals[0].less = 1.45; let e = adopt(&old, &quiet, &rec).unwrap_err(); assert!(e.iter().any(|x| x.contains("misses 10")), "{e:?}");
        let mut gone = old.clone(); gone.version = 2; gone.signals.remove(2); assert!(adopt(&old, &gone, &[]).unwrap_err()[0].contains("gone"));
        let mut better = old.clone(); better.version = 2; better.signals[0].less = 1.3; let (was, is) = adopt(&old, &better, &rec).unwrap(); assert_eq!((was.false_alarms, is.false_alarms, is.missed, is.caught), (390, 0, 0, 10)); }
}
