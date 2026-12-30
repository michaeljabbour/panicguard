//! The files and folders an agent says it is working on. They are worked out beside the agent that asks, so the guard never looks in anyone's folders.
//! The same rules are in `Sources/TheGuardCore/Agents/WorkFiles.swift`.
use serde_json::{json, Value};
use std::path::{Component, Path, PathBuf};

pub const MOST: usize = 32; const LONGEST: usize = 1_000;      // paths, bytes
/// `root` is the git worktree it is in, or empty outside git. `path` is inside that worktree, and empty for all of it.
#[derive(Clone, Debug, PartialEq, Eq)] pub struct WorkFile { root: String, path: String, key: String }
impl WorkFile {
    pub fn new(root: &str, path: &str) -> Option<WorkFile> {
        if root.len() + path.len() > LONGEST { return None }
        // Windows and Macs rarely tell capitals apart. Linux does.
        let fold = |s: &str| if cfg!(any(windows, target_os = "macos")) { s.to_lowercase() } else { s.to_string() };
        let key = fold(root) + "\0" + &fold(path).split('/').filter(|x| !x.is_empty()).map(|x| format!("{x}/")).collect::<String>();
        Some(WorkFile { root: root.into(), path: path.into(), key })
    }
    /// One is the other, or holds it. The slashes keep `src/app` and `src/apple` apart.
    pub fn meets(&self, o: &WorkFile) -> bool { self.key.starts_with(&o.key) || o.key.starts_with(&self.key) }
    pub fn shown(&self) -> &str { if self.path.is_empty() { "." } else { &self.path } }
}

/// What an agent named, ready to send, and how many of its paths could not be placed. A worktree by itself means all of it.
pub fn find(a: &Value) -> (Value, usize) {
    let paths: Vec<&str> = match &a["paths"] { Value::Array(v) => v.iter().map(|p| p.as_str().unwrap_or("")).collect(), Value::String(s) => vec![s], _ => vec![] };
    let base = a["worktree"].as_str().filter(|w| !w.is_empty()).map(home);
    let (asked, found): (usize, Vec<WorkFile>) = if paths.is_empty() { (base.iter().count(), base.as_deref().and_then(place).into_iter().collect()) }
        else { (paths.len(), paths.iter().take(MOST).filter(|p| !p.is_empty()).filter_map(|p| { let p = home(p); place(&base.as_ref().map_or(p.clone(), |b| b.join(&p))) }).collect()) };
    (found.iter().map(|f| json!({"root": f.root, "path": f.path})).collect(), asked - found.len())
}
/// The other end of `find`, in the guard.
pub fn read(v: &Value) -> Vec<WorkFile> { v.as_array().into_iter().flatten().take(MOST).filter_map(|f| WorkFile::new(f["root"].as_str()?, f["path"].as_str()?)).collect() }
pub fn missed(n: usize) -> String { format!("{n} of your paths couldn't be checked. Give `worktree` as a full path, and no more than {MOST} paths.") }

