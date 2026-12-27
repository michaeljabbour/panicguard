import AVFoundation
@testable import TheGuard
import TheGuardCore
import XCTest

@MainActor final class SoundTests: XCTestCase {
    /// Every recording is there and plays, in every voice, and only the chosen voice is loaded.
    func testEveryRecordingIsThere() throws {
        for v in Sound.voices { let s = Sound(voice: v); XCTAssertEqual(s.clips.count, Sound.Clip.allCases.count); XCTAssertEqual(s.lines.count, 3)
            for l in Sound.Line.allCases { let u = try XCTUnwrap(Sound.file("\(v)-\(l.rawValue)")); XCTAssertEqual(try XCTUnwrap(s.lines[l]).duration, try AVAudioPlayer(contentsOf: u).duration, accuracy: 0.01) } }
        let marshall = Sound(voice: "marshall"), unknown = Sound(voice: "nobody"); XCTAssertEqual(unknown.lines[.clear]?.duration, marshall.lines[.clear]?.duration)
    }
    func testTheVoiceStaysQuietWhenItShould() {
        XCTAssertTrue(Sound.speaks(on: true, reader: false, language: "en-GB")); XCTAssertFalse(Sound.speaks(on: false, reader: false, language: "en-US"))
        XCTAssertFalse(Sound.speaks(on: true, reader: true, language: "en-US")); XCTAssertFalse(Sound.speaks(on: true, reader: false, language: "de-DE")); XCTAssertFalse(Sound.speaks(on: true, reader: false, language: nil))
    }
    /// The robot is gone for good.
    func testTheSpeechEngineIsNeverUsed() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardized; var read = 0
        for case let f as URL in FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)! where f.pathExtension == "swift" { read += 1; XCTAssertFalse(try String(contentsOf: f, encoding: .utf8).contains("AVSpeech" + "Synthesizer"), f.lastPathComponent) }; XCTAssertGreaterThan(read, 30)
    }
    func testEachNoticeHasItsOwnSound() {
        let p = PausedApp(name: "Music", bundlePath: nil, startedBy: nil, mainPid: 0, members: [:], memory: 0); func clip(_ k: AlertItem.Kind) -> Sound.Clip { AlertItem(kind: k, message: Message("a", "b")).clip }
        XCTAssertEqual(clip(.critical), .emergency); XCTAssertEqual(clip(.paused(p)), .emergency); XCTAssertEqual(clip(.agentPaused(p)), .held); XCTAssertEqual(clip(.quit(p)), .question); XCTAssertEqual(clip(.good), .allClear); XCTAssertEqual(clip(.warning), .news)
    }
}
