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
    use super::newer;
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

static BUSY: AtomicBool = AtomicBool::new(false);
static READY: Mutex<Option<(PathBuf, PathBuf)>> = Mutex::new(None);
const API: &str = "https://api.github.com/repos/michaeljabbour/theguard/releases/latest";

fn download(url: &str, max: u64) -> Option<Vec<u8>> {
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
    (out.status.success() && out.stdout.len() as u64 <= max).then_some(out.stdout)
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
pub fn check() -> Option<String> {
    Some(version(&latest()?)?.to_owned())
}

fn prepare(wanted: &str) -> Option<(PathBuf, PathBuf)> {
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
        ".theguard-update-{}-{}",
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
        {
            fs::write(&staged, data).ok()?;
            let verify = r#"$a=Get-AuthenticodeSignature -LiteralPath $env:TG_OLD; $b=Get-AuthenticodeSignature -LiteralPath $env:TG_NEW; if ($b.Status -ne 'Valid' -or ($a.SignerCertificate -and $a.SignerCertificate.Subject -ne $b.SignerCertificate.Subject)) {exit 1}"#;
            if !Command::new("powershell.exe")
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
        {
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
        }
        Some((exe, staged))
    })();
    if result.is_none() {
        let _ = fs::remove_dir_all(dir);
    }
    result
}
pub fn install(wanted: String) {
    if crate::store::packaged() {
        return;
    }
    if BUSY.swap(true, SeqCst) {
        return;
    }
    std::thread::spawn(move || {
        crate::desk::tell(
            "Updating TheGuard",
            "Downloading and verifying the new version…",
        );
        if let Some(pair) = prepare(&wanted) {
            *READY.lock().unwrap() = Some(pair);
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
    let Some((exe, staged)) = READY.lock().unwrap().take() else {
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
        let _ = fs::remove_dir_all(dir);
    }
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

// Persist attempts too, so a restart during an outage cannot turn into a retry loop.
pub fn scheduled(path: PathBuf, now: u64) -> Option<String> {
    if crate::store::packaged() { return None; }      // the Store updates that one, and it may not replace itself
    use std::io::Write;
    let (last, cached): (u64, Option<String>) = fs::read(&path).ok()
        .and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
    let cached = cached.filter(|v| newer(v,env!("CARGO_PKG_VERSION")));
    if last > 0 && last <= now && now-last < 86400 { return cached; }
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
fn daily_cache_survives_restart() {
    let path = std::env::temp_dir().join(format!("theguard-check-{}.json",std::process::id()));
    fs::write(&path, br#"[100,"99.0.0"]"#).unwrap();
    assert_eq!(scheduled(path.clone(),86499).as_deref(),Some("99.0.0"));
    fs::remove_file(path).unwrap();
}
