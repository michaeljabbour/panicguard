//! Between the guard and a window: a line of JSON each way at a time, over the pipes the guard started it with. Nobody else can join in, and either end closing ends both.
use super::{Tab, Which};
use crate::{feedback, notices::{self, Notice}, rubric::{Rubric, Step, Trial}, state::*, tools::Job};
use serde_json::{json, Value};
use std::{collections::HashMap, io::{BufRead, BufReader, Write}, process::{Child, ChildStdin, Command, Stdio}, sync::{atomic::{AtomicBool, AtomicU64, Ordering::SeqCst}, mpsc::{channel, Receiver, Sender}, Arc, Mutex, OnceLock}, thread, time::{Duration, Instant}};

// ---- the shapes in state.rs, as JSON and back. A field added there and not here won't compile.

trait Wire: Sized { fn out(&self) -> Value; fn back(v: &Value) -> Option<Self>; }
macro_rules! plain { ($($t:ty),*) => { $(impl Wire for $t { fn out(&self) -> Value { json!(self) } fn back(v: &Value) -> Option<Self> { serde_json::from_value(v.clone()).ok() } })* } }
macro_rules! shape { ($t:ident { $($f:ident),* }) => { impl Wire for $t { fn out(&self) -> Value { let $t { $($f),* } = self; json!({ $(stringify!($f): $f.out()),* }) } fn back(v: &Value) -> Option<Self> { Some($t { $($f: Wire::back(&v[stringify!($f)])?),* }) } } } }
macro_rules! choice { ($t:ident { $($c:ident),* }) => { impl Wire for $t { fn out(&self) -> Value { json!(match self { $($t::$c => stringify!($c)),* }) } fn back(v: &Value) -> Option<Self> { $(if v == stringify!($c) { return Some($t::$c) })* None } } } }
plain!(String, bool, u32, u64, usize, f64, Step, Rubric, Sample, crate::sessions::Moment, AgentDecision, Overlap, Settings, Notice, crate::check::Seen, crate::tools::Tools, feedback::Shown, feedback::Ask);
impl<T: Wire> Wire for Vec<T> { fn out(&self) -> Value { Value::Array(self.iter().map(Wire::out).collect()) } fn back(v: &Value) -> Option<Self> { v.as_array()?.iter().map(Wire::back).collect() } }
impl<T: Wire> Wire for Option<T> { fn out(&self) -> Value { self.as_ref().map_or(Value::Null, Wire::out) } fn back(v: &Value) -> Option<Self> { if v.is_null() { Some(None) } else { T::back(v).map(Some) } } }
impl<T: Wire> Wire for Arc<T> { fn out(&self) -> Value { (**self).out() } fn back(v: &Value) -> Option<Self> { T::back(v).map(Arc::new) } }
impl Wire for &'static str { fn out(&self) -> Value { json!(self) } fn back(v: &Value) -> Option<Self> { let s = v.as_str()?; ["normal", "warm", "hot", "critical", "unknown", "warning"].into_iter().find(|x| *x == s).or(Some("")) } }
choice!(Level { Fine, Strained, Critical }); choice!(Kind { Browser, Ai, Building, Talking, Media, Office, System, Other }); choice!(Turn { Running, Waiting, Held }); choice!(AgentAct { First, Less, Hold, NeverBid });
shape!(Readings { total_mb, used_mb, free_mb, memory_percent, swap_mb, cpu_percent, gpu_percent, heat, pressure }); shape!(AppView { name, memory_mb, cpu_percent, gpu_percent, kind, paused, paused_by, can_pause, why_not, protected, exe });
shape!(Using { app, uses, ai }); plain!(Stretch); shape!(Used { app, uses, ai, count, last }); shape!(Report { title, explanation, app, times, latest, system, file, each }); shape!(Seen { at, file }); shape!(Trial { caught, missed, false_alarms }); shape!(Done { ok, message });
shape!(AgentTurn { id, agent, why, mb, state, starts_in, lasts, bid, behind, tools, first, may_bid, because, paid, waited, seat }); shape!(Seat { id, agent, points, may_bid }); shape!(SignalNote { id, agent, signal, title, outcome, step, t, measured, claimed_mb, used_mb, says, worth });
shape!(AgentsState { families, overlaps, sharing, room_mb, kept_free_mb, by_bid, seats, turns, decisions, signals, more, settled, rubric, week }); shape!(View { time, level, headline, now, apps, privacy, today, stretches, agents, history, reports, snoozed_until, new_version, version_said, computer, tools, checks, silent, notice }); shape!(Check { provider, busy, failed, said });

