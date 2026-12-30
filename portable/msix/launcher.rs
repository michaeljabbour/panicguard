//! What Start and Windows' own startup open in the Store package. TheGuard is a console program, so agents and people can talk to it from a
//! terminal, and opened directly it would flash an empty console window. This has no window at all: it starts the guard and ends.
#![windows_subsystem = "windows"]

#[cfg(windows)] fn main() {
    use std::{os::windows::process::CommandExt, process::{Command, Stdio}};
    let Ok(me) = std::env::current_exe() else { return };
    let _ = Command::new(me.with_file_name("theguard.exe")).arg("--guard").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).creation_flags(0x0800_0000 /* no window */).spawn();
}
#[cfg(not(windows))] fn main() {}
