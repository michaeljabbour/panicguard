import XCTest
@testable import TheGuardCore

/// The same cases as in `portable/src/started.rs`.
final class StartedTests: XCTestCase {
    var s = Started()
    override func setUp() { s = Started() }
    func c(_ by: UInt64, _ since: Int, names: Bool = false, _ f: String...) -> Started.Claiming { .init(by: by, since: since, names: names, folders: f) }
    func who(_ id: String, _ made: Int, _ now: Int, _ claims: [Started.Claiming] = [], at: String...) -> UInt64? { s.whose(id, made: made, places: at, claims: claims, now: now) }

    func testTheAgentWhoseCommandMadeIt() {
        s.saw(100, []); s.saw(101, [.init(by: 1, id: 7)]); s.saw(102, [])
        XCTAssertEqual(who("a", 101, 102), 1); XCTAssertNil(who("old", 50, 102)); XCTAssertNil(who("later", 110, 111))
        s.saw(120, [.init(by: 1, id: 8), .init(by: 2, id: 9)]); XCTAssertNil(who("both", 120, 121), "it could be either"); XCTAssertEqual(who("a", 120, 121), 1, "an answer stays")
        for t in 121..<400 { s.saw(t, [.init(by: 1, id: 8)]) }; XCTAssertNil(who("person", 390, 400), "a command left open says nothing")
    }
    func testAClaimThatNamesDockerCountsToo() {
        XCTAssertEqual(who("a", 100, 101, [c(3, 99, names: true), c(5, 99)]), 3); XCTAssertNil(who("b", 80, 101, [c(3, 99, names: true)]), "made before the claim"); XCTAssertNil(who("c", 100, 101, [c(3, 99, names: true), c(4, 99, names: true)]))
        s.saw(100, [.init(by: 4, id: 1)]); XCTAssertEqual(who("d", 100, 101, [c(3, 99, names: true)]), 4, "a command says more than a claim"); XCTAssertTrue(Started.namesIt(["docker-compose"])); XCTAssertFalse(Started.namesIt(["simulator"]))
    }
    func testAFolderTheAgentWorksInCountsToo() {
        let all = [c(1, 99, "/Users/me/dev/shop"), c(2, 99, "/Users/me/dev/shopping")]
        XCTAssertEqual(who("a", 100, 101, all, at: "/Users/me/dev/shop/api"), 1); XCTAssertNil(who("b", 80, 101, all, at: "/Users/me/dev/shop"), "it was there before"); XCTAssertNil(who("c", 100, 101, all, at: "/Users/me/dev")); XCTAssertNil(who("d", 100, 101, all))
        for (f, y) in [("/", false), ("/Users", false), ("/Users/me", false), ("/var/run", false), ("/Users/me/dev", true), ("dev/a/b/c", false)] { XCTAssertEqual(Started.tells(f, home: "/Users/me"), y, f) }
    }
    func testACommandNotSeenYetCanStillBeFound() { XCTAssertNil(who("a", 100, 100)); s.saw(101, [.init(by: 1, id: 7)]); XCTAssertEqual(who("a", 100, 101), 1) }
    func testItAsksOnlyWhileAnAgentUsesDocker() {
        XCTAssertFalse(s.due(10, claims: false)); XCTAssertTrue(s.due(10, claims: true)); XCTAssertFalse(s.due(20, claims: true), "one at a time"); XCTAssertTrue(s.took([]).isEmpty); XCTAssertFalse(s.due(30, claims: false))
        s.saw(100, [.init(by: 1, id: 7)]); XCTAssertTrue(s.due(100, claims: false)); var copy = s; _ = copy.whose("a", made: 100, places: [], claims: [], now: 100)
        XCTAssertEqual(s.took([.init("a", made: 100, mb: 512), .init("b", made: 100, mb: nil)], copy), [1: [.init(made: 100, mb: 512)]]); XCTAssertFalse(s.due(101, claims: false)); XCTAssertTrue(s.due(102, claims: false)); _ = s.took([])
        s.saw(300, []); XCTAssertFalse(s.due(300, claims: false), "nothing of theirs is left")
    }
    func testDockerByItsFile() { for (f, y) in [("/usr/local/bin/docker", true), ("/x/cli-plugins/docker-compose", true), ("/Applications/Docker.app/Contents/MacOS/com.docker.backend", false), ("/bin/bash", false)] { XCTAssertEqual(Started.isCommand(f), y, f) } }
}
