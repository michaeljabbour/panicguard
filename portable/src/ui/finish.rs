//! How it looks and what it calls things: five grounds, each system's own font, corners and words.
use super::super::state::Settings;
use eframe::egui::{Color32, FontData, FontDefinitions, FontFamily, FontId};
use std::{fs, process::Command, sync::Arc};

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Finish { Black, Stone, Navy, Rust, Ember }
/// `wash` and `edge` are the main text's colour, mostly see-through.
#[derive(Clone, Copy, Debug, PartialEq)] pub struct Colors { pub ground: Color32, pub deep: Color32, pub card: Color32, pub ink: Color32, pub quiet: Color32, pub line: Color32, pub strong: Color32, pub heavy: Color32, pub very: Color32, pub felt: Color32, pub wash: Color32, pub edge: Color32 }
impl Finish {
    pub const CHOICES: [Finish; 4] = [Finish::Black, Finish::Navy, Finish::Rust, Finish::Stone];
    pub fn name(self) -> &'static str { match self { Finish::Black => "Black", Finish::Stone => "Stone", Finish::Navy => "Navy", Finish::Rust => "Rust", Finish::Ember => "Ember" } }
    /// Follows the system unless one was chosen, and turns to ember when the computer needs help now. Ember is never a choice.
    pub fn pick(set: &Settings, dark: bool, critical: bool) -> Finish { if critical { return Finish::Ember } Finish::CHOICES.into_iter().find(|f| f.name().eq_ignore_ascii_case(&set.finish)).unwrap_or(if dark { Finish::Black } else { Finish::Stone }) }
    pub fn colors(self) -> Colors {
        let (h, wash, edge) = match self {
            Finish::Black => ([0x1B1C1E, 0x141516, 0x2D2F32, 0xEDEDEB, 0xA4A6A9, 0x6C6F73, 0xC9CBCD, 0xD9B270, 0xE0907A, 0x93B5A3], 0.08, 0.15),
            Finish::Stone => ([0xEDEEEC, 0xE2E3E1, 0xFBFBFA, 0x1B1C1E, 0x585B5F, 0x9DA0A3, 0x44474B, 0x80590B, 0xA9432A, 0x588470], 0.06, 0.17),
            Finish::Navy => ([0x222F4B, 0x1B263E, 0x33425F, 0xEEF0F4, 0xAAB5CA, 0x6E7E9E, 0xCDD5E3, 0xDDB877, 0xEA9C86, 0x9CC0AE], 0.09, 0.17),
            Finish::Rust => ([0x994826, 0x863D1F, 0x7C381C, 0xFFF6F1, 0xF6D8CA, 0xD08C6E, 0xFBE3D8, 0xFFD48A, 0xFFFFFF, 0xC4DDD0], 0.11, 0.24),
            Finish::Ember => ([0x3A231C, 0x2F1B15, 0x523529, 0xFBF0EB, 0xD6B6A9, 0x8F6A5C, 0xE6CFC6, 0xE9BE79, 0xF2A48C, 0x93B5A3], 0.09, 0.18),
        };
        let c = |i: usize| { let x: u32 = h[i]; Color32::from_rgb((x >> 16) as u8, (x >> 8) as u8, x as u8) };
        Colors { ground: c(0), deep: c(1), card: c(2), ink: c(3), quiet: c(4), line: c(5), strong: c(6), heavy: c(7), very: c(8), felt: c(9), wash: c(3).gamma_multiply(wash), edge: c(3).gamma_multiply(edge) }
    }
}

