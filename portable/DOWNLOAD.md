# TheGuard for Linux

Unpack this folder somewhere it can stay, then start the program from inside it:

```sh
./theguard --guard
```

It sits in the tray. On GNOME that needs the AppIndicator extension.

## Connect your AI agents

Both steps are optional and need Python, which most systems have. Open each client at least once first, so it has a profile to add to.

**Let agents take turns.** Needs Python 3.11 or later. The first command shows what would change. The second changes it.

```sh
python3 scripts/connect-agents.py
python3 scripts/connect-agents.py --apply
```

**Show what Claude Code and Codex sessions are doing.** Needs Python 3.9 or later.

```sh
python3 integrations/setup_sessions.py
```

Each command names the clients it found. If it prints nothing, it found none. Restart those clients, and approve TheGuard if they ask. Sessions then appear in the console under **Agents → Overview**.

[Turn-taking](https://github.com/michaeljabbour/theguard/blob/main/docs/AGENTS.md) and [agent health](https://github.com/michaeljabbour/theguard/blob/main/docs/HEALTH.md) explain the rest, including Amplifier and local models. Commands there that start with `scripts/` or `integrations/` work from this folder.

## Move, update or remove it

Your clients remember where this folder is. Before you move or delete it, disconnect them from inside it, with the same Python:

```sh
python3 scripts/connect-agents.py --remove --apply
python3 integrations/setup_sessions.py --remove
```

If you moved it, run the setup commands again from the new place. **Install and restart** in the app replaces the program and the scripts beside it. Until 0.6.1 it replaced only the program. If you update from there, or the app says some scripts weren't updated, quit TheGuard and unpack the new download over this folder:

```sh
tar -xzf theguard-NEW-linux-x64.tar.gz --strip-components=1 -C /path/to/this/folder
```

To remove TheGuard, disconnect your clients, quit it from the tray and run `./theguard --forget`. Delete this folder once that succeeds. Session reports are kept in `~/.theguard-health`, which you can delete too.
