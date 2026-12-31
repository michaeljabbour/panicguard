# Designing TheGuard

A developer starts a build, leaves two agents running and joins a call. The Mac slows down. They need three answers before they can get back to the call. **What changed? What is TheGuard doing? What needs my attention?**

[Try the interactive menu](https://michaeljabbour.github.io/theguard/#menu) · [Explore the console](https://michaeljabbour.github.io/theguard/#console) · [Privacy](PRIVACY.md) · [Implementation](ARCHITECTURE.md)

## From the menu to the console

![Large menu with an agent that needs approval, the apps, context, subscription limits and sessions](../site/access.png)

*Mac 0.6.1 with sample data.*

Every surface keeps one order: **who needs you**, then **how much pressure there is** on the computer, the context and the subscription, then **what is running**, then **what happened before**.

| Question | Start here | What to look for |
| --- | --- | --- |
| Is an agent waiting for me? | The icon, then the first rows of the menu | A speech bubble counts agents that wait. Each has a row with the reason and how long. A click brings its window forward where the desktop allows it. |
| Can I start a long job now? | Menu → Context and subscription | The bar shows what is used and the mark shows how much of the limit's time has gone. A bar past its mark runs out early. |
| Why is the Mac slow? | Memory, CPU, GPU or Heat | Sort by a resource. Open an app for its history. **Agents → Workload** traces programs to the session that started them. |
| Who can see or hear me right now? | The icon's eye, then the last row of the menu | The count covers distinct apps with detected live access. Permission alone does not establish current use. |
| Can I start another build? | Bids | The table shows how much memory is up for bids, who is next and what each bid counts for. **Timeline** adds when each turn ends. |
| Which clients have connected to TheGuard? | Settings → AI tools | Compare each profile with the sessions currently reporting that client name. |
| What happened while I was away? | Console → History | Turns finished, time spent waiting for you, failures, and the session that changed most before a slowdown. |

### The icon

It answers two questions without a click: does an agent need me, and is anyone watching? Each has its own sign and count, so neither number can be mistaken for the other. When nobody waits and a limit or context passes 90%, that shows instead. In an emergency the icon stands alone.

### Small and Large on Mac

Small shows the fullest context and the limit that runs out first, above the highest-ranked apps. Paused apps stay first. **Show more** expands the list. Grouped lists scroll without hiding a category permanently.

Large is one layout, not Small with a column attached. It keeps the app list in view beside every context, limit and session. A missing report leaves context unknown. An app holding memory can use almost no CPU.

| Small | Large |
| --- | --- |
| ![Small menu with agents that need you, one context, one limit and the top apps](pictures/menu-small.png) | ![Large menu with every limit and session beside the apps](pictures/menu-large.png) |

## Designed for AI Maximalists

![Agents overview with sample readings and session activity](pictures/agents-overview.png)

### Read the three signals separately

- **CPU and memory** come from the machine. A process can be idle while it holds several gigabytes. Show small CPU readings precisely and leave the memory figure visible.
- **Context** comes from a recent session report. Show the highest reported percentage, with its source. Below 75% there is room left, at 75% it is filling, and at 90% it is near the limit. Use words alongside color. If a client supplies only a token count with no window size, leave the percentage unavailable.
- **Progress** comes from events. Ten minutes of silence during an open command warrants a look. A slow build, a pending approval and a stuck tool call can all look quiet. Show the last evidence and let the person investigate.

A loaded model can occupy memory between requests. The optional Ollama collector reports residency. Where available, llama.cpp counters add evidence of work. Keep model size separate from app totals because those readings can overlap.

### Give agents room to cooperate

Two agents need the same simulator. One has a turn, the other waits. Show who holds it and what the next agent needs. A reservation describes what an agent requested. Measured use describes what happened. Keep both visible when explaining a decision.

[Session reporting](HEALTH.md) and [resource negotiation](AGENTS.md) are independent. Local hooks can report progress without granting app controls. Agents that only need to coordinate resources can use the resource-only MCP connection.

## What stays local

| Action | Data boundary |
| --- | --- |
| Explore the website | The examples run in the browser with invented readings and bundled assets. They do not inspect the visitor’s computer. |
| Monitor apps | Readings and history stay on the computer. Programs running under the same user account can request readings through the local interface. |
| Enable session hooks | The adapter extracts counters and state locally. Client approvals still apply. Disconnect in Settings → AI agents. |
| Choose Ask | The selected agent receives diagnostic context. An online agent may send it to its provider. |
| Check for updates | TheGuard contacts GitHub automatically every few hours and when it is opened, at most once an hour. Manual checks and requested downloads also use the network. |
| Report a problem | Review the draft locally. Continuing opens a prefilled GitHub page. Posting there makes the issue public. Feedback can also check GitHub for existing issues and replies. |

See [Privacy](PRIVACY.md) for file locations, retention and network controls. A local interface still needs to distinguish reading a measurement from taking an action.

## Writing an alert

1. **Name the app first.** "Blender is paused", not "Memory pressure critical". Work started by a background tool is credited to whoever started it.
2. **Then what happened, what was done, what to do.** In that order, in everyday words. A test fails if jargon creeps in.
3. **The safe choice is the prominent one.** Quitting takes a second click, and asks the app politely so it can offer to save. Force is only offered if that fails.
4. **Never take the keyboard, but always give it.** Alerts float without stealing focus. Control-Option-Command-G moves to one, Escape picks the safe answer, and agent questions are in the menu too.
5. **Say when it's over.** An alarm with no all-clear leaves people worrying.
6. **Be quiet.** Short spikes are ignored. The same warning waits half an hour. Snooze silences warnings, never emergencies.
7. **Say it once.** A crash is mentioned one time, even after an update or reinstall. Routine reports never interrupt anyone; they wait in the console.
8. **Never blame wrongly.** After a crash it says what was running, and that this doesn't make it guilty.

## Lines

| Visual cue | Meaning |
| --- | --- |
| Thickness | Memory held by the app |
| Movement | Work in progress |
| Felt across a still line | The app is paused |
| Bead | Detected watching or listening |
| Twisted strands | Apps grouped by kind |
| Amber triangle or ember dot | Strain or danger |

The time record has two colors, and both also show without color. Sage marks when an app used the microphone, camera or screen, each in its own named row. Amber marks strain: a processor or graphics line at 90%, memory at 85% or under pressure, or a context at 75%. The line is higher and heavier there. Ember marks critical memory pressure or a context at 90%. A thin line follows the pointer, because the time and readings at the top are of that moment and not of the handle's.

An expanded group keeps its apps on a lighter field under its name. On Mac, a right-click opens the facts first, followed by available actions. The four finishes are black, stone, navy and rust. Reserve a full ember menu for a memory emergency. With Reduce Motion, keep lines straight and use numbers to convey activity.

## Notices

One is open and the rest wait as lines, three at most and then a count. Emergencies come first, then questions, then news, and nothing covers an emergency. When the same thing happens again its notice is updated, without a second sound. Only news leaves by itself, and its line shows how long it has left. Nothing slides in under a pointer that is about to click, except an emergency.

A notice's line says what kind it is: held by felt, moving while something still goes on, broken by a crash, or with a bead when someone is watching.

A line breaks, and its ends curl back, only when the whole computer went down: a system crash, or on Mac a restart nobody asked for. When an app crashes the line dips and holds.

## Feedback

On Mac, open the form beside the menu so the person can still see what went wrong. An agent may draft a report. Identify its author and leave submission to the person.

Keep the seven-day summary off by default. Show the exact text before continuing. The summary groups unrecognized apps and excludes raw logs and session reports. Hardware and app combinations can still identify someone. Preserve the draft if the browser cannot open.

## Sound

Six recordings of plucked strings and felt, all in D, told apart by rhythm as well as pitch:

| Sound | Means |
|---|---|
| News | Something you may want to know |
| Question | It needs an answer |
| Held | An app was paused. The ring stops as the felt lands |
| Let go | An app is running again |
| All clear | There is enough memory again |
| Emergency | Look now. It plays twice and is the loudest |

The voice is recorded, in a choice of three: Marshall, Kimberly and Chris. It speaks only about emergencies, and never names an app. The system's speech engine isn't used. Marshall and Kimberly say short sentences that combine: what happened, what TheGuard did, what to do. Each sentence is recorded in five phrasings, and all five are used before one comes back. Chris has three whole lines.

How it behaves, the same on every system:

- The sound comes first, then the words. Nothing is ever said over something else. What happens during the sound is told as one message.
- What matters more ends the message, but never in the middle of a sentence. The rest waits its turn, and after 20 seconds it's left to the screen.
- What is no longer true isn't said. All clear is said only if the voice said there was trouble.
- The same thing again within 10 minutes is said in fewer words. After three alarms in half an hour the voice rests, and only the sound plays. If nothing could be paused it still speaks, at most every 5 minutes, because only the person can help.
- When the person pauses or resumes something, the voice finishes its sentence and stops. Turning it off stops it at once.
- It's off by default. It stays quiet when a screen reader is on, the system isn't in English, or the camera or microphone is in use, and on the Mac when the screen is off. The sound still plays.
- If a recording is missing, there's silence.

The rules are in `Speaker.swift` and `voice.rs`. Change both.

A line catches on the pointer, stretches and releases. Optional synthesized plucks follow the order of the sweep. Thicker lines sound lower, and every line in a view has its own note as far as the notes go, from a scale of five in D, so any sweep is in tune with itself and with the recordings. The timing and weight wander a little, as a hand does. Strings never sound over an alert or a voice. Keep overlapping notes quiet and playback off the main thread so fast movements stay responsive.

## Accessibility

Every alert is announced to VoiceOver. Meaning is never carried by colour, sound or motion alone. Reduce Motion is respected. Anything that needs a decision stays until it gets one, and warnings that tidy themselves away wait while the pointer is over them.

## Staying alive in an emergency

- The alert window and sounds are built at launch, not when memory has run out.
- The rescue has its own queue. Nothing on it launches a program or writes to disk, so nothing can be in its way.
- It pauses what is growing. If the real cause can't be paused, it says so rather than freeze a bystander.
- What is about to be paused is written to disk first. If that fails, nothing is paused.
- Quitting lets go of everything first, before it waits for anything else.
- Processes are identified by start time as well as number, so a recycled number is never signalled.

## Keeping monitoring lightweight

A monitor that slows the Mac is part of the problem. It looks every five seconds when all is well and every second when it isn't, and macOS wakes it the moment memory gets tight. The menu only exists while it's open. Nothing moves behind the lock screen. A check opens and closes the real one and fails if anything is left running. [How it's built](ARCHITECTURE.md) has the rest.

## Review a change

1. Try the narrowest menu, the wide panel and a keyboard-only pass. Expand a row and check focus after closing it.
2. Compare a session at 81% with a client that has never sent a report. Only the first should have a context meter.
3. Pause and resume an app with sound off and Reduce Motion on. The state and next action should still be clear.
4. Review a sample weekly report without posting it. Check the text and what happens if the browser fails to open.
5. Test the [homepage](../site/README.md) at phone and desktop widths. Use sample readings, local assets and no analytics.

## Open questions

The thresholds are judgement, checked by tests and drills, not by a study of real emergencies. Nobody has watched people use this under stress. Both would be valuable contributions.
