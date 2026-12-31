//! What a window shows and what a person can do there. The guard fills it in; windows only read it and call `Act`.
#![allow(dead_code)]      // the windows use what the tray doesn't
use crate::{sessions::Moment, feedback, notices::Notice, rubric::{Rubric, Step, Trial}};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)] pub enum Level { #[default] Fine, Strained, Critical }
/// Everything as of one moment. Cheap to clone: the long lists are shared.
#[derive(Clone, Debug, Default)]
pub struct View {
    pub time: u64,                                       // seconds since 1970; 0 until the first reading
    pub level: Level, pub headline: String,              // "Your PC is fine"
    pub now: Readings,
    pub apps: Arc<Vec<AppView>>,                         // everything running, held first, then heaviest
    pub privacy: Option<Vec<Using>>,                     // None when it can't be known, which isn't the same as nobody
    pub today: Vec<Used>,
    pub stretches: Arc<Vec<Stretch>>,                    // when each was in use, for a week
    pub agents: AgentsState,
    pub history: Arc<Vec<Sample>>,                       // the last hour every few seconds, before that every minute, for a day. Older: `Act::history`
    pub reports: Arc<Vec<Report>>,                       // this week's
    pub snoozed_until: u64,                              // 0 when not
    pub new_version: Option<String>,
    pub version_said: String,                            // what looking for one just now said, for a minute
    pub computer: crate::check::Seen,                    // what this computer is like, and what about it is in the way
    pub tools: crate::tools::Tools,                      // the AI tools here, and whether they are connected
    pub checks: Vec<Check>,                              // asking providers for their limits
    pub silent: bool,                                    // nothing here can play a sound
    pub notice: Option<String>,                          // one thing worth saying in the window, such as rules changed from outside
}
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Readings {
    pub total_mb: u64, pub used_mb: u64, pub free_mb: u64, pub memory_percent: u64, pub swap_mb: u64, pub cpu_percent: u64,
    pub gpu_percent: Option<u64>,                        // None where there's no dependable source
    pub heat: &'static str,                              // normal, warm, hot, critical or unknown
    pub pressure: &'static str,                          // normal, warning or critical
}
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)] pub enum Kind { Browser, Ai, Building, Talking, Media, Office, System, #[default] Other }
impl Kind { pub fn title(self) -> &'static str { match self { Kind::Browser => "Web", Kind::Ai => "AI", Kind::Building => "Developer", Kind::Talking => "Messages and calls", Kind::Media => "Creative", Kind::Office => "Work", Kind::System => "The system", Kind::Other => "Everything else" } } }
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AppView {
    pub name: String,                                    // also what `Act` takes
    pub memory_mb: u64, pub cpu_percent: u64, pub gpu_percent: u64, pub kind: Kind,
    pub paused: bool, pub paused_by: Option<String>,     // an agent's name, "TheGuard" in an emergency, or None for the person
    pub can_pause: bool, pub why_not: Option<String>, pub protected: bool,      // `protected`: by the person, so it can be undone
    pub exe: Option<String>,                             // for finding an icon. Never shown to agents
}
#[derive(Clone, Debug, PartialEq)] pub struct Using { pub app: String, pub uses: String, pub ai: bool }
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)] pub struct Stretch { pub app: String, pub uses: String, pub from: u64, pub to: u64 }
#[derive(Clone, Debug, PartialEq)] pub struct Used { pub app: String, pub uses: String, pub ai: bool, pub count: u64, pub last: u64 }
#[derive(Clone, Debug, PartialEq)] pub struct Report { pub title: String, pub explanation: String, pub app: String, pub times: u64, pub latest: u64, pub system: bool, pub file: String, /** Each time it happened, newest first, with its own report. */ pub each: Vec<Seen> }
#[derive(Clone, Debug, PartialEq)] pub struct Seen { pub at: u64, pub file: String }
impl Report {
    /// Only the times that fit, as a report of its own. None when it never did.
    pub fn only(&self, fits: impl Fn(u64) -> bool) -> Option<Report> { let each: Vec<Seen> = self.each.iter().filter(|s| fits(s.at)).cloned().collect(); let s = each.first()?.clone(); Some(Report { times: each.len() as u64, latest: s.at, file: s.file, each, ..self.clone() }) }
}
/// Asking one provider for its limits. `said` is how the last time went, empty when it hasn't been asked since TheGuard started.
#[derive(Clone, Debug, Default, PartialEq)] pub struct Check { pub provider: String, pub busy: bool, pub failed: bool, pub said: String }
/// One line of the record, with the same short keys as on the Mac.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Sample {
    pub t: u64, pub m: u64, pub p: u64, pub s: u64, pub c: u64, pub g: u64, pub h: u64,      // time, memory %, pressure 1/2/4, swap MB, processor %, graphics %, heat 0 to 3
    #[serde(default, skip_serializing_if = "Option::is_none")] pub a: Option<std::collections::BTreeMap<String, u64>>,      // the ten biggest apps, MB
    #[serde(default, skip_serializing_if = "Option::is_none")] pub e: Option<String>,                                        // something TheGuard said or did
}

