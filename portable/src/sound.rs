//! Everything TheGuard plays is a recording it carries inside itself, taken into memory when it starts, so nothing has to be looked for when the computer is
//! struggling. The words are recordings too. The system's speech engine is never used: if a recording can't be played, there is only quiet.
use crate::{state::Settings, voice::{Cause, Speaker}};
use std::{collections::HashMap, sync::{atomic::{AtomicBool, Ordering::SeqCst}, mpsc::{channel, Receiver, RecvTimeoutError, Sender}, Mutex}, thread, time::{Duration, Instant}};

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Clip { News, Question, Emergency, Held, Released, AllClear }
/// In the order Settings shows them. The first is used until someone chooses.
pub const VOICES: [&str; 3] = ["marshall", "kimberly", "chris"];
/// The one voice that has whole lines instead of parts.
const WHOLE: usize = 2;
macro_rules! wav { ($($n:literal),*) => { [$(include_bytes!(concat!("../../sounds/wav/", $n, ".wav")) as &[u8]),*] } }
/// Every phrasing of every part, in one voice. They're kept at a quarter of the size and unpacked before they play.
macro_rules! parts { ($v:literal: $($n:literal)*) => { &[$((concat!($n, "-1"), include_bytes!(concat!("../../sounds/voice/", $v, "-", $n, "-1.wav")) as &[u8]), (concat!($n, "-2"), include_bytes!(concat!("../../sounds/voice/", $v, "-", $n, "-2.wav"))), (concat!($n, "-3"), include_bytes!(concat!("../../sounds/voice/", $v, "-", $n, "-3.wav"))), (concat!($n, "-4"), include_bytes!(concat!("../../sounds/voice/", $v, "-", $n, "-4.wav"))), (concat!($n, "-5"), include_bytes!(concat!("../../sounds/voice/", $v, "-", $n, "-5.wav")))),*] } }
static CLIPS: [&[u8]; 6] = wav!("news", "question", "emergency", "held", "released", "all-clear");
static LINES: [&[(&str, &[u8])]; 3] = [
    parts!("marshall": "memory-full" "memory-ran-low" "too-hot" "may-be-paused" "app-paused" "apps-paused" "agents-paused" "not-enough" "save-work" "quit-app" "cool-down" "check-screen" "memory-normal" "safe-to-resume" "carry-on"),
    parts!("kimberly": "memory-full" "memory-ran-low" "too-hot" "may-be-paused" "app-paused" "apps-paused" "agents-paused" "not-enough" "save-work" "quit-app" "cool-down" "check-screen" "memory-normal" "safe-to-resume" "carry-on"),
    &[("paused", include_bytes!("../../sounds/wav/chris-paused.wav")), ("critical", include_bytes!("../../sounds/wav/chris-critical.wav")), ("clear", include_bytes!("../../sounds/wav/chris-clear.wav"))]];