fn home(p: &str) -> PathBuf {
    let rest = p.strip_prefix('~').filter(|r| r.is_empty() || r.starts_with(['/', '\\']));
    match (rest, std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })) { (Some(r), Some(h)) => PathBuf::from(h).join(r.trim_start_matches(['/', '\\'])), _ => p.into() }
}
fn place(p: &Path) -> Option<WorkFile> {
    if !p.is_absolute() || p.as_os_str().len() > LONGEST { return None }
    // One step at a time, so a link is followed before a `..` after it. What isn't there yet is taken as written. src/** is src.
    let mut real = PathBuf::new();
    for c in p.components() { match c { Component::ParentDir => { real.pop(); } Component::CurDir => {} Component::Normal(x) if x.to_string_lossy().contains('*') => break, Component::Normal(x) => { real.push(x); if let Ok(r) = real.canonicalize() { real = r } } c => real.push(c) } }
    let text = |p: &Path| { let s = p.to_string_lossy(); if cfg!(windows) { s.trim_start_matches(r"\\?\").replace('\\', "/") } else { s.into_owned() } };
    match real.ancestors().find(|d| is_worktree(d)) { Some(d) => WorkFile::new(&text(d), &text(real.strip_prefix(d).ok()?)), None => WorkFile::new("", &text(&real)) }
}
/// A clone has a `.git` folder. A linked worktree has a `.git` file, and so does a submodule, which belongs to the worktree around it.
fn is_worktree(d: &Path) -> bool {
    let g = d.join(".git"); if !g.exists() { return false }
    !g.is_file() || std::fs::read_to_string(g).map_or(true, |s| { let s = s.replace('\\', "/"); s.rfind("/modules/").is_none_or(|m| s.rfind("/worktrees/").is_some_and(|w| w > m)) })      // whichever is last: a worktree can have submodules, and a submodule worktrees
}

#[cfg(test)] mod tests {
    use super::*; use std::fs;
    fn ask(worktree: &Path, paths: &[&str]) -> Vec<WorkFile> { let (v, missed) = find(&json!({"worktree": worktree, "paths": paths})); assert_eq!(missed, 0); read(&v) }
    fn meet(a: &[WorkFile], b: &[WorkFile]) -> bool { a.iter().any(|x| b.iter().any(|y| x.meets(y))) }

    #[test] fn a_worktree_is_told_from_the_one_around_it() {
        let d = std::env::temp_dir().join(format!("tf-{}", std::process::id())); fs::remove_dir_all(&d).ok(); let (main, tree, sub) = (d.join("app"), d.join("app/.claude/worktrees/fix"), d.join("app/lib"));
        for x in [main.join(".git"), main.join("src"), tree.join("src"), sub.clone()] { fs::create_dir_all(x).unwrap(); }
        fs::write(tree.join(".git"), "gitdir: /x/app/.git/worktrees/fix\n").unwrap(); fs::write(sub.join(".git"), "gitdir: ../.git/modules/lib\n").unwrap();
        assert!(meet(&ask(&main, &["src"]), &ask(&main, &["src/new/login.rs"])), "a folder holds what is in it, there yet or not"); assert!(!meet(&ask(&main, &["src/app"]), &ask(&main, &["src/apple", "docs"])));
        assert!(meet(&ask(&main.join("src"), &["../src/./a.rs"]), &ask(&main, &["src/*.rs"])), "however it is written"); assert!(meet(&ask(&d, &["app/src/a.rs"]), &ask(&main, &[main.join("src/a.rs").to_str().unwrap()])));
        assert!(!meet(&ask(&main, &["src/a.rs"]), &ask(&tree, &["src/a.rs"])), "the same file in another worktree is another file"); assert!(!meet(&ask(&main, &[]), &ask(&tree, &[])), "even when one worktree is inside the other");
        assert!(meet(&ask(&main, &[]), &ask(&sub, &["b.rs"])), "a submodule is part of its worktree"); fs::create_dir_all(tree.join("lib")).unwrap(); fs::write(tree.join("lib/.git"), "gitdir: /x/app/.git/worktrees/fix/modules/lib\n").unwrap(); assert!(meet(&ask(&tree, &[]), &ask(&tree.join("lib"), &["b.rs"])), "in a linked worktree too");
        fs::write(tree.join("lib/.git"), "gitdir: /x/app/.git/modules/lib/worktrees/two\n").unwrap(); assert!(!meet(&ask(&tree, &[]), &ask(&tree.join("lib"), &["b.rs"])), "but a submodule's own worktree is separate");
        assert_eq!((ask(&tree, &["src/a.rs"])[0].shown(), ask(&tree, &[])[0].shown()), ("src/a.rs", "."));
        #[cfg(unix)] { std::os::unix::fs::symlink(&main, d.join("link")).unwrap(); assert!(meet(&ask(&d.join("link"), &["src/new.rs"]), &ask(&main, &["src"])), "a link leads to the same place"); fs::create_dir_all(d.join("far/dir")).unwrap(); std::os::unix::fs::symlink(d.join("far/dir"), main.join("out")).unwrap(); assert_eq!(ask(&main, &["out/../a.txt"]), ask(&d, &["far/a.txt"]), "a link is followed before the step back"); }
        fs::remove_dir_all(&d).ok();
    }
    #[test] fn what_cant_be_placed_is_counted() {
        let n = |v: Value| { let (f, m) = find(&v); (f.as_array().unwrap().len(), m) }; assert_eq!(n(json!({})), (0, 0)); assert_eq!(n(json!({"paths": ["src/a.rs", 4]})), (0, 2), "whose src?"); assert_eq!(n(json!({"worktree": "app"})), (0, 1));
        let d = std::env::temp_dir(); assert_eq!(n(json!({"worktree": d, "paths": vec!["a"; 40]})), (32, 8)); assert_eq!(n(json!({"worktree": d, "paths": "a"})), (1, 0)); assert_eq!(n(json!({"worktree": d, "paths": ["a".repeat(2_000), ""]})), (0, 2));
    }
}
