//! An invented computer with 64 GB, to look at the windows without touching a real one. Only in builds with the `pictures` feature, and in tests.
use super::finish::{offset, Os};
use crate::{feedback::{self, Ask, Shown}, notices::{Notice, Sort}, rubric::{Rubric, Step, Trial}, sessions::{Moment, Note}, state::*};
use std::{collections::BTreeMap, sync::{Arc, Mutex}};

#[derive(Clone, Copy, Debug, PartialEq)] pub enum Scene { Calm, Strain, Paused, Alarm }
pub struct Demo { pub view: Mutex<Arc<View>>, pub set: Mutex<Settings>, pub did: Mutex<Vec<String>>, pub notes: Mutex<Vec<Notice>>, pub said: Mutex<Vec<(u64, String)>>, pub shown: Mutex<Arc<Shown>>, os: Os }
/// 8:41 in the morning of December 27, 2026, wherever this runs.
pub fn when() -> u64 { let t = 1_798_360_860i64; (t - offset(t as u64)) as u64 }
fn reading(per: u8, x: f64, i: usize) -> (u64, u64, u64) { // processor, graphics, memory; shaped like the drawings
    let r = |k: usize| ((i * 7919 + k * 104_729) % 1000) as f64 / 1000.0; let p = |a: f64, w: f64, h: f64| h * (-((x - a) / w).powi(2)).exp();
    if per == 0 {
        let late = x > 0.58;
        ((38.0 + 14.0 * r(1) + p(0.12, 0.012, 46.0) + p(0.21, 0.05, 32.0) + p(0.255, 0.01, 22.0) + p(0.41, 0.004, 26.0) + if late { 12.0 } else { 0.0 } + p(0.6, 0.012, 34.0) + p(0.635, 0.004, 40.0) + p(0.98, 0.006, 34.0)).min(100.0) as u64,
         if late { 52.0 + 12.0 * r(2) - p(0.63, 0.006, 26.0) - p(0.937, 0.005, 38.0) } else { 5.0 + 9.0 * r(2) * r(3) + (66.0 - x * 900.0).max(0.0) + p(0.09, 0.006, 40.0) + p(0.3, 0.02, 22.0) + p(0.328, 0.004, 62.0) } as u64,
         if late { 21.0 + ((x - 0.58) * 70.0).min(7.0) } else { 21.0 } as u64)
    } else { let h = (8.7 + x * if per == 1 { 24.0 } else { 72.0 }) % 24.0; let up = if h > 8.0 && h < 23.0 { 1.0 } else { 0.12 };
        ((up * (28.0 + 40.0 * r(1) * r(2) + 22.0 * (h * 1.7f64).sin().powi(2)) + 5.0 * r(3)) as u64, (up * (8.0 + 50.0 * (h * 0.9f64).sin().powi(4) + 14.0 * r(2)) + 2.0) as u64, (9.0 + up * (6.0 + 5.0 * (h * 0.6f64).sin().powi(2))) as u64) }
}
/// What each app held at a point in the hour, from 0 to 1.
fn then(name: &str, gb: f64, x: f64) -> f64 { let up = |a: f64, w: f64| ((x - a) / w).clamp(0.0, 1.0); match name { "Xcode" => gb * up(0.575, 0.05), "Spotlight" => 0.3 + 0.9 * up(0.6, 0.06), "Preview" => 0.3 + 2.6 * up(0.78, 0.04), "Music" => 0.6 + 1.6 * up(0.8, 0.03), "Microsoft Edge" => 1.3 + 1.9 * (1.0 - up(0.24, 0.06)), _ => gb } }
const CALM: &[(&str, Kind, f64, u64, u64, bool)] = &[("Xcode", Kind::Building, 4.2, 18, 2, true), ("Preview", Kind::Office, 2.9, 4, 3, true), ("Music", Kind::Media, 2.2, 2, 0, true), ("Claude", Kind::Ai, 1.8, 3, 11, true), ("ChatGPT", Kind::Ai, 1.4, 2, 0, true), ("Microsoft Edge", Kind::Browser, 1.3, 1, 2, true),
    ("Spotlight", Kind::System, 1.2, 9, 0, false), ("Terminal", Kind::Building, 1.1, 1, 4, false), ("Mail", Kind::Talking, 0.68, 0, 0, true), ("WindowServer", Kind::System, 0.47, 3, 27, false), ("Notes", Kind::Office, 0.37, 0, 0, true), ("Finder", Kind::System, 0.22, 0, 0, false)];

