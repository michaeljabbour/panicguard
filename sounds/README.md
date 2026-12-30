# TheGuard's sounds

Plucked strings and felt, all in D. Recorded with ElevenLabs on a paid plan in December 2026, then tuned, layered and leveled in code. They are not covered by the MIT license that covers the code.

| File | When | Loudest |
|---|---|---|
| `news` | Something you may want to know | -25 LUFS |
| `question` | It needs an answer | -22 |
| `held` | An app was paused. The ring stops as the felt lands | -23 |
| `released` | An app is running again | -23 |
| `all-clear` | There is enough memory again | -21 |
| `emergency` | Look now. Two pairs, 0.95 s apart | -17 |
| `chris-paused` | "One app is paused. Your computer was almost out of memory." | -17 |
| `chris-critical` | "Your computer is almost out of memory. Save your work now." | -17 |
| `chris-clear` | "All clear. It's safe to carry on." | -17 |

Marshall and Kimberly say short sentences that combine, each recorded in five phrasings and leveled to about -17 LUFS. `marshall-app-paused-3` is Marshall, the sentence `app-paused`, the third phrasing. Marshall is chosen to begin with.

| Sentence | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| `memory-full` | Memory is almost full. | You're nearly out of memory. | Your computer is running out of memory. | There's hardly any memory left. | Memory is about to run out. |
| `memory-ran-low` | Memory almost ran out. | Your computer nearly ran out of memory. | Memory got very low. | Memory was nearly full. | There was almost no memory left. |
| `too-hot` | Your computer is too hot. | Your computer is overheating. | Your computer has gotten too hot. | This computer is running too hot. | The temperature is too high. |
| `may-be-paused` | Something may still be paused. | An app might still be paused. | I may have left something paused. | There may be an app still on pause. | Something might still be on hold. |
| `app-paused` | One app is paused. | I've paused one app. | So I paused an app. | One app is on hold for now. | I put one app on pause. |
| `apps-paused` | More than one app is paused. | I've paused some apps. | So I paused some apps. | Some apps are on hold for now. | I put some apps on pause. |
| `agents-paused` | Agent work is paused. | I've paused some agent work. | So I put agent work on hold. | Agent work is on hold for now. | Some agent work is on pause. |
| `not-enough` | Pausing wasn't enough. | Pausing apps hasn't fixed it. | That's even with apps paused. | I've paused what I can. | Pausing alone won't fix this. |
| `save-work` | Save your work now. | Save what you're working on. | Please save your work right away. | Now's the time to save your work. | Save anything you don't want to lose. |
| `quit-app` | Quit an app you don't need. | Then close an app you're not using. | Then quit something you can spare. | After that, quit an app or two. | And quit anything you don't need. |
| `cool-down` | Let it cool down. | Then give it some air. | Then let it rest for a while. | Then give it a few minutes to cool. | And let it cool off for a bit. |
| `check-screen` | Check the screen. | The details are on screen. | Take a look when you can. | You'll find the details on screen. | Have a look at the screen. |
| `memory-normal` | Memory is back to normal. | There's enough memory again. | Your computer has room again. | All clear, memory's fine again. | Memory has recovered. |
| `safe-to-resume` | It's safe to resume. | You can resume what was paused. | Resume whenever you're ready. | What was paused can start again. | You can pick up where you left off. |
| `carry-on` | You can carry on. | You're good to keep going. | There's nothing you need to do. | You can get back to work. | Carry on as you were. |

Some phrasings begin with "So" or "Then" and are used only after another sentence. `Speaker.swift` and `voice.rs` choose.

`mac/` is AAC for the Mac app. `wav/` holds the six sounds and Chris for Windows and Linux, and `voice/` holds the sentences for them, packed as IMA ADPCM to keep the program small.
