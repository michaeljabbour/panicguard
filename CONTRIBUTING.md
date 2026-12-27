# Contributing

```sh
swift test                                          # the rules
swift run TheGuard --rehearse .scratch/live       # the real alert window, plus a fire drill
swift run TheGuard --snapshot .scratch/shots      # pictures of every screen, light and dark
swift run TheGuard --check-menu                      # opens and closes the real menu, and checks it costs nothing after
./scripts/check-coming.sh                            # first run, quitting, and coming back after being killed
./scripts/check-install.sh                           # installs and updates a test copy in a folder of its own
cd portable && cargo test --features unattended     # Windows and Linux, on real programs
```

- **Wording** lives in `Words.swift`. Read it aloud before you send it.
- **Rules** live in `Policy.swift`. A change needs a test that fails without it.
- **Apps that should never be paused** are listed in `Processes.swift`. Additions are welcome.
- No dependencies, no network access, no new permissions.

If TheGuard paused something it shouldn't have, please open an issue with the app's name and the output of `--status`.
