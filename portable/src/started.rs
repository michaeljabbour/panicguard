//! Which agent started a container. Docker's own service starts it, so it is never the agent's child, and `family` can't see it.
//! What counts is one of the agent's own `docker` commands running while the container was made. A quick one can come and go between two looks, so a
//! container made during an agent's claim also counts if that claim says it uses Docker, or if the container was set up in a folder the agent works in.
//! If more than one agent could have, nobody is named, because blaming the wrong one is worse. What can be missed: a quick `docker run` of something
//! that has nothing to do with the folder. It counts as other memory in use, as everything did before.
//!
//! This only ever fills room an agent has already claimed. It is never a reason to hold anyone's work: that would free nothing here.
//! The same rules are in `Sources/TheGuardCore/Agents/Started.swift`.
use crate::family::{Id, Key};
use std::{collections::{BTreeMap, HashMap}, path::{Path, PathBuf}};

/// One container that was listed: its number, when it was made, and what it holds in MB, if that was asked.
pub type Listed = (String, u64, Option<u64>);
/// An agent with a running claim: since when, whether the claim names Docker, and the folders it and what it started work in.
pub struct Claiming { pub by: Key, pub since: u64, pub names: bool, pub folders: Vec<PathBuf> }
/// What an agent's containers hold: when each was made, and how many MB.
pub type Boxed = BTreeMap<Key, Vec<(u64, u64)>>;
/// A command can pull an image first, but one left open for hours, such as `docker logs -f`, says nothing about what someone else starts.
const LONGEST: u64 = 120;
#[derive(Default)] pub struct Started { commands: HashMap<(Key, Id), (u64, u64)>, whose: HashMap<String, Option<Key>>, looked: u64, asked: u64, asking: bool, any: bool }
impl Started {
    /// The `docker` commands of agents that are running now. Each may have begun at any time since the look before.
    pub fn saw(&mut self, now: u64, commands: impl IntoIterator<Item = (Key, Id)>) {
        let from = self.looked.max(now.saturating_sub(5)); for c in commands { self.commands.entry(c).or_insert((from, now)).1 = now } self.commands.retain(|_, c| now.saturating_sub(c.1) < LONGEST); self.looked = now;
    }
    /// Time to ask the engine? Without an agent that has a claim or uses Docker, never. Says yes once, until `took`.
    pub fn due(&mut self, now: u64, claims: bool) -> bool {
        let fresh = self.commands.values().any(|c| now.saturating_sub(c.1) < 10); if self.asking || !(fresh || claims || self.any || !self.commands.is_empty()) || now.saturating_sub(self.asked) < if fresh { 2 } else { 5 } { return false } self.asked = now; self.asking = true; true
    }
    /// An answer is kept, so it can't move from one agent to another. `places` are the folders a container was set up in.
    pub fn whose(&mut self, id: &str, made: u64, places: &[String], claims: &[Claiming], now: u64) -> Option<Key> {
        if let Some(k) = self.whose.get(id) { return *k }
        let one = |v: &mut dyn Iterator<Item = Key>| { let mut v: Vec<Key> = v.collect(); v.sort(); v.dedup(); v }; let mut k = one(&mut self.commands.iter().filter(|(_, c)| made + 1 >= c.0 && made <= (c.1 + 1).min(c.0 + LONGEST)).map(|(c, _)| c.0));
        if k.is_empty() { k = one(&mut claims.iter().filter(|c| made + 1 >= c.since && (c.names || c.folders.iter().any(|f| places.iter().any(|p| Path::new(p).starts_with(f))))).map(|c| c.by)) } let k = if k.len() == 1 { Some(k[0]) } else { None };
        if k.is_some() || now.saturating_sub(made) > 10 { self.whose.insert(id.into(), k); } k      // the command may not have been seen yet
    }
    pub fn took(&mut self, all: &[Listed]) -> Boxed {
        self.asking = false; self.whose.retain(|id, _| all.iter().any(|c| c.0 == *id)); let mut out = Boxed::new(); for (id, made, mb) in all { if let (Some(Some(k)), Some(mb)) = (self.whose.get(id), mb) { out.entry(*k).or_default().push((*made, *mb)) } } self.any = !out.is_empty(); out
    }
}
/// Docker's own commands. `docker-compose` is also what `docker compose` runs.
pub fn is_command(file: &Path) -> bool { ["docker", "docker-compose", "com.docker.cli"].contains(&file.file_name().and_then(|n| n.to_str()).map(|n| n.strip_suffix(".exe").unwrap_or(n).to_lowercase()).unwrap_or_default().as_str()) }
/// A folder says whose something is only if it's a place for one piece of work: not a whole disk, a home folder or what holds one.
pub fn tells(f: &Path, home: &Path) -> bool { f.is_absolute() && !home.starts_with(f) && f.components().count() > 3 }
/// Does a claim say it uses Docker? Agents write what they like.
pub fn names_it(uses: &[String]) -> bool { uses.iter().any(|u| u.to_lowercase().starts_with("docker")) }

