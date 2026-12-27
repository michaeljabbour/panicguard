# Guide

This describes the Mac. Windows and Linux have the same parts, and [their page](../portable/README.md) says what differs.

## The menu

Click the icon in the menu bar, or press Control Option Command G.

- **Memory, CPU, GPU** at the top. Click one to rank the apps by it.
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
- **Agents.** Who is working, who is waiting, and anything worth a look. You can put one first, ask it to use less, or hold it.
- **Reports.** The week's crash reports in plain words. The original text is one click away. If the Mac crashed more than once, it says whether it was the same problem.
- **Settings.**

![An earlier moment](pictures/timeline.png)

## Feedback

Press Feedback in the console. Choose problem, idea or question, and write. **See exactly what goes** shows the whole report, word for word. The version and system are included unless you switch them off. The last hour's readings are left out unless you switch them on, and never name an app.

**Continue on GitHub** opens GitHub with it filled in. You send it there with your own account, and anyone can read it. If someone reported the same thing, press **Me too** to open theirs.

**Yours** shows what came of each: waiting for you to send it, sent, read, being worked on, or done and in which version. A notice comes only for a reply or an ending.

## Sound and voice

Six short recordings of plucked strings. In an emergency, a recorded voice can say so out loud: turn on Settings, Sound and movement, Say emergencies out loud, and pick Marshall, Kimberly or Chris. It never names an app. Lines can also sound when the pointer crosses them, which is off to begin with. On the Mac, the small speaker at the bottom of the menu turns it on and off.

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
