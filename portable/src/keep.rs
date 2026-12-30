//! What TheGuard keeps on disk: settings, the rubric, and the record. Nothing else should write here, so each file has a seal: its length and a
//! sum of what TheGuard itself wrote. A file that doesn't match was changed from outside. This notices; it can't prevent, because an agent runs as the same person.
use crate::{now, rubric::Rubric, state::Settings, state_file, today};
use serde::{Deserialize, Serialize};
use std::{collections::{BTreeMap, HashMap}, fs, io::{Read, Write}, path::{Path, PathBuf}, time::SystemTime};

/// 110 MB in all. The oldest goes first.
pub const RECORD: (&str, u64) = ("record", 60 << 20);
pub const CRASHES: (&str, u64) = ("crashes", 20 << 20);
pub const TURNS: (&str, u64) = ("turns", 15 << 20);
pub const SESSIONS: (&str, u64) = ("sessions", 10 << 20);
pub const LOGS: (&str, u64) = ("logs", 5 << 20);
const PIECE: u64 = 1 << 20;      // a day's file is continued in another when it gets this big, so there is always something old to drop

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
struct Seal { len: u64, sum: u64, #[serde(default, skip_serializing_if = "Option::is_none")] next: Option<(u64, u64)>, #[serde(default, skip_serializing_if = "std::ops::Not::not")] going: bool }      // `next`: about to be written, and `going`: about to be taken away, so a crash in between isn't mistaken for someone else
/// FNV-1a: it can be carried on from where it stopped, so adding a line doesn't mean reading the file again.
fn sum(mut h: u64, b: &[u8]) -> u64 { for x in b { h = (h ^ *x as u64).wrapping_mul(0x100_0000_01b3) } h }
const START: u64 = 0xcbf2_9ce4_8422_2325;

type Stamp = (u64, Option<SystemTime>, i64);
fn stamp(p: &Path) -> Option<Stamp> {
    let m = fs::metadata(p).ok()?;
    #[cfg(unix)] let c = { use std::os::unix::fs::MetadataExt; m.ctime().wrapping_mul(1_000_000_000) + m.ctime_nsec() };      // unlike the time of writing, a program can't set this back
    #[cfg(not(unix))] let c = 0;
    Some((m.len(), m.modified().ok(), c))
}
fn private(p: &Path, append: bool) -> std::io::Result<fs::File> {
    let mut o = fs::OpenOptions::new(); o.create(true); if append { o.append(true); } else { o.write(true).truncate(true); }
    #[cfg(unix)] { use std::os::unix::fs::OpenOptionsExt; o.mode(0o600); } o.open(p)
}

/// Replaces a small file in one go, readable only by this person.
pub fn whole(f: &Path, b: &[u8]) -> bool { let t = f.with_extension(format!("{}.tmp", std::process::id())); private(&t, false).and_then(|mut x| { x.write_all(b)?; x.sync_all() }).and_then(|_| fs::rename(&t, f)).is_ok() }

/// Makes sure that what was renamed or taken away in here stays so if the power goes. The order matters: a seal must never be older than its file.
fn settle(folder: &Path) { #[cfg(target_os = "linux")] { fs::File::open(folder).and_then(|d| d.sync_all()).ok(); } #[cfg(not(target_os = "linux"))] let _ = folder; }

pub struct Keep { folder: PathBuf, seals: BTreeMap<String, Seal>, seen: HashMap<String, Stamp>, begun: bool, deep: u64, peek: bool }
impl Keep {
    /// For reading only, beside a guard that is writing. It judges nothing and changes nothing.
    pub fn peek(folder: PathBuf) -> Keep { Keep { folder, seals: BTreeMap::new(), seen: HashMap::new(), begun: true, deep: 0, peek: true } }
    pub fn open(folder: PathBuf) -> Keep {
        for d in [RECORD, CRASHES, TURNS, SESSIONS, LOGS] { fs::create_dir_all(folder.join(d.0)).ok(); }
        let raw = fs::read(folder.join("seals.json")).ok(); let seals: Option<BTreeMap<String, Seal>> = raw.and_then(|b| serde_json::from_slice(&b).ok());
        // No seals and no files is a first run. No seals beside a rubric means someone took them away.
        let begun = seals.is_some() || !folder.join("rubric.json").exists() && !folder.join("settings.json").exists();
        Keep { folder, seals: seals.unwrap_or_default(), seen: HashMap::new(), begun, deep: 0, peek: false }
    }
    pub fn path(&self, f: &str) -> PathBuf { self.folder.join(f) }
    fn save(&self) -> bool {
        #[cfg(feature = "unattended")] if let Some(n) = std::env::var_os("TG_SLOW_DISK").and_then(|f| fs::read_to_string(f).ok()?.trim().parse().ok()) { std::thread::sleep(std::time::Duration::from_millis(n)) }      // a disk that is busy moving memory out
        self.step(); let (p, t) = (self.path("seals.json"), self.path("seals.tmp"));
        let ok = serde_json::to_vec(&self.seals).ok().and_then(|b| { let mut f = private(&t, false).ok()?; f.write_all(&b).ok()?; f.sync_all().ok() }).and_then(|_| fs::rename(t, p).ok()).is_some(); settle(&self.folder); self.step(); ok
    }
    /// For tests: called wherever a crash would leave the disk half way.
    fn step(&self) { #[cfg(test)] tests::STEP.with(|s| if let Some(f) = &mut *s.borrow_mut() { f(&self.folder) }) }
    pub fn write(&mut self, f: &str, b: &[u8]) -> bool {
        let new = (b.len() as u64, sum(START, b)); self.seals.entry(f.into()).or_insert(Seal { len: u64::MAX, ..Default::default() }).next = Some(new);
        let (p, t) = (self.path(f), self.path(&format!("{f}.tmp")));
        if !self.save() || private(&t, false).and_then(|mut x| { x.write_all(b)?; x.sync_all() }).and_then(|_| fs::rename(&t, &p)).is_err() { return false }
        self.done(f, new)
    }
    fn done(&mut self, f: &str, (len, sum): (u64, u64)) -> bool { self.step(); self.seals.insert(f.into(), Seal { len, sum, ..Default::default() }); if let Some(s) = stamp(&self.path(f)) { self.seen.insert(f.into(), s); } self.begun = true; self.save() }
    /// Adds to the end. A file that was changed from outside is left alone, so the evidence stays and nothing is mixed in.
    pub fn add(&mut self, f: &str, b: &[u8]) -> bool {
        let fresh = !self.path(f).exists() && !self.seals.contains_key(f); if !fresh && !self.fits(f) { return false }
        let s = *self.seals.entry(f.into()).or_insert(Seal { len: 0, sum: START, ..Default::default() }); let new = (s.len + b.len() as u64, sum(s.sum, b));
        self.seals.get_mut(f).unwrap().next = Some(new); if !self.save() { return false }
        if private(&self.path(f), true).and_then(|mut x| { x.write_all(b)?; x.sync_all() }).is_err() { return false } if fresh { if let Some(d) = self.path(f).parent() { settle(d) } } self.done(f, new)
    }
    /// Does it hold exactly what TheGuard wrote? Reads the file only if it looks touched.
    fn fits(&mut self, f: &str) -> bool {
        let p = self.path(f); let (Some(s), Some(now)) = (self.seals.get(f).copied(), stamp(&p)) else { return false };
        if self.seen.get(f) == Some(&now) && now.0 == s.len && (cfg!(unix) || f.contains('/')) { return true }      // Windows lets a program set every time back, so there the small files are read each time
        let Ok(b) = fs::read(&p) else { return false }; let is = (b.len() as u64, sum(START, &b));
        if is == (s.len, s.sum) { self.seen.insert(f.into(), now); if s.next.is_some() || s.going { let s = self.seals.get_mut(f).unwrap(); s.next = None; s.going = false } return true }
        if s.next == Some(is) { return self.done(f, is) }
        // Half a line, because the power went. Only what was sealed is kept.
        if s.next.is_some_and(|n| is.0 < n.0) && s.len < is.0 && sum(START, &b[..s.len as usize]) == s.sum { return fs::OpenOptions::new().write(true).open(&p).and_then(|x| x.set_len(s.len)).is_ok() && self.done(f, (s.len, s.sum)) }
        false
    }
    /// What was changed from outside since TheGuard last wrote it. Small files every time; planted ones once a minute.
    pub fn changed(&mut self) -> Vec<String> {
        let mut v = vec![]; if !self.begun { v.push("seals.json".into()) }
        // Sealed but never written means the power went before the first write, and one that was being taken away is simply gone. That's nobody's doing.
        let all: Vec<String> = self.seals.keys().cloned().collect(); for f in all { let s = self.seals[&f]; let new = s.len == u64::MAX || s.len == 0 || s.going; if !self.fits(&f) { if new && !self.path(&f).exists() { self.seals.remove(&f); } else { v.push(f) } } }
        if now().saturating_sub(self.deep) >= 60 || self.deep == 0 { self.deep = now(); for d in [RECORD, TURNS, SESSIONS] { v.extend(self.files(d.0).into_iter().filter(|f| !self.seals.contains_key(f))) } }
        v
    }
    /// Take these as they are now, because the person said so.
    pub fn accept(&mut self, f: &[String]) {
        for f in f { if let Ok(b) = fs::read(self.path(f)) { let n = (b.len() as u64, sum(START, &b)); if f != "seals.json" { self.done(f, n); } } else { self.seals.remove(f); } } self.begun = true; self.save();
    }
    /// Move these out of the way. They're kept, but not used.
    pub fn aside(&mut self, f: &[String]) { self.going(f); for f in f { fs::rename(self.path(f), self.path(&format!("{}.changed-{}", f.replace('/', "-"), now()))).ok(); self.step(); } self.begun = true; self.gone(f); }
    /// Says beforehand that these will be missing. False if that couldn't be written.
    fn going(&mut self, f: &[String]) -> bool { let mut any = false; for f in f { if let Some(s) = self.seals.get_mut(f) { s.going = true; any = true } } !any || self.save() }
    fn gone(&mut self, f: &[String]) { for d in f.iter().filter_map(|f| self.path(f).parent().map(PathBuf::from)).collect::<std::collections::BTreeSet<_>>() { settle(&d) } for f in f { self.seals.remove(f); self.seen.remove(f); } self.save(); }
    fn files(&self, dir: &str) -> Vec<String> { let mut v: Vec<String> = fs::read_dir(self.path(dir)).into_iter().flatten().flatten().filter(|e| e.path().is_file()).map(|e| format!("{dir}/{}", e.file_name().to_string_lossy())).filter(|f| !f.ends_with(".tmp")).collect(); v.sort(); v }
    /// Adds a line to today's file, and drops the oldest when the folder is full.
    pub fn line(&mut self, (dir, most): (&str, u64), t: u64, text: &str) -> bool {
        let d = date(t); let same: Vec<String> = self.files(dir).into_iter().filter(|f| f.starts_with(&format!("{dir}/{d}"))).collect(); let size = |f: &String| fs::metadata(self.path(f)).map_or(0, |m| m.len());
        let f = match same.last() { Some(f) if size(f) < PIECE => f.clone(), _ => format!("{dir}/{d}-{:03}.jsonl", same.len()) };
        let ok = self.add(&f, text.as_bytes()); self.trim((dir, most)); ok
    }
    pub fn trim(&mut self, (dir, most): (&str, u64)) {
        let mut all: Vec<(SystemTime, String, u64)> = self.files(dir).into_iter().filter_map(|f| { let m = fs::metadata(self.path(&f)).ok()?; Some((m.modified().ok()?, f, m.len())) }).collect();
        if dir == CRASHES.0 { all.sort() } else { all.sort_by(|a, b| a.1.cmp(&b.1)) }      // the record goes by the day in its name
        let mut size: u64 = all.iter().map(|x| x.2).sum(); let last = all.len().saturating_sub(1);
        let old: Vec<String> = all.into_iter().take(last).take_while(|x| { let over = size > most; if over { size -= x.2 } over }).map(|x| x.1).collect(); if old.is_empty() || !self.going(&old) { return }
        let gone: Vec<String> = old.into_iter().filter(|f| { let ok = fs::remove_file(self.path(f)).is_ok(); self.step(); if let (false, Some(s)) = (ok, self.seals.get_mut(f)) { s.going = false } ok }).collect(); if gone.iter().any(|f| self.seals.contains_key(f)) { self.gone(&gone) }
    }
    /// Lines from a day on, from files that are still as TheGuard left them.
    pub fn lines(&mut self, dir: &str, since: u64) -> Vec<String> {
        let from = date(since.saturating_sub(86_400)); let mut out = vec![];
        for f in self.files(dir) { if f[dir.len() + 1..] < from[..] || !self.peek && (!self.seals.contains_key(&f) || !self.fits(&f)) { continue } if let Ok(t) = fs::read_to_string(self.path(&f)) { out.extend(t.lines().map(String::from)) } } out
    }
}
/// 2026-12-27, by this computer's clock.
pub fn date(t: u64) -> String { let z = today::day(t) + 719_468; let era = z.div_euclid(146_097); let doe = z.rem_euclid(146_097); let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365; let doy = doe - (365 * yoe + yoe / 4 - yoe / 100); let mp = (5 * doy + 2) / 153; let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 }); format!("{:04}-{m:02}-{d:02}", yoe + era * 400 + (m <= 2) as i64) }

/// For the maintainer: what went wrong inside, never what the person was doing.
pub fn log(what: &str) {
    let p = state_file().with_file_name(LOGS.0).join("log.txt"); if fs::metadata(&p).is_ok_and(|m| m.len() > LOGS.1 / 2) { fs::rename(&p, p.with_file_name("log.1.txt")).ok(); }
    if let Ok(mut f) = private(&p, true) { writeln!(f, "{} {}", now(), what.replace('\n', " ")).ok(); }
}

pub fn built_in() -> Rubric { serde_json::from_str(include_str!("rubric.json")).expect("the built-in rubric is tested") }
/// Settings as they are on disk, for the short-lived copies of TheGuard that only read them.
pub fn settings() -> Settings { fs::read(state_file().with_file_name("settings.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default() }

/// Keeps short copies of crash reports, because cleaning programs delete the originals. Large ones, such as memory dumps, are left where they are.
pub fn crash(k: &mut Keep, from: &Path, name: &str) {
    let to = k.path(CRASHES.0).join(name); if to.exists() { return }
    let text = if from.is_dir() { from.join("Report.wer") } else { from.to_path_buf() };
    let mut b = vec![]; if fs::File::open(text).and_then(|f| f.take(64 << 10).read_to_end(&mut b)).is_err() { return }
    if b.iter().take(512).filter(|x| **x == 0).count() > 300 || b.starts_with(b"\x7fELF") || b.starts_with(&[0x28, 0xb5, 0x2f, 0xfd]) || b.starts_with(b"PAGE") { b = b"The full report is a memory dump, which TheGuard doesn't copy.".to_vec() }
    if let Some(i) = b.windows(10).position(|w| w == b"\nCoreDump:") { b.truncate(i) }
    if let Ok(mut f) = private(&to, false) { f.write_all(&b).ok(); let when = fs::metadata(from).and_then(|m| m.modified()); if let Ok(t) = when { f.set_modified(t).ok(); } }
    k.trim(CRASHES);
}

#[cfg(test)] mod tests {
    use super::*; use std::cell::RefCell;
    type Step = Box<dyn FnMut(&Path)>; thread_local! { pub static STEP: RefCell<Option<Step>> = const { RefCell::new(None) }; }
    fn copy(a: &Path, b: &Path) { fs::create_dir_all(b).unwrap(); for e in fs::read_dir(a).unwrap().flatten() { if e.path().is_dir() { copy(&e.path(), &b.join(e.file_name())) } else { fs::copy(e.path(), b.join(e.file_name())).unwrap(); } } }
    /// The disk is copied at every moment a crash could come, and each copy is opened as the next start would find it.
    #[test] fn a_crash_at_any_moment_doesnt_ring() {
        let (d, all) = (at("steps"), at("steps-copies")); let mut k = Keep::open(d.clone()); let day = |n: u64| 1_700_000_000 + n * 86_400; let text = "x".repeat(99) + "\n"; let n = std::rc::Rc::new(std::cell::Cell::new(0)); let (m, to) = (n.clone(), all.clone());
        STEP.with(|s| *s.borrow_mut() = Some(Box::new(move |f| { copy(f, &to.join(m.get().to_string())); m.set(m.get() + 1) })));
        k.write("rubric.json", b"one"); k.write("rubric.json", b"another"); k.write("settings.json", b"{}"); for i in 0..6 { for _ in 0..3 { k.line(("record", 900), day(i), &text); } } let r = k.files("record"); assert!(r.len() < 6, "some had to go"); k.line(("turns", 900), day(1), "one\n"); let last = r[0].clone(); k.aside(&[last.clone()]);
        STEP.with(|s| *s.borrow_mut() = None); assert!(n.get() > 60, "{}", n.get());
        for i in 0..n.get() { let mut k = Keep::open(all.join(i.to_string())); assert_eq!(k.changed(), Vec::<String>::new(), "crash {i}"); assert_eq!(k.changed(), Vec::<String>::new(), "and again, {i}"); drop(k); assert_eq!(Keep::open(all.join(i.to_string())).changed(), Vec::<String>::new(), "nor the start after that, {i}"); }
        // What someone else does is still noticed, even to a file that was on its way out.
        let f = k.files("record")[0].clone(); assert!(k.going(std::slice::from_ref(&f))); fs::write(d.join(&f), "mine").unwrap(); assert_eq!(Keep::open(d.clone()).changed(), [f.clone()]); k.aside(&[f]); let g = k.files("record")[0].clone(); fs::remove_file(d.join(&g)).unwrap(); assert_eq!(Keep::open(d).changed(), [g]); fs::remove_dir_all(all).ok();
    }
    fn at(n: &str) -> PathBuf { let d = std::env::temp_dir().join(format!("tg-keep-{n}-{}", std::process::id())); fs::remove_dir_all(&d).ok(); fs::create_dir_all(&d).unwrap(); d }
    #[test] fn its_own_writes_never_ring() {
        let d = at("own"); for f in ["today.json", "paused.json", "no-updates"] { fs::write(d.join(f), "{}").unwrap(); } let mut k = Keep::open(d.clone()); assert!(k.changed().is_empty(), "files from a version that had no seals");
        for i in 0..40 { assert!(k.write("settings.json", format!("{{\"n\":{i}}}").as_bytes())); assert!(k.line(RECORD, now(), &format!("{{\"t\":{i}}}\n"))); assert!(k.changed().is_empty(), "round {i}"); }
        drop(k); let mut k = Keep::open(d.clone()); assert!(k.changed().is_empty(), "nor after a restart"); assert_eq!(k.lines("record", 0).len(), 40);
        let s = fs::read(d.join("settings.json")).unwrap(); fs::write(d.join("settings.json"), s).unwrap(); assert!(k.changed().is_empty(), "the same words written again change nothing");
    }
    #[test] fn outside_changes_ring() {
        let d = at("out"); let mut k = Keep::open(d.clone()); k.write("settings.json", b"{\"a\":1}"); k.write("rubric.json", b"rules"); k.line(RECORD, now(), "one\n"); k.line(TURNS, now(), "two\n"); assert!(k.changed().is_empty());
        let was = fs::metadata(d.join("settings.json")).unwrap().modified().unwrap(); fs::write(d.join("settings.json"), b"{\"a\":2}").unwrap();
        #[cfg(unix)] fs::File::options().write(true).open(d.join("settings.json")).unwrap().set_modified(was).unwrap(); let _ = was;      // even with the old time put back
        assert_eq!(k.changed(), ["settings.json"]); k.accept(&["settings.json".into()]); assert!(k.changed().is_empty());
        let r = k.files("record")[0].clone(); fs::OpenOptions::new().append(true).open(d.join(&r)).unwrap().write_all(b"mine\n").unwrap(); assert_eq!(k.changed(), [r.clone()]); assert!(!k.line(RECORD, now(), "x\n")); assert!(k.lines("record", 0).is_empty());
        k.aside(&[r]); assert!(k.changed().is_empty()); assert!(k.line(RECORD, now(), "x\n"));
        drop(k); fs::write(d.join("rubric.json"), b"mine").unwrap(); let mut k = Keep::open(d.clone()); assert_eq!(k.changed(), ["rubric.json"], "changed while it was closed");
        fs::remove_file(d.join("rubric.json")).unwrap(); assert_eq!(k.changed(), ["rubric.json"]); k.accept(&["rubric.json".into()]);
        fs::write(d.join("turns/2020-01-01-000.jsonl"), "planted\n").unwrap(); k.deep = 0; assert_eq!(k.changed(), ["turns/2020-01-01-000.jsonl"]);
        fs::remove_file(d.join("seals.json")).unwrap(); assert!(Keep::open(d.clone()).changed().contains(&"seals.json".to_string()));
    }
    #[test] fn a_crash_while_writing_doesnt_ring() {
        let d = at("torn"); let mut k = Keep::open(d.clone()); k.line(RECORD, now(), "one\n"); let f = k.files("record")[0].clone();
        let s = k.seals[&f]; k.seals.get_mut(&f).unwrap().next = Some((s.len + 4, sum(s.sum, b"two\n"))); k.save(); fs::OpenOptions::new().append(true).open(d.join(&f)).unwrap().write_all(b"tw").unwrap();
        let mut k = Keep::open(d.clone()); assert!(k.changed().is_empty(), "half a line"); assert_eq!(fs::read(d.join(&f)).unwrap(), b"one\n");
        let s = k.seals[&f]; k.seals.get_mut(&f).unwrap().next = Some((s.len + 4, sum(s.sum, b"two\n"))); k.save(); fs::OpenOptions::new().append(true).open(d.join(&f)).unwrap().write_all(b"two\n").unwrap();
        let mut k = Keep::open(d.clone()); assert!(k.changed().is_empty(), "written, but not sealed yet");
        k.seals.insert("rubric.json".into(), Seal { len: u64::MAX, sum: 0, next: Some((3, 4)), going: false }); k.save(); assert!(Keep::open(d).changed().is_empty(), "sealed, but not written yet");
    }
    #[test] fn the_oldest_goes_first() {
        let d = at("full"); let mut k = Keep::open(d); let day = |n: u64| 1_700_000_000 + n * 86_400; let text = "x".repeat(99) + "\n";
        for n in 0..12 { for _ in 0..10 { assert!(k.line(("record", 5_000), day(n), &text)); } }
        let f = k.files("record"); let size: u64 = f.iter().map(|x| fs::metadata(k.path(x)).unwrap().len()).sum(); assert!(size <= 5_000, "{size}"); assert!(f.last().unwrap().contains(&date(day(11))) && !f.iter().any(|x| x.contains(&date(day(3))))); assert!(k.changed().is_empty(), "making room isn't an outside change");
        assert!(RECORD.1 + CRASHES.1 + TURNS.1 + SESSIONS.1 + LOGS.1 <= 110 << 20);
    }
    #[test] fn dates() { assert_eq!(&date(1_700_000_000)[..8], "2023-11-"); assert_eq!(date(1_709_208_000), "2024-02-29"); assert!(built_in().signals.len() == 8); }
}