// ---- agents, in the shape of AgentState.swift

#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub enum Turn { Running, Waiting, Held }
#[derive(Clone, Debug, PartialEq)]
pub struct AgentTurn {
    pub id: u32, pub agent: String, pub why: String, pub mb: u64, pub state: Turn,
    pub starts_in: u64, pub lasts: u64,                  // seconds from now, and for how long
    pub bid: u32, pub behind: Option<String>, pub tools: Vec<String>, pub first: bool, pub may_bid: bool,
    pub because: String,                                 // one or two sentences: why it is running or waiting
    pub paid: u32, pub waited: u64, pub seat: u32,                    // points it paid for its turn, and seconds it has been waiting for one
}
/// An agent that can bid, whether or not it is bidding now. Two sessions of one app have the same name, so `id` tells them apart. `points`: left of this hour's hundred.
#[derive(Clone, Debug, PartialEq)] pub struct Seat { pub id: u32, pub agent: String, pub points: u32, pub may_bid: bool }
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)] pub struct AgentDecision { pub t: u64, pub text: String }
/// Agents that say they are working on the same files.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)] pub struct Overlap { pub agents: Vec<String>, pub paths: Vec<String> }
/// Something TheGuard measured, in words, with what the agent said beside it.
#[derive(Clone, Debug, PartialEq)]
pub struct SignalNote {
    pub id: String, pub agent: String, pub signal: String, pub title: String, pub outcome: String, pub step: Step, pub t: u64,
    pub measured: Option<f64>, pub claimed_mb: Option<u64>, pub used_mb: Option<u64>, pub says: Option<String>, pub worth: Option<bool>,
}
#[derive(Clone, Debug, Default)]
pub struct AgentsState {
    pub families: Vec<String>, pub overlaps: Vec<Overlap>,
    pub sharing: bool, pub room_mb: u64, pub kept_free_mb: u64,
    pub by_bid: bool, pub seats: Vec<Seat>,              // whether bids count, and who is there, in the order they came
    /* decisions: newest first */ pub turns: Vec<AgentTurn>, pub decisions: Vec<AgentDecision>, pub signals: Vec<SignalNote>,
    pub more: usize, pub settled: usize,                 // `more`: signals not shown. `settled`: small ones today
    pub rubric: Option<Rubric>, pub week: Trial,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub enum AgentAct { First, Less, Hold, NeverBid }
impl AgentAct {
    pub const ALL: [AgentAct; 4] = [AgentAct::First, AgentAct::Less, AgentAct::Hold, AgentAct::NeverBid];
    pub fn title(self) -> &'static str { match self { AgentAct::First => "Put it first", AgentAct::Less => "Ask it to use less", AgentAct::Hold => "Hold it", AgentAct::NeverBid => "Never let it bid" } }
}

// ---- settings and actions

/// The same names and meanings as the Mac's. Anything missing from the file takes the value here.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)] #[serde(default, rename_all = "camelCase")]
pub struct Settings {
    pub welcomed: bool, pub open_at_login: bool,
    pub finish: String,                                  // system, black, stone, navy or rust
    pub movement: bool, pub line_sound: bool, pub sounds: bool, pub volume: f64, pub speak: bool, pub voice: String,      // marshall, kimberly or chris. Anything else means marshall
    pub grouped: bool,
    pub auto_pause: bool, pub privacy: String,           // tell me about the camera and microphone: always, first or never
    pub updates: bool, pub protected: Vec<String>,
    pub agents_share: bool, pub share_advice: bool, pub adjust_bids: bool,
    pub check_computer: bool,                            // look at this computer by itself while a window is open
    pub skills_offered: bool,                            // telling tools that were connected before there was a skill
    pub tools_offered: bool,                             // connecting the AI tools here has been offered and answered
    pub refresh: Vec<String>,                            // providers asked for their limits every half hour. Only ones the person allowed
    pub usage_reserve: u64, pub consider: Vec<String>,   // percent of a limit to go easy on, and providers agents may be told about instead
    pub agents_pause: Option<String>,                    // never, ask or tell. None until chosen, which asks
    pub keep_free: u64,                                  // percent: 10, 15 or 20; 0 is automatic
    pub turn_order: String,                              // bid or asked
    pub never_bid: Vec<String>,                          // programs whose bids don't count
}
impl Default for Settings { fn default() -> Self { Settings { welcomed: false, open_at_login: false, finish: "system".into(), movement: true, line_sound: false, sounds: true, volume: 0.7, speak: false, voice: "marshall".into(), grouped: true, auto_pause: true, privacy: "first".into(), updates: true, protected: vec![], agents_share: true, share_advice: true, adjust_bids: true, check_computer: true, tools_offered: false, skills_offered: false, refresh: vec![], usage_reserve: 10, consider: vec![], agents_pause: None, keep_free: 0, turn_order: "bid".into(), never_bid: vec![] } } }
impl Settings { pub fn agents_pause(&self) -> &str { match self.agents_pause.as_deref() { Some(x @ ("never" | "ask" | "tell")) => x, Some(_) => "never", None => "ask" } } }

/// Whether it worked, and one sentence for the person.
#[derive(Clone, Debug, PartialEq)] pub struct Done { pub ok: bool, pub message: String }
/// Everything a person can do. Each takes effect before it returns, usually within a tenth of a second, and the next `view` shows it.
pub trait Act: Send + Sync {
    fn view(&self) -> Arc<View>;
    /// Someone is looking, so take a new reading soon. Call it when a window opens, and about once a second while it shows.
    fn look(&self);
    fn pause(&self, app: &str) -> Done;
    fn resume(&self, app: &str) -> Done;
    /// Asks the app to close. The window must have asked the person first.
    fn quit_app(&self, app: &str) -> Done;
    fn protect(&self, app: &str, on: bool) -> Done;
    /// No warnings for this many minutes. Emergencies still act. 0 ends it.
    fn snooze(&self, minutes: u64);
    /// `Hold` on work that is already on hold lets it carry on. `First` and `NeverBid` turn off again the same way.
    fn agent(&self, claim: u32, act: AgentAct) -> Done;
    /// "Worth telling me" or "Not worth it", by `SignalNote::id`.
    fn judged(&self, signal: &str, worth: bool);
    /// How these rules would have done on the last seven days: (the ones in use, these). Changes nothing. `Err` says why they'd be refused.
    fn trial(&self, new: &Rubric) -> Result<(Trial, Trial), Vec<String>>;
    /// Tries them, and uses them if they're no worse. The version number is raised for you.
    fn propose(&self, new: Rubric) -> Result<Trial, Vec<String>>;
    fn settings(&self) -> Settings;
    fn set(&self, s: Settings) -> Done;
    /// The record between two moments, seconds since 1970, a minute apart.
    fn history(&self, from: u64, to: u64) -> Vec<Sample>;
    /// What each agent session was doing, about once a minute, between two moments.
    fn sessions(&self, from: u64, to: u64) -> Vec<Moment>;
    /// What each agent session last reported, as its adapter wrote it.
    fn allowances(&self) -> Vec<serde_json::Value> { crate::budgets::rows().unwrap_or_default() }
    fn reported(&self) -> Vec<serde_json::Value> { crate::health::rows().unwrap_or_default() }
    /// Brings the window a session runs in to the front. False when there is none, or the desktop doesn't let anyone ask. The window that was clicked does it itself, because only the front one may on Windows.
    fn reveal(&self, pid: u32, told: u64, folder: Option<&str>) -> bool { crate::door::open(pid, told, folder) }
    /// Asks a provider for its limits, through its own signed-in command. `keep`: and every half hour from then on, if it works.
    fn check_usage(&self, _provider: &str, _keep: bool) {}
    /// Looks at this computer now, because a person asked.
    fn look_at_computer(&self) {}
    /// Connects AI tools, or takes TheGuard out of one.
    fn tools(&self, _job: crate::tools::Job) {}
    /// Made-up work to show instead of this computer's own, for pictures and tests.
    fn made_up(&self) -> Option<(crate::insight::Work, crate::insight::Disk)> { None }
    /// The start of a report's own text.
    fn report_text(&self, file: &str) -> Option<String>;
    /// What to paste for agents that aren't connected.
    fn prompt(&self) -> &'static str { include_str!("agent-prompt.txt") }
    /// Agents installed here that can be asked, and asking one.
    fn helpers(&self) -> Vec<&'static str>;
    fn ask_helper(&self, name: &str);
    /// Opens an agent about one crash, with its report. `file` is a report's plain name.
    fn investigate(&self, name: &str, file: &str);
    fn open_new_version(&self);
    /// Looks for a new version now. The answer comes in `View::version_said` or `View::new_version`.
    fn check_version(&self) {}
    /// After `View::notice` said the rules were changed from outside: keep that change, or put things back.
    fn outside(&self, _keep: bool) -> Done { Done { ok: true, message: String::new() } }
    /// What TheGuard has to say, in no order. `answer` takes the button's id, or "gone" when news left by itself. `seq` says which words were answered.
    fn notices(&self) -> Vec<Notice> { vec![] }
    fn answer(&self, _id: u64, _seq: u64, _what: &str) {}
    /// Everything said since midnight, newest first.
    fn earlier(&self) -> Vec<(u64, String)> { vec![] }
    /// Plays one of the sounds, or a voice, for someone choosing.
    fn hear(&self, _what: &str) {}
    fn feedback(&self) -> Arc<feedback::Shown> { Arc::default() }
    fn report(&self, _a: feedback::Ask) -> Done { Done { ok: true, message: String::new() } }
    /// What will start again if TheGuard quits. Empty means it can just go.
    fn held(&self) -> Vec<String>;
    /// Lets go of everything and ends. The window has already asked, if `held` wasn't empty.
    fn quit(&self);
}
