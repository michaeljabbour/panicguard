import XCTest
@testable import TheGuardCore

final class InstallTests: XCTestCase {
    func testOnlySelectedStableAssetWithMatchingBytes() throws {
        let fixture = #"{"tag_name":"v1.2.3","draft":false,"prerelease":false,"assets":[{"name":"TheGuard-1.2.3.dmg","size":3,"digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}"#
        func parse(_ raw: String, _ mine: String = "1.2.2") throws -> MacRelease {
            try MacRelease(Data(raw.utf8), version: "1.2.3", mine: mine)
        }
        let release = try parse(fixture)
        XCTAssertEqual(release.url.absoluteString, "https://github.com/michaeljabbour/theguard/releases/download/v1.2.3/TheGuard-1.2.3.dmg")
        try release.verify(Data("abc".utf8))
        XCTAssertThrowsError(try release.verify(Data("abd".utf8)))
        XCTAssertThrowsError(try release.verify(Data("ab".utf8)))
        XCTAssertThrowsError(try parse(fixture, "1.2.4"))
        for key in ["false","digest","v1.2.3","TheGuard-"] {
            XCTAssertThrowsError(try parse(fixture.replacingOccurrences(of: key, with: "true")))
        }
    }

    func testReplacementAndRollbackWithSpacesInPaths() throws {
        let fm = FileManager.default
        for success in [true, false] {
            let folder = fm.temporaryDirectory.appendingPathComponent("Mock app " + UUID().uuidString)
            defer { try? fm.removeItem(at: folder) }
            let old = folder.appendingPathComponent("TheGuard.app")
            let new = folder.appendingPathComponent("test stage/TheGuard.app")
            for (dir, name) in [(old, "old"), (new, "new")] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data().write(to: dir.appendingPathComponent(name))
            }
            let proc = try MacRelease.exchange(old, new, waitingFor: Int32.max, launcher: success ? "/usr/bin/true" : "/usr/bin/false")
            proc.waitUntilExit()
            XCTAssertTrue(fm.fileExists(atPath: old.appendingPathComponent(success ? "new" : "old").path))
        }
    }

    func testSlowDownloadKeepsAnIdleLimitAndUsesReleaseSize() {
        let config = MacRelease.transferConfiguration()
        XCTAssertEqual(config.timeoutIntervalForRequest, 60)
        XCTAssertGreaterThanOrEqual(config.timeoutIntervalForResource, 8_354_481.0 / 10_000)
        let transfer = MacRelease.Transfer(size: 8_354_481, report: { _ in })
        XCTAssertEqual(transfer.percent(0), 0)
        XCTAssertEqual(transfer.percent(2_285_464), 27)
        XCTAssertEqual(transfer.percent(9_000_000), 100)
    }

    func testPublishedDownloadInTemporaryFolder() async throws {
        guard let version = ProcessInfo.processInfo.environment["TG_TEST_RELEASE"] else { throw XCTSkip("Opt-in release smoke test") }
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let candidate = try await MacRelease.prepare(version: version, mine: "0", app: dir.appendingPathComponent("TheGuard.app")) { percent in
            if percent.isMultiple(of: 10) { print("Release download \(percent)%") }
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: candidate.appendingPathComponent("Contents/MacOS/TheGuard").path))
    }

    func testIsolatedUpdateFromInstalledMacBundle() throws {
        let env = ProcessInfo.processInfo.environment
        guard let previous = env["TG_TEST_OLD_APP"], let built = env["TG_TEST_NEW_APP"] else {
            throw XCTSkip("Requires two signed test bundles")
        }
        let fm = FileManager.default
        let old = URL(fileURLWithPath: previous)
        let next = URL(fileURLWithPath: built)
        let team = try XCTUnwrap(MacRelease.team(old))
        XCTAssertEqual(MacRelease.team(next), team)
        func version(_ app: URL) throws -> String {
            let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: plist, format: nil) as? [String:Any])
            XCTAssertEqual(info["CFBundleIdentifier"] as? String, "io.github.michaeljabbour.theguard")
            return try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        }
        let from = try version(old), to = try version(next)
        XCTAssertTrue(Updates.isNewer(to, than: from))
        for rollback in [false, true] {
            let dir = fm.temporaryDirectory.appendingPathComponent("isolated upgrade " + UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }
            let a = dir.appendingPathComponent("TheGuard.app")
            let stage = dir.appendingPathComponent("stage")
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
            let b = stage.appendingPathComponent("TheGuard.app")
            try fm.copyItem(at: old, to: a)
            try fm.copyItem(at: next, to: b)
            try MacRelease.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", b.path])
            let proc = try MacRelease.exchange(a, b, waitingFor: Int32.max, launcher: rollback ? "/usr/bin/false" : "/usr/bin/true")
            proc.waitUntilExit()
            XCTAssertEqual(try version(a), rollback ? from : to)
            try MacRelease.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", a.path])
            print("Verified signed test copy \(from) to \(to) · \(rollback ? "rollback" : "replacement")")
        }
    }
}
