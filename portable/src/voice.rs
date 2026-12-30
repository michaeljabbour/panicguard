//! What the voice says and when, as rules with no sound in them. `sound.rs` plays what this decides. The Mac has the same rules in `Speaker.swift`, so a change belongs in both.
//!
//! One thing is said at a time, newest truth first. What was just said isn't said again: a repeat is shorter, and after a few the voice rests and leaves it to the sound.
use std::collections::HashMap;

/// Why the voice would speak.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)] pub enum Cause { /** Nothing could be paused. */ Short, /** Apps are paused already, and it isn't enough. */ StillShort, AppPaused, AppsPaused, AgentsPaused, #[allow(dead_code)] /** Only the Mac says these two so far. */ Hot, #[allow(dead_code)] Unsure, /** Memory is back, and nothing is paused. */ Clear, /** Memory is back, and something can be resumed. */ Resume }
/// One short sentence, recorded in five phrasings.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)] pub enum Part { MemoryFull, MemoryRanLow, TooHot, MayBePaused, AppPaused, AppsPaused, AgentsPaused, NotEnough, SaveWork, QuitApp, CoolDown, CheckScreen, MemoryNormal, SafeToResume, CarryOn }
pub const PHRASINGS: u8 = 5;
#[cfg(test)] pub const PARTS: [Part; 15] = { use Part::*; [MemoryFull, MemoryRanLow, TooHot, MayBePaused, AppPaused, AppsPaused, AgentsPaused, NotEnough, SaveWork, QuitApp, CoolDown, CheckScreen, MemoryNormal, SafeToResume, CarryOn] };

impl Part {
    /// As its recordings are called.
    pub fn name(self) -> &'static str { ["memory-full", "memory-ran-low", "too-hot", "may-be-paused", "app-paused", "apps-paused", "agents-paused", "not-enough", "save-work", "quit-app", "cool-down", "check-screen", "memory-normal", "safe-to-resume", "carry-on"][self as usize] }
    /// "So I paused an app" needs something before it, and "Then quit something" needs an instruction.
    fn fits(self, n: u8, after: Option<Part>) -> bool { match self { Part::AppPaused | Part::AppsPaused | Part::AgentsPaused | Part::NotEnough => n != 3 || after.is_some(), Part::QuitApp | Part::CoolDown => n == 1 || after == Some(Part::SaveWork), _ => true } }
    fn asks(self) -> bool { matches!(self, Part::SaveWork | Part::QuitApp | Part::CoolDown | Part::CheckScreen) }
}
impl Cause {
    pub fn over(self) -> bool { matches!(self, Cause::Clear | Cause::Resume) }
    /// The computer is still in danger, and only the person can help.
    fn urgent(self) -> bool { matches!(self, Cause::Short | Cause::StillShort) }
    fn memory(self) -> bool { !matches!(self, Cause::Hot | Cause::Unsure) }
    fn rank(self) -> u8 { match self { Cause::Short | Cause::StillShort => 5, Cause::AppPaused | Cause::AppsPaused | Cause::AgentsPaused => 4, Cause::Clear | Cause::Resume => 3, Cause::Hot => 2, Cause::Unsure => 1 } }
    /// Causes that would sound like the same thing said twice.
    fn like(self, o: Cause) -> bool { self.memory() == o.memory() && self.rank() == o.rank() }
    /// Whether it's worth cutting `now` short for this. Even then, the sentence being said is finished.
    pub fn interrupts(self, now: Cause) -> bool { self.memory() && self.rank() != now.rank() && (self.over() || self.rank() > now.rank()) }
    fn whole(self) -> &'static [Part] { use Part::*; match self {
        Cause::Short => &[MemoryFull, SaveWork, QuitApp], Cause::StillShort => &[MemoryFull, NotEnough, SaveWork], Cause::AppPaused => &[MemoryRanLow, AppPaused, CheckScreen], Cause::AppsPaused => &[MemoryRanLow, AppsPaused, CheckScreen], Cause::AgentsPaused => &[MemoryRanLow, AgentsPaused, CheckScreen],
        Cause::Hot => &[TooHot, SaveWork, CoolDown], Cause::Unsure => &[MayBePaused, CheckScreen], Cause::Clear => &[MemoryNormal, CarryOn], Cause::Resume => &[MemoryNormal, SafeToResume] } }
    /// For the second time in ten minutes.
    fn brief(self) -> &'static [Part] { use Part::*; match self { Cause::Short | Cause::StillShort => &[MemoryFull, SaveWork], Cause::AppPaused => &[AppPaused], Cause::AppsPaused => &[AppsPaused], Cause::AgentsPaused => &[AgentsPaused], Cause::Hot => &[TooHot], Cause::Unsure => &[], Cause::Clear => &[MemoryNormal], Cause::Resume => &[SafeToResume] } }
    /// Chris has three whole lines and no parts.
    fn line(self) -> Option<&'static str> { match self { Cause::AppPaused => Some("paused"), Cause::Short | Cause::StillShort | Cause::AppsPaused | Cause::AgentsPaused => Some("critical"), Cause::Clear | Cause::Resume => Some("clear"), Cause::Hot | Cause::Unsure => None } }
}

