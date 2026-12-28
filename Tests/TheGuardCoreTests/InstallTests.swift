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

    func testPublishedDownloadInTemporaryFolder() async throws {
        guard let version = ProcessInfo.processInfo.environment["TG_TEST_RELEASE"] else { throw XCTSkip("Opt-in release smoke test") }
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let candidate = try await MacRelease.prepare(version: version, mine: "0", app: dir.appendingPathComponent("TheGuard.app"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: candidate.appendingPathComponent("Contents/MacOS/TheGuard").path))
    }
}