impl Demo {
    pub fn new(scene: Scene, os: Os) -> Arc<Demo> {
        let (t, total) = (when(), if scene == Scene::Calm { 64u64 } else { 16 }); let mb = |g: f64| (g * 1024.0) as u64; let kind = os.computer();
        let small = |gb: f64, c: u64| vec![("Music", Kind::Media, gb, c, 0, true), ("Preview", Kind::Office, 1.4, 41, 36, true), ("Mail", Kind::Talking, 0.68, 2, 0, true), ("Notes", Kind::Office, 0.37, 1, 0, true), ("Terminal", Kind::Building, 0.29, 4, 0, false)];
        let list = match scene { Scene::Calm => CALM.to_vec(), Scene::Strain => small(9.6, 14), Scene::Paused => small(9.6, 0), Scene::Alarm => small(12.6, 60) };
        let rename = |n: &str| match (os, n) { (Os::Windows, "Xcode") => "Visual Studio", (Os::Windows, "Finder") => "Explorer", (Os::Windows, "Spotlight") => "Search", (Os::Windows, "WindowServer") => "Desktop Window Manager", (Os::Windows, "Preview") => "Photos", (Os::Linux, "Xcode") => "Builder", (Os::Linux, "Finder") => "Files", (Os::Linux, "Spotlight") => "Tracker", (Os::Linux, "WindowServer") => "GNOME Shell", (Os::Linux, "Preview") => "Document Viewer", _ => n }.to_string();
        let apps: Vec<AppView> = list.iter().map(|&(n, kind, gb, c, g, can)| AppView { name: rename(n), memory_mb: mb(gb), cpu_percent: c, gpu_percent: g, kind, paused: scene == Scene::Paused && n == "Music", can_pause: can, why_not: (!can).then(|| "Pausing it could lock you out or break your computer.".into()), ..Default::default() }).collect();
        let (m, c, g, heat, level) = match scene { Scene::Calm => (28, 50, 50, "normal", Level::Fine), Scene::Strain => (89, 64, 38, "warm", Level::Strained), Scene::Paused => (84, 47, 36, "warm", Level::Strained), Scene::Alarm => (97, 71, 38, "hot", Level::Critical) };
        let using = |a: &str, u: &str, ai| Using { app: a.into(), uses: u.into(), ai }; let used = |a: &str, u: &str, ai, m: u64| Used { app: a.into(), uses: u.into(), ai, count: 2, last: t - m * 60 };
        let mut hist: Vec<Sample> = (0..1380u64).map(|i| { let x = i as f64 / 1440.0; let (c, g, m) = reading(1, x, i as usize); Sample { t: t - 86_400 + i * 60, m, p: 1, c, g, a: (i % 5 == 0).then(|| list.iter().take(10).map(|a| (rename(a.0), mb(a.2 * (0.4 + m as f64 / 40.0)))).collect()), ..Default::default() } }).collect();
        hist.extend((0..=250u64).map(|i| { let x = i as f64 / 250.0; let (c, g, m) = reading(0, x, i as usize); let a: BTreeMap<String, u64> = list.iter().take(10).map(|a| (rename(a.0), mb(then(a.0, a.2, x)))).filter(|a| a.1 > 30).collect(); Sample { t: t - 3600 + i * 3600 / 250, m, p: 1, c, g, a: Some(a), ..Default::default() } }));
        let turn = |id, agent: &str, why: &str, gb: u64, state, starts_in: u64, lasts: u64, bid, behind: Option<&str>, because: &str| AgentTurn { id, agent: agent.into(), why: why.into(), mb: gb * 1024, state, starts_in: starts_in * 60, lasts: lasts * 60, bid, behind: behind.map(Into::into), tools: vec![], first: false, may_bid: true, because: because.into() };
        let decision = |m: u64, s: &str| AgentDecision { t: t - m * 60, text: s.into() };
        let agents = AgentsState { families: vec![], overlaps: vec![Overlap { agents: vec!["Claude Code".into(), "Codex".into()], paths: vec!["src/menu.rs".into(), "src/state.rs".into()] }], sharing: true, room_mb: 21 * 1024, kept_free_mb: 6554, more: 0, settled: 41, week: Trial { caught: 15, missed: 0, false_alarms: 7 }, rubric: serde_json::from_str::<Rubric>(include_str!("../rubric.json")).ok(),
            turns: vec![turn(1, "Claude Code", "Building an app", 10, Turn::Running, 0, 8, 12, None, "It has about 8 minutes left."), turn(2, "Codex", "Running tests in the simulator", 5, Turn::Running, 0, 4, 8, None, "It has about 4 minutes left."), turn(3, "Aider", "Indexing a repository", 3, Turn::Running, 0, 14, 3, None, "It has about 14 minutes left."),
                turn(4, "Gemini", "Training a small model", 26, Turn::Waiting, 4, 20, 30, Some("Codex"), "It needs 26 GB, and 21 GB is free now. It starts in about 4 minutes, when Codex finishes."), turn(5, "Copilot", "Checking screens in the simulator", 2, Turn::Waiting, 8, 6, 10, Some("Claude Code"), "It needs the simulator, which Codex is using. It starts in about 8 minutes, when Claude Code finishes.")],
            decisions: vec![decision(3, "Codex went ahead of Gemini. It finishes first, so Gemini loses no time."), decision(5, "Claude Code won with 12 points and paid 8."), decision(10, "Memory ran short. Aider went from 6 GB to 3 GB when asked."), decision(19, "Codex paused Music for its tests, and let it go four minutes later. You were told both times.")],
            signals: vec![SignalNote { id: "aider/over".into(), agent: "Aider".into(), signal: "over".into(), title: "Aider used more than it claimed".into(), outcome: "It was asked to use less, and did.".into(), step: Step::Less, t: t - 600, measured: Some(1.33), claimed_mb: Some(4608), used_mb: Some(6144), says: Some("The index was bigger than I expected.".into()), worth: None },
                SignalNote { id: "copilot/loose".into(), agent: "Copilot".into(), signal: "loose".into(), title: "Copilot started a helper on its own".into(), outcome: "The helper now counts toward its share.".into(), step: Step::Less, t: t - 1740, measured: Some(1.4), claimed_mb: None, used_mb: Some(1434), says: None, worth: None }] };
        let report = |title: &str, ex: String, app: &str, times, back: u64, system, file: &str| Report { title: title.into(), explanation: ex, app: app.into(), times, latest: t - back, system, file: file.into(), each: (0..times).map(|i| Seen { at: t - back - i * 60, file: file.into() }).collect() };
        let (total_mb, used_mb) = (total * 1024, total * 1024 * m / 100);
        let headline = match scene { Scene::Calm => format!("Your {kind} is fine"), Scene::Strain => format!("Your {kind} is under strain"), Scene::Paused => "One app is paused".into(), Scene::Alarm => format!("Your {kind} needs help now") };
        let tool = |n: &str, s: &str| crate::tools::Tool { name: n.into(), status: s.into(), managed: s == "Registered" }; let view = View { computer: crate::check::Seen { at: t - 20, rows: crate::check::Found::sample().all() }, tools: crate::tools::Tools { known: true, all: vec![tool("Claude Code", "Registered"), tool("Codex", "Registered"), tool("Gemini CLI", "Ready"), tool("Cursor", "Custom entry")], ..Default::default() }, time: t, level, headline, now: Readings { total_mb, used_mb, free_mb: total_mb - used_mb, memory_percent: m, swap_mb: 0, cpu_percent: c, gpu_percent: Some(g), heat, pressure: ["normal", "warning", "critical"][level as usize] }, apps: Arc::new(apps),
            privacy: Some(match scene { Scene::Calm => vec![using("ChatGPT", "microphone", true)], Scene::Strain => vec![using("Claude", "screen", true), using("Music", "microphone", false)], Scene::Paused => vec![], Scene::Alarm => vec![using("Music", "microphone", false)] }),
            today: [used("ChatGPT", "microphone", true, 4), used("Claude", "screen", true, 1), used("Zoom", "camera", false, 33)].into_iter().filter(|u| os != Os::Linux || u.uses != "screen").collect(), stretches: Arc::new([("Zoom", "microphone", 4200, 32), ("Zoom", "camera", 4200, 32), ("Claude", "screen", 3120, 10), ("Zoom", "microphone", 1260, 52), ("Zoom", "camera", 1254, 45), ("Claude", "screen", 1020, 1), ("Claude", "screen", 984, 15), ("Zoom", "microphone", 300, 25), ("Zoom", "camera", 300, 25), ("Claude", "screen", 180, 1), ("Claude", "screen", 138, 7), ("Zoom", "camera", 40, 7), ("ChatGPT", "microphone", 8, 2), ("ChatGPT", "microphone", 4, 1), ("Claude", "screen", 12, 1), ("Claude", "screen", 2, 1)].into_iter().filter(|x| os != Os::Linux || x.1 != "screen").map(|(a, u, ago, long)| Stretch { app: a.into(), uses: u.into(), from: t - ago * 60, to: t - ago * 60 + long * 60 }).collect()), agents, history: Arc::new(hist),
            reports: Arc::new(vec![report("Photos crashed twice", format!("Only Photos was affected, not your {kind}. An update for it may help."), "Photos", 2, 17 * 3600 + 29 * 60, false, "photos.report"), report("Notes crashed", format!("Only Notes was affected, not your {kind}. An update for it may help."), "Notes", 1, 17 * 3600 + 31 * 60, false, "notes.report")]), ..Default::default() };
        Arc::new(Demo { view: Mutex::new(Arc::new(view)), set: Mutex::new(Settings { welcomed: true, tools_offered: true, grouped: false, open_at_login: true, protected: vec!["Blender".into(), "Audacity".into()], ..Default::default() }), did: Mutex::new(vec![]), notes: Mutex::default(), said: Mutex::default(), shown: Mutex::default(), os })
    }
    /// What the guard would show, newest first, so many minutes old. The words are the guard's own.
    pub fn say(&self, l: &[(&str, u64)]) {
        let pc = self.os.computer(); let t = crate::now(); let music = Some("music".to_string()); let mut v: Vec<Notice> = l.iter().map(|(k, ago)| { let mut n = match *k {
            "paused" => Notice::new(Sort::Paused, *k, "Music is paused", "Your computer was almost out of memory, and Music was using 12.6 GB. Its windows stay as they were, but calls and downloads may drop.").app("Music", music.clone()).buttons(&[("quit", "Quit it\u{2026}"), ("resume", "Resume"), ("keep", "Keep paused")], "keep", "keep"),
            "critical" => Notice::new(Sort::Critical, *k, "Your computer is almost out of memory", "Nothing could be paused safely. Save your work and quit something now."),
            "held" => Notice::new(Sort::Held, *k, "Claude paused Music", "It says: \u{201c}Your build needs the memory for about ten minutes.\u{201d} It lets go when it finishes.").app("Music", music.clone()).buttons(&[("resume", "Resume"), ("ok", "OK")], "ok", "ok"),
            "asks" => Notice::new(Sort::Asks, *k, "Claude wants to pause Music", "It says: \u{201c}Your build needs the memory for about ten minutes.\u{201d}").app("Music", music.clone()).buttons(&[("yes", "Pause"), ("no", "Don\u{2019}t allow")], "no", "no"),
            "fast" => Notice::new(Sort::Fast, "memory", "Music is filling up memory fast", "At this rate it runs out in about 2 minutes. Save your work, then stop what Music is doing.").app("Music", music.clone()).buttons(&[("pause", "Pause it"), ("ok", "OK")], "ok", "ok"),
            "safe" => Notice::new(Sort::Safe, *k, "It's safe to resume Music", "Memory is back to normal.").app("Music", music.clone()).buttons(&[("later", "Not yet"), ("resume", "Resume")], "resume", "later"),
            "privacy" => Notice::new(Sort::Privacy, *k, "Claude is using your screen", "It's an AI app. This is the first time TheGuard has seen it do this.").buttons(&[("see", "Check access"), ("ok", "OK")], "ok", "ok"),
            "crash" => Notice::new(Sort::Crash, *k, format!("Your {pc} crashed and restarted"), "The system itself failed, not one app.").buttons(&[("see", "See what happened"), ("ok", "OK")], "ok", "ok"),
            "report" => Notice::new(Sort::Report, *k, "Claude wants to report a problem", "It wrote: \u{201c}Pausing Music drops the sound for good.\u{201d} You can read it all and change it before anything is sent.").buttons(&[("read", "Read it"), ("no", "Don\u{2019}t send")], "no", "no"),
            "reply" => Notice::new(Sort::Reply, *k, "Fixed, thanks to you", "You wrote \u{201c}Menu opens slowly\u{201d}. It\u{2019}s in version 99.1.").buttons(&[("see", "See the reply"), ("ok", "OK")], "ok", "ok"),
            _ => Notice::new(Sort::Update, *k, "Version 99.1 is available", "TheGuard never installs anything by itself.").buttons(&[("later", "Not now"), ("see", "See what\u{2019}s new")], "see", "later") }; n.at = t - ago * 60; n }).collect(); let t = when();
        let m = v.len() as u64; for (i, n) in v.iter_mut().enumerate() { n.id = m - i as u64 + 100; n.seq = n.id } *self.notes.lock().unwrap() = v;
        *self.said.lock().unwrap() = [(5, "Claude Code took its turn"), (10, "Aider was asked to use less"), (19, "Codex paused Music"), (29, "Copilot started a helper on its own"), (51, "Claude is using your screen")].map(|(m, s)| (t - m * 60, s.to_string())).to_vec();
    }
    /// A week in which the computer itself went down twice, and apps crashed on those days and on others.
    pub fn crashed(&self) {
        let mut v = self.view.lock().unwrap(); let t = v.time; let h = 3600; let kind = self.os.computer(); let r = |title: &str, app: &str, system, at: Vec<u64>| Report { title: title.into(), explanation: if system { "The system itself failed and restarted. If it keeps happening, install updates and check the hardware.".into() } else { format!("Only {app} was affected, not your {kind}.") }, app: app.into(), times: at.len() as u64, latest: t - at[0], system, file: format!("{app}-{}", at[0]), each: at.iter().map(|b| Seen { at: t - b, file: format!("{app}-{b}") }).collect() };
        Arc::make_mut(&mut v).reports = Arc::new(vec![r("Your computer crashed", "The system", true, vec![72 * h, 96 * h]), r("Photos crashed", "Photos", false, (0..26).map(|i| 48 * h + i * 60).collect()), r("Notes crashed", "Notes", false, vec![2 * h, 49 * h, 72 * h])]);
    }
    /// A few reports, each at another point of its way.
    pub fn reports(&self) {
        let t = when(); let r = |code: &str, title: &str, status, number: Option<u64>, agent: Option<&str>, latest: Option<&str>| { let mut r = feedback::Report { title: title.into(), made: t, status, number, replies: latest.iter().count() as u64, ..Default::default() }; r.note.code = code.into(); r.note.text = title.into(); r.note.agent = agent.map(Into::into); r.latest = latest.map(|l| (1, l.into())); r }; use feedback::Status::*;
        let issue = |n, s: &str| feedback::Issue { number: n, title: s.into(), open: true, ..Default::default() }; let mut book = feedback::Book { reports: vec![r("tg-22222223", "Pausing Music drops the sound for good", Asked, None, Some("Claude"), None), r("tg-22222224", "The menu opens slowly on a second display", InProgress, Some(41), None, Some("Found it. The menu measured the wrong screen.")), r("tg-22222225", "Show the last hour for every app", Done { version: Some("99.1".into()) }, Some(38), None, None)], ..Default::default() }; book.looked = t - 60;
        *self.shown.lock().unwrap() = Arc::new(Shown { book, issues: vec![issue(41, "The menu opens slowly on a second display"), issue(44, "Add a Danish translation")], looking: feedback::Looking::Idle });
    }
    fn note(&self, s: String) -> Done { self.did.lock().unwrap().push(s); Done { ok: true, message: String::new() } }
    pub fn edit(&self, f: impl FnOnce(&mut View)) { let mut v = self.view.lock().unwrap(); let mut n = (**v).clone(); f(&mut n); n.time += 1; *v = Arc::new(n); }
    fn hold(&self, app: &str, on: bool) -> Done { let kind = self.os.computer(); self.edit(|v| { let a = Arc::make_mut(&mut v.apps); for x in a.iter_mut().filter(|x| x.name == app) { x.paused = on } let n = a.iter().filter(|x| x.paused).count(); a.sort_by_key(|x| (!x.paused, std::cmp::Reverse(x.memory_mb))); v.headline = if n == 0 { format!("Your {kind} is fine") } else { super::finish::count(n, "app is paused", "apps are paused") } }); self.note(format!("{} {app}", if on { "pause" } else { "resume" })) }
}
impl Act for Demo {
    fn view(&self) -> Arc<View> { self.view.lock().unwrap().clone() }
    fn look(&self) {}
    fn pause(&self, app: &str) -> Done { self.hold(app, true) }
    fn resume(&self, app: &str) -> Done { self.hold(app, false) }
    fn quit_app(&self, app: &str) -> Done { self.note(format!("quit {app}")) }
    fn protect(&self, app: &str, on: bool) -> Done { let mut s = self.set.lock().unwrap(); s.protected.retain(|x| x != app); if on { s.protected.push(app.into()) } drop(s); self.edit(|v| for x in Arc::make_mut(&mut v.apps).iter_mut().filter(|x| x.name == app) { x.protected = on; x.can_pause = !on }); self.note(format!("protect {app} {on}")) }
    fn snooze(&self, m: u64) { self.edit(|v| v.snoozed_until = if m == 0 { 0 } else { v.time + m * 60 }); self.note(format!("snooze {m}")); }
    fn agent(&self, id: u32, act: AgentAct) -> Done { self.edit(|v| for t in v.agents.turns.iter_mut() { match act { AgentAct::First => t.first = t.id == id, AgentAct::Hold if t.id == id => { t.state = if t.state == Turn::Held { Turn::Running } else { Turn::Held }; t.because = "Held by you. Right-click to let it go.".into() } AgentAct::Less if t.id == id => t.mb /= 2, AgentAct::NeverBid if t.id == id => t.may_bid = !t.may_bid, _ => {} } }); self.note(format!("{act:?} {id}")) }
    fn judged(&self, s: &str, w: bool) { self.edit(|v| for x in v.agents.signals.iter_mut().filter(|x| x.id == s) { x.worth = Some(w) }); self.note(format!("judged {s} {w}")); }
    fn trial(&self, n: &Rubric) -> Result<(Trial, Trial), Vec<String>> { let was = self.view().agents.week; if n.signals.iter().any(|s| !(s.note <= s.less && s.less <= s.hold)) { return Err(vec!["Each limit has to be at least the one before it.".into()]) } let x = n.signals.iter().find(|s| s.id == "over").map_or(1.25, |s| s.less); if x > 1.4 { return Err(vec!["This week it would have missed 1 that mattered.".into()]) } Ok((was, Trial { false_alarms: if x > 1.28 { 4 } else { 7 }, ..was })) }
    fn propose(&self, mut n: Rubric) -> Result<Trial, Vec<String>> { let t = self.trial(&n)?.1; n.version += 1; self.note(format!("rubric {}", n.version)); self.edit(|v| { v.agents.rubric = Some(n); v.agents.week = t }); Ok(t) }
    fn settings(&self) -> Settings { self.set.lock().unwrap().clone() }
    fn set(&self, s: Settings) -> Done { *self.set.lock().unwrap() = s; self.note("set".into()) }
    fn history(&self, from: u64, to: u64) -> Vec<Sample> { let n = (to.saturating_sub(from) / 60).max(1); (0..n).step_by(6).map(|i| { let (c, g, m) = reading(2, i as f64 / n as f64, i as usize); Sample { t: from + i * 60, m, p: 1, c, g, a: Some(self.view().apps.iter().take(10).map(|a| (a.name.clone(), a.memory_mb * m / 28)).collect()), ..Default::default() } }).collect() }
    /// Three sessions, the last of them started half way through the time asked for. Two run in one program.
    fn sessions(&self, from: u64, to: u64) -> Vec<Moment> {
        let note = |i: &str, s: &str, e: &str| Note { i: i.into(), s: s.into(), e: e.into(), q: 8, f: Some(match i { "317ef19c02aa4d10" => "theguard", "523c1c77b0e94f31" => "site", _ => "notes" }.into()), ..Default::default() }; let half = from + (to - from) / 2;
        (from / 60..=to / 60).map(|m| m * 60).map(|t| { let k = t.saturating_sub(from) * 1000 / (to - from).max(1);
            let mut x = vec![Note { k: Some(400_000 + k * 1700), u: Some(60_000 + k * 90), w: Some(200_000), c: Some(30 + k * 45 / 1000), mb: Some(700 + k * 5), ..note("317ef19c02aa4d10", "Claude", "tool") }, Note { q: 540, u: Some(48_000), mb: Some(1300), o: 1, ..note("523c1c77b0e94f31", "Codex", "approval") }];
            if t >= half { x.push(Note { k: Some(90_000), mb: Some(1300), o: 1, ..note("9be0215d6c3f8a44", "Codex", "working") }) } let mark = |s: &str, m, u, r| crate::sessions::Mark { s: s.into(), m, u, r: Some(r) }; let last = to.saturating_sub(7200); let l = vec![if t < last { mark("Claude", 300, (20 + (18_000 - (last - t) % 18_000) / 150).min(if t > last - 18_000 { 100 } else { 60 }), t + (last - t - 1) % 18_000 + 1) } else { mark("Claude", 300, 64, last + 18_000) }, mark("Claude", 10_080, 20 + k * 18 / 1000, to + 259_200)]; Moment { t, x, l } }).collect()
    }
    fn allowances(&self) -> Vec<serde_json::Value> { let t = self.view().time.max(when()); [("Claude", 300, 36, 8040), ("Claude", 10_080, 62, 259_200), ("Codex", 10_080, 78, 345_600)].iter().map(|(p, m, left, r)| serde_json::json!({"provider": p, "slot": "default", "bucket": p.to_lowercase(), "minutes": m, "remaining": left, "reset": t + r, "seen": t - 8, "history": []})).collect() }
    fn reported(&self) -> Vec<serde_json::Value> { let t = self.view().time.max(when()); vec![
        serde_json::json!({"id": "317ef1", "source": "Claude", "folder": "theguard", "state": "approval", "progress": t - 340, "since": t - 340, "seen": t - 8, "percent": 81, "used": 130_000, "window": 200_000}),
        serde_json::json!({"id": "523c1c", "source": "Codex", "folder": "site", "used": 48_000, "window": 272_000, "state": "tool", "progress": t - 40, "seen": t - 30, "started": t - 660}),
        serde_json::json!({"id": "263cc2", "source": "Amplifier", "folder": "notes", "state": "retry", "progress": t - 100, "seen": t - 12, "failures": 4, "pid": 523})] }
    fn reveal(&self, pid: u32, _: u64, folder: Option<&str>) -> bool { self.note(format!("reveal {pid} {}", folder.unwrap_or("-"))); pid == 523 }
    fn made_up(&self) -> Option<(crate::insight::Work, crate::insight::Disk)> {
        use crate::insight::{Disk, Place, Port, Server, Shared, Tree, Work}; let s = |l: &[&str]| l.iter().map(|x| x.to_string()).collect::<Vec<_>>(); let place = |n: &str, k: &str, mb, was: Option<u64>| Place { name: n.into(), kind: k.into(), mb, was, since: was.map(|_| when() - 90_000), note: None };
        Some((Work { trees: vec![Tree { pid: 812, name: "theguard \u{b7} Claude".into(), own: 640, kinds: vec![("rustc".into(), 8, 3900), ("node".into(), 3, 420)], grew: Some(1800) }, Tree { pid: 990, name: "site \u{b7} Codex".into(), own: 380, kinds: vec![("node".into(), 5, 1200)], grew: Some(40) }],
            servers: vec![Server { name: "@playwright/mcp".into(), copies: 3, mb: 720, spare: 480, users: s(&["notes \u{b7} Amplifier", "site \u{b7} Codex", "theguard \u{b7} Claude"]) }, Server { name: "github-mcp-server".into(), copies: 1, mb: 60, spare: 0, users: s(&["theguard \u{b7} Claude"]) }],
            shared: vec![Shared { name: "Emulator", users: s(&["qemu, from theguard \u{b7} Claude"]), holders: s(&["Codex"]), waiting: s(&["Copilot"]) }, Shared { name: "Graphics processor", users: s(&["Ollama, 62%"]), holders: vec![], waiting: vec![] }],
            ports: vec![Port { port: 3000, owners: vec![(991, "node".into()), (1204, "node".into())], local: false }, Port { port: 5432, owners: vec![(640, "postgres".into())], local: true }, Port { port: 11434, owners: vec![(402, "ollama".into())], local: true }], folders: vec![], engines: vec![crate::containers::Engine::sample()] },
            Disk { at: when() - 600, places: vec![Place { note: Some("112 GB in images no container uses".into()), ..place("Docker images", "Containers", 145_000, Some(131_000)) }, place("theguard \u{b7} target", "Build output", 38_400, Some(31_200)), place("site \u{b7} node_modules", "Build output", 6100, Some(5900)), place("fix-menu", "Worktree", 2300, None), place("npm cache", "Cache", 1900, None)] }))
    }
    fn report_text(&self, f: &str) -> Option<String> { Some(format!("{{\"file\":\"{f}\",\"signal\":\"SIGSEGV\"}}\n[The rest of the report the system wrote]")) }
    fn notices(&self) -> Vec<Notice> { self.notes.lock().unwrap().clone() }
    fn answer(&self, id: u64, seq: u64, what: &str) { let n = { let mut l = self.notes.lock().unwrap(); l.iter().position(|n| n.id == id && n.seq == seq).map(|i| l.remove(i)) }; if let Some(n) = n { self.note(format!("{} {what}", n.key)); } }
    fn earlier(&self) -> Vec<(u64, String)> { self.said.lock().unwrap().clone() }
    fn hear(&self, w: &str) { self.note(format!("hear {w}")); }
    fn look_at_computer(&self) { self.note("look at computer".into()); }
    fn tools(&self, j: crate::tools::Job) { self.note(format!("tools {j:?}")); }
    fn check_usage(&self, p: &str, keep: bool) { self.note(format!("usage {p} {keep}")); }
    fn feedback(&self) -> Arc<Shown> { self.shown.lock().unwrap().clone() }
    fn report(&self, a: Ask) -> Done { if let Ask::Decline(c) = &a { let mut s = self.shown.lock().unwrap(); Arc::make_mut(&mut s).book.decline(c, when()) } self.note(match a { Ask::Look(_) => return Done { ok: true, message: String::new() }, Ask::Send(n) => format!("send {}", feedback::address(&n)), a => format!("{a:?}") }) }
    fn helpers(&self) -> Vec<&'static str> { vec!["Claude Code", "Codex"] }
    fn ask_helper(&self, n: &str) { self.note(format!("ask {n}")); }
    fn open_new_version(&self) { self.note("version".into()); }
    fn check_version(&self) { self.note("check version".into()); self.edit(|v| v.version_said = "You have the latest.".into()) }
    fn held(&self) -> Vec<String> { self.view().apps.iter().filter(|a| a.paused).map(|a| a.name.clone()).collect() }
    fn outside(&self, keep: bool) -> Done { self.edit(|v| v.notice = None); self.note(format!("outside {keep}")) }
    fn quit(&self) { self.note("quit TheGuard".into()); }
}
