//! The copy that comes from the Microsoft Store. Windows gives that one an identity, installs and updates it, and keeps what it writes
//! apart from other programs. The program is the same one; it asks here where the two have to differ. docs/STORE.md says why.

/// "TheGuard_1a2b3c4d5e6f7", or None when this is the standalone program.
#[cfg(windows)] pub fn family() -> Option<&'static str> {
    use windows_sys::Win32::{Foundation::ERROR_INSUFFICIENT_BUFFER, Storage::Packaging::Appx::GetCurrentPackageFamilyName};
    static F: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();
    F.get_or_init(|| unsafe {
        let mut n = 0; if GetCurrentPackageFamilyName(&mut n, std::ptr::null_mut()) != ERROR_INSUFFICIENT_BUFFER { return None }
        let mut b = vec![0u16; n as usize]; if GetCurrentPackageFamilyName(&mut n, b.as_mut_ptr()) != 0 { return None }
        Some(String::from_utf16_lossy(&b[..(n as usize).saturating_sub(1)]))
    }).as_deref()
}
#[cfg(not(windows))] pub fn family() -> Option<&'static str> { None }
/// The Store installs, updates and removes this copy.
pub fn packaged() -> bool { family().is_some() }

#[cfg(windows)] pub use imp::*;
#[cfg(windows)] mod imp {
    use super::*; use std::path::PathBuf; use windows::{ApplicationModel::{PackageCatalog, StartupTask, StartupTaskState as Is}, Foundation::TypedEventHandler};
    use std::sync::atomic::{AtomicU64, Ordering::SeqCst};

    /// The package's own folder, by its real path. Under plain `%LOCALAPPDATA%` Windows would quietly put new files somewhere else, and an
    /// agent told to read one there would find nothing. Removing the app removes this.
    pub fn folder() -> Option<PathBuf> { Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("Packages").join(family()?).join("LocalState")) }
    /// What notifications are signed with. The manifest names the app "TheGuard" inside its package.
    pub fn app_id() -> Option<String> { Some(format!("{}!TheGuard", family()?)) }

    /// Declared in the manifest, off until the person asks. The registry's Run key would only be seen by this package.
    fn task() -> windows::core::Result<StartupTask> { StartupTask::GetAsync(&"TheGuard".into())?.get() }
    fn on(s: Is) -> bool { s == Is::Enabled || s == Is::EnabledByPolicy }
    /// Windows' own answer, because the person can change it in Settings or Task Manager.
    pub fn opens_at_login() -> Option<bool> { family()?; Some(on(task().ok()?.State().ok()?)) }
    /// False if it isn't so afterwards. Once the person has turned it off in Windows, only they can turn it on again.
    pub fn at_login(want: bool) -> bool {
        let change = || { let t = task()?; if want { t.RequestEnableAsync()?.get()?; } else { t.Disable()?; } t.State() };
        change().is_ok_and(|s| on(s) == want)
    }

    /// The Store closes a running app to update it. This asks Windows to open it again afterwards, so the watching goes on.
    pub fn come_back() { use windows_sys::Win32::System::Recovery::*; if packaged() { unsafe { RegisterApplicationRestart(std::ptr::null(), RESTART_NO_CRASH | RESTART_NO_HANG | RESTART_NO_REBOOT); } } }
    /// Windows may end us in the middle of an update or a removal, and then nobody would be left to let go of what is paused. After a
    /// removal, not even the record of it. So everything is let go when either begins, and nothing is paused until it's over.
    pub fn mind_changes() {
        if !packaged() { return }
        fn heed(over: bool) { CHANGING.store(if over { 0 } else { crate::now() + 120 }, SeqCst); if !over { crate::release(); } }
        std::thread::spawn(|| {
            let heard = || -> windows::core::Result<()> {
                let c = PackageCatalog::OpenForCurrentPackage()?;
                c.PackageUpdating(&TypedEventHandler::new(|_, e: windows::core::Ref<windows::ApplicationModel::PackageUpdatingEventArgs>| { heed(e.ok()?.IsComplete()?); Ok(()) }))?;
                c.PackageUninstalling(&TypedEventHandler::new(|_, e: windows::core::Ref<windows::ApplicationModel::PackageUninstallingEventArgs>| { heed(e.ok()?.IsComplete()?); Ok(()) }))?;
                std::mem::forget(c); Ok(())      // it tells us for as long as we run
            };
            if let Err(e) = heard() { eprintln!("Windows won't say when TheGuard is updated ({e}).") }
        });
    }
    /// When to stop waiting for the end of a change, in case it never comes.
    static CHANGING: AtomicU64 = AtomicU64::new(0);
    pub fn changing() -> bool { CHANGING.load(SeqCst) > crate::now() }
    /// The standalone program is watching already. Two of them would both pause things.
    pub fn another() -> bool {
        packaged() && std::env::var_os("THEGUARD_FOLDER").is_none() && std::env::var_os("LOCALAPPDATA").is_some_and(|d| std::fs::File::open(PathBuf::from(d).join(r"theguard\guard.lock")).is_ok_and(|f| matches!(f.try_lock_shared(), Err(std::fs::TryLockError::WouldBlock))))
    }

    #[cfg(test)] mod tests {
        use super::*;
        #[test] fn the_standalone_program_has_no_package() { if std::env::var_os("TG_IN_PACKAGE").is_none() { assert!(!packaged() && folder().is_none() && app_id().is_none() && opens_at_login().is_none() && !another()) } }
        /// Run by msix/test.ps1, which then updates or removes the package and looks whether that program runs again.
        #[test] #[ignore = "needs an installed package"] fn pauses_one_program() {
            let p: u32 = std::env::var("TG_PAUSE").unwrap().parse().unwrap(); assert!(packaged());
            let mut sys = sysinfo::System::new(); sys.refresh_processes_specifics(sysinfo::ProcessesToUpdate::All, true, sysinfo::ProcessRefreshKind::nothing());
            let t = crate::proof(&sys, sysinfo::Pid::from_u32(p)).unwrap(); crate::alone(|| { let mut h = crate::held(); h.insert(p, crate::Kept(t, "a test".into(), String::new())); assert!(crate::hold(&h) && crate::freeze(p, true)) }).unwrap();
        }
        /// Run by msix/test.ps1 inside an installed package. What it finds goes to a file, because nothing it prints can be seen from there.
        #[test] #[ignore = "needs an installed package"] fn inside_the_package() {
            let f = PathBuf::from(std::env::var_os("TG_IN_PACKAGE").expect("where to write"));
            let r = std::panic::catch_unwind(|| {
                assert!(packaged(), "no identity"); assert!(crate::state_file().starts_with(folder().unwrap()), "{:?}", crate::state_file());
                assert_eq!(opens_at_login(), Some(false), "off until asked"); assert!(at_login(true), "couldn't turn it on"); assert_eq!(opens_at_login(), Some(true)); assert!(at_login(false)); assert_eq!(opens_at_login(), Some(false));
                assert!(crate::updates::scheduled(std::env::temp_dir().join("never.json"), 1).is_none(), "the Store updates this one");
            });
            std::fs::write(f, match r { Ok(()) => "ok".to_string(), Err(e) => e.downcast_ref::<String>().cloned().or_else(|| e.downcast_ref::<&str>().map(|s| s.to_string())).unwrap_or("failed".into()) }).unwrap();
        }
    }
}