// ---- the guard's end

struct Window { child: Child, to: Arc<Mutex<ChildStdin>>, shown: Arc<AtomicBool> }
static ACT: OnceLock<Arc<dyn Act>> = OnceLock::new();
static OPEN: Mutex<Option<HashMap<&'static str, Window>>> = Mutex::new(None);
/// False once a window couldn't open here: no display, a remote session, no graphics. The plain menu does everything instead.
static ABLE: AtomicBool = AtomicBool::new(true);
#[cfg(feature = "pictures")] pub static SHOWN: AtomicBool = AtomicBool::new(false);
static LEAVING: AtomicBool = AtomicBool::new(false);
/// Clicking the icon takes the focus from the panel, which closes it. Without this the same click would open it again.
static CLOSED: Mutex<Option<Instant>> = Mutex::new(None);
fn kind(w: Which) -> &'static str { match w { Which::Panel => "panel", Which::Console(_) => "console", Which::Welcome => "welcome", Which::Notices => "notices" } }
fn page(w: Which) -> &'static str { match w { Which::Console(Tab::Agents) => "agents", Which::Console(Tab::Bids) => "bids", Which::Console(Tab::Computer) => "computer", Which::Console(Tab::History) => "history", Which::Console(Tab::Settings) => "settings", Which::Console(Tab::Now) => "now", _ => "" } }
pub fn which(k: &str, p: &str) -> Which { match k { "console" => Which::Console(match p { "agents" => Tab::Agents, "bids" | "turns" => Tab::Bids, "computer" => Tab::Computer, "history" | "reports" => Tab::History, "settings" => Tab::Settings, _ => Tab::Now }), "welcome" => Which::Welcome, "notices" => Which::Notices, _ => Which::Panel } }

