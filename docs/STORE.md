# The Microsoft Store

The Store is how people on Windows get TheGuard. Microsoft signs the package and installs the updates, so there is no certificate to pay for. The program in it is the one in [`portable/`](../portable/README.md), unchanged. The standalone build and its optional signing in [Releasing](RELEASING.md) stay as they are, and neither waits for the other.

## Once, in Partner Center

Only the person who owns the account can do these, because each accepts terms or names a publisher.

1. [Open a developer account](https://learn.microsoft.com/windows/apps/publish/partner-center/open-a-developer-account). Microsoft [asks no fee](https://learn.microsoft.com/windows/apps/publish/get-started) but checks who you are, so start with this. The country can't be changed later, and customers see the publisher name.
2. Create an **MSIX or PWA app** and reserve the name `TheGuard`. If someone has it, choose another and change `displayName` under `store` in [`identity.json`](../portable/msix/identity.json) to match.
3. Open **Product management → Product identity**. Copy three values into `store` in `identity.json`, exactly as they are written there:

| Partner Center | `identity.json` |
|---|---|
| Package/Identity/Name | `name` |
| Package/Identity/Publisher, which starts with `CN=` | `publisher` |
| Package/Properties/PublisherDisplayName | `publisherDisplayName` |

They aren't secrets: every installed package shows them. Until they are filled in, only the development package is built.

## Each version

1. Take the `store` artifact from the release's run and unzip it. Inside is one `.msixbundle` for x64 and ARM64. It isn't signed, and doesn't need to be.
2. In Partner Center, start a submission and upload it under **Packages**.
3. Fill in what is below. After the first time it is kept.
4. Submit. Microsoft says certification takes up to three business days.

The Store refuses versions that start with 0 and keeps the fourth number for itself, so the package is one ahead: 0.6.2 is `1.6.2.0`, and 1.0.0 will be `2.0.0.0`. The app shows its own number.

**Privacy policy**, required: `https://github.com/michaeljabbour/theguard/blob/main/docs/PRIVACY.md`

**Why it needs `runFullTrust`**, under Submission options:

> TheGuard is a desktop program that shows what is using the computer's memory and processor, and which apps use the camera or microphone. The person can pause an app and resume it. It must run with full trust to list other programs, to suspend and resume programs of the same person with the documented SuspendThread and ResumeThread functions, to show a notification area icon, and to answer local AI agents over a named pipe that only that person can open. It never asks for administrator rights, installs no driver or service, and changes no Windows setting. Opening at sign-in is off until the person turns it on, and uses the package's startup task.

**Notes for certification:**

> Open TheGuard from Start. A short welcome opens, and an icon stays in the notification area. No account is needed. To see an app paused, open Notepad, click the icon, choose Notepad and Pause. Its window stops responding until you choose Resume. Quitting TheGuard resumes everything it paused. When memory is almost gone TheGuard can pause the largest app by itself. The welcome page says so and offers to turn it off. Updates come only from the Store.

## What differs from the standalone program

The program asks Windows whether it is in a package, in [`store.rs`](../portable/src/store.rs). Then:

| | Standalone | Store |
|---|---|---|
| Updates | Asks GitHub, installs when you click | The Store's. It never asks GitHub for versions and never replaces itself |
| Open when I log in | The registry's Run key | The package's startup task, which Windows Settings and Task Manager also control |
| Records | `%LOCALAPPDATA%\theguard` | `%LOCALAPPDATA%\Packages\<package>\LocalState\theguard`, removed with the app |
| Start | A console program that moves to the tray | `theguardw.exe` starts the same program without a console window |
| For agents | The path of the program | `theguard.exe`, which Windows puts on the path |

To connect an agent, give it the command `theguard.exe` with the argument `--mcp`.

If a standalone copy is already watching, the Store copy says so and doesn't start. Windows may end the app without warning to update or remove it, so when either begins the app lets go of everything it paused, and pauses nothing more until it's over. Windows is asked to open it again after an update.

## What was checked against the rules

The [Store policies](https://learn.microsoft.com/windows/apps/publish/store-policies), version 7.20, and Microsoft's [certification kit](https://learn.microsoft.com/windows/uwp/debug-test-perf/windows-desktop-bridge-app-tests).

| Part | What was found | Now |
|---|---|---|
| Pausing, `main.rs` | `NtSuspendProcess` and `NtResumeProcess` are undocumented, and 10.2.8 warns against those | `SuspendThread` and `ResumeThread` on each thread, in both programs |
| Closing an app, `desk.rs` | Ran `taskkill` | Sends the windows the documented request to close. The app can still say no |
| Startup, `desk.rs` | A package's registry writes are private to it, so the Run key did nothing | The startup task |
| Updates, `updates.rs` | A package can't replace its files, and 10.2.2 limits code that arrives later | Off in the package |
| Records | New files under `AppData` are redirected, so an agent given a path there found nothing | The package's own folder, by its real path |
| Tray and background | Full-trust programs aren't suspended by Windows | No change needed |
| Updates and removal | Windows ended the app mid-watch, which could have left a program paused | Told by Windows' package events, it lets go first. The package test checks both |
| Emergency pause | Uses the same pausing as above, tells the person each time, and can be turned off | No change needed |
| Permissions | No administrator rights, driver or service | `runFullTrust` alone |

The one thing nobody can promise is Microsoft's own review. A program that pauses others is unusual, and a person there decides whether `runFullTrust` is justified.

## Build and try it

On Windows, with Rust and the Windows SDK, from `portable/`:

```powershell
$env:RUSTFLAGS = '-C target-feature=+crt-static'
cargo build --release --locked --features store --target x86_64-pc-windows-msvc
./msix/pack.ps1 -Identity development -Arch x64 -Out out
```

The development package has its own name, publisher and command, `theguard-dev.exe`, so it can sit beside the Store's. [`test.ps1`](../portable/msix/test.ps1) signs it with a certificate made for the moment, then installs, uses, updates and removes it. [The workflow](../.github/workflows/store.yml) does that for every change, and runs the certification kit.