/// Seconds: something said again within this is said briefly.
const AGAIN: u64 = 600;
/// After this many alarms in this long, the voice rests.
const MANY: usize = 3; const WHILE: u64 = 1800;
/// While it rests, it still says what only the person can fix, this far apart.
const APART: u64 = 300;
/// The same instruction isn't given twice within this.
const TOLD: u64 = 60;
/// What waited longer than this is no longer news. The notice is still on the screen.
const STALE: u64 = 20;

pub struct Speaker { waiting: Vec<(Cause, u64)>, spoken: Vec<(Cause, u64)>, told: HashMap<Part, u64>, alarm: bool, bags: HashMap<Part, Vec<u8>>, last: HashMap<Part, u8>, dice: u64 }
impl Speaker {
    pub fn new(seed: u64) -> Speaker { Speaker { waiting: vec![], spoken: vec![], told: HashMap::new(), alarm: false, bags: HashMap::new(), last: HashMap::new(), dice: seed | 1 } }
    /// Something happened. Whatever it makes untrue is forgotten.
    pub fn ask(&mut self, c: Cause, now: u64) {
        let mut c = c;
        if c.memory() {
            let was = self.waiting.iter().find(|w| w.0.memory()).map(|w| w.0);
            c = match (was, c) { (Some(Cause::AppPaused | Cause::AppsPaused), Cause::AppPaused) => Cause::AppsPaused, (Some(w @ (Cause::AppPaused | Cause::AppsPaused)), Cause::AgentsPaused) => w, _ => c };
            self.waiting.retain(|w| !w.0.memory()); if c.over() && !self.alarm { return }      // nobody was told it began, so nobody needs to be told it's over
        } else { self.waiting.retain(|w| w.0 != c) }
        self.waiting.push((c, now));
    }
    /// The person has answered, or has turned the voice off.
    pub fn hush(&mut self) { self.waiting.clear() }
    /// What to say next, as the names of recordings. `lines` is for a voice that has only whole lines.
    pub fn next(&mut self, now: u64, lines: bool) -> Option<(Cause, Vec<String>)> {
        self.waiting.retain(|w| now.saturating_sub(w.1) <= STALE); self.spoken.retain(|s| now.saturating_sub(s.1) < WHILE);
        while let Some(i) = (0..self.waiting.len()).max_by_key(|i| self.waiting[*i].0.rank()) { let (c, _) = self.waiting.remove(i); let v = self.words(c, now, lines); if !v.is_empty() { self.spoken.push((c, now)); if c.memory() { self.alarm = !c.over() } return Some((c, v)) } }
        None
    }
    fn words(&mut self, c: Cause, now: u64, lines: bool) -> Vec<String> {
        let since = self.spoken.iter().filter(|s| s.0.like(c)).map(|s| now.saturating_sub(s.1)).min(); let again = since.is_some_and(|s| s < AGAIN);
        if !c.over() && self.spoken.iter().filter(|s| !s.0.over()).count() >= MANY && !(c.urgent() && since.is_none_or(|s| s >= APART)) { return vec![] }
        if lines { return c.line().filter(|_| !again || c.urgent() || c.over()).map(|l| vec![l.to_string()]).unwrap_or_default() }
        let mut parts: Vec<Part> = if again { c.brief() } else { c.whole() }.to_vec(); let old = |p: &Part| p.asks() && self.told.get(p).is_some_and(|t| now.saturating_sub(*t) < TOLD); parts.retain(|p| !old(p));
        let mut before = None; parts.into_iter().map(|p| { let n = self.pick(p, before); before = Some(p); if p.asks() { self.told.insert(p, now); } format!("{}-{n}", p.name()) }).collect()
    }
    /// All five are used before any comes back, and never one twice in a row.
    fn pick(&mut self, p: Part, after: Option<Part>) -> u8 {
        let last = self.last.get(&p).copied(); let good = |n: &u8| p.fits(*n, after) && Some(*n) != last;
        let mut bag = self.bags.remove(&p).unwrap_or_default(); if !bag.iter().any(good) { bag = (1..=PHRASINGS).collect() }
        let fit: Vec<u8> = bag.iter().copied().filter(good).collect(); let n = if fit.is_empty() { 1 } else { fit[self.roll(fit.len())] };
        bag.retain(|x| *x != n); self.bags.insert(p, bag); self.last.insert(p, n); n
    }
    fn roll(&mut self, n: usize) -> usize { let mut x = self.dice; x ^= x << 13; x ^= x >> 7; x ^= x << 17; self.dice = x; (x >> 16) as usize % n }
}

