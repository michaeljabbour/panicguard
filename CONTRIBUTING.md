# Contributing

Thank you for helping. Problems, ideas and questions are welcome through **Feedback** in the app, or as an [issue](https://github.com/michaeljabbour/theguard/issues). For a [security problem](SECURITY.md), please don't open a public issue.

## Build and test

On a Mac, with Xcode or its command line tools:

```sh
swift build && swift test
swift run TheGuard --demo all          # every notice, made up
./scripts/install.sh                   # your own copy, in ~/Applications
```

On Windows or Linux, with Rust:

```sh
cd portable && cargo test --features unattended
```

If you changed a window, also run its check and look at the pictures. [How it's built](docs/ARCHITECTURE.md#how-its-checked) lists them all.

```sh
swift run TheGuard --rehearse .scratch/live
swift run TheGuard --check-console
swift run TheGuard --snapshot .scratch/shots
```

`.scratch/` is ignored by git. To keep a test copy away from your own records, set `THEGUARD_FOLDER` to a full path, and on the Mac build with `BUNDLE_ID` set too. [How it's built](docs/ARCHITECTURE.md#how-its-checked) says what each covers.

After building a Mac bundle, run `python3 -B scripts/check-capacity.py dist/TheGuard.app` with Python 3.11 or later. It signs a temporary copy under a separate bundle ID and exercises registration, bids and command outcomes using a disposable profile.

## Where to make a change

| To change | Look in |
|---|---|
| What it says | `Sources/TheGuardCore/Look/Words.swift`. Read it aloud first |
| When it speaks or steps in | `Sources/TheGuardCore/Rescue/Policy.swift` |
| Which apps are never paused | `Sources/TheGuardCore/Watching/Processes.swift`. Additions are welcome |
| What a right-click offers | `Sources/TheGuardCore/Look/ActionTable.swift`, then `Sources/TheGuard/Menu/Actions.swift` |
| How agents take turns | `Sources/TheGuardCore/Agents/Turns.swift` and `Claims.swift` |
| Windows and Linux | [`portable/`](portable/README.md) |

If a rule or a sentence exists on both sides, change both.

## What a change needs

- **A test that fails without it.** Never remove a test or a signal to make something pass.
- **Plain words.** [Design](docs/DESIGN.md) says how TheGuard speaks and looks.
- **No new dependency** in the Mac app, no new permission, and no new use of the internet. The app checks GitHub for updates and reports. Optional usage collectors may invoke a signed-in provider CLI only when the user requests or enables that source. Tests use local fixtures for both.
- **Invented data only.** No real app lists, crash reports or names in tests, pictures or documents.

GitHub runs the tests on all three systems for every pull request.
