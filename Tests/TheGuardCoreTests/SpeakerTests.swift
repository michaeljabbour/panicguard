@testable import TheGuardCore
import XCTest

final class SpeakerTests: XCTestCase {
    private func say(_ s: inout Speaker, _ c: Speaker.Cause, _ t: TimeInterval) -> String { s.ask(c, t); return (s.next(t)?.words ?? []).map { String($0.dropLast(2)) }.joined(separator: " ") }

    func testWhatHappenedThenWhatWasDoneThenWhatToDo() {
        for (c, want) in [(Speaker.Cause.short, "memory-full save-work quit-app"), (.stillShort, "memory-full not-enough save-work"), (.appPaused, "memory-ran-low app-paused check-screen"), (.appsPaused, "memory-ran-low apps-paused check-screen"), (.agentsPaused, "memory-ran-low agents-paused check-screen"), (.hot, "too-hot save-work cool-down"), (.unsure, "may-be-paused check-screen")] { var s = Speaker(); XCTAssertEqual(say(&s, c, 0), want) }
        var s = Speaker(); _ = say(&s, .appPaused, 0); XCTAssertEqual(say(&s, .resume, 90), "memory-normal safe-to-resume"); _ = say(&s, .short, 5_000); XCTAssertEqual(say(&s, .clear, 5_090), "memory-normal carry-on")
    }
    func testSeveralAtOnceBecomeOne() {
        var s = Speaker(); s.ask(.appPaused, 0); s.ask(.appPaused, 1); XCTAssertEqual(s.next(2)?.cause, .appsPaused); XCTAssertNil(s.next(2))
        s = Speaker(); s.ask(.hot, 0); s.ask(.agentsPaused, 0); s.ask(.appPaused, 1); s.ask(.agentsPaused, 1); XCTAssertEqual(s.next(2)?.cause, .appPaused); XCTAssertEqual(s.next(6)?.cause, .hot, "and the other waits its turn"); XCTAssertNil(s.next(6))
        s = Speaker(); s.ask(.hot, 0); XCTAssertNil(s.next(Speaker.stale + 1), "or is left to the screen")
    }
    func testWhatIsNoLongerTrueIsNeverSaid() {
        var s = Speaker(); s.ask(.short, 0); s.ask(.appPaused, 1); XCTAssertEqual(s.next(2)?.cause, .appPaused); XCTAssertNil(s.next(2))
        s = Speaker(); s.ask(.short, 0); s.ask(.clear, 1); XCTAssertNil(s.next(2), "it came and went before anyone was told")
        s = Speaker(); _ = say(&s, .short, 0); s.hush(); _ = say(&s, .clear, 60); XCTAssertEqual(say(&s, .clear, 70), "", "all clear is said once")
    }
    func testARepeatIsShorterAndThenTheVoiceRests() {
        var s = Speaker(); XCTAssertEqual(say(&s, .appPaused, 0), "memory-ran-low app-paused check-screen"); XCTAssertEqual(say(&s, .appPaused, 200), "app-paused"); XCTAssertEqual(say(&s, .appPaused, 400), "app-paused"); XCTAssertEqual(say(&s, .appPaused, 600), "")
        XCTAssertEqual(say(&s, .short, 700), "memory-full save-work quit-app", "but not when only the person can help"); XCTAssertEqual(say(&s, .short, 800), ""); XCTAssertEqual(say(&s, .short, 1_050), "memory-full save-work"); XCTAssertEqual(say(&s, .appPaused, 4_000), "memory-ran-low app-paused check-screen", "later it's news again")
    }
    func testNobodyIsToldToDoTheSameThingTwiceInAMinute() { var s = Speaker(); _ = say(&s, .short, 0); s.ask(.hot, 10); let w = s.next(10)?.words ?? []; XCTAssertEqual(w.count, 2); XCTAssertEqual(w.last, "cool-down-1", "and nothing says Then without a first") }
    func testOnlySomethingThatMattersMoreCutsIn() {
        for (n, now, want) in [(Speaker.Cause.short, Speaker.Cause.appPaused, true), (.clear, .short, true), (.resume, .appPaused, true), (.appPaused, .hot, true), (.appPaused, .clear, true), (.appPaused, .short, false), (.hot, .appPaused, false), (.appPaused, .appPaused, false), (.unsure, .clear, false)] { XCTAssertEqual(n.interrupts(now), want, "\(n) over \(now)") }
    }
    func testEveryPhrasingIsUsedBeforeOneComesBackAndEachFits() {
        for _ in 0..<200 {
            var s = Speaker(), got: [Int] = []; for _ in 0..<20 { let n = s.pick(.appPaused, after: .memoryRanLow); XCTAssertNotEqual(n, got.last); got.append(n) }
            XCTAssertEqual(got.prefix(5).sorted(), [1, 2, 3, 4, 5]); for _ in 0..<12 { XCTAssertNotEqual(s.pick(.appPaused, after: nil), 3, "So I paused an app, after nothing"); XCTAssertEqual(s.pick(.quitApp, after: .memoryFull), 1) }
        }
    }
    func testAVoiceWithOnlyWholeLinesKeepsTheSameManners() {
        var s = Speaker(); func t(_ c: Speaker.Cause, _ at: TimeInterval) -> String { s.ask(c, at); return s.next(at, lines: true)?.words.joined() ?? "" }
        XCTAssertEqual(t(.appPaused, 0), "paused"); XCTAssertEqual(t(.appPaused, 100), ""); XCTAssertEqual(t(.hot, 100), ""); XCTAssertEqual(t(.resume, 200), "clear")
    }
}
