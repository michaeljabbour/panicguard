# Design

The person reading an alert is in the middle of something else, on a Mac that has gone slow. Everything follows from that.

## Rules

1. **Name the app first.** "Blender is paused", not "Memory pressure critical". Work started by a background tool is credited to whoever started it.
2. **Then what happened, what was done, what to do.** In that order, in everyday words. A test fails if jargon creeps in.
3. **The safe choice is the prominent one.** Quitting takes a second click, and asks the app politely so it can offer to save. Force is only offered if that fails.
4. **Never take the keyboard, but always give it.** Alerts float without stealing focus. Control-Option-Command-G moves to one, Escape picks the safe answer, and agent questions are in the menu too.
5. **Say when it's over.** An alarm with no all-clear leaves people worrying.
6. **Be quiet.** Short spikes are ignored. The same warning waits half an hour. Snooze silences warnings, never emergencies.
7. **Say it once.** A crash is mentioned one time, even after an update or reinstall. Routine reports never interrupt anyone; they wait in the console.
8. **Never blame wrongly.** After a crash it says what was running, and that this doesn't make it guilty.

## Lines

Thickness is memory. Movement is work. Felt holds a line still, and is the only green. A bead is watching or listening. Two or more strands twisted together are a kind of app. An open group is a tray: a bar for its name, and a lighter field with its apps set in, so it's clear what belongs to it even when several are open. On the Mac, nothing pops up when you point. A right-click opens with the facts, then what you can do. Lists that open elsewhere in the menu use the same tray. Strain is amber with a triangle and danger is ember with a dot, so neither depends on color. There are four finishes: black, stone, navy and rust. When memory runs out, the whole menu turns ember, and that's the only time it does. With Reduce Motion every line is straight and still, and the numbers say who is working.

## Notices

One is open and the rest wait as lines, three at most and then a count. Emergencies come first, then questions, then news, and nothing covers an emergency. When the same thing happens again its notice is updated, without a second sound. Only news leaves by itself, and its line shows how long it has left. Nothing slides in under a pointer that is about to click, except an emergency.

A notice's line says what kind it is: held by felt, moving while something still goes on, broken by a crash, or with a bead when someone is watching.

## Feedback

The person sends it, and sees every word first. It is written in the app because that's where the problem is, and sent on GitHub because that's where the answer will be. An agent can write one but never send one, and the report says who wrote it. A person hears about it again only when there's a reply or an ending.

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

The voice is three recorded lines, in a choice of three voices: Marshall, Kimberly and Chris. It speaks only about running out of memory, and never names an app. The system's speech engine isn't used. The voice is off by default, and stays quiet when VoiceOver is on or the Mac isn't set to English. If a recording is missing, there's silence.

A line catches on the pointer, stretches, slips off and rings. It can sound too, if you turn that on: that string is worked out in code, tuned to the recordings, and lower for thicker lines.

## Accessibility

Every alert is announced to VoiceOver. Meaning is never carried by colour, sound or motion alone. Reduce Motion is respected. Anything that needs a decision stays until it gets one, and warnings that tidy themselves away wait while the pointer is over them.

## Staying alive in an emergency

- The alert window and sounds are built at launch, not when memory has run out.
- The rescue has its own queue. Nothing on it launches a program or writes to disk, so nothing can be in its way.
- It pauses what is growing. If the real cause can't be paused, it says so rather than freeze a bystander.
- What is about to be paused is written to disk first. If that fails, nothing is paused.
- Quitting lets go of everything first, before it waits for anything else.
- Processes are identified by start time as well as number, so a recycled number is never signalled.

## Costing nothing

A monitor that slows the Mac is part of the problem. It looks every five seconds when all is well and every second when it isn't, and macOS wakes it the moment memory gets tight. The menu only exists while it's open. Nothing moves behind the lock screen. A check opens and closes the real one and fails if anything is left running. [How it's built](ARCHITECTURE.md) has the rest.

## Not yet known

The thresholds are judgement, checked by tests and drills, not by a study of real emergencies. Nobody has watched people use this under stress. Both would be valuable contributions.