// ---- words

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Os { Mac, Windows, Linux }
impl Os {
    pub const HERE: Os = if cfg!(windows) { Os::Windows } else if cfg!(target_os = "macos") { Os::Mac } else { Os::Linux };
    pub fn computer(self) -> &'static str { match self { Os::Mac => "Mac", Os::Windows => "PC", Os::Linux => "computer" } }
    pub fn files(self) -> &'static str { match self { Os::Mac => "Show in Finder", Os::Windows => "Show in Explorer", Os::Linux => "Show in Files" } }
    pub fn monitor(self) -> &'static str { match self { Os::Mac => "Open Activity Monitor", Os::Windows => "Open Task Manager", Os::Linux => "Open System Monitor" } }
    pub fn home(self) -> &'static str { match self { Os::Mac => "It lives in your menu bar", _ => "It lives by the clock" } }
    pub fn corner(self) -> f32 { match self { Os::Mac => 14.0, Os::Windows => 8.0, Os::Linux => 16.0 } }
}
pub fn size(mb: u64) -> String { let gb = mb as f64 / 1024.0; if gb >= 9.95 { format!("{gb:.0} GB") } else if gb >= 0.95 { format!("{gb:.1} GB") } else { format!("{} MB", mb.max(1)) } }
pub fn count(n: usize, one: &str, many: &str) -> String { const W: [&str; 10] = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]; if n == 1 { format!("One {one}") } else { format!("{} {many}", W.get(n).map_or(n.to_string(), |w| w.to_string())) } }
/// A time of day where this person is.
pub fn clock(t: u64, os: Os) -> String { let (_, h, m) = local(t); if os == Os::Linux { format!("{h:02}:{m:02}") } else { format!("{}:{m:02} {}", (h + 11) % 12 + 1, if h < 12 { "AM" } else { "PM" }) } }
/// Days since 1970 here, 0 being a Thursday.
pub fn day(t: u64) -> i64 { local(t).0 }
pub fn weekday(d: i64) -> &'static str { ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"][d.rem_euclid(7) as usize] }
fn local(t: u64) -> (i64, u32, u32) {
    let s = t as i64 + offset(t); (s.div_euclid(86_400), (s.rem_euclid(86_400) / 3600) as u32, (s.rem_euclid(3600) / 60) as u32)
}
#[cfg(unix)] pub fn offset(t: u64) -> i64 { unsafe { let mut o: libc::tm = std::mem::zeroed(); let t = t as libc::time_t; libc::localtime_r(&t, &mut o); o.tm_gmtoff as i64 } }
#[cfg(windows)] pub fn offset(_: u64) -> i64 { // the difference between the two clocks now, to the nearest quarter of an hour
    use windows_sys::Win32::{Foundation::SYSTEMTIME, System::{SystemInformation::{GetLocalTime, GetSystemTime}, Time::SystemTimeToFileTime}};
    let f = |g: unsafe extern "system" fn(*mut SYSTEMTIME)| unsafe { let mut s = std::mem::zeroed(); g(&mut s); let mut f = std::mem::zeroed(); SystemTimeToFileTime(&s, &mut f); ((f.dwHighDateTime as i64) << 32 | f.dwLowDateTime as i64) / 10_000_000 };
    ((f(GetLocalTime) - f(GetSystemTime)) as f64 / 900.0).round() as i64 * 900
}

// ---- type

