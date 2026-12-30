# Guide

This describes the Mac. Windows and Linux have the same parts, and [their page](../portable/README.md) says what differs.

This guide covers the 0.6.0 release candidate. [Check the roadmap](ROADMAP.md) to see what is included in the current download.

## Connecting agents

Choose the link icon beside **AI pressure** or open **Now → Connections**. Choose an app on the left to [share resources](AGENTS.md#connect). Choose a source on the right for [usage](USAGE.md) or [session activity](HEALTH.md). Review the permissions and confirm. Each connection has its own **Manage** button.

![Now with current AI activity and a shortcut to Connections, using sample data](pictures/now-activity.png)

The Now dashboard shows current AI app memory, peak reported context, the lowest reported percentage left and active claims. Repeated launch failures take priority over the allowance. The live readings disappear while you replay the past. Choose **AI activity** for details and **Bidding and quota advice** to change the reserve.

## The menu

Click the icon in the menu bar, or press Control Option Command G.

The number beside the icon counts distinct apps currently detected using the microphone, camera, screen or location. Select the active app count at the top of the menu for an app-by-app list. Choose a resource icon to see its history. The gear opens macOS settings for that resource. Keyboard and mouse entries indicate permission only.

- **Memory, CPU, GPU** at the top. Click one to rank the apps by it.
- **AI pressure** shows CPU and memory by app, reported approvals and stalls, and memory claims.
- **Menu size** controls how much you see at once. Choose **Large** in the AI pressure row to open a flyout beside the app list. Choose **Small** to return to the shorter list. TheGuard remembers your choice under **Settings → General → Menu size**. On narrow screens, AI pressure opens in place. **Connections** opens the [MCP client list](AGENTS.md#check-connections-on-mac). **Agents** opens the overview.
- **Heat** opens thermal details on Mac, including the system thermal state and leading CPU users.
- **The apps**, each as a line. Click one to raise it into its last hour. The button on the right pauses or resumes it.
- **Who's listening**: microphone, camera, screen, and the apps that can follow your keyboard. Click the row for everyone who used one today.
- **Right-click anything** to see what it's using and what it's doing, with everything you can do about it, such as Never pause, or Tell me every time.

| Key | Does |
|---|---|
| Up, Down | Move through the apps |
| Return | Open one |
| Space | Pause or resume it |
| Control Return | Its right-click list |
| 1, 2, 3 | Rank by memory, CPU or GPU |
| Tab | Move to the next thing |
| Escape | Step back, then close |

## Notices

One is open at a time. Click a waiting line to bring it up. An emergency always comes to the front.

- **News** leaves after 14 seconds. Its line shortens to show how long is left, and pointing at it stops the clock.
- **Questions** stay until you answer. An agent's request goes after two minutes.
- **The keyboard is never taken.** Control Option Command G moves it to the notice, and Escape gives the safe answer.
- **Right-click** a notice to snooze warnings for an hour, open the console, or send feedback about it. Emergencies get through a snooze.
- **Missed one?** Right-click the icon and choose Earlier today.

## When memory runs out

TheGuard pauses the app that's growing, or the biggest one it safely can. You then choose **Keep paused**, **Resume** or **Quit it**. A paused app's windows won't respond until you resume it. Nothing it had open is lost, but calls and downloads may drop.

To stop this happening by itself, turn off Settings, Emergencies, Pause the biggest app. To protect one app, right-click it and choose Never pause it.

## The console

Open it from the menu, or right-click the icon.

- **Now.** All of the memory as 256 lines, grouped by app, and how much is free. Click or drag along the time record to go back up to three days. Replay plays the whole period in ten seconds. Click an app to follow it through time.
- **Agents.** Overview shows AI app memory and CPU separately from claims, session context and warnings. On Mac, Turns and Issues appear when relevant. [Session reporting](HEALTH.md) explains the thresholds and client setup. You can put one first, ask it to use less, or hold it.
- **Reports.** The week's crash reports in plain words. The original text is one click away. If the Mac crashed more than once, it says whether it was the same problem.
- **Settings.**

![An earlier moment](pictures/timeline.png)

## Updates

Choose **Check for updates** in the menu. An up arrow in the menu bar indicates that a newer version is available. The number after AI counts active claims. The separate app count tracks system access. Open Settings → General to control update checks. TheGuard checks GitHub automatically at most once per 24 hours, including across restarts. You can also check manually. When a newer stable build is available, choose **Install and restart** to download and verify it. The menu and Settings show the download percentage, then **Verifying…**. Downloads can take up to 20 minutes. If no data arrives for a minute, retry when the connection improves. A source push or draft release does not trigger an update. People on 0.5.0 still use that version’s existing update flow.

## Feedback

Choose **Report an issue or suggest an idea** to open the form beside the menu, or press Feedback in the console. The optional seven-day summary shows hardware and how often known apps appeared among the ten biggest memory users. Review the exact text before continuing to GitHub. Choose problem, idea or question, and write. **See exactly what goes** shows the whole report, word for word. The version and system are included unless you switch them off. The last hour's readings are left out unless you switch them on, and never name an app.

**Continue on GitHub** opens GitHub with it filled in. You send it there with your own account, and anyone can read it. If someone reported the same thing, press **Me too** to open theirs.

**Yours** shows what came of each: waiting for you to send it, sent, read, being worked on, or done and in which version. A notice comes only for a reply or an ending.

## Sound and voice

On Mac, turn on **Lines sound when you touch them** in Settings → Sound and movement. Drag across a few lines to try it. Thick lines play lower notes. Sweeping quickly softens overlapping notes. The Volume slider also controls these strings.

Alerts use six short recordings of plucked strings. In an emergency, a recorded voice can say so out loud: turn on Settings, Sound and movement, Say emergencies out loud, and pick Marshall, Kimberly or Chris. It never names an app. Lines can also sound when the pointer crosses them, which is off to begin with. On the Mac, the small speaker at the bottom of the menu turns it on and off.

If movement distracts you, set Lines move to When touched. Reduce Motion in System Settings stops all of it.

## From a terminal

```sh
G=~/Applications/TheGuard.app/Contents/MacOS/TheGuard
```

| Command | Does |
|---|---|
| `$G --status` | One reading in plain words |
| `$G --json` | The same for programs, with every app. Add `--reports` for crash reports |
| `$G --report 24` | What this Mac has been doing for the last 24 hours |
| `$G --export 24` | The same as raw data, app names removed. `--with-names` keeps them |
| `$G --reports` | This week's crash reports, explained |
| `$G --pause Music`, `--resume Music` | Pauses or resumes an app. When a program runs this, you're asked first |
| `$G --feedback "What happened"` | Writes a report for you to read and send. Add `--kind idea` or `question` |
| `$G --feedback-status` | What came of your reports. Add `--json` for programs |
| `$G --claim 12000 -- swift test` | Waits for 12 GB of room, runs the command, and gives the room back |
| `$G --turns` | Which agents have claimed what |
| `$G --console` | Opens the console |
| `$G --demo all` | Every notice, made up |
| `$G --drill` | Tries every known way round the agents' rules on throwaway programs |
| `$G --help` | All of them |

## What it costs

With the menu closed, about a twentieth of one percent of a processor core in our test, and a few small writes a minute. It looks every five seconds, and the system wakes it when memory gets tight.
