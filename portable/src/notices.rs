//! Everything TheGuard has to say. The guard keeps the board here, so a notice outlives the window that shows it: one is open there, and the rest wait as lines.
//! Where no window can open, each goes to the desktop's own notifications instead, as they always have.
use crate::{desk, now, sound::{self, Clip, Line}, state_file, today, ui::{wire, Which}};
use serde::{Deserialize, Serialize};
use std::{fs, sync::{mpsc::channel, Condvar, Mutex, MutexGuard}, thread, time::{Duration, Instant}};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)] pub enum Rank { Emergency, Question, News }
/// What it's about, which decides its line, its sound and its place.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)] pub enum Sort { Critical, Paused, GaveWay, Fast, Safe, Asks, Report, Outside, Holding, Leaving, Low, Good, Held, Freed, Privacy, Crash, Reply, Update, Other }
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Notice {
    pub id: u64, /** Raised each time it's said again. */ pub seq: u64, /** Two notices about the same thing are one notice. */ pub key: String, pub sort: Sort, pub title: String, pub body: String,
    pub app: String, pub exe: Option<String>, pub buttons: Vec<(String, String)>, /** The filled button, and what Escape means. */ pub full: String, pub safe: String, pub at: u64,
}
impl Notice {
    pub fn new(sort: Sort, key: impl Into<String>, title: impl Into<String>, body: impl Into<String>) -> Notice { Notice { id: 0, seq: 0, key: key.into(), sort, title: title.into(), body: body.into(), app: String::new(), exe: None, buttons: vec![("ok".into(), "OK".into())], full: "ok".into(), safe: "ok".into(), at: 0 } }
    pub fn buttons(mut self, b: &[(&str, &str)], full: &str, safe: &str) -> Notice { self.buttons = b.iter().map(|(i, l)| (i.to_string(), l.to_string())).collect(); self.full = full.into(); self.safe = safe.into(); self }
    pub fn app(mut self, name: &str, exe: Option<String>) -> Notice { self.app = name.into(); self.exe = exe; self }
    pub fn rank(&self) -> Rank { use Sort::*; match self.sort { Critical | Paused | GaveWay => Rank::Emergency, Fast | Safe | Asks | Report | Outside | Holding | Leaving => Rank::Question, _ => Rank::News } }
    /// News leaves by itself. A crash is told once, ever, so it waits to be read.
    pub fn fades(&self) -> bool { self.rank() == Rank::News && self.sort != Sort::Crash }
    /// An agent's request may make no sense later.
    pub fn expires(&self) -> bool { matches!(self.sort, Sort::Asks | Sort::Report) }
    fn clip(&self) -> Clip { use Sort::*; match self.sort { Critical | Paused | GaveWay => Clip::Emergency, Good | Safe => Clip::AllClear, Held => Clip::Held, Freed => Clip::Released, Asks | Report | Outside | Holding | Leaving => Clip::Question, _ => Clip::News } }
}
impl Sort {
    /// The start of a report about this notice. It never names an app: only the person may do that.
    pub fn plainly(self) -> &'static str { use Sort::*; match self {
        Critical => "The notice that memory is almost gone", Paused => "The notice that an app was paused", GaveWay => "The notice that an agent\u{2019}s work gave way", Fast => "The notice that an app is filling up memory", Safe => "The notice that an app is safe to resume", Asks => "The notice that an agent wants to pause or resume an app", Report => "The notice that an agent wants to report something",
        Outside => "The notice that TheGuard\u{2019}s files were changed", Holding => "The notice that an agent\u{2019}s work is on hold", Leaving => "The question before quitting", Low => "The notice that memory is getting low", Good => "The notice that things are back to normal", Held => "The notice that an agent paused an app", Freed => "The notice that an app is running again", Privacy => "The notice about the camera, microphone or screen", Crash => "The notice after a crash", Reply => "The notice about my own report", Update => "The notice about a new version", Other => "A notice" } }
}

