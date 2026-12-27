# Privacy

TheGuard has no account, no analytics and no server. Nothing about you leaves the computer unless you send it.

## When it uses the internet

There are two times, and both are plain questions to GitHub about this public project. Neither says anything about you, though GitHub sees your internet address as any website does.

| Asks | When | To stop it |
|---|---|---|
| Is there a new version? | Once a day | Settings, General, Look for new versions |
| What came of my reports, and what has been reported already? | When you open Feedback, and once a day while a report of yours is open | Don't open Feedback. Without an open report it never asks by itself |

What you type in Feedback is compared with other reports' titles on your own computer. It isn't sent while you write.

## What you can send

- **Feedback.** TheGuard only opens GitHub's own page, filled in. You read it and press the button there. It's public. It has what you wrote, a short code, and your version and system unless you switch them off. If you switch on the last hour, it adds twelve lines of memory, processor and graphics use, without app names.
- **Ask.** This opens an AI agent you already have, with app names, readings and crash reports. If that agent uses an online model, they go to its maker.

## What it keeps

On a Mac, in `~/Library/Application Support/TheGuard`, readable only by you. It never records file names, window titles, or what you type.

| File | Holds |
|---|---|
| `flight.jsonl` and `flight.*` | About six weeks of readings, the ten biggest apps by name, and what TheGuard did |
| `crashes` | Its own copy of Mac crash reports, because cleaning apps delete the originals |
| `today.json`, `access.json`, `met.json` | Which apps used the camera, microphone or screen today, are using them now, and have been seen before |
| `events.json` | Earlier today, and a little before |
| `feedback.json` | Your reports, and what came of them |
| `paused.json` | What is paused now, so it can always be let go |
| `decisions.jsonl`, `record.jsonl` | What agents asked for and what they really used |
| `rubric.json`, `seal.json` | The rules for agents, and a seal that notices if something else changes them |
| `ask` | The question for an agent you asked. Deleted after half an hour |

It all fits in 100 MB: 60 for readings, 20 for crash reports, 15 for agents and 5 for the rest. The oldest goes first. `./scripts/uninstall.sh` removes everything.

## What other programs can see

Programs that run as you can ask TheGuard for the same readings you see, and agents can write a report for you to read. They can't see a report you haven't sent, change a setting, or send anything. The connection is a file only you can open. Nothing listens on the network.
