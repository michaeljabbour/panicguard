//! Everything TheGuard plays is a recording it carries inside itself, taken into memory when it starts, so nothing has to be looked for when the computer is
//! struggling. The words are recordings too. The system's speech engine is never used: if a recording can't be played, there is only quiet.
use crate::state::Settings;
use std::{sync::{mpsc::{channel, RecvTimeoutError, Sender}, Mutex}, thread, time::Duration};

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Clip { News, Question, Emergency, Held, Released, AllClear }
/// Said only when it's true of what just happened: one app was paused because memory ran out, nothing could be, or there's enough again.
#[derive(Clone, Copy, Debug, PartialEq)] pub enum Line { Paused, Critical, Clear }
/// In the order Settings shows them. The first is used until someone chooses.
pub const VOICES: [&str; 3] = ["marshall", "kimberly", "chris"];
macro_rules! wav { ($($n:literal),*) => { [$(include_bytes!(concat!("../../sounds/wav/", $n, ".wav")) as &[u8]),*] } }
static CLIPS: [&[u8]; 6] = wav!("news", "question", "emergency", "held", "released", "all-clear");
static LINES: [[&[u8]; 3]; 3] = [wav!("marshall-paused", "marshall-critical", "marshall-clear"), wav!("kimberly-paused", "kimberly-critical", "kimberly-clear"), wav!("chris-paused", "chris-critical", "chris-clear")];
impl Clip { pub fn name(self) -> &'static str { ["news", "question", "emergency", "held", "released", "all-clear"][self as usize] } fn of(n: &str) -> Option<Clip> { use Clip::*; [News, Question, Emergency, Held, Released, AllClear].into_iter().find(|c| c.name() == n) } }
impl Line { pub fn name(self) -> &'static str { ["paused", "critical", "clear"][self as usize] } }
/// Anything that isn't one of the three means the first.
pub fn voice(n: &str) -> usize { VOICES.iter().position(|v| *v == n).unwrap_or(0) }
/// A screen reader reads the notice already, and the recordings are in English.
pub fn speaks(on: bool, reader: bool, english: bool) -> bool { on && !reader && english }

/// Where the samples are, and how many bytes a second.
fn parts(w: &[u8]) -> Option<(usize, usize, u32)> {
    if w.len() < 44 || &w[..4] != b"RIFF" || &w[8..12] != b"WAVE" { return None } let n = |i: usize| w.get(i..i + 4).map(|b| u32::from_le_bytes(b.try_into().unwrap())); let (mut at, mut rate) = (12, 0);
    loop { let len = n(at + 4)? as usize; match w.get(at..at + 4)? { b"fmt " => rate = n(at + 16)?, b"data" => { let end = (at + 8 + len).min(w.len()); return (rate > 0).then_some((at + 8, end, rate)) } _ => {} } at += 8 + len + len % 2 }
}
fn lasts(w: &[u8]) -> Duration { parts(w).map_or(Duration::ZERO, |(a, b, r)| Duration::from_secs_f64((b - a) as f64 / r as f64)) }
/// A copy as loud as the person wants it. Not every player can be told how loud to be, and this works with all of them.
fn at_volume(w: &[u8], volume: f64) -> Vec<u8> {
    let mut v = w.to_vec(); let k = volume.clamp(0.0, 1.0) as f32; if let Some((a, b, _)) = parts(w) { for s in v[a..b].chunks_exact_mut(2) { let x = i16::from_le_bytes([s[0], s[1]]) as f32 * k; s.copy_from_slice(&(x.round() as i16).to_le_bytes()); } } v
}

enum Job { Tune(Box<Settings>), Play(Clip, Option<Line>, bool), Voice(String) }
static TO: Mutex<Option<Sender<Job>>> = Mutex::new(None);
fn send(j: Job) { if let Some(tx) = TO.lock().unwrap_or_else(|e| e.into_inner()).as_ref() { tx.send(j).ok(); } }
/// Only the guard makes a sound, so two things never play at once. One of its threads keeps the recordings and waits for them to end.
pub fn start(s: &Settings) {
    let (tx, rx) = channel(); let mut set = s.clone(); let mut d = Deck::new(&set);
    if thread::Builder::new().name("sound".into()).spawn(move || { let mut next: Option<Job> = rx.recv().ok(); while let Some(j) = next.take() {
        let wait = match j { Job::Tune(s) => { if (s.volume, &s.voice) != (set.volume, &set.voice) { d = Deck::new(&s) } set = *s; None }
            Job::Voice(v) => { if v != set.voice { set.voice = v; d = Deck::new(&set) } Some((d.say(Line::Paused), None)) }
            Job::Play(c, l, force) => { let l = l.filter(|_| speaks(set.speak, reader(), english())); Some((if force || set.sounds { d.play(c) } else { Duration::ZERO }, l)) } };
        next = match wait { None => rx.recv().ok(), Some((t, l)) => match rx.recv_timeout(t) { Ok(j) => Some(j), Err(RecvTimeoutError::Disconnected) => None, Err(_) => { // the words follow the sound, never over it
            let t = l.map_or(Duration::ZERO, |l| d.say(l)); match rx.recv_timeout(t) { Ok(j) => Some(j), Err(RecvTimeoutError::Disconnected) => None, Err(_) => { d.done(); rx.recv().ok() } } } } };
    } d.done() }).is_ok() { TO.lock().unwrap_or_else(|e| e.into_inner()).replace(tx); }
}
pub fn tune(s: &Settings) { send(Job::Tune(Box::new(s.clone()))) }
pub fn play(c: Clip, l: Option<Line>) { send(Job::Play(c, l, false)) }
/// Someone asked to hear it in Settings, so it plays whatever the switches say: one of the sounds, or a voice.
pub fn hear(what: &str) { if let Some(c) = Clip::of(what) { send(Job::Play(c, None, true)) } else if VOICES.contains(&what) { send(Job::Voice(what.into())) } }
pub fn finish() { TO.lock().unwrap_or_else(|e| e.into_inner()).take(); }

/// The sounds and one voice, ready to play. Starting something new stops what was playing.
struct Deck { player: imp::Player, clips: Vec<(imp::Ready, Duration)>, lines: Vec<(imp::Ready, Duration)>, voice: usize }      // the player goes first, while what it plays is still there
impl Deck {
    fn new(s: &Settings) -> Deck { let get = |w: &[u8]| (imp::ready(at_volume(w, s.volume)), lasts(w)); let v = voice(&s.voice); let on = imp::able(); Deck { clips: if on { CLIPS.iter().map(|w| get(w)).collect() } else { vec![] }, lines: if on { LINES[v].iter().map(|w| get(w)).collect() } else { vec![] }, voice: v, player: imp::Player::default() } }
    fn go(&mut self, what: &str, line: Option<usize>, i: usize) -> Duration { heard(what); let Some((r, t)) = (if line.is_some() { &self.lines } else { &self.clips }).get(i).filter(|_| !silent()) else { return Duration::ZERO }; if self.player.play(r) { *t } else { Duration::ZERO } }
    fn play(&mut self, c: Clip) -> Duration { self.go(c.name(), None, c as usize) }
    fn say(&mut self, l: Line) -> Duration { self.go(&format!("{}-{}", VOICES[self.voice], l.name()), Some(self.voice), l as usize) }
    fn done(&mut self) { self.player.stop() }
}
/// Tests and drills never make a noise. They're told what would have played instead.
fn silent() -> bool { cfg!(any(test, feature = "unattended")) || crate::desk::quiet() }
fn heard(_what: &str) { #[cfg(feature = "unattended")] if let Some(f) = std::env::var_os("TG_HEARD") { use std::io::Write; if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(f) { let _ = writeln!(f, "{_what}"); } } }
/// Is there anything here to play a sound with?
pub fn able() -> bool { imp::able() }

/// Is something reading the screen aloud? It would talk over the voice.
fn reader() -> bool {
    #[cfg(feature = "unattended")] if let Some(v) = std::env::var_os("TG_READER") { return v == "1" }
    #[cfg(windows)] { use windows_sys::Win32::UI::WindowsAndMessaging::{SystemParametersInfoW, SPI_GETSCREENREADER}; let mut on = 0i32; if unsafe { SystemParametersInfoW(SPI_GETSCREENREADER, 0, (&mut on as *mut i32).cast(), 0) } != 0 && on != 0 { return true } }
    let mut s = sysinfo::System::new(); s.refresh_processes_specifics(sysinfo::ProcessesToUpdate::All, true, sysinfo::ProcessRefreshKind::nothing());
    s.processes().values().any(|p| { let n = p.name().to_string_lossy().to_lowercase(); ["orca", "nvda", "narrator", "jfw"].contains(&n.strip_suffix(".exe").unwrap_or(&n)) })
}
fn english() -> bool {
    #[cfg(feature = "unattended")] if let Some(v) = std::env::var_os("TG_ENGLISH") { return v == "1" }
    #[cfg(windows)] { unsafe { windows_sys::Win32::Globalization::GetUserDefaultUILanguage() & 0x3ff == 9 } }
    #[cfg(not(windows))] { let v = |k: &str| std::env::var(k).ok().filter(|s| !s.is_empty()); in_english(v("LANGUAGE").as_deref(), v("LC_ALL").or(v("LC_MESSAGES")).or(v("LANG")).as_deref()) }
}
/// As gettext decides: the list first, unless the language is plain C, whose messages are English.
#[cfg_attr(windows, allow(dead_code))] fn in_english(list: Option<&str>, lang: Option<&str>) -> bool { let l = lang.unwrap_or("C"); if ["C", "POSIX"].contains(&l.split('.').next().unwrap_or("")) { return true } list.and_then(|s| s.split(':').find(|x| !x.is_empty())).unwrap_or(l).to_lowercase().starts_with("en") }

#[cfg(windows)] mod imp {
    use windows_sys::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_MEMORY, SND_NODEFAULT};
    pub type Ready = Vec<u8>; pub fn ready(v: Vec<u8>) -> Ready { v } pub fn able() -> bool { true }
    /// Windows reads from this memory while it plays, so it is told to stop before the memory goes.
    #[derive(Default)] pub struct Player; impl Drop for Player { fn drop(&mut self) { self.stop() } }
    impl Player { pub fn play(&mut self, r: &Ready) -> bool { unsafe { PlaySoundW(r.as_ptr().cast(), std::ptr::null_mut(), SND_MEMORY | SND_ASYNC | SND_NODEFAULT) != 0 } } pub fn stop(&mut self) { unsafe { PlaySoundW(std::ptr::null(), std::ptr::null_mut(), 0); } } }
}
/// Whatever the desktop already has to play a file with. The file is in memory, and goes with the guard.
#[cfg(target_os = "linux")] mod imp {
    use std::{fs::File, io::Write, os::fd::{AsRawFd, FromRawFd}, process::{Child, Command, Stdio}, sync::OnceLock, thread::sleep, time::Duration};
    pub type Ready = Option<File>;
    pub fn ready(v: Vec<u8>) -> Ready { let fd = unsafe { libc::memfd_create(c"theguard-sound".as_ptr(), libc::MFD_CLOEXEC) }; if fd < 0 { return None } let mut f = unsafe { File::from_raw_fd(fd) }; f.write_all(&v).ok().map(|_| f) }
    fn players() -> &'static [std::path::PathBuf] { static P: OnceLock<Vec<std::path::PathBuf>> = OnceLock::new(); P.get_or_init(|| ["pw-play", "paplay", "aplay"].iter().filter_map(|n| std::env::split_paths(&std::env::var_os("PATH")?).map(|d| d.join(n)).find(|p| p.is_file())).collect()) }
    pub fn able() -> bool { !players().is_empty() }
    #[derive(Default)] pub struct Player { first: usize, on: Option<Child> } impl Drop for Player { fn drop(&mut self) { self.stop() } }
    impl Player {
        /// One that can't reach a sound server says so at once. Then the next is tried, and remembered.
        pub fn play(&mut self, r: &Ready) -> bool {
            self.stop(); let Some(f) = r else { return false }; let at = format!("/proc/{}/fd/{}", std::process::id(), f.as_raw_fd());
            for (i, p) in players().iter().enumerate().skip(self.first) {
                let Ok(mut c) = Command::new(p).arg(&at).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() else { continue }; let mut bad = false;
                for _ in 0..8 { sleep(Duration::from_millis(15)); match c.try_wait() { Ok(None) => {} Ok(Some(s)) => { bad = !s.success(); break } Err(_) => break } } if !bad { self.first = i; self.on = Some(c); return true }
            } self.first = 0; false
        }
        pub fn stop(&mut self) { if let Some(mut c) = self.on.take() { c.kill().ok(); c.wait().ok(); } }
    }
}
#[cfg(not(any(windows, target_os = "linux")))] mod imp { // the Mac has its own app, and this one stays quiet there
    pub type Ready = (); pub fn ready(_: Vec<u8>) {} pub fn able() -> bool { false } #[derive(Default)] pub struct Player; impl Player { pub fn play(&mut self, _: &Ready) -> bool { false } pub fn stop(&mut self) {} }
}