/// What is left of the order in which they wait: emergencies, questions, news, and the newest first in each. Returns places in the list.
pub fn order(l: &[Notice]) -> Vec<usize> { let mut v: Vec<usize> = (0..l.len()).collect(); v.sort_by_key(|i| (l[*i].rank(), std::cmp::Reverse(l[*i].seq))); v }

type Answer = Box<dyn FnOnce(&str) + Send>;
struct Item { n: Notice, f: Option<Answer>, until: Option<u64> }
#[derive(Default)] pub struct Board { items: Vec<Item>, next: u64, change: u64, on: bool, closing: bool, day: i64, said: Vec<(u64, String)>, unsaved: bool }
const HOUR: u64 = 3600;
/// How long an agent's request waits, open or not.
pub const PATIENCE: u64 = 120;
impl Board {
    /// Puts it in the place of the last one about the same thing. True if it's worth a sound: the same again isn't, unless it got worse.
    fn put(&mut self, mut n: Notice, f: Option<Answer>, t: u64) -> bool {
        self.next += 1; self.change += 1; (n.seq, n.at) = (self.next, t); let until = n.expires().then_some(t + PATIENCE);
        let loud = match self.items.iter_mut().find(|x| x.n.key == n.key) { Some(x) => { n.id = x.n.id; let loud = n.rank() == Rank::Emergency && (&n.title, &n.body) != (&x.n.title, &x.n.body) || n.rank() < x.n.rank(); *x = Item { n, f, until }; loud } None => { n.id = self.next; self.items.push(Item { n, f, until }); true } };
        while self.items.len() > 12 { let Some(i) = self.items.iter().position(|x| x.n.rank() == Rank::News && x.n.seq != self.next) else { break }; self.items.remove(i); } loud      // never a question
    }
    fn drop_if(&mut self, f: impl Fn(&Notice) -> bool) { let n = self.items.len(); self.items.retain(|x| !f(&x.n)); if self.items.len() != n { self.change += 1 } }
    /// What nobody answered in time, and what is no longer news.
    fn tidy(&mut self, t: u64) { let n = self.items.len(); self.items.retain(|x| x.until.is_none_or(|u| t < u) && !(x.n.fades() && t.saturating_sub(x.n.at) > HOUR)); if self.items.len() != n { self.change += 1 } }
    /// `seq` says which words were answered, in case they changed under someone's finger.
    fn take(&mut self, id: u64, seq: u64, what: &str) -> Option<Answer> { let i = self.items.iter().position(|x| x.n.id == id && x.n.seq == seq)?; if what != "gone" && !self.items[i].n.buttons.iter().any(|b| b.0 == what) { return None } self.change += 1; self.items.remove(i).f }
    fn note(&mut self, t: u64, title: &str) { let d = today::day(t); if d != self.day { self.day = d; self.said.clear() } self.said.push((t, title.into())); let n = self.said.len(); if n > 300 { self.said.drain(..n - 300); } self.unsaved = true; }
}