/// What someone hears when they choose a voice.
const SAMPLE: [&str; 3] = ["memory-ran-low-1", "app-paused-1", "check-screen-1"];
impl Clip { pub fn name(self) -> &'static str { ["news", "question", "emergency", "held", "released", "all-clear"][self as usize] } fn of(n: &str) -> Option<Clip> { use Clip::*; [News, Question, Emergency, Held, Released, AllClear].into_iter().find(|c| c.name() == n) } }
/// Anything that isn't one of the three means the first.
pub fn voice(n: &str) -> usize { VOICES.iter().position(|v| *v == n).unwrap_or(0) }
/// A screen reader reads the notice already, and the recordings are in English.
pub fn speaks(on: bool, reader: bool, english: bool) -> bool { on && !reader && english }

/// Someone is using the camera or microphone, so they may be talking to other people.
static CALL: AtomicBool = AtomicBool::new(false);
pub fn in_a_call(on: bool) { CALL.store(on, SeqCst) }

/// Where the samples are, and how many bytes a second.
fn parts(w: &[u8]) -> Option<(usize, usize, u32)> {
    if w.len() < 44 || &w[..4] != b"RIFF" || &w[8..12] != b"WAVE" { return None } let n = |i: usize| w.get(i..i + 4).map(|b| u32::from_le_bytes(b.try_into().unwrap())); let (mut at, mut rate) = (12, 0);
    loop { let len = n(at + 4)? as usize; match w.get(at..at + 4)? { b"fmt " => rate = n(at + 16)?, b"data" => { let end = (at + 8 + len).min(w.len()); return (rate > 0).then_some((at + 8, end, rate)) } _ => {} } at += 8 + len + len % 2 }
}
fn lasts(w: &[u8]) -> Duration { parts(w).map_or(Duration::ZERO, |(a, b, r)| Duration::from_secs_f64((b - a) as f64 / r as f64)) }
/// The packed recordings are IMA ADPCM, four bits a sample. This makes them plain again. Anything else comes back as it is.
fn unpacked(w: &[u8]) -> Vec<u8> {
    const STEP: [i32; 89] = [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767];
    let u16_at = |i: usize| w.get(i..i + 2).map(|b| u16::from_le_bytes([b[0], b[1]])); let u32_at = |i: usize| w.get(i..i + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as usize);
    let (mut at, mut block, mut rate, mut most, mut data) = (12, 0, 0, usize::MAX, None);
    while let (Some(id), Some(len)) = (w.get(at..at + 4), u32_at(at + 4)) { match id { b"fmt " if u16_at(at + 8) == Some(0x11) && u16_at(at + 10) == Some(1) => { rate = u32_at(at + 12).unwrap_or(0); block = u16_at(at + 20).unwrap_or(0) as usize } b"fact" => most = u32_at(at + 8).unwrap_or(most), b"data" => { data = w.get(at + 8..(at + 8 + len).min(w.len())); break } _ => {} } at += 8 + len + len % 2 }
    let Some(d) = data.filter(|_| block > 4 && rate > 0) else { return w.to_vec() }; let mut out: Vec<i16> = vec![];
    for b in d.chunks(block).filter(|b| b.len() >= 4) {
        let (mut x, mut i) = (i16::from_le_bytes([b[0], b[1]]) as i32, (b[2] as i32).min(88)); out.push(x as i16);
        for n in b[4..].iter().flat_map(|b| [b & 15, b >> 4]) { let s = STEP[i as usize]; let mut d = s >> 3; if n & 1 != 0 { d += s >> 2 } if n & 2 != 0 { d += s >> 1 } if n & 4 != 0 { d += s } x = (if n & 8 != 0 { x - d } else { x + d }).clamp(-32768, 32767); i = (i + [-1, -1, -1, -1, 2, 4, 6, 8][(n & 7) as usize]).clamp(0, 88); out.push(x as i16) }
    }
    out.truncate(most); let n = out.len() as u32 * 2; let rate = rate as u32; let mut v = Vec::with_capacity(44 + n as usize);
    v.extend(b"RIFF"); v.extend((36 + n).to_le_bytes()); v.extend(b"WAVEfmt "); v.extend(16u32.to_le_bytes()); for x in [1u16, 1] { v.extend(x.to_le_bytes()) } v.extend(rate.to_le_bytes()); v.extend((rate * 2).to_le_bytes()); for x in [2u16, 16] { v.extend(x.to_le_bytes()) } v.extend(b"data"); v.extend(n.to_le_bytes()); v.extend(out.iter().flat_map(|x| x.to_le_bytes())); v
}
/// A copy as loud as the person wants it. Not every player can be told how loud to be, and this works with all of them.
fn at_volume(w: &[u8], volume: f64) -> Vec<u8> {
    let mut v = w.to_vec(); let k = volume.clamp(0.0, 1.0) as f32; if let Some((a, b, _)) = parts(w) { for s in v[a..b].chunks_exact_mut(2) { let x = i16::from_le_bytes([s[0], s[1]]) as f32 * k; s.copy_from_slice(&(x.round() as i16).to_le_bytes()); } } v
}

enum Job { Tune(Box<Settings>), Play(Clip, Option<Cause>, bool), /** The person did it, so they need telling no more. */ Answered(Clip), Voice(String) }
static TO: Mutex<Option<Sender<Job>>> = Mutex::new(None);
fn send(j: Job) { if let Some(tx) = TO.lock().unwrap_or_else(|e| e.into_inner()).as_ref() { tx.send(j).ok(); } }
/// Only the guard makes a sound, so two things never play at once. One of its threads keeps the recordings and waits for them to end.
pub fn start(s: &Settings) {
    let (tx, rx) = channel(); let set = s.clone();
    if thread::Builder::new().name("sound".into()).spawn(move || { let seed = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(1, |d| d.as_nanos() as u64); let mut b = Booth { deck: Deck::new(&set), set, rx, speaker: Speaker::new(seed), begun: Instant::now(), after: None, wanted: None }; while let Ok(j) = b.rx.recv() { if b.take(j).is_none() { break } } b.deck.done() }).is_ok() { TO.lock().unwrap_or_else(|e| e.into_inner()).replace(tx); }
}
pub fn tune(s: &Settings) { send(Job::Tune(Box::new(s.clone()))) }
/// A sound, and why the voice might add to it. Whether it does is up to `Speaker`.
pub fn play(c: Clip, why: Option<Cause>) { send(Job::Play(c, why, false)) }
/// The sound of what the person just did. The voice ends its sentence and says no more about it.
pub fn answered(c: Clip) { send(Job::Answered(c)) }
/// Someone asked to hear it in Settings, so it plays whatever the switches say: one of the sounds, or a voice.
pub fn hear(what: &str) { if let Some(c) = Clip::of(what) { send(Job::Play(c, None, true)) } else if VOICES.contains(&what) { send(Job::Voice(what.into())) } }
pub fn finish() { TO.lock().unwrap_or_else(|e| e.into_inner()).take(); }

/// A breath between two sentences.
const BREATH: Duration = Duration::from_millis(220);
/// Trouble often comes in twos. Without a sound to wait for, this long passes before the first word.
const GATHER: Duration = Duration::from_millis(800);
/// The one place anything is heard from. While it speaks, what else happens waits, or is let go.
struct Booth { deck: Deck, set: Settings, rx: Receiver<Job>, speaker: Speaker, begun: Instant, after: Option<(Clip, bool)>, /** A voice someone chose, and hasn't heard yet. */ wanted: Option<String> }
/// What ends a wait early.
enum Cut { /** At the end of this sentence. */ Soon, /** Now. */ Now, /** TheGuard is closing. */ Closing }
impl Booth {
    fn now(&self) -> u64 { self.begun.elapsed().as_secs() }
    fn may_speak(&self) -> bool { speaks(self.set.speak, reader(), english()) && !CALL.load(SeqCst) }
    fn tuned(&mut self, s: Settings) { if (s.volume, &s.voice, s.speak) != (self.set.volume, &self.set.voice, self.set.speak) { self.deck = Deck::new(&s) } self.set = s; if !self.set.speak { self.speaker.hush() } }
    /// None when it's time to close.
    fn take(&mut self, j: Job) -> Option<()> {
        match j {
            Job::Tune(s) => { self.tuned(*s); return Some(()) }
            Job::Voice(v) => self.wants(v),
            Job::Answered(c) => { self.speaker.hush(); if self.set.sounds { self.after = Some((c, true)) } }
            Job::Play(c, why, force) => { if let Some(w) = why { if self.may_speak() { let t = self.now(); self.speaker.ask(w, t) } } if force || self.set.sounds { self.after = Some((c, true)) } if self.after.is_none() { if let Err(Cut::Closing) = self.wait(GATHER, None) { return None } } }
        }
        self.talk()?; self.deck.done(); Some(())
    }
    /// Whatever is playing gives way to the voice someone just chose.
    fn wants(&mut self, v: String) { self.speaker.hush(); self.after = None; self.wanted = Some(v) }
    fn sample(&mut self, v: String) -> Option<()> {
        if v != self.set.voice { self.set.voice = v; self.deck = Deck::new(&self.set) } let whole = self.deck.voice == WHOLE;
        for n in if whole { &["paused"][..] } else { &SAMPLE[..] } { let t = self.deck.say(n); match self.wait(t + BREATH, None) { Err(Cut::Closing) => return None, Err(_) => break, Ok(()) => {} } } Some(())
    }
    /// The sound first, then the words, and again while there's something left.
    fn talk(&mut self) -> Option<()> {
        loop {
            // Something newer replaces a sound, as long as it matters as much. Anything the voice adds is gathered meanwhile.
            while let Some((c, _)) = self.after.take() { let t = self.deck.play(c); if let Err(Cut::Closing) = self.wait(t, Some(c)) { return None } }
            if let Some(v) = self.wanted.take() { self.sample(v)?; continue }
            if !self.may_speak() { self.speaker.hush() } let t = self.now(); let whole = self.deck.voice == WHOLE;
            let Some((why, words)) = self.speaker.next(t, whole) else { if self.after.is_some() { continue } return Some(()) }; if words.iter().any(|n| !self.deck.has(n)) { continue }      // half a sentence helps nobody
            self.sentences(why, &words)?;
        }
    }
    /// One at a time. If a call begins, the rest isn't said.
    fn sentences(&mut self, why: Cause, words: &[String]) -> Option<()> {
        for n in words { if CALL.load(SeqCst) { break } let t = self.deck.say(n); match self.speaking(t, why) { Err(Cut::Closing) => return None, Err(_) => break, Ok(()) => {} } } Some(())
    }
    /// Waits while a sound plays. `now` is that sound, and only one that matters as much may end it.
    fn wait(&mut self, t: Duration, now: Option<Clip>) -> Result<(), Cut> {
        let end = Instant::now() + t; loop { match self.rx.recv_timeout(end.saturating_duration_since(Instant::now())) {
            Err(RecvTimeoutError::Timeout) => return Ok(()), Err(_) => return Err(Cut::Closing),
            Ok(Job::Tune(s)) => self.tuned(*s), Ok(Job::Voice(v)) => { self.wants(v); return Err(Cut::Now) }
            Ok(Job::Answered(c)) => { self.speaker.hush(); if self.set.sounds { self.after = Some((c, true)); return Err(Cut::Now) } }
            Ok(Job::Play(c, why, force)) => { if let Some(w) = why { if self.may_speak() { let t = self.now(); self.speaker.ask(w, t) } }
                let alarm = |c| matches!(c, Clip::Emergency | Clip::AllClear); if force || self.set.sounds && !(now == Some(Clip::Emergency) && !alarm(c)) && now.is_none_or(|n| n != c || !alarm(c)) { self.after = Some((c, force)); return Err(Cut::Now) } } } }
    }
    /// Waits while a sentence is said. It's always finished, unless the person turned the voice off or chose another.
    fn speaking(&mut self, t: Duration, why: Cause) -> Result<(), Cut> {
        let (end, mut soon) = (Instant::now() + t, false); loop { match self.rx.recv_timeout(end.saturating_duration_since(Instant::now())) {
            Err(RecvTimeoutError::Timeout) if soon => return Err(Cut::Soon), Err(RecvTimeoutError::Timeout) => { if t.is_zero() { return Ok(()) } thread::sleep(BREATH); return Ok(()) } Err(_) => return Err(Cut::Closing),
            Ok(Job::Tune(s)) => { let same = s.speak && s.voice == self.set.voice; let louder = s.volume != self.set.volume; if same && !louder { self.set = *s } else { self.tuned(*s); self.deck.done(); return Err(Cut::Now) } }
            Ok(Job::Voice(v)) => { self.wants(v); return Err(Cut::Now) }
            Ok(Job::Answered(c)) => { self.speaker.hush(); soon = true; if self.set.sounds { self.after = Some((c, true)) } }
            Ok(Job::Play(c, w, force)) => { let on = force || self.set.sounds; if let Some(w) = w { if self.may_speak() { let t = self.now(); self.speaker.ask(w, t) } if w.interrupts(why) { soon = true; if on { self.after = Some((c, true)) } } } else if on && c != Clip::News { self.after.get_or_insert((c, false)); } } } }
    }
}

/// The sounds and one voice, ready to play. Starting something new stops what was playing.
struct Deck { player: imp::Player, clips: Vec<(imp::Ready, Duration)>, lines: HashMap<&'static str, (imp::Ready, Duration)>, voice: usize, volume: f64 }      // the player goes first, while what it plays is still there
impl Deck {
    /// The words are unpacked now only if they're wanted. Otherwise that waits until someone asks to hear them.
    fn new(s: &Settings) -> Deck { let on = imp::able(); let mut d = Deck { clips: if on { CLIPS.iter().map(|w| get(w, s.volume)).collect() } else { vec![] }, lines: HashMap::new(), voice: voice(&s.voice), volume: s.volume, player: imp::Player::default() }; if s.speak && on { for (n, w) in LINES[d.voice] { d.lines.insert(n, get(&unpacked(w), s.volume)); } } d }
    fn has(&self, n: &str) -> bool { LINES[self.voice].iter().any(|l| l.0 == n) }
    fn play(&mut self, c: Clip) -> Duration { heard(c.name()); match self.clips.get(c as usize) { Some((r, t)) if !silent() && self.player.play(r) => *t, _ => Duration::ZERO } }
    fn say(&mut self, n: &str) -> Duration {
        heard(&format!("{}-{n}", VOICES[self.voice])); if silent() { return Duration::ZERO } let Some((n, w)) = LINES[self.voice].iter().find(|l| l.0 == n) else { return Duration::ZERO };
        let v = self.volume; let (r, t) = self.lines.entry(n).or_insert_with(|| get(&unpacked(w), v)); if self.player.play(r) { *t } else { Duration::ZERO }
    }
    fn done(&mut self) { self.player.stop() }
}
fn get(w: &[u8], volume: f64) -> (imp::Ready, Duration) { (imp::ready(at_volume(w, volume)), lasts(w)) }
/// Tests and drills never make a noise. They're told what would have played instead.
fn silent() -> bool { cfg!(any(test, feature = "unattended")) || crate::desk::quiet() }
fn heard(_what: &str) { #[cfg(test)] tests::HEARD.with_borrow_mut(|h| h.push(_what.into())); #[cfg(feature = "unattended")] if let Some(f) = std::env::var_os("TG_HEARD") { use std::io::Write; if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(f) { let _ = writeln!(f, "{_what}"); } } }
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
        let lines: Vec<Vec<u8>> = LINES.iter().flat_map(|v| v.iter().map(|l| unpacked(l.1))).collect(); for w in CLIPS.iter().copied().chain(lines.iter().map(|w| &w[..])) { let t = lasts(w).as_secs_f64(); assert!((0.4..5.0).contains(&t), "{t}"); assert!(peak(w) > 0.005) }
        let all: std::collections::HashSet<&[u8]> = CLIPS.iter().copied().chain(lines.iter().map(|w| &w[..])).collect(); assert_eq!(all.len(), 6 + 75 + 75 + 3, "six sounds, two voices of fifteen parts in five phrasings, and three whole lines, each its own");
        assert!(lasts(CLIPS[Clip::Held as usize]) < lasts(CLIPS[Clip::Released as usize]) / 2, "held stops short");
    }
    #[test] fn whatever_the_voice_decides_to_say_is_recorded() {
        for v in &LINES[..WHOLE] { assert_eq!(v.len(), 75); for p in crate::voice::PARTS { for n in 1..=crate::voice::PHRASINGS { let name = format!("{}-{n}", p.name()); assert!(v.iter().any(|l| l.0 == name), "{name}") } } for n in SAMPLE { assert!(v.iter().any(|l| l.0 == n)) } }
        for n in ["paused", "critical", "clear"] { assert!(LINES[WHOLE].iter().any(|l| l.0 == n)) }
    }
    #[test] fn a_packed_recording_comes_back_whole() {
        let w = LINES[0][0].1; let u = unpacked(w); let (a, b, bytes) = parts(&u).unwrap(); assert_eq!((u.len(), bytes), (b, 48_000)); assert!((b - a) > w.len() * 3, "it was a quarter of the size"); assert_eq!(unpacked(CLIPS[0]), CLIPS[0], "a plain one is left alone");
        for n in [0, 12, 40, 61, 70, w.len() / 2] { unpacked(&w[..n]); }
    }
    #[test] fn an_emergency_is_the_loudest_and_comes_twice() {
        let e = CLIPS[Clip::Emergency as usize]; for c in [Clip::News, Clip::Question, Clip::Held, Clip::Released, Clip::AllClear] { assert!(peak(e) > peak(CLIPS[c as usize]), "{}", c.name()) }
        let v = samples(e); let r = parts(e).unwrap().2 as usize / 2; let first = rms(&v[..r / 5]); let second = rms(&v[(0.95 * r as f64) as usize..][..r / 5]); let between = rms(&v[(0.75 * r as f64) as usize..][..r / 8]); assert!(second > between * 1.5 && (0.5..2.0).contains(&(first / second)), "{first} {between} {second}");
    }
    #[test] fn louder_and_quieter_changes_only_the_samples() { let w = CLIPS[0]; let h = at_volume(w, 0.5); let (a, b, _) = parts(w).unwrap(); assert_eq!((h.len(), &h[..a], &h[b..]), (w.len(), &w[..a], &w[b..])); let (x, y) = (rms(&samples(w)), rms(&samples(&h))); assert!((y / x - 0.5).abs() < 0.01); assert_eq!(at_volume(w, 1.0), w); assert!(samples(&at_volume(w, 0.0)).iter().all(|x| *x == 0.0)); }
    #[test] fn damaged_recordings_are_only_quiet() { for w in [&b""[..], b"RIFF", &CLIPS[0][..60], &[0u8; 100]] { at_volume(w, 0.5); assert!(lasts(w) < Duration::from_secs(1)) } let mut bad = CLIPS[0].to_vec(); bad[40..44].fill(0xff); lasts(&bad); }
    #[test] fn the_voice_knows_when_to_be_quiet() { assert!(speaks(true, false, true)); for (on, r, e) in [(false, false, true), (true, true, true), (true, false, false)] { assert!(!speaks(on, r, e)) } }
    thread_local! { pub static HEARD: std::cell::RefCell<Vec<String>> = const { std::cell::RefCell::new(vec![]) } }
    /// What is heard when the first of these happens, and the rest while it plays.
    fn after(v: Vec<Job>) -> Vec<String> {
        let (tx, rx) = channel(); let set: Settings = serde_json::from_str(r#"{"sounds": true, "speak": false}"#).unwrap(); let mut b = Booth { deck: Deck::new(&set), set, rx, speaker: Speaker::new(1), begun: Instant::now(), after: None, wanted: None }; HEARD.take();
        let mut v = v.into_iter(); let first = v.next().unwrap(); for j in v { tx.send(j).unwrap() } b.take(first).unwrap(); HEARD.take()
    }
    #[test] fn a_voice_chosen_while_something_plays_is_still_heard() {
        let kim: Vec<String> = SAMPLE.iter().map(|n| format!("kimberly-{n}")).collect(); assert_eq!(after(vec![Job::Voice("kimberly".into())]), kim);
        let v = after(vec![Job::Play(Clip::Emergency, None, true), Job::Voice("kimberly".into())]); assert_eq!((v[0].as_str(), &v[1..]), ("emergency", &kim[..]));
        let v = after(vec![Job::Voice("chris".into()), Job::Voice("kimberly".into())]); assert_eq!((v[0].as_str(), &v[1..]), ("chris-paused", &kim[..]), "and nothing is left over from the one before");
    }
    #[test] fn a_call_that_begins_ends_the_message() {
        let (_tx, rx) = channel(); let set: Settings = serde_json::from_str(r#"{"voice": "marshall"}"#).unwrap(); let mut b = Booth { deck: Deck::new(&set), set, rx, speaker: Speaker::new(1), begun: Instant::now(), after: None, wanted: None }; HEARD.take(); let words = ["memory-ran-low-1".to_string(), "app-paused-1".into()];
        in_a_call(true); b.sentences(Cause::AppPaused, &words).unwrap(); in_a_call(false); assert!(HEARD.take().is_empty()); b.sentences(Cause::AppPaused, &words).unwrap(); assert_eq!(HEARD.take().len(), 2);
    }
    #[test] fn english_or_not() { for (list, lang, want) in [(None, None, true), (None, Some("C.UTF-8"), true), (None, Some("en_GB.UTF-8"), true), (None, Some("de_DE.UTF-8"), false), (Some("da:en"), Some("en_US.UTF-8"), false), (Some("en_US:en"), Some("da_DK.UTF-8"), true), (Some("da"), Some("C"), true)] { assert_eq!(in_english(list, lang), want, "{list:?} {lang:?}") } }
    #[test] fn marshall_unless_someone_chose() { assert_eq!((voice(""), voice("chris"), voice("Kimberly"), voice("robot")), (0, 2, 0, 0)); let s: Settings = serde_json::from_str("{}").unwrap(); assert_eq!(s.voice, "marshall"); }
}