#[cfg(test)] mod tests {
    use super::*;
    fn samples(w: &[u8]) -> Vec<f64> { let (a, b, _) = parts(w).unwrap(); w[a..b].chunks_exact(2).map(|s| i16::from_le_bytes([s[0], s[1]]) as f64 / 32768.0).collect() }
    fn rms(v: &[f64]) -> f64 { (v.iter().map(|x| x * x).sum::<f64>() / v.len().max(1) as f64).sqrt() }
    /// How loud its loudest fifth of a second is.
    fn peak(w: &[u8]) -> f64 { let v = samples(w); let n = parts(w).unwrap().2 as usize / 2 / 5; v.chunks(n).map(rms).fold(0.0, f64::max) }
    #[test] fn every_recording_is_there_and_plays_in_time() {
        for w in CLIPS.iter().chain(LINES.iter().flatten()) { let t = lasts(w).as_secs_f64(); assert!((0.4..5.0).contains(&t), "{t}"); assert!(peak(w) > 0.005) } let all: std::collections::HashSet<&[u8]> = CLIPS.iter().chain(LINES.iter().flatten()).copied().collect(); assert_eq!(all.len(), 15, "six sounds and nine lines, each its own");
        assert!(lasts(CLIPS[Clip::Held as usize]) < lasts(CLIPS[Clip::Released as usize]) / 2, "held stops short");
    }
    #[test] fn an_emergency_is_the_loudest_and_comes_twice() {
        let e = CLIPS[Clip::Emergency as usize]; for c in [Clip::News, Clip::Question, Clip::Held, Clip::Released, Clip::AllClear] { assert!(peak(e) > peak(CLIPS[c as usize]), "{}", c.name()) }
        let v = samples(e); let r = parts(e).unwrap().2 as usize / 2; let first = rms(&v[..r / 5]); let second = rms(&v[(0.95 * r as f64) as usize..][..r / 5]); let between = rms(&v[(0.75 * r as f64) as usize..][..r / 8]); assert!(second > between * 1.5 && (0.5..2.0).contains(&(first / second)), "{first} {between} {second}");
    }
    #[test] fn louder_and_quieter_changes_only_the_samples() { let w = CLIPS[0]; let h = at_volume(w, 0.5); let (a, b, _) = parts(w).unwrap(); assert_eq!((h.len(), &h[..a], &h[b..]), (w.len(), &w[..a], &w[b..])); let (x, y) = (rms(&samples(w)), rms(&samples(&h))); assert!((y / x - 0.5).abs() < 0.01); assert_eq!(at_volume(w, 1.0), w); assert!(samples(&at_volume(w, 0.0)).iter().all(|x| *x == 0.0)); }
    #[test] fn damaged_recordings_are_only_quiet() { for w in [&b""[..], b"RIFF", &CLIPS[0][..60], &[0u8; 100]] { at_volume(w, 0.5); assert!(lasts(w) < Duration::from_secs(1)) } let mut bad = CLIPS[0].to_vec(); bad[40..44].fill(0xff); lasts(&bad); }
    #[test] fn the_voice_knows_when_to_be_quiet() { assert!(speaks(true, false, true)); for (on, r, e) in [(false, false, true), (true, true, true), (true, false, false)] { assert!(!speaks(on, r, e)) } }
    #[test] fn english_or_not() { for (list, lang, want) in [(None, None, true), (None, Some("C.UTF-8"), true), (None, Some("en_GB.UTF-8"), true), (None, Some("de_DE.UTF-8"), false), (Some("da:en"), Some("en_US.UTF-8"), false), (Some("en_US:en"), Some("da_DK.UTF-8"), true), (Some("da"), Some("C"), true)] { assert_eq!(in_english(list, lang), want, "{list:?} {lang:?}") } }
    #[test] fn marshall_unless_someone_chose() { assert_eq!((voice(""), voice("chris"), voice("Kimberly"), voice("robot")), (0, 2, 0, 0)); let s: Settings = serde_json::from_str("{}").unwrap(); assert_eq!(s.voice, "marshall"); }
}