pub fn light(size: f32) -> FontId { FontId::new(size, FontFamily::Name("light".into())) }
pub fn regular(size: f32) -> FontId { FontId::new(size, FontFamily::Proportional) }
pub fn medium(size: f32) -> FontId { FontId::new(size, FontFamily::Name("medium".into())) }
type Face = (String, u32);
fn run(c: &str, a: &[&str]) -> Option<String> { let o = Command::new(c).args(a).stdin(std::process::Stdio::null()).stderr(std::process::Stdio::null()).output().ok()?; o.status.success().then(|| String::from_utf8_lossy(&o.stdout).trim().to_string()).filter(|s| !s.is_empty()) }
fn fc(q: &str) -> Option<Face> { let o = run("fc-match", &["-f", "%{file}\n%{index}", q])?; let (f, i) = o.split_once('\n')?; Some((f.into(), i.trim().parse::<u32>().unwrap_or(0) & 0xFFFF)) }      // the upper half names a style of a variable font
/// Light, regular, medium and monospace. The same file may serve several: a variable font is told which weight to be.
fn faces(os: Os) -> [Option<Face>; 4] {
    let first = |l: &[String]| l.iter().find(|f| fs::metadata(f).is_ok()).map(|f| (f.clone(), 0));
    match os {
        Os::Windows => { let w = |l: &[&str]| { let d = std::env::var("WINDIR").unwrap_or(r"C:\Windows".into()); first(&l.iter().map(|f| format!(r"{d}\Fonts\{f}")).collect::<Vec<_>>()) };
            [w(&["SegUIVar.ttf", "segoeuil.ttf"]), w(&["SegUIVar.ttf", "segoeui.ttf", "arial.ttf"]), w(&["SegUIVar.ttf", "seguisb.ttf"]), w(&["CascadiaMono.ttf", "consola.ttf"])] }
        Os::Mac => { let f = |s: &str| first(&[format!("/System/Library/Fonts/{s}")]); [f("SFNS.ttf"), f("SFNS.ttf"), f("SFNS.ttf"), f("SFNSMono.ttf")] }
        Os::Linux => {
            // What the desktop is set to use. GNOME and its relatives say so; elsewhere fontconfig's own answer for "sans" is the right one.
            let name = run("gsettings", &["get", "org.gnome.desktop.interface", "font-name"]).map(|s| s.trim_matches('\'').trim_end_matches(|c: char| c.is_ascii_digit() || c == '.' || c == ' ').replace([':', '-', ','], " ")).filter(|s| !s.is_empty()).unwrap_or("sans-serif".into());
            let any = || ["/usr/share/fonts", "/usr/local/share/fonts"].iter().find_map(|d| find(d.as_ref(), 5)).map(|f| (f, 0));
            let r = fc(&format!("{name}:weight=80")).or_else(any); [fc(&format!("{name}:weight=50")).or(r.clone()), r.clone(), fc(&format!("{name}:weight=100")).or(r), fc("monospace")]
        }
    }
}
fn find(d: &std::path::Path, deep: u8) -> Option<String> { let mut dirs = vec![]; for e in fs::read_dir(d).ok()?.flatten() { let p = e.path(); if p.is_dir() { dirs.push(p) } else if p.extension().is_some_and(|x| x == "ttf" || x == "otf") { return Some(p.to_string_lossy().into()) } } if deep == 0 { None } else { dirs.iter().find_map(|d| find(d, deep - 1)) } }
/// Read from the system each time a window opens, so nothing is carried around. None means there is no font at all, and so no window.
/// `also` holds letters from app names, for people whose apps aren't named in Latin letters.
pub fn fonts(os: Os, also: &str) -> Option<FontDefinitions> {
    let f = faces(os); let mut read: Vec<(String, Arc<Vec<u8>>)> = vec![]; let mut d = FontDefinitions::empty();
    let mut load = |f: &Face| -> Option<Arc<Vec<u8>>> { if let Some(x) = read.iter().find(|x| x.0 == f.0) { return Some(x.1.clone()) } let b = Arc::new(fs::read(&f.0).ok()?); read.push((f.0.clone(), b.clone())); Some(b) };
    let base = f[1].clone().or(f[0].clone())?;
    let mut extra = vec![]; if let Some(c) = also.chars().find(|c| *c as u32 > 0x24F && !c.is_ascii_punctuation()) { for (i, f) in fallback(os, c).iter().enumerate() { if let Some(b) = load(f) { let n = format!("also{i}"); d.font_data.insert(n.clone(), Arc::new(FontData::from_blob(b, f.1))); extra.push(n) } } }
    for (i, (family, weight)) in [(FontFamily::Name("light".into()), 300.0), (FontFamily::Proportional, 430.0), (FontFamily::Name("medium".into()), 560.0), (FontFamily::Monospace, 400.0)].into_iter().enumerate() {
        let face = f[i].clone().unwrap_or(base.clone()); let b = load(&face).or_else(|| load(&base))?; let mut x = FontData::from_blob(b, face.1);
        if x.variation_axes().iter().any(|a| a.tag == eframe::egui::epaint::text::Tag::new(b"wght")) { x.tweak.coords.push(b"wght", weight) }
        let n = format!("face{i}"); d.font_data.insert(n.clone(), Arc::new(x)); d.families.insert(family, std::iter::once(n).chain(extra.iter().cloned()).collect());
    }
    Some(d)
}
fn fallback(os: Os, c: char) -> Vec<Face> { match os {
    Os::Linux => fc(&format!(":charset={:x}", c as u32)).into_iter().collect(),
    Os::Windows => { let d = std::env::var("WINDIR").unwrap_or(r"C:\Windows".into()); ["YuGothR.ttc", "msyh.ttc", "malgun.ttf", "LeelawUI.ttf", "Nirmala.ttc"].iter().map(|f| (format!(r"{d}\Fonts\{f}"), 0)).collect() }
    Os::Mac => vec![("/System/Library/Fonts/Hiragino Sans GB.ttc".into(), 0)] } }