#[cfg(test)] mod tests {
    use super::*;
    fn c(by: Key, since: u64, names: bool, f: &[&str]) -> Claiming { Claiming { by, since, names, folders: f.iter().map(PathBuf::from).collect() } }
    #[test] fn the_agent_whose_command_made_it() {
        let mut s = Started::default(); s.saw(100, []); s.saw(101, [(1, (7, 7))]); s.saw(102, []);
        assert_eq!(s.whose("a", 101, &[], &[], 102), Some(1)); assert_eq!(s.whose("old", 50, &[], &[], 102), None); assert_eq!(s.whose("later", 110, &[], &[], 111), None);
        s.saw(120, [(1, (8, 8)), (2, (9, 9))]); assert_eq!(s.whose("both", 120, &[], &[], 121), None, "it could be either"); assert_eq!(s.whose("a", 120, &[], &[], 121), Some(1), "an answer stays");
        for t in 121..400 { s.saw(t, [(1, (8, 8))]) } assert_eq!(s.whose("person", 390, &[], &[], 400), None, "a command left open says nothing");
    }
    #[test] fn a_claim_that_names_docker_counts_too() {
        let mut s = Started::default(); assert_eq!(s.whose("a", 100, &[], &[c(3, 99, true, &[]), c(5, 99, false, &[])], 101), Some(3)); assert_eq!(s.whose("b", 80, &[], &[c(3, 99, true, &[]), c(5, 99, false, &[])], 101), None, "made before the claim"); assert_eq!(s.whose("c", 100, &[], &[c(3, 99, true, &[]), c(4, 99, true, &[])], 101), None);
        s.saw(100, [(4, (1, 1))]); assert_eq!(s.whose("d", 100, &[], &[c(3, 99, true, &[]), c(5, 99, false, &[])], 101), Some(4), "a command says more than a claim"); assert!(names_it(&["docker-compose".into()]) && !names_it(&["simulator".into()]));
    }
    #[test] fn a_folder_the_agent_works_in_counts_too() {
        let mut s = Started::default(); let at = |f: &str| vec![f.to_string()]; let all = [c(1, 99, false, &["/home/me/dev/shop"]), c(2, 99, false, &["/home/me/dev/shopping"])];
        assert_eq!(s.whose("a", 100, &at("/home/me/dev/shop/api"), &all, 101), Some(1)); assert_eq!(s.whose("b", 80, &at("/home/me/dev/shop"), &all, 101), None, "it was there before"); assert_eq!(s.whose("c", 100, &at("/home/me/dev"), &all, 101), None); assert_eq!(s.whose("d", 100, &[], &all, 101), None);
        #[cfg(not(windows))] let (home, v) = ("/home/me", [("/", false), ("/home", false), ("/home/me", false), ("/var/run", false), ("/home/me/dev", true), ("dev/a/b/c", false)]);
        #[cfg(windows)] let (home, v) = (r"C:\Users\me", [(r"C:\", false), (r"C:\Users", false), (r"C:\Users\me", false), (r"C:\dev\shop", true), (r"C:\Users\me\dev", true), (r"dev\a\b\c", false)]);
        for (f, y) in v { assert_eq!(tells(Path::new(f), Path::new(home)), y, "{f}") }
    }
    #[test] fn a_command_not_seen_yet_can_still_be_found() { let mut s = Started::default(); assert_eq!(s.whose("a", 100, &[], &[], 100), None); s.saw(101, [(1, (7, 7))]); assert_eq!(s.whose("a", 100, &[], &[], 101), Some(1)); }
    #[test] fn it_asks_only_while_an_agent_uses_docker() {
        let mut s = Started::default(); assert!(!s.due(10, false)); assert!(s.due(10, true) && !s.due(20, true), "one at a time"); assert!(s.took(&[]).is_empty()); assert!(!s.due(30, false));
        s.saw(100, [(1, (7, 7))]); assert!(s.due(100, false)); s.whose("a", 100, &[], &[], 100); assert_eq!(s.took(&[("a".into(), 100, Some(512)), ("b".into(), 100, None)]), Boxed::from([(1, vec![(100, 512)])])); assert!(!s.due(101, false) && s.due(102, false)); s.took(&[]);
        s.saw(300, []); assert!(!s.due(300, false), "nothing of theirs is left");
    }
    #[test] fn docker_by_its_file() { for (f, y) in [("/usr/bin/docker", true), ("/x/cli-plugins/docker-compose", true), ("docker.exe", true), ("/usr/bin/dockerd", false), ("/usr/bin/bash", false)] { assert_eq!(is_command(Path::new(f)), y, "{f}") } }
}
