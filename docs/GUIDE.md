# Guide

This describes the Mac. Windows and Linux have the same parts, and [their page](../portable/README.md) says what differs.

This guide includes the upcoming console changes. In 0.6.3, connections are in Agents → Setup or Computer → AI tools. [Check the roadmap](ROADMAP.md) to see what is included.

## Connecting agents

Open **Settings → AI tools** or choose **AI tools** on Now or in the menu. Choose an app under **Agent apps** to [share resources](AGENTS.md#connect). Choose a source under **AI sources** for [usage](USAGE.md) or [session activity](HEALTH.md). Review the permissions and confirm. Each connection has its own **Manage** button.

Repeated launch failures appear on Now, in the Large menu and under **Agents → Sessions**. Quota advice and the reserve are under **Bidding and quota advice** in **Settings → AI tools**. On Windows and Linux they are in **Settings → Subscriptions**, with the limit checks.

## The menu

Click the icon in the menu bar, or press Control Option Command G.

The icon carries two signs. A speech bubble with a number counts agents that wait for you: an approval, repeated failures, or no progress for ten minutes. An eye with a number counts apps using your microphone, camera, screen or location now. When nobody waits and a limit or a context passes 90%, that shows instead. In an emergency the icon stands alone. On Windows and Linux the icon gets a full dot for agents and a ring for apps, and pointing at it says both in words.

- **Who needs you** comes first. Each agent that waits for you has a row. A click brings its terminal, editor or app forward if it can be found, and opens Agents if not. GNOME and KDE on Wayland don't let programs do that, so there it always opens Agents.
- **Memory, CPU, GPU.** Click one to rank the apps by it.
- **Context and subscription.** The session with the fullest context, and the limit that runs out first with the time it resets. The small mark on a limit shows how much of its time has passed, so a bar beyond the mark is being used faster than it lasts. [Session reporting](HEALTH.md) says which clients report them.
- **Small and Large**, on Mac. Large puts context, every limit and the sessions beside the app list. TheGuard remembers your choice under **Settings → General → Menu size**. On narrow screens the menu stays small.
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

- **Now.** All of the memory as 256 lines, grouped by app, and how much is free. Beside it: who needs you, how full each context is, what is left of the subscription, and who uses the microphone, camera or screen. Click or drag along the time record to go back up to a week. Its Mic, Camera and Screen rows show when an app used each. Point at one to see which app. It shows context and sessions under processor, graphics and memory, with waits for approval in their own colour. Replay plays the whole period in ten seconds. Click an app to follow it through time.
- **Computer.** See how much memory and disk space are free, the average processor load over the last minute and the battery charge when available. Possible slowdowns appear first. Expand **Other checks** for the rest. On Mac, switch between **Hardware**, **Disk use**, **Ports** and **Containers**. Windows and Linux show them on one page. On Mac, apps that failed to start are listed here too, and **Investigate** opens your agent with the crash report. [What it leaves alone](PRIVACY.md#this-computer).

![Computer with sample readings and checks on a Mac](pictures/computer-overview.png)

- **Agents.**
  - **Sessions**: every session with its state and context, agents on the same files, subscription limits, and whether several sessions of one provider are failing together. [Session reporting](HEALTH.md) explains the thresholds and setup.
  - **Workload**: which session started which programs, who is using the simulator or emulator and the graphics processor, and MCP servers running more than once. [How each is found](HEALTH.md#workload).

    ![Workload with sample programs and repeated MCP servers](pictures/agents-workload.png)

- **Bids.** Agents take turns with heavy work by bidding for memory, and here you can watch.
  - **Table**: the memory is in the middle, to scale, with the part that is up for bids and the part the house always keeps free. Each agent has a seat, chips for the points it has left this hour, and a string to the memory it holds. A bid in front of a seat says what it counts for now, with what waiting has added. Click an agent to see why it waits, put it first, ask it to use less, or hold it. The chips move only when somebody bids or wins, and not at all with less motion.
  - **Timeline**: the same turns by time: who claimed memory or a tool, and until when.
- **History.** What happened in the last hour, day, three days or week: turns finished, time spent waiting for you, failures, and each slowdown with the session that changed most before it. **Crash reports** has the week's crashes in plain words, with the original text one click away. The week's line breaks on a day the whole computer went down, and only dips on a day an app crashed. Each such day says what happened, and clicking it shows its reports. If the Mac crashed more than once, it says whether it was the same problem.
- **Settings.** Connect apps and usage sources in **AI tools**. Choose **AI agents → Edit rules** to review agent limits.

![An earlier moment](pictures/timeline.png)

![What sessions did in the last day, with sample data](pictures/history.png)

## Updates

Choose **Check for updates** among the menu's extra choices. When a newer version is available, the menu offers it by itself. Open Settings → General to control update checks. TheGuard checks GitHub every few hours and when you open the menu or the console, but at most once an hour, including across restarts. You can also check manually on any system, in Settings → General. After an update, a note says which version you have now. When a newer stable build is available, choose **Install and restart** to download and verify it. The menu and Settings show the download percentage, then **Verifying…**. Downloads can take up to 20 minutes. If no data arrives for a minute, retry when the connection improves. A source push or draft release does not trigger an update. People on 0.5.0 still use that version’s existing update flow.

## Feedback

Choose **Send feedback** to open the form beside the menu, or press Feedback in the console. The optional seven-day summary shows hardware and how often known apps appeared among the ten biggest memory users. Review the exact text before continuing to GitHub. Choose problem, idea or question, and write. **See exactly what goes** shows the whole report, word for word. The version and system are included unless you switch them off. The last hour's readings are left out unless you switch them on, and never name an app.

**Continue on GitHub** opens GitHub with it filled in. You send it there with your own account, and anyone can read it. If someone reported the same thing, press **Me too** to open theirs.

**Yours** shows what came of each: waiting for you to send it, sent, read, being worked on, or done and in which version. A notice comes only for a reply or an ending.

## Sound and voice

On Mac, turn on **Lines sound when you touch them** in Settings → Sound and movement. Drag across a few lines to try it. Thick lines play lower notes, and lines close in thickness play neighbouring ones. Pull harder for a brighter note. **Strings** picks harp, nylon or steel. The strings stay quiet while an alert or a voice is playing. The Volume slider also controls these strings.

Alerts use six short recordings of plucked strings. In an emergency, a recorded voice can say so out loud: turn on Settings, Sound and movement, Say emergencies out loud, and pick Marshall, Kimberly or Chris. It never names an app. It says one thing at a time, says less when the same thing happens again, and stays quiet while your camera or microphone is in use. Lines can also sound when the pointer crosses them, which is off to begin with. On the Mac, the small speaker at the bottom of the menu turns it on and off.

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
| `$G --containers` | What runs in Docker, and how much memory each container uses |
| `$G --check` | What this Mac is made of, and what about it can slow agents |
| `$G --console` | Opens the console |
| `$G --demo all` | Every notice, made up |
| `$G --drill` | Tries every known way round the agents' rules on throwaway programs |
| `$G --help` | All of them |

## What it costs

With the menu closed, about a twentieth of one percent of a processor core in our test, and a few small writes a minute. It looks every five seconds, and the system wakes it when memory gets tight.
