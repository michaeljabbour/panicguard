//! A private line to the running guard. Only this person's programs can open it, nothing listens on the network, and the system says which process is
//! calling, so a caller can't claim to be someone else. One JSON line each way.
use crate::state_file;
use serde_json::Value;
use std::{io::{Read, Write}, sync::{atomic::{AtomicUsize, Ordering::SeqCst}, Arc}, thread, time::{Duration, Instant}};

const MOST: usize = 64 << 10;
pub type Answer = Arc<dyn Fn(u32, Value) -> Value + Send + Sync>;
static BUSY: AtomicUsize = AtomicUsize::new(0);
/// One silent caller can't hold up the rest, and a crowd can't use up the computer.
fn serve(f: impl FnOnce() + Send + 'static) { if BUSY.fetch_add(1, SeqCst) >= 24 { BUSY.fetch_sub(1, SeqCst); return } let r = thread::Builder::new().stack_size(512 << 10).spawn(move || { struct D; impl Drop for D { fn drop(&mut self) { BUSY.fetch_sub(1, SeqCst); } } let _d = D; f() }); if r.is_err() { BUSY.fetch_sub(1, SeqCst); } }
fn reply(a: &Answer, pid: u32, line: &[u8], mut out: impl Write) { if let Ok(q) = serde_json::from_slice::<Value>(line) { let _ = out.write_all((a(pid, q).to_string() + "\n").as_bytes()).and_then(|_| out.flush()); } }

#[cfg(unix)] mod imp {
    use super::*; use std::os::{fd::AsRawFd, unix::{fs::PermissionsExt, net::{UnixListener, UnixStream}}};
    fn path() -> std::path::PathBuf { state_file().with_file_name("guard.sock") }
    /// Which process is on the other end, and whether it's this person's.
    fn peer(s: &UnixStream) -> Option<u32> {
        unsafe {
            #[cfg(target_os = "linux")] { let mut c: libc::ucred = std::mem::zeroed(); let mut n = std::mem::size_of::<libc::ucred>() as u32; (libc::getsockopt(s.as_raw_fd(), libc::SOL_SOCKET, libc::SO_PEERCRED, (&mut c as *mut libc::ucred).cast(), &mut n) == 0 && c.uid == libc::getuid() && c.pid > 0).then_some(c.pid as u32) }
            #[cfg(not(target_os = "linux"))] { let (mut pid, mut n, mut u, mut g) = (0i32, 4u32, 0, 0); (libc::getpeereid(s.as_raw_fd(), &mut u, &mut g) == 0 && u == libc::getuid() && libc::getsockopt(s.as_raw_fd(), 0, 2 /* LOCAL_PEERPID */, (&mut pid as *mut i32).cast(), &mut n) == 0 && pid > 0).then_some(pid as u32) }
        }
    }
    fn line(s: &mut UnixStream, until: Instant) -> Option<Vec<u8>> {
        let (mut d, mut b) = (vec![], [0u8; 2048]); while d.len() < MOST && !d.contains(&b'\n') { let left = until.checked_duration_since(Instant::now()).filter(|l| !l.is_zero())?; s.set_read_timeout(Some(left)).ok()?; match s.read(&mut b) { Ok(0) => break, Ok(n) => d.extend_from_slice(&b[..n]), Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {} Err(_) => return None } } (!d.is_empty()).then_some(d)
    }
    pub fn listen(a: Answer) -> std::io::Result<()> {
        let p = path(); let _ = std::fs::remove_file(&p); let l = UnixListener::bind(&p)?; std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600))?;      // the folder is private already
        thread::Builder::new().name("line".into()).spawn(move || for c in l.incoming() { let Ok(mut c) = c else { thread::sleep(Duration::from_millis(50)); continue }; let a = a.clone(); serve(move || { let Some(pid) = peer(&c) else { return }; let _ = c.set_write_timeout(Some(Duration::from_secs(3))); if let Some(q) = line(&mut c, Instant::now() + Duration::from_secs(3)) { reply(&a, pid, &q, &c) } }); }).map(|_| ())
    }
    pub fn send(q: &Value, secs: u64) -> Option<Value> { let mut c = UnixStream::connect(path()).ok()?; c.set_write_timeout(Some(Duration::from_secs(3))).ok()?; c.write_all((q.to_string() + "\n").as_bytes()).ok()?; Some(line(&mut c, Instant::now() + Duration::from_secs(secs)).and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or(Value::Null)) }
    pub fn close() { let _ = std::fs::remove_file(path()); }
}

