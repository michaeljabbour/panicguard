//! Stable GitHub releases only. Installation requires a click.
use std::process::{Command, Stdio};

pub fn newer(a: &str, b: &str) -> bool {
    let n = |s: &str| {
        s.trim_start_matches('v')
            .split('.')
            .map(|p| p.parse::<u32>().ok())
            .collect::<Option<Vec<_>>>()
    };
    let (Some(mut x), Some(mut y)) = (n(a), n(b)) else {
        return false;
    };
    let l = x.len().max(y.len());
    x.resize(l, 0);
    y.resize(l, 0);
    x > y
}
#[cfg(test)]
mod tests {
    use super::{newer, top};
    #[test]
    fn the_answer_starts_after_every_head() {
        let two = b"HTTP/1.1 200 OK\r\n\r\nHTTP/2 200\r\ndate: x\r\n\r\n{\"a\":1}";
        assert_eq!(top(two).1, b"{\"a\":1}");
        assert_eq!(top(b"{}"), (&b""[..], &b"{}"[..]));
        assert!(top(b"HTTP/2 200\r\ncut").1.is_empty());
    }
    #[test]
    fn versions() {
        assert!(
            newer("v0.10.0", "0.9.9")
                && !newer("0.4", "0.4.0")
                && !newer("<b>", "0.1")
                && !newer("0.3.0", "0.4.0")
        );
    }
}
use sha2::{Digest, Sha256};
use std::{
    fs, io,
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering::SeqCst},
        Mutex,
    },
};

#[cfg(unix)]
use std::path::{Component, Path};

static BUSY: AtomicBool = AtomicBool::new(false);
/// The program, its replacement, and what came with it.
struct Update {
    exe: PathBuf,
    staged: PathBuf,
    beside: Vec<PathBuf>,
}
static READY: Mutex<Option<Update>> = Mutex::new(None);
const API: &str = "https://api.github.com/repos/michaeljabbour/theguard/releases/latest";

fn download(url: &str, max: u64) -> Option<Vec<u8>> {
    // For tests: a folder that stands in for GitHub. Never in a released build.
    #[cfg(feature = "unattended")]
    if let Some(d) = std::env::var_os("TG_RELEASE") {
        let data = fs::read(PathBuf::from(d).join(url.rsplit('/').next()?)).ok()?;
        return (data.len() as u64 <= max).then_some(data);
    }
    let out = Command::new("curl")
        .args([
            "-q",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "-fsSL",
            "-A",
            "TheGuard",
            "-D",
            if url == API { "-" } else if cfg!(windows) { "NUL" } else { "/dev/null" },
            "--max-filesize",
            &max.to_string(),
            "-m",
            if url == API { "15" } else { "180" },
            url,
        ])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    let mut body = out.stdout;
    if url == API {
        let (head, rest) = top(&body);
        crate::check::hear(&String::from_utf8_lossy(head));
        body = rest.to_vec();
    }
    (out.status.success() && body.len() as u64 <= max).then_some(body)
}
/// What the servers said before the answer itself, a proxy's and each redirect's included, and then the answer.
fn top(all: &[u8]) -> (&[u8], &[u8]) {
    let mut at = 0;
    while all[at..].starts_with(b"HTTP/") {
        match all[at..].windows(4).position(|w| w == b"\r\n\r\n") {
            Some(n) => at += n + 4,
            None => at = all.len(),
        }
    }
    all.split_at(at)
}
fn latest() -> Option<serde_json::Value> {
    serde_json::from_slice(&download(API, 2_000_000)?).ok()
}
fn version(v: &serde_json::Value) -> Option<&str> {
    let t = v["tag_name"].as_str()?.strip_prefix('v')?;
    (v["draft"] == false
        && v["prerelease"] == false
        && t.len() < 20
        && t.split('.').count() == 3
        && t.bytes().all(|c| c.is_ascii_digit() || c == b'.')
        && newer(t, env!("CARGO_PKG_VERSION")))
    .then_some(t)
}
/// What looking for a new version found. Not reaching GitHub isn't the same as having the latest.
#[derive(Clone, Debug, PartialEq)]
pub enum Answer {
    Newer(String),
    Current,
    Unknown,
}
fn answer(v: Option<serde_json::Value>) -> Answer {
    match v {
        Some(v) if v["tag_name"].is_string() => {
            version(&v).map_or(Answer::Current, |n| Answer::Newer(n.into()))
        }
        _ => Answer::Unknown,
    }
}
pub fn ask() -> Answer {
    answer(latest())
}
fn check() -> Option<String> {
    match ask() {
        Answer::Newer(v) => Some(v),
        _ => None,
    }
}
/// Whether this is the first start of a newer version, and from now on it isn't. `known`: TheGuard ran here before. Versions before 0.6.3 didn't write theirs down.
pub fn arrived(path: &std::path::Path, known: bool) -> bool {
    let mine = env!("CARGO_PKG_VERSION");
    let ran = fs::read_to_string(path).ok();
    if ran.as_deref() != Some(mine) {
        let _ = fs::write(path, mine);
    }
    ran.map_or(known, |r| newer(mine, r.trim()))
}