#[cfg(test)] mod tests {
    use super::*; use Cause::*;
    fn say(s: &mut Speaker, c: Cause, t: u64) -> Vec<String> { s.ask(c, t); s.next(t, false).map(|x| x.1.iter().map(|n| n.rsplit_once('-').unwrap().0.to_string()).collect()).unwrap_or_default() }
    #[test] fn what_happened_then_what_was_done_then_what_to_do() {
        for (c, want) in [(Short, "memory-full save-work quit-app"), (StillShort, "memory-full not-enough save-work"), (AppPaused, "memory-ran-low app-paused check-screen"), (AppsPaused, "memory-ran-low apps-paused check-screen"), (AgentsPaused, "memory-ran-low agents-paused check-screen"), (Hot, "too-hot save-work cool-down"), (Unsure, "may-be-paused check-screen")] { assert_eq!(say(&mut Speaker::new(7), c, 0).join(" "), want) }
        let mut s = Speaker::new(7); say(&mut s, AppPaused, 0); assert_eq!(say(&mut s, Resume, 90), ["memory-normal", "safe-to-resume"]); say(&mut s, Short, 5_000); assert_eq!(say(&mut s, Clear, 5_090), ["memory-normal", "carry-on"]);
    }
    #[test] fn several_at_once_become_one() {
        let mut s = Speaker::new(1); s.ask(AppPaused, 0); s.ask(AppPaused, 1); assert_eq!(s.next(2, false).unwrap().0, AppsPaused); assert!(s.next(2, false).is_none());
        let mut s = Speaker::new(1); s.ask(Hot, 0); s.ask(AgentsPaused, 0); s.ask(AppPaused, 1); s.ask(AgentsPaused, 1); assert_eq!(s.next(2, false).unwrap().0, AppPaused); assert_eq!(s.next(6, false).unwrap().0, Hot, "and the other waits its turn"); assert!(s.next(6, false).is_none());
        let mut s = Speaker::new(1); s.ask(Hot, 0); assert!(s.next(STALE + 1, false).is_none(), "or is left to the screen");
    }
    #[test] fn what_is_no_longer_true_is_never_said() {
        let mut s = Speaker::new(1); s.ask(Short, 0); s.ask(AppPaused, 1); assert_eq!(s.next(2, false).unwrap().0, AppPaused); assert!(s.next(2, false).is_none());
        let mut s = Speaker::new(1); s.ask(Short, 0); s.ask(Clear, 1); assert!(s.next(2, false).is_none(), "it came and went before anyone was told");
        let mut s = Speaker::new(1); say(&mut s, Short, 0); s.hush(); say(&mut s, Clear, 60); assert!(say(&mut s, Clear, 70).is_empty(), "all clear is said once");
    }
    #[test] fn a_repeat_is_shorter_and_then_the_voice_rests() {
        let mut s = Speaker::new(3); assert_eq!(say(&mut s, AppPaused, 0).len(), 3); assert_eq!(say(&mut s, AppPaused, 200), ["app-paused"]); assert_eq!(say(&mut s, AppPaused, 400), ["app-paused"]); assert!(say(&mut s, AppPaused, 600).is_empty());
        assert_eq!(say(&mut s, Short, 700), ["memory-full", "save-work", "quit-app"], "but not when only the person can help"); assert!(say(&mut s, Short, 800).is_empty()); assert_eq!(say(&mut s, Short, 1_050), ["memory-full", "save-work"]); assert_eq!(say(&mut s, AppPaused, 4_000).len(), 3, "later it's news again");
    }
    #[test] fn nobody_is_told_to_do_the_same_thing_twice_in_a_minute() { let mut s = Speaker::new(3); say(&mut s, Short, 0); s.ask(Hot, 10); let (_, v) = s.next(10, false).unwrap(); assert_eq!(v, ["too-hot-1", "cool-down-1"].map(|x| x.to_string()).iter().zip(&v).map(|(a, b)| if a.starts_with("too") { b.clone() } else { a.clone() }).collect::<Vec<_>>(), "and nothing says Then without a first") }
    #[test] fn only_something_that_matters_more_cuts_in() { for (n, now, want) in [(Short, AppPaused, true), (Clear, Short, true), (Resume, AppPaused, true), (AppPaused, Hot, true), (AppPaused, Clear, true), (AppPaused, Short, false), (Hot, AppPaused, false), (AppPaused, AppPaused, false), (Unsure, Clear, false)] { assert_eq!(n.interrupts(now), want, "{n:?} over {now:?}") } }
    #[test] fn every_phrasing_is_used_before_one_comes_back_and_each_fits() {
        for seed in 1..200u64 { let mut s = Speaker::new(seed * 7919); let mut got = vec![]; let mut last = 0;
            for _ in 0..20 { let n = s.pick(Part::AppPaused, Some(Part::MemoryRanLow)); assert_ne!(n, last); last = n; got.push(n) } let mut five = got[..5].to_vec(); five.sort(); assert_eq!(five, [1, 2, 3, 4, 5]);
            for _ in 0..12 { assert_ne!(s.pick(Part::AppPaused, None), 3, "So I paused an app, after nothing"); assert_eq!(s.pick(Part::QuitApp, Some(Part::MemoryFull)), 1) } }
    }
    #[test] fn a_voice_with_only_whole_lines_keeps_the_same_manners() { let mut s = Speaker::new(1); let mut t = |c, at| { s.ask(c, at); s.next(at, true).map(|x| x.1.join(" ")).unwrap_or_default() }; assert_eq!(t(AppPaused, 0), "paused"); assert_eq!(t(AppPaused, 100), ""); assert_eq!(t(Hot, 100), ""); assert_eq!(t(Resume, 200), "clear") }
    #[test] fn every_part_has_a_name_of_its_own() { let n: std::collections::HashSet<_> = PARTS.iter().map(|p| p.name()).collect(); assert_eq!(n.len(), 15) }
}