#[cfg(windows)] mod imp {
    use super::*; use std::{fs::File, os::windows::{fs::OpenOptionsExt, io::{AsRawHandle, FromRawHandle}}, ptr::null_mut};
    use windows_sys::Win32::{Foundation::*, Security::{Authorization::*, *}, Storage::FileSystem::*, System::{Pipes::*, Threading::{GetCurrentProcess, OpenProcessToken}}};
    /// This person, as Windows numbers them.
    fn sid() -> Option<String> {
        unsafe {
            let mut t = null_mut(); if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut t) == 0 { return None } let mut n = 0; GetTokenInformation(t, TokenUser, null_mut(), 0, &mut n); let mut b = vec![0u64; n as usize / 8 + 1];      // u64, so it's aligned for the pointer inside
            let ok = GetTokenInformation(t, TokenUser, b.as_mut_ptr().cast(), n, &mut n) != 0; CloseHandle(t); if !ok { return None } let mut s: *mut u16 = null_mut(); if ConvertSidToStringSidW((*b.as_ptr().cast::<TOKEN_USER>()).User.Sid, &mut s) == 0 { return None }
            let len = (0..).take_while(|i| *s.add(*i) != 0).count(); let r = String::from_utf16_lossy(std::slice::from_raw_parts(s, len)); LocalFree(s.cast()); Some(r)
        }
    }
    /// Named after the person and the folder, so two of them never meet.
    fn name() -> Option<String> { let h = state_file().to_string_lossy().to_lowercase().bytes().fold(0xcbf2_9ce4_8422_2325u64, |h, b| (h ^ b as u64).wrapping_mul(0x100_0000_01b3)); Some(format!(r"\\.\pipe\theguard-{}-{h:016x}", sid()?)) }
    fn wide(s: &str) -> Vec<u16> { s.encode_utf16().chain([0]).collect() }
    fn make(name: &[u16], sd: PSECURITY_DESCRIPTOR, first: bool) -> std::io::Result<File> {
        let a = SECURITY_ATTRIBUTES { nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32, lpSecurityDescriptor: sd, bInheritHandle: 0 };
        let h = unsafe { CreateNamedPipeW(name.as_ptr(), PIPE_ACCESS_DUPLEX | if first { FILE_FLAG_FIRST_PIPE_INSTANCE } else { 0 }, PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, PIPE_UNLIMITED_INSTANCES, 32 << 10, 32 << 10, 0, &a) };
        if h == INVALID_HANDLE_VALUE { Err(std::io::Error::last_os_error()) } else { Ok(unsafe { File::from_raw_handle(h.cast()) }) }
    }
    /// Looks before it reads, because a plain read would wait for ever.
    fn line(f: &mut File, until: Instant) -> Option<Vec<u8>> {
        let (mut d, mut b) = (vec![], [0u8; 2048]);
        while d.len() < MOST && !d.contains(&b'\n') { let mut n = 0; if unsafe { PeekNamedPipe(f.as_raw_handle().cast(), null_mut(), 0, null_mut(), &mut n, null_mut()) } == 0 { break } if n == 0 { if Instant::now() >= until { return None } thread::sleep(Duration::from_millis(5)); continue } match f.read(&mut b) { Ok(0) | Err(_) => break, Ok(n) => d.extend_from_slice(&b[..n]) } } (!d.is_empty()).then_some(d)
    }
    pub fn listen(a: Answer) -> std::io::Result<()> {
        let e = || std::io::Error::other("this account couldn't be read"); let (n, s) = (wide(&name().ok_or_else(e)?), sid().ok_or_else(e)?);
        let mut sd: PSECURITY_DESCRIPTOR = null_mut(); if unsafe { ConvertStringSecurityDescriptorToSecurityDescriptorW(wide(&format!("D:P(A;;GA;;;{s})")).as_ptr(), SDDL_REVISION_1, &mut sd, null_mut()) } == 0 { return Err(std::io::Error::last_os_error()) }      // this person, and nobody else
        // "First" fails if someone else already has the name. After an update that is the old program, which keeps it until it has ended.
        let end = Instant::now() + Duration::from_secs(5); let mut next = loop { match make(&n, sd, true) { Ok(f) => break f, Err(e) if Instant::now() >= end => return Err(e), Err(_) => thread::sleep(Duration::from_millis(50)) } };
        let sd = sd as usize;      // kept for as long as the program runs
        thread::Builder::new().name("line".into()).spawn(move || loop {
            let ok = unsafe { ConnectNamedPipe(next.as_raw_handle().cast(), null_mut()) != 0 || GetLastError() == ERROR_PIPE_CONNECTED };
            let new = loop { match make(&n, sd as PSECURITY_DESCRIPTOR, false) { Ok(f) => break f, Err(_) => thread::sleep(Duration::from_millis(200)) } }; let mut c = std::mem::replace(&mut next, new); if !ok { continue }
            let a = a.clone(); serve(move || { let mut pid = 0; if unsafe { GetNamedPipeClientProcessId(c.as_raw_handle().cast(), &mut pid) } == 0 || pid == 0 { return } if let Some(q) = line(&mut c, Instant::now() + Duration::from_secs(3)) { reply(&a, pid, &q, &c); unsafe { FlushFileBuffers(c.as_raw_handle().cast()); } } });
        }).map(|_| ())
    }
    pub fn send(q: &Value, secs: u64) -> Option<Value> {
        let (n, end) = (name()?, Instant::now() + Duration::from_secs(3));
        let mut f = loop { match std::fs::OpenOptions::new().read(true).write(true).security_qos_flags(SECURITY_IDENTIFICATION).open(&n) { Ok(f) => break f, Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY as i32) && Instant::now() < end => thread::sleep(Duration::from_millis(20)), Err(_) => return None } };
        f.write_all((q.to_string() + "\n").as_bytes()).ok()?; Some(line(&mut f, Instant::now() + Duration::from_secs(secs)).and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or(Value::Null))
    }
    pub fn close() {}
}
pub use imp::{close, listen};
/// None if no guard is running. Null if it didn't answer in time.
pub fn send(q: &Value, secs: u64) -> Option<Value> { imp::send(q, secs) }