/// Where the agent scripts are, if this program sits in an unpacked download. A copy of the repository looks after its own.
#[cfg(unix)]
fn unpacked(exe: &Path) -> Option<&Path> {
    let root = exe.parent()?;
    let file = |f: &str| fs::symlink_metadata(root.join(f)).is_ok_and(|m| m.is_file());
    (file("scripts/connect-agents.py")
        && file("integrations/health.py")
        && fs::symlink_metadata(root.join(".git")).is_err())
    .then_some(root)
}
/// What may be replaced beside the program. Archive names are never trusted to say where a file goes.
#[cfg(unix)]
fn beside(name: &str) -> Option<PathBuf> {
    let p = Path::new(name);
    let plain = name.len() < 200
        && p.components().all(|c| matches!(c, Component::Normal(_)))
        && !name.contains("//")
        && name.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-/".contains(&b));
    let script = ["scripts", "integrations"].iter().any(|d| p.starts_with(d))
        && p.extension().is_some_and(|e| e == "py" || e == "toml");
    (plain && (script || name == "README.md" || name == "LICENSE")).then(|| p.into())
}
/// Copies the scripts out of a verified archive, one named member at a time, into `to`.
#[cfg(unix)]
fn stage(archive: &Path, inside: &str, to: &Path) -> Option<Vec<PathBuf>> {
    use std::os::unix::fs::PermissionsExt;
    let tar = |how: &str| {
        let mut c = Command::new("tar");
        c.env_remove("TAR_OPTIONS").arg(how).arg(archive);
        c
    };
    let list = tar("-tzf").output().ok().filter(|o| o.status.success())?;
    let list = String::from_utf8(list.stdout).ok()?;
    let names: Vec<PathBuf> = list
        .lines()
        .filter_map(|l| beside(l.strip_prefix(inside)?.strip_prefix('/')?))
        .collect();
    if names.len() > 64 {
        return None;
    }
    for name in &names {
        let file = to.join(name);
        fs::create_dir_all(file.parent()?).ok()?;
        let ok = tar("-xOzf")
            .arg(format!("{inside}/{}", name.display()))
            .stdout(fs::File::create_new(&file).ok()?)
            .status()
            .ok()?
            .success();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o644)).ok()?;
        if !ok {
            return None;
        }
    }
    Some(names)
}
/// Puts them in place, each at once, so an agent never meets half a script. Says how many it couldn't.
#[cfg(unix)]
fn put(names: &[PathBuf], from: &Path, root: &Path) -> usize {
    let one = |name: &PathBuf| -> io::Result<()> {
        // A link would lead the new file somewhere else, so it is left alone.
        let mut at = root.to_path_buf();
        for part in name.components() {
            at.push(part);
            if fs::symlink_metadata(&at).is_ok_and(|m| m.file_type().is_symlink()) {
                return Err(io::Error::other("a link"));
            }
        }
        fs::create_dir_all(at.parent().unwrap())?;
        fs::rename(from.join(name), at)
    };
    names.iter().filter(|n| one(n).is_err()).count()
}