/// The guard calls this once, when it can answer. On the very first run it opens the welcome.
pub fn serve(act: Arc<dyn Act>) { let first = !act.settings().welcomed; if ACT.set(act).is_ok() && first && !crate::desk::quiet() { open(Which::Welcome, None); } }
pub fn able() -> bool { ABLE.load(SeqCst) && ACT.get().is_some() && (!cfg!(target_os = "linux") || ["DISPLAY", "WAYLAND_DISPLAY"].iter().any(|v| std::env::var_os(v).is_some_and(|x| !x.is_empty()))) }
/// Opens a window, or closes the panel if it is already open, as clicking the icon twice should. `at` is where the icon is, in the screen's own pixels: left, top, width, height.
pub fn open(w: Which, at: Option<[i32; 4]>) -> bool { open_page(w, at, page(w)) }
/// Is it open, and has it been seen yet?
pub fn state(w: Which) -> Option<bool> { let mut all = OPEN.lock().unwrap(); let x = all.as_mut()?.get_mut(kind(w))?; if x.child.try_wait().is_ok_and(|s| s.is_none()) { Some(x.shown.load(SeqCst)) } else { None } }
/// `page` is where to start in it, or what to do if it's open already.
pub fn open_page(w: Which, at: Option<[i32; 4]>, page: &str) -> bool {
    let Some(act) = ACT.get().cloned() else { return false }; if !able() { return false } if w == Which::Panel && CLOSED.lock().unwrap().is_some_and(|t| t.elapsed() < Duration::from_millis(350)) { return true } let mut all = OPEN.lock().unwrap(); let all = all.get_or_insert_with(HashMap::new); all.retain(|_, w| w.child.try_wait().is_ok_and(|s| s.is_none()));
    if let Some(x) = all.get(kind(w)) { let m = if w == Which::Panel { json!({"close": true}) } else { json!({"page": page}) }; let_front(&x.child); if send(&x.to, &m) { return true } }
    let Ok(exe) = std::env::current_exe() else { return false }; let mut c = Command::new(exe); c.args(["--window", kind(w), "--page", page]).stdin(Stdio::piped()).stdout(Stdio::piped()); if let Some(a) = at { c.args(["--at", &a.map(|x| x.to_string()).join(",")]); }
    #[cfg(windows)] { use std::os::windows::process::CommandExt; c.creation_flags(0x0800_0000 /* no console window */); }
    let Ok(mut child) = c.spawn() else { return false }; let (Some(to), Some(from)) = (child.stdin.take(), child.stdout.take()) else { return false }; let (to, pid) = (Arc::new(Mutex::new(to)), child.id()); let seen = Arc::new(AtomicBool::new(false)); let_front(&child);
    { let (to, act) = (to.clone(), act.clone()); thread::spawn(move || if w == Which::Notices { say_notices(&to, &*act) } else { tell(&to, &*act) }); } { let (to, seen) = (to.clone(), seen.clone()); thread::spawn(move || { let mut shown = false; for l in BufReader::new(from).lines().map_while(Result::ok) { if let Ok(m) = serde_json::from_str::<Value>(&l) { if m["shown"] == true { shown = true; seen.store(true, SeqCst); #[cfg(feature = "pictures")] SHOWN.store(true, SeqCst); } answer(&m, &to, &*act, at) } } if w == Which::Panel { *CLOSED.lock().unwrap() = Some(Instant::now()) }
        let gone = OPEN.lock().unwrap().as_mut().and_then(|a| if a.get(kind(w)).is_some_and(|x| x.child.id() == pid) { a.remove(kind(w)) } else { None }); let well = gone.is_none_or(|mut x| x.child.wait().is_ok_and(|s| s.success())); if !shown && !well && !LEAVING.load(SeqCst) { ABLE.store(false, SeqCst) } }); }
    all.insert(kind(w), Window { child, to, shown: seen }); true
}
/// Windows lets only the program in front bring another there, unless that one says it may.
fn let_front(_c: &Child) { #[cfg(windows)] unsafe { windows_sys::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow(_c.id()); } }
/// Everything closes with the guard.
pub fn close_all() { LEAVING.store(true, SeqCst); let all = OPEN.lock().unwrap().take(); if let Some(all) = all { for (_, mut w) in all { send(&w.to, &json!({"close": true})); for _ in 0..10 { if w.child.try_wait().is_ok_and(|s| s.is_some()) { break } thread::sleep(Duration::from_millis(20)) } w.child.kill().ok(); w.child.wait().ok(); } } }
fn send(to: &Mutex<ChildStdin>, m: &Value) -> bool { let mut o = to.lock().unwrap(); writeln!(o, "{m}").and_then(|_| o.flush()).is_ok() }
/// What it looks like now, about once a second for as long as the window is there. The long lists go only when they have changed.
fn tell(to: &Mutex<ChildStdin>, act: &dyn Act) {
    let mut told = None::<Arc<feedback::Shown>>; let mut used = None::<Arc<Vec<Stretch>>>; let (mut last, mut seen, mut newest, mut set, mut reps): (Option<Arc<View>>, _, _, _, Option<Arc<Vec<Report>>>) = (None, None::<Arc<Vec<Sample>>>, 0, None, None);
    loop {
        act.look(); let v = act.view(); let s = act.settings(); let f = act.feedback(); if told.as_ref().is_none_or(|x| !Arc::ptr_eq(x, &f)) { if !send(to, &json!({"feedback": f.out()})) { return } told = Some(f) }
        if last.as_ref().is_none_or(|l| !Arc::ptr_eq(l, &v)) || set.as_ref() != Some(&s) {
            let mut m = json!({"set": s.out(), "helpers": act.helpers(), "held": act.held()}); let slim = View { history: Default::default(), reports: Default::default(), stretches: Default::default(), ..(*v).clone() }; m["view"] = slim.out();
            if seen.as_ref().is_none_or(|h| !Arc::ptr_eq(h, &v.history)) { m["more"] = Value::Array(v.history.iter().filter(|x| x.t > newest).map(Wire::out).collect()); newest = v.history.last().map_or(0, |x| x.t); seen = Some(v.history.clone()) } if reps.as_ref().is_none_or(|h| !Arc::ptr_eq(h, &v.reports)) { m["reports"] = v.reports.out(); reps = Some(v.reports.clone()) } if used.as_ref().is_none_or(|h| !Arc::ptr_eq(h, &v.stretches)) { m["stretches"] = v.stretches.out(); used = Some(v.stretches.clone()) }
            if !send(to, &m) { return } last = Some(v); set = Some(s);
        } else if !send(to, &json!({})) { return }
        thread::sleep(Duration::from_secs(1));
    }
}
/// The notices go the moment they change, and nothing else is asked for on their account.
fn say_notices(to: &Mutex<ChildStdin>, act: &dyn Act) {
    let v = act.view(); let slim = View { history: Default::default(), reports: Default::default(), stretches: Default::default(), agents: Default::default(), ..(*v).clone() }; let mut m = json!({"set": act.settings().out(), "helpers": [], "held": [], "view": slim.out()}); let (mut seen, mut was) = (0, None);
    loop { let s = act.settings(); let now = (act.notices(), act.earlier(), s.clone()); if was.as_ref() != Some(&now) { m["notes"] = now.0.out(); m["earlier"] = json!(now.1); m["set"] = s.out(); if !send(to, &m) { return } m = json!({}); was = Some(now) } else if !send(to, &json!({})) { return } notices::changed(&mut seen, Duration::from_secs(1)); }
}
fn answer(m: &Value, to: &Mutex<ChildStdin>, act: &dyn Act, at: Option<[i32; 4]>) {
    if let Some(k) = m["open"].as_str() { let p = m["page"].as_str().unwrap_or("").to_string(); let w = which(k, &p); thread::spawn(move || { open_page(w, at, &p); }); return }
    let (Some(id), Some(call)) = (m["id"].as_u64(), m["call"].as_str()) else { return }; let a = &m["a"]; let s = || a[0].as_str().unwrap_or(""); let n = |i: usize| a[i].as_u64().unwrap_or(0); let on = a[1] == true; let no = || Done { ok: false, message: "That couldn\u{2019}t be read.".into() };
    let r = match call { "pause" => act.pause(s()).out(), "resume" => act.resume(s()).out(), "quit_app" => act.quit_app(s()).out(), "protect" => act.protect(s(), on).out(), "snooze" => { act.snooze(n(0)); Value::Null } "agent" => AgentAct::back(&a[1]).map_or_else(no, |x| act.agent(n(0) as u32, x)).out(),
        "judged" => { act.judged(s(), on); Value::Null } "trial" => match Rubric::back(&a[0]).map(|r| act.trial(&r)) { Some(Ok((x, y))) => json!([x.out(), y.out()]), Some(Err(e)) => json!({"no": e}), None => json!({"no": []}) }, "propose" => match Rubric::back(&a[0]).map(|r| act.propose(r)) { Some(Ok(t)) => t.out(), Some(Err(e)) => json!({"no": e}), None => json!({"no": []}) },
        "set" => Settings::back(&a[0]).map_or_else(no, |x| act.set(x)).out(), "history" => act.history(n(0), n(1)).out(), "sessions" => act.sessions(n(0), n(1)).out(), "report_text" => act.report_text(s()).out(), "ask" => { if let Some(h) = act.helpers().into_iter().find(|h| *h == s()) { act.ask_helper(h) } Value::Null } "investigate" => { let f = a[1].as_str().unwrap_or(""); if let Some(h) = act.helpers().into_iter().find(|h| *h == s()) { act.investigate(h, f) } Value::Null } "version" => { act.open_new_version(); Value::Null } "check_version" => { act.check_version(); Value::Null } "computer" => { act.look_at_computer(); Value::Null } "tools" => { let n = || s().to_string(); act.tools(if a[1] == "repair" { Job::Repair } else if on { Job::Remove(n()) } else { Job::Connect(Some(n()).filter(|n| !n.is_empty())) }); Value::Null } "outside" => act.outside(a[0] == true).out(), "quit" => { act.quit(); Value::Null }
        "answer" => { act.answer(n(0), n(1), a[2].as_str().unwrap_or("gone")); Value::Null } "hear" => { act.hear(s()); Value::Null } "usage" => { act.check_usage(s(), on); Value::Null } "report" => feedback::Ask::back(&a[0]).map_or_else(no, |x| act.report(x)).out(), _ => return };
    let v = act.view(); let slim = View { history: Default::default(), reports: Default::default(), stretches: Default::default(), ..(*v).clone() }; let mut m = json!({"id": id, "is": r, "view": slim.out(), "set": act.settings().out(), "held": act.held()}); if call == "report" { m["feedback"] = act.feedback().out() } if call == "answer" { m["notes"] = act.notices().out() } send(to, &m);      // so the window shows it straight away
}

// ---- the window's end

/// The guard, as seen from a window. Asking waits for the answer; looking never does.
#[derive(Default)] pub struct Far { notes: Mutex<Vec<Notice>>, earlier: Mutex<Vec<(u64, String)>>, feedback: Mutex<Arc<feedback::Shown>>, view: Mutex<Arc<View>>, set: Mutex<Settings>, helpers: Mutex<Vec<&'static str>>, held: Mutex<Vec<String>>, next: AtomicU64, waiting: Mutex<HashMap<u64, Sender<Value>>> }
pub enum News { Fresh, Page(String), Close }
impl Far {
    /// Reads until the guard goes away, and calls `news` on the reading thread.
    pub fn start(news: impl Fn(News) + Send + 'static) -> (Arc<Far>, Receiver<()>) {
        let f = Arc::new(Far::default()); let (tx, rx) = channel(); let me = f.clone();
        thread::spawn(move || { for l in std::io::stdin().lock().lines().map_while(Result::ok) { let Ok(m) = serde_json::from_str::<Value>(&l) else { continue }; if me.take(&m) { tx.send(()).ok(); news(News::Fresh) } if let Some(p) = m["page"].as_str() { news(News::Page(p.into())) } if m["close"] == true { news(News::Close) } } news(News::Close) }); (f, rx)
    }
    fn take(&self, m: &Value) -> bool {
        let mut more = false; if let Some(n) = Vec::back(&m["notes"]) { *self.notes.lock().unwrap() = n; more = true } if let Ok(e) = serde_json::from_value(m["earlier"].clone()) { *self.earlier.lock().unwrap() = e } if let Some(f) = Arc::back(&m["feedback"]) { *self.feedback.lock().unwrap() = f; more = true }
        if let Some(s) = Settings::back(&m["set"]).filter(|_| !m["set"].is_null()) { *self.set.lock().unwrap() = s } if let Some(h) = m["held"].as_array() { *self.held.lock().unwrap() = h.iter().filter_map(|x| x.as_str().map(String::from)).collect() }
        if let Some(h) = m["helpers"].as_array() { let mut have = self.helpers.lock().unwrap(); if have.len() != h.len() || have.iter().zip(h).any(|(a, b)| b != a) { *have = h.iter().filter_map(|x| x.as_str()).map(|s| &*Box::leak(s.to_string().into_boxed_str())).collect() } }      // a handful of names, once
        let fresh = View::back(&m["view"]).map(|mut v| { let mut now = self.view.lock().unwrap(); v.reports = Vec::back(&m["reports"]).map_or_else(|| now.reports.clone(), Arc::new); v.stretches = Vec::back(&m["stretches"]).map_or_else(|| now.stretches.clone(), Arc::new); v.history = match m["more"].as_array().filter(|l| !l.is_empty()) { Some(l) => { let from = v.time.saturating_sub(86_400 + 600); Arc::new(now.history.iter().filter(|s| s.t >= from).cloned().chain(l.iter().filter_map(Sample::back)).collect()) } None => now.history.clone() }; *now = Arc::new(v) }).is_some();
        if let Some(tx) = m["id"].as_u64().and_then(|i| self.waiting.lock().unwrap().remove(&i)) { tx.send(m["is"].clone()).ok(); } fresh || more
    }
    fn call(&self, what: &str, a: Value) -> Value { let id = self.next.fetch_add(1, SeqCst); let (tx, rx) = channel(); self.waiting.lock().unwrap().insert(id, tx); say(&json!({"id": id, "call": what, "a": a})); rx.recv_timeout(Duration::from_secs(4)).unwrap_or(Value::Null) }
    fn done(&self, what: &str, a: Value) -> Done { Done::back(&self.call(what, a)).unwrap_or(Done { ok: false, message: "TheGuard didn\u{2019}t answer. Look again in a moment.".into() }) }
}
pub fn say(m: &Value) { let mut o = std::io::stdout().lock(); let _ = writeln!(o, "{m}").and_then(|_| o.flush()); }
pub fn say_open(w: Which) { say(&json!({"open": kind(w), "page": page(w)})) }
pub fn say_feedback(p: &str) { say(&json!({"open": "console", "page": format!("feedback {p}")})) }
fn verdict(v: &Value) -> Option<Vec<String>> { v["no"].as_array().map(|l| l.iter().filter_map(|x| x.as_str().map(String::from)).collect()) }
impl Act for Far {
    fn view(&self) -> Arc<View> { self.view.lock().unwrap().clone() } fn look(&self) {} fn settings(&self) -> Settings { self.set.lock().unwrap().clone() } fn helpers(&self) -> Vec<&'static str> { self.helpers.lock().unwrap().clone() } fn held(&self) -> Vec<String> { self.held.lock().unwrap().clone() }
    fn pause(&self, n: &str) -> Done { self.done("pause", json!([n])) } fn resume(&self, n: &str) -> Done { self.done("resume", json!([n])) } fn quit_app(&self, n: &str) -> Done { self.done("quit_app", json!([n])) } fn protect(&self, n: &str, on: bool) -> Done { self.done("protect", json!([n, on])) }
    fn snooze(&self, m: u64) { self.call("snooze", json!([m])); } fn agent(&self, id: u32, a: AgentAct) -> Done { self.done("agent", json!([id, a.out()])) } fn judged(&self, s: &str, w: bool) { self.call("judged", json!([s, w])); }
    fn trial(&self, r: &Rubric) -> Result<(Trial, Trial), Vec<String>> { let v = self.call("trial", json!([r])); match verdict(&v) { Some(e) => Err(e), None => Trial::back(&v[0]).zip(Trial::back(&v[1])).ok_or(vec!["It couldn\u{2019}t be tried just now.".into()]) } }
    fn propose(&self, r: Rubric) -> Result<Trial, Vec<String>> { let v = self.call("propose", json!([r])); match verdict(&v) { Some(e) => Err(e), None => Trial::back(&v).ok_or(vec!["It couldn\u{2019}t be tried just now.".into()]) } }
    fn set(&self, s: Settings) -> Done { let d = self.done("set", json!([s])); if d.ok { *self.set.lock().unwrap() = s } d } fn history(&self, a: u64, b: u64) -> Vec<Sample> { Vec::back(&self.call("history", json!([a, b]))).unwrap_or_default() } fn sessions(&self, a: u64, b: u64) -> Vec<crate::sessions::Moment> { Vec::back(&self.call("sessions", json!([a, b]))).unwrap_or_default() } fn report_text(&self, f: &str) -> Option<String> { self.call("report_text", json!([f])).as_str().map(String::from) }
    fn notices(&self) -> Vec<Notice> { self.notes.lock().unwrap().clone() } fn earlier(&self) -> Vec<(u64, String)> { self.earlier.lock().unwrap().clone() } fn hear(&self, n: &str) { self.call("hear", json!([n])); } fn check_usage(&self, p: &str, keep: bool) { self.call("usage", json!([p, keep])); }
    fn look_at_computer(&self) { self.call("computer", json!([])); } fn tools(&self, j: Job) { match j { Job::Look => {} Job::Connect(n) => { self.call("tools", json!([n, false])); } Job::Remove(n) => { self.call("tools", json!([n, true])); } Job::Repair => { self.call("tools", json!(["", "repair"])); } } }
    fn answer(&self, id: u64, seq: u64, what: &str) { self.notes.lock().unwrap().retain(|n| n.id != id || n.seq != seq); self.call("answer", json!([id, seq, what])); }
    fn feedback(&self) -> Arc<feedback::Shown> { self.feedback.lock().unwrap().clone() } fn report(&self, a: feedback::Ask) -> Done { self.done("report", json!([a])) }
    fn ask_helper(&self, n: &str) { self.call("ask", json!([n])); } fn investigate(&self, n: &str, f: &str) { self.call("investigate", json!([n, f])); } fn open_new_version(&self) { self.call("version", json!([])); } fn check_version(&self) { self.call("check_version", json!([])); } fn outside(&self, keep: bool) -> Done { self.done("outside", json!([keep])) } fn quit(&self) { self.call("quit", json!([])); }
}

#[cfg(test)] mod tests {
    use super::*; use crate::ui::{demo::{Demo, Scene}, finish::Os};
    #[test] fn everything_survives_the_trip() { let v = Demo::new(Scene::Strain, Os::Windows).view(); let t = v.out().to_string(); let b = View::back(&serde_json::from_str(&t).unwrap()).unwrap(); assert_eq!(format!("{b:?}"), format!("{v:?}")); }
    #[test] fn notices_and_reports_arrive_too() {
        let f = Far::default(); let n = Notice::new(notices::Sort::Asks, "k", "Codex wants to pause Music", "It says: \u{201c}A build\u{201d}").buttons(&[("yes", "Pause"), ("no", "Don\u{2019}t allow")], "no", "no"); let s = feedback::Shown { looking: feedback::Looking::Unreachable, ..Default::default() };
        assert!(f.take(&serde_json::from_str(&json!({"notes": vec![n.clone()].out(), "earlier": [[5, "Music is paused"]], "feedback": Arc::new(s.clone()).out()}).to_string()).unwrap())); assert_eq!((f.notices(), f.earlier(), (*f.feedback()).clone()), (vec![n], vec![(5, "Music is paused".into())], s)); assert!(f.take(&json!({"notes": []}))); assert!(f.notices().is_empty() && f.earlier().len() == 1);
    }
    #[test] fn who_watched_is_sent_when_it_changes() { let f = Far::default(); let mut v = (*Demo::new(Scene::Calm, Os::Windows).view()).clone(); let all = std::mem::take(&mut v.stretches); assert!(all.iter().any(|s| s.uses == "camera")); f.take(&json!({"view": v.out(), "stretches": all.out()})); f.take(&json!({"view": v.out()})); assert_eq!(*f.view().stretches, *all); }
    #[test] fn history_is_sent_once_and_added_to() {
        let (f, _rx) = (Far::default(), ()); let mut v = (*Demo::new(Scene::Calm, Os::Linux).view()).clone(); let all = std::mem::take(&mut v.history); let (a, b) = all.split_at(all.len() - 2);
        assert!(f.take(&json!({"view": v.out(), "more": a.iter().map(Wire::out).collect::<Vec<_>>()}))); assert!(f.take(&json!({"view": v.out()}))); assert_eq!(f.view().history.len(), a.len()); f.take(&json!({"view": v.out(), "more": b.iter().map(Wire::out).collect::<Vec<_>>(), "helpers": ["Codex"]})); assert_eq!(*f.view().history, *all); assert_eq!(f.helpers(), ["Codex"]); assert!(!f.take(&json!({})));
    }
}