// ---- what the person has asked their system for

/// Dark, when the system can say. Windows and the Mac tell the window themselves.
pub fn dark() -> Option<bool> { if Os::HERE != Os::Linux { return None }
    if let Some(o) = run("gdbus", &["call", "--session", "--timeout", "1", "--dest", "org.freedesktop.portal.Desktop", "--object-path", "/org/freedesktop/portal/desktop", "--method", "org.freedesktop.portal.Settings.Read", "org.freedesktop.appearance", "color-scheme"]) { if o.contains("uint32 1") { return Some(true) } if o.contains("uint32 2") { return Some(false) } }
    run("gsettings", &["get", "org.gnome.desktop.interface", "color-scheme"]).map(|s| s.contains("dark")) }
/// Less movement, please.
#[cfg(windows)] pub fn still() -> bool { use windows_sys::Win32::UI::WindowsAndMessaging::{SystemParametersInfoW, SPI_GETCLIENTAREAANIMATION}; let mut on = 1i32; unsafe { SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, (&mut on as *mut i32).cast(), 0) != 0 && on == 0 } }
#[cfg(target_os = "macos")] pub fn still() -> bool { run("defaults", &["read", "com.apple.universalaccess", "reduceMotion"]).is_some_and(|s| s == "1") }
#[cfg(target_os = "linux")] pub fn still() -> bool {
    if run("gsettings", &["get", "org.gnome.desktop.interface", "enable-animations"]).is_some_and(|s| s == "false") { return true }
    let c = std::env::var("XDG_CONFIG_HOME").unwrap_or(format!("{}/.config", std::env::var("HOME").unwrap_or_default())); fs::read_to_string(format!("{c}/kdeglobals")).is_ok_and(|t| t.lines().any(|l| l.trim().strip_prefix("AnimationDurationFactor=").is_some_and(|v| v.trim().parse::<f32>() == Ok(0.0))))
}

#[cfg(test)] mod tests {
    use super::*;
    fn light_of(c: Color32) -> f64 { let p = |x: u8| { let x = x as f64 / 255.0; if x <= 0.04045 { x / 12.92 } else { ((x + 0.055) / 1.055).powf(2.4) } }; 0.2126 * p(c.r()) + 0.7152 * p(c.g()) + 0.0722 * p(c.b()) }
    pub fn contrast(a: Color32, b: Color32) -> f64 { let (x, y) = (light_of(a), light_of(b)); (x.max(y) + 0.05) / (x.min(y) + 0.05) }
    #[test] fn text_can_be_read_in_every_finish() {
        for f in [Finish::Black, Finish::Stone, Finish::Navy, Finish::Rust, Finish::Ember] { let c = f.colors();
            for (n, t) in [("main", c.ink), ("quiet", c.quiet), ("heavy", c.heavy), ("very heavy", c.very)] { for (g, b) in [("ground", c.ground), ("deep", c.deep), ("card", c.card)] {
                assert!(contrast(t, b) >= 4.5, "{} {n} on {g}: {:.2}", f.name(), contrast(t, b)) } } assert!(contrast(c.felt, c.deep) >= 3.0, "{} felt as a mark on the time record: {:.2}", f.name(), contrast(c.felt, c.deep)) }
    }
    #[test] fn finish_follows_the_system() { let mut s = Settings::default(); assert_eq!(Finish::pick(&s, true, false), Finish::Black); assert_eq!(Finish::pick(&s, false, false), Finish::Stone); s.finish = "navy".into(); assert_eq!(Finish::pick(&s, false, false), Finish::Navy); assert_eq!(Finish::pick(&s, false, true), Finish::Ember); s.finish = "ember".into(); assert_eq!(Finish::pick(&s, true, false), Finish::Black); }
    #[test] fn sizes_read_well() { assert_eq!((size(4300), size(696), size(26_624), size(0)), ("4.2 GB".into(), "696 MB".into(), "26 GB".into(), "1 MB".into())); assert_eq!((count(1, "app is", "apps are"), count(3, "app is", "apps are"), count(12, "", "apps are")), ("One app is".into(), "Three apps are".into(), "12 apps are".into())); }
    #[test] fn this_system_has_a_font() { assert!(fonts(Os::HERE, "").is_some_and(|f| f.families.len() == 4)); }
}