fn prepare(wanted: &str) -> Option<Update> {
    if !cfg!(target_arch = "x86_64") {
        return None;
    }
    let release = latest()?;
    if version(&release)? != wanted {
        return None;
    }
    let stem = format!("theguard-{wanted}");
    let name = if cfg!(windows) {
        format!("{stem}-windows-x64.exe")
    } else {
        format!("{stem}-linux-x64.tar.gz")
    };
    let asset = release["assets"]
        .as_array()?
        .iter()
        .find(|a| a["name"] == name)?;
    let size = asset["size"].as_u64()?;
    if !(1..=134217728).contains(&size) {
        return None;
    }
    let data = download(
        &format!("https://github.com/michaeljabbour/theguard/releases/download/v{wanted}/{name}"),
        size,
    )?;
    if data.len() as u64 != size || asset["digest"] != format!("sha256:{:x}", Sha256::digest(&data))
    {
        return None;
    }
    let exe = std::env::current_exe().ok()?;
    let dir = exe.parent()?.join(format!(
        "{}{}-{}",
        crate::family::ASIDE,
        std::process::id(),
        crate::now()
    ));
    #[cfg(unix)]
    let mut builder = fs::DirBuilder::new();
    #[cfg(windows)]
    let builder = fs::DirBuilder::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(&dir).ok()?;
    let staged = dir.join(if cfg!(windows) { "new.exe" } else { "new" });
    let result = (|| {
        #[cfg(windows)]
        let beside = vec![];
        #[cfg(windows)]
        {
            fs::write(&staged, data).ok()?;
            let verify = r#"$a=Get-AuthenticodeSignature -LiteralPath $env:TG_OLD; $b=Get-AuthenticodeSignature -LiteralPath $env:TG_NEW; if ($b.Status -ne 'Valid' -or ($a.SignerCertificate -and $a.SignerCertificate.Subject -ne $b.SignerCertificate.Subject)) {exit 1}"#;
            // Test builds are never signed.
            if !cfg!(feature = "unattended") && !Command::new("powershell.exe")
                .args(["-NoProfile", "-NonInteractive", "-Command", verify])
                .env("TG_OLD", &exe)
                .env("TG_NEW", &staged)
                .status()
                .ok()?
                .success()
            {
                return None;
            }
        }
        #[cfg(unix)]
        let beside = {
            use std::os::unix::fs::PermissionsExt;
            let archive = dir.join("download.tar.gz");
            fs::write(&archive, data).ok()?;
            // Stream only the named member into a file we own. No archive paths are extracted.
            let status = Command::new("tar")
                .env_remove("TAR_OPTIONS")
                .arg("-xOzf")
                .arg(&archive)
                .arg(format!("{stem}-linux-x64/theguard"))
                .stdout(fs::File::create_new(&staged).ok()?)
                .status()
                .ok()?;
            if !status.success() || fs::metadata(&staged).ok()?.len() == 0 {
                return None;
            }
            fs::set_permissions(&staged, fs::Permissions::from_mode(0o755)).ok()?;
            match unpacked(&exe) {
                Some(_) => stage(&archive, &format!("{stem}-linux-x64"), &dir.join("beside"))?,
                None => vec![],
            }
        };
        Some(Update { exe, staged, beside })
    })();
    if result.is_none() {
        let _ = fs::remove_dir_all(dir);
    }
    result
}
pub fn install(wanted: String) {
    if BUSY.swap(true, SeqCst) {
        return;
    }
    std::thread::spawn(move || {
        crate::desk::tell(
            "Updating TheGuard",
            "Downloading and verifying the new version…",
        );
        if let Some(update) = prepare(&wanted) {
            *READY.lock().unwrap() = Some(update);
            crate::guard::STOP.store(true, SeqCst);
        } else {
            BUSY.store(false, SeqCst);
            crate::desk::tell(
                "TheGuard wasn't updated",
                "Check the connection, download, signature and installation folder permissions.",
            );
        }
    });
}
pub fn restart() {
    let Some(Update { exe, staged, beside }) = READY.lock().unwrap().take() else {
        return;
    };
    let dir = staged.parent().unwrap();
    let backup = dir.join(if cfg!(windows) { "old.exe" } else { "old" });
    let run = || Command::new(&exe).arg("--guard").spawn();
    let change = || -> io::Result<()> {
        fs::rename(&exe, &backup)?;
        if let Err(e) = fs::rename(&staged, &exe) {
            fs::rename(&backup, &exe)?;
            return Err(e);
        }
        if let Err(e) = run() {
            fs::rename(&exe, &staged)?;
            fs::rename(&backup, &exe)?;
            return Err(e);
        }
        Ok(())
    };
    if change().is_err() {
        crate::desk::tell(
            "Update failed",
            "Couldn't replace or reopen TheGuard. The previous version was kept.",
        );
        let _ = run();
    } else {
        #[cfg(unix)]
        let missed = put(&beside, &dir.join("beside"), exe.parent().unwrap());
        #[cfg(windows)]
        let missed = beside.len();
        if missed > 0 {
            crate::desk::tell(
                "Some agent scripts weren't updated",
                "TheGuard itself was. Unpack the new download over its folder to update the scripts too.",
            );
        }
        let _ = fs::remove_dir_all(dir);
    }
}

