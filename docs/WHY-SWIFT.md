# Why Swift and not Rust?

Because we measured. The same sensor loop was written both ways, calling the same macOS functions, and run on an M5 Max with 1,149 processes:

| Processor time or memory | Swift | Rust |
|---|---|---|
| One reading of every sensor | 0.91 ms | 0.79 ms |
| One scan of every process | 3.2 ms | 3.2 ms |
| Memory, no interface | 2.9 MB | 2.7 MB |

Nearly all of the time is spent inside macOS, answering the questions. The language asking them barely matters. At one reading every five seconds, the difference is about two seconds of processor time a day.

What does cost memory is having an interface at all: the app uses about ten times what the core does. A Rust version would load the same macOS interface libraries to show the same alerts, or give up native alerts and VoiceOver.

We'd reconsider for a version with no interface, for Macs used as servers, or if someone measures something different.
