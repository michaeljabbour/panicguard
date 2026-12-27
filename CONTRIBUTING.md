# Contributing

```sh
swift test                                          # the rules
swift run PanicGuard --rehearse .scratch/live       # the real alert window, plus a fire drill
swift run PanicGuard --snapshot .scratch/shots      # pictures of every screen, light and dark
```

- **Wording** lives in `Words.swift`. Read it aloud before you send it.
- **Rules** live in `Policy.swift`. A change needs a test that fails without it.
- **Apps that should never be paused** are listed in `Processes.swift`. Additions are welcome.
- No dependencies, no network access, no new permissions.

If PanicGuard paused something it shouldn't have, please open an issue with the app's name and the output of `--status`.