#[cfg(unix)]
#[test]
fn scripts_come_with_the_program() {
    for bad in ["scripts/../x.py", "/scripts/a.py", "scripts/a.sh", "theguard", "other/a.py", "integrations//a.py", "scripts/a b.py", "./scripts/a.py", ""] {
        assert!(beside(bad).is_none(), "{bad}");
    }
    let d = std::env::temp_dir().join(format!("tu-{}", std::process::id()));
    let _ = fs::remove_dir_all(&d);
    let write = |p: &str, s: &str| {
        let f = d.join(p);
        fs::create_dir_all(f.parent().unwrap()).unwrap();
        fs::write(f, s).unwrap();
    };
    for f in ["scripts/connect-agents.py", "integrations/health.py", "integrations/new/__init__.py", "integrations/linked.py", "notes.txt"] {
        write(&format!("t-linux-x64/{f}"), "new");
    }
    assert!(Command::new("tar").arg("-C").arg(&d).arg("-czf").arg(d.join("a.tar.gz")).arg("t-linux-x64").status().unwrap().success());
    for f in ["app/theguard", "app/scripts/connect-agents.py", "app/integrations/health.py", "app/mine.py", "app/notes.txt", "elsewhere"] {
        write(f, "old");
    }
    std::os::unix::fs::symlink(d.join("elsewhere"), d.join("app/integrations/linked.py")).unwrap();
    let app = d.join("app");
    assert_eq!(unpacked(&app.join("theguard")), Some(app.as_path()));
    let names = stage(&d.join("a.tar.gz"), "t-linux-x64", &d.join("staged")).unwrap();
    assert_eq!((names.len(), put(&names, &d.join("staged"), &app)), (4, 1), "the link is left alone");
    let read = |p: &str| fs::read_to_string(d.join(p)).unwrap();
    for f in ["scripts/connect-agents.py", "integrations/health.py", "integrations/new/__init__.py"] {
        assert_eq!(read(&format!("app/{f}")), "new", "{f}");
    }
    for f in ["elsewhere", "app/mine.py", "app/notes.txt", "app/theguard"] {
        assert_eq!(read(f), "old", "{f}");
    }
    fs::create_dir(app.join(".git")).unwrap();
    assert!(unpacked(&app.join("theguard")).is_none(), "a repository looks after its own");
    fs::remove_dir_all(d).unwrap();
}

#[test]
fn release_channel() {
    let mut release = serde_json::json!({"draft":false,"prerelease":false,"tag_name":"v99.0.0"});
    assert_eq!(version(&release), Some("99.0.0"));
    for key in ["draft", "prerelease"] {
        release[key] = true.into();
        assert!(version(&release).is_none());
        release[key] = false.into();
    }
    for tag in ["v0.0.1", "v1.2.3/other", "v9.0.0-beta", "v99.1", "99.0.0"] {
        release["tag_name"] = tag.into();
        assert!(version(&release).is_none());
    }
}

/// Whatever asks, a start, an opened menu or the timer, GitHub is asked at most this often.
pub const HOUR: u64 = 3600;
// Persist attempts too, so a restart during an outage cannot turn into a retry loop.
pub fn scheduled(path: PathBuf, now: u64) -> Option<String> {
    use std::io::Write;
    let (last, cached): (u64, Option<String>) = fs::read(&path).ok()
        .and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
    let cached = cached.filter(|v| newer(v,env!("CARGO_PKG_VERSION")));
    if last > 0 && last <= now && now-last < HOUR { return cached; }
    let save = |v: &Option<String>| -> io::Result<()> {
        let tmp = path.with_extension(format!("{}.tmp",std::process::id()));
        let mut f = fs::File::create_new(&tmp)?;
        f.write_all(&serde_json::to_vec(&(now,v))?)?;
        drop(f);
        fs::rename(tmp,&path)
    };
    save(&cached).ok()?;
    let fresh = check().or(cached);
    let _ = save(&fresh);
    fresh
}

#[test]
fn an_answer_says_what_it_knows() {
    let v = |t: &str| Some(serde_json::json!({"tag_name": t, "draft": false, "prerelease": false}));
    assert_eq!(answer(v("v99.0.0")), Answer::Newer("99.0.0".into()));
    assert_eq!(answer(v("v0.0.1")), Answer::Current);
    assert_eq!(answer(None), Answer::Unknown);
    assert_eq!(answer(Some(serde_json::json!({"message": "rate limited"}))), Answer::Unknown);
}
#[test]
fn a_new_version_says_so_once() {
    let p = std::env::temp_dir().join(format!("theguard-ran-{}", std::process::id()));
    let _ = fs::remove_file(&p);
    assert!(!arrived(&p, false), "someone new has updated nothing");
    assert!(!arrived(&p, true), "and it is written down");
    fs::write(&p, "0.0.1").unwrap();
    assert!(arrived(&p, true) && !arrived(&p, true));
    fs::write(&p, "99.0.0").unwrap();
    assert!(!arrived(&p, true), "going back isn't an update");
    fs::remove_file(&p).unwrap();
}
#[test]
fn hourly_cache_survives_restart() {
    let path = std::env::temp_dir().join(format!("theguard-check-{}.json",std::process::id()));
    fs::write(&path, br#"[100,"99.0.0"]"#).unwrap();
    assert_eq!(scheduled(path.clone(),100+HOUR-1).as_deref(),Some("99.0.0"));
    fs::remove_file(path).unwrap();
}