static BOARD: Mutex<Option<Board>> = Mutex::new(None);
static BELL: Condvar = Condvar::new();
/// Tests answer without a window.
fn pretend() -> bool { cfg!(feature = "unattended") && std::env::var_os("TG_NOTICES").is_some() }
struct Held(MutexGuard<'static, Option<Board>>);
impl std::ops::Deref for Held { type Target = Board; fn deref(&self) -> &Board { self.0.as_ref().unwrap() } }
impl std::ops::DerefMut for Held { fn deref_mut(&mut self) -> &mut Board { self.0.as_mut().unwrap() } }
fn board() -> Held { let mut b = BOARD.lock().unwrap_or_else(|e| e.into_inner()); b.get_or_insert_default(); Held(b) }

fn file() -> std::path::PathBuf { state_file().with_file_name("said.json") }
fn read_said(f: &std::path::Path, d: i64) -> Vec<(u64, String)> { fs::read(f).ok().and_then(|b| serde_json::from_slice::<(i64, Vec<(u64, String)>)>(&b).ok()).filter(|v| v.0 == d).map_or(vec![], |v| v.1) }
#[cfg_attr(not(windows), allow(dead_code))] pub fn on() -> bool { board().on }
/// The guard calls this first, so nothing it says on the way is lost.
pub fn begin() { let d = today::day(now()); let said = read_said(&file(), d); let mut b = board(); b.on = !desk::quiet() || pretend(); b.day = d; b.said = said; }
/// Once the windows can open, someone keeps the board and what was said.
pub fn serve() { thread::Builder::new().name("notices".into()).spawn(keep).ok(); }
fn save(v: &(i64, Vec<(u64, String)>)) { crate::keep::whole(&file(), &serde_json::to_vec(v).unwrap_or_default()); }
fn usable() -> bool { wire::able() && (!cfg!(target_os = "linux") || std::env::var_os("DISPLAY").is_some_and(|d| !d.is_empty())) }      // Wayland alone would put it in the middle, and give it the keyboard

fn keep() {
    let (mut seen, mut opened, mut tries) = (0, None::<Instant>, Vec::<Instant>::new());
    loop {
        let (wait, left) = { let b = board(); if b.closing { return } (!b.items.is_empty() || b.unsaved, b.unsaved) }; if !left { changed(&mut seen, Duration::from_secs(if wait { 1 } else { 600 })); }
        let (want, said) = { let mut b = board(); if b.closing { return } seen = b.change; b.tidy(now()); let said = std::mem::take(&mut b.unsaved).then(|| (b.day, b.said.clone())); (!b.items.is_empty(), said) }; if let Some(s) = said { save(&s) }
        if !want || pretend() { continue } if !usable() { hand_over(); continue }
        match wire::state(Which::Notices) {
            None => { tries.retain(|t| t.elapsed().as_secs() < 60); if tries.len() >= 5 { hand_over(); continue } tries.push(Instant::now()); opened = Some(Instant::now()); wire::open(Which::Notices, None); }
            Some(false) if opened.is_some_and(|t| t.elapsed().as_secs() >= 5) => hand_over(), _ => {}
        }
    }
}
/// Nobody may miss one because a window wouldn't open.
fn hand_over() { let v = { let mut b = board(); b.change += 1; std::mem::take(&mut b.items) }; for x in v { system(x.n, x.f) } }
fn system(n: Notice, f: Option<Answer>) {
    let b: Vec<(String, String)> = n.buttons.iter().filter(|b| !b.1.ends_with('\u{2026}')).cloned().collect(); if b.len() < 2 { return desk::plain_tell(&n.title, &n.body) }      // one that would ask again can't, there
    thread::spawn(move || { let b: Vec<(&str, &str)> = b.iter().map(|x| (x.0.as_str(), x.1.as_str())).collect(); let r = desk::plain_choose(&n.title, &n.body, &b, if n.expires() { PATIENCE } else { 600 }); if let (Some(r), Some(f)) = (r, f) { f(&r) } });
}

fn put(n: Notice, saying: Option<Line>, f: Option<Answer>) {
    desk::noted(&n.title, &n.body); let t = now(); let mut b = board(); b.note(t, &n.title); if !b.on { b.change += 1; drop(b); BELL.notify_all(); if !desk::quiet() { system(n, f) } return }
    let (clip, quiet) = (n.clip(), n.sort == Sort::Update); let loud = b.put(n, f, t); drop(b); BELL.notify_all(); if loud && !quiet { sound::play(clip, saying) }
}
/// Says it: on screen, in Earlier today, and with its sound. What the person answers comes back on a thread of its own.
pub fn show(n: Notice, f: impl FnOnce(&str) + Send + 'static) { put(n, None, Some(Box::new(f))) }
pub fn tell(n: Notice) { put(n, None, None) }
/// Only written down, for Earlier today.
pub fn note(what: &str) { board().note(now(), what); BELL.notify_all() }
/// `saying` is the recorded line that is true of it. Most notices have none.
pub fn saying(n: Notice, l: Line, f: impl FnOnce(&str) + Send + 'static) { put(n, Some(l), Some(Box::new(f))) }
/// Asks, and waits for the answer. None if there was none.
pub fn ask(n: Notice, secs: u64) -> Option<String> {
    if !board().on { let b: Vec<(&str, &str)> = n.buttons.iter().map(|x| (x.0.as_str(), x.1.as_str())).collect(); return desk::choose(&n.title, &n.body, &b, secs) }
    let key = n.key.clone(); let (tx, rx) = channel(); show(n, move |a| { tx.send(a.to_string()).ok(); }); let r = rx.recv_timeout(Duration::from_secs(secs)).ok(); if r.is_none() { withdraw(|n| n.key == key) } r
}
pub fn answer(id: u64, seq: u64, what: &str) { let f = board().take(id, seq, what); BELL.notify_all(); if let (Some(f), false) = (f, what == "gone") { let w = what.to_string(); thread::spawn(move || f(&w)); } }
/// What is no longer true leaves by itself.
pub fn withdraw(f: impl Fn(&Notice) -> bool) { board().drop_if(f); BELL.notify_all() }
pub fn any(f: impl Fn(&Notice) -> bool) -> bool { board().items.iter().any(|x| f(&x.n)) }
pub fn list() -> Vec<Notice> { board().items.iter().map(|x| x.n.clone()).collect() }
/// Everything said since midnight, newest first.
pub fn earlier() -> Vec<(u64, String)> { let b = board(); if b.day != today::day(now()) { return vec![] } b.said.iter().rev().cloned().collect() }
/// Waits until the board is another than `seen`. False if nothing happened.
pub fn changed(seen: &mut u64, most: Duration) -> bool { let b = board(); let s = *seen; let (b, _) = BELL.wait_timeout_while(b.0, most, |b| b.as_ref().is_some_and(|b| b.change == s && !b.closing)).unwrap_or_else(|e| e.into_inner()); let c = b.as_ref().map_or(0, |b| b.change); std::mem::replace(seen, c) != c }
/// Moves the keyboard to the open one.
pub fn go() { if any(|_| true) && usable() { wire::open_page(Which::Notices, None, "focus"); } }
pub fn open_earlier() { if usable() && wire::open_page(Which::Notices, None, "earlier") { return } let v = earlier(); desk::plain_tell("Earlier today", &if v.is_empty() { "Nothing yet.".into() } else { v.iter().take(8).map(|(t, s)| format!("{} {s}", today::clock(*t))).collect::<Vec<_>>().join("\n") }) }
pub fn finish() { let said = { let mut b = board(); b.closing = true; b.items.clear(); std::mem::take(&mut b.unsaved).then(|| (b.day, b.said.clone())) }; BELL.notify_all(); if let Some(s) = said { save(&s) } }

#[cfg(test)] mod tests {
    use super::*; use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
    fn n(s: Sort, k: &str) -> Notice { Notice::new(s, k, k, "") }
    fn titles(b: &Board) -> Vec<String> { let l: Vec<Notice> = b.items.iter().map(|x| x.n.clone()).collect(); order(&l).into_iter().map(|i| l[i].title.clone()).collect() }
    #[test] fn emergencies_then_questions_then_news_and_the_newest_first() {
        let mut b = Board::default(); for (s, k) in [(Sort::Privacy, "news 1"), (Sort::Asks, "question 1"), (Sort::Critical, "emergency"), (Sort::Update, "news 2"), (Sort::Safe, "question 2")] { assert!(b.put(n(s, k), None, 100)) }
        assert_eq!(titles(&b), ["emergency", "question 2", "question 1", "news 2", "news 1"]);
    }
    #[test] fn the_same_thing_again_updates_its_notice() {
        let mut b = Board::default(); b.put(n(Sort::Low, "memory"), None, 100); let id = b.items[0].n.id; let mut again = n(Sort::Low, "memory"); again.body = "Now 1 GB".into(); assert!(!b.put(again, None, 160), "and says nothing twice"); assert_eq!((b.items.len(), b.items[0].n.id, b.items[0].n.at, b.items[0].n.body.as_str()), (1, id, 160, "Now 1 GB"));
        assert!(b.put(n(Sort::Fast, "memory"), None, 170), "but it got worse"); assert_eq!((b.items.len(), b.items[0].n.id), (1, id));
    }
    #[test] fn an_agents_request_goes_after_two_minutes_and_a_question_stays() {
        let mut b = Board::default(); let (tx, rx) = channel::<()>(); b.put(n(Sort::Asks, "ask"), Some(Box::new(move |_| { tx.send(()).ok(); })), 1_000); b.put(n(Sort::Critical, "in front"), None, 1_010); b.put(n(Sort::Outside, "changed"), None, 1_000); b.tidy(1_119); assert_eq!(b.items.len(), 3); b.tidy(1_120); assert_eq!(titles(&b), ["in front", "changed"]); assert!(rx.recv().is_err(), "nobody is left waiting for it"); b.tidy(9_000_000); assert_eq!(b.items.len(), 2);
    }
    #[test] fn news_waits_an_hour_at_most_but_a_crash_waits_to_be_read() { let mut b = Board::default(); for s in [Sort::Update, Sort::Crash] { b.put(n(s, &format!("{s:?}")), None, 0) ; } b.tidy(3_600); assert_eq!(b.items.len(), 2); b.tidy(3_601); assert_eq!(titles(&b), ["Crash"]); }
    #[test] fn only_an_answer_it_offered_counts() {
        let mut b = Board::default(); static N: AtomicUsize = AtomicUsize::new(0); b.put(n(Sort::Asks, "a").buttons(&[("yes", "Pause"), ("no", "Don\u{2019}t allow")], "no", "no"), Some(Box::new(|a| { assert_eq!(a, "yes"); N.fetch_add(1, SeqCst); })), 0); let (id, seq) = (b.items[0].n.id, b.items[0].n.seq);
        assert!(b.take(id, seq, "quit").is_none() && b.take(id, seq + 1, "yes").is_none() && b.items.len() == 1, "nor one meant for other words"); b.take(id, seq, "yes").unwrap()("yes"); assert_eq!((b.items.len(), N.load(SeqCst)), (0, 1));
    }
    #[test] fn questions_are_never_dropped_for_room() { let mut b = Board::default(); b.put(n(Sort::Outside, "q"), None, 0); for i in 0..40 { b.put(n(Sort::Other, &format!("n{i}")), None, 0); } assert_eq!(b.items.len(), 12); assert!(titles(&b)[0] == "q" && titles(&b)[1] == "n39"); }
    #[test] fn what_was_said_is_kept_until_midnight() {
        let d = std::env::temp_dir().join(format!("tg-said-{}", std::process::id())); fs::create_dir_all(&d).unwrap(); let f = d.join("said.json"); let mut b = Board::default(); let t = now(); b.note(t, "Music is paused"); b.note(t + 1, "It\u{2019}s safe to resume Music"); crate::keep::whole(&f, &serde_json::to_vec(&(b.day, &b.said)).unwrap());
        assert_eq!(read_said(&f, today::day(t)), b.said, "across a restart"); assert!(read_said(&f, today::day(t) + 1).is_empty()); #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; assert_eq!(fs::metadata(&f).unwrap().permissions().mode() & 0o777, 0o600); }
        b.note(t + 86_400, "A new day"); assert_eq!(b.said.len(), 1); for i in 0..500 { b.note(t + 86_400, &i.to_string()) } assert_eq!(b.said.len(), 300); fs::remove_dir_all(d).ok();
    }
    #[test] fn a_report_about_a_notice_names_no_app() { let mut s = n(Sort::Paused, "paused Music").app("Music", None); s.title = "Music is paused".into(); assert!(!s.sort.plainly().contains("Music")); }
}
