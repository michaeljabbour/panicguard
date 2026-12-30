import XCTest
@testable import TheGuardCore

/// The same invented computer as in `portable/src/containers.rs`, shortened from what Docker 29 answers.
final class ContainersTests: XCTestCase {
    private let list = """
    [{"Id":"aa1","Names":["/shop-tight-1"],"Image":"alpine","State":"running","Status":"Up 9 seconds","Labels":{"com.docker.compose.project":"shop","com.docker.compose.service":"tight","com.docker.compose.project.working_dir":"/Users/me/dev/shop"},"Mounts":[]},
     {"Id":"aa2","Names":["/shop-loop-1"],"Image":"alpine","State":"restarting","Status":"Restarting (1) 1 second ago","Labels":{"com.docker.compose.project":"shop","com.docker.compose.service":"loop","com.docker.compose.project.working_dir":"/Users/me/dev/shop"},"Mounts":[]},
     {"Id":"aa3","Names":["/db"],"Image":"postgres:16@sha256:ab","State":"running","Status":"Up 2 hours (unhealthy)","Labels":{},"Mounts":[{"Type":"bind","Source":"/Users/me/other/data"},{"Type":"volume","Source":"/var/lib/x"}]},
     {"Id":"aa4","Names":["/idle"],"Image":"sha256:0123","State":"running","Status":"Up 2 hours","Labels":null,"Mounts":null}, {"Id":5}, "x", {"Id":"aa5","State":"exited"}]
    """
    private func decode<T: Decodable>(_ s: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(s.utf8)) }
    private func stat(_ used: Int, _ files: Int, _ limit: Int, _ cpu: UInt64) throws -> ContainerEngine.Stats { try decode("{\"memory_stats\":{\"usage\":\(used),\"limit\":\(limit),\"stats\":{\"inactive_file\":\(files)}},\"cpu_stats\":{\"cpu_usage\":{\"total_usage\":\(cpu)}}}") }
    private func sample() throws -> ContainerEngine {
        let g = 1 << 30, m = 1 << 20, rows: [ContainerEngine.Lenient<ContainerEngine.Listed>] = try decode(list)
        return ContainerEngine.read("Docker", rows.compactMap(\.it), .init(MemTotal: UInt64(8 * g), NCPU: 4), ["aa1": (try stat(125 * m, 5 * m, 128 * m, 5_000_000_000), 2_000_000_000), "aa2": (try decode("{\"memory_stats\":{}}"), 1), "aa3": (try stat(3 * g, g, 8 * g, 9), 2_000_000_000), "aa4": (try stat(300 * m, 0, 8 * g, 1), 5)],
                                    before: ["aa1": (4_000_000_000, 1_000_000_000), "aa3": (50, 1_000_000_000)])
    }
    func testEachContainerSaysWhatItHolds() throws {
        let e = try sample(); XCTAssertEqual(e.all.map(\.title), ["db", "tight · shop", "loop · shop", "idle"], "what needs a person comes first"); let db = e.all[0], loop = e.all[2]
        XCTAssertEqual(db.bytes, 2 << 30, "files kept at hand aren't counted"); XCTAssertNil(db.limit, "the whole machine isn't a limit"); XCTAssertNil(db.share, "a counter that went back says nothing"); XCTAssertEqual(db.words, "postgres:16. Its own health check is failing.")
        XCTAssertEqual(e.all[1].words, "alpine, 1.0 processors busy. It is close to its own limit of 128 MB, and programs in it can be stopped there."); XCTAssertNil(loop.bytes); XCTAssertTrue(loop.matters && loop.words.hasSuffix("It keeps stopping and starting again."))
        XCTAssertEqual(e.all[3].words, "an image without a name."); XCTAssertFalse(e.all[3].matters); XCTAssertEqual(e.blame, "In Docker, db uses the most, 2.0 GB.")
    }
    func testWhatTheMachineAroundThemTakes() throws {
        var e = try sample(); XCTAssertEqual(e.words, "4 containers use 2.4 GB."); e.held = 9 << 30; XCTAssertEqual(e.words, "4 containers use 2.4 GB, but Docker holds 9.0 GB of this computer\u{2019}s memory. Quitting it gives all of that back, and stops them.")
        e.held = 3 << 30; XCTAssertEqual(e.words, "4 containers use 2.4 GB."); e.total = 5 << 29; XCTAssertTrue(e.full && e.words.contains("most of the 2.5 GB Docker may use")); e.held = nil; XCTAssertFalse(e.full)
        e.all = []; XCTAssertEqual(e.words, "Docker is open. No container is running."); XCTAssertNil(e.blame); e.held = 4 << 30; XCTAssertTrue(e.words.contains("No container is running, but Docker holds 4.0 GB"))
        let v = ContainerEngine.held([ContainerEngine(name: "Docker"), ContainerEngine(name: "Colima")], [Usage(name: "Docker", bundlePath: nil, memory: 7), Usage(name: "limactl", bundlePath: nil, memory: 5), Usage(name: "Dock", bundlePath: nil, memory: 3)]); XCTAssertEqual(v.map(\.held), [7, 5])
        XCTAssertNil(ContainerEngine.held([ContainerEngine(name: "Colima"), ContainerEngine(name: "Colima test")], [Usage(name: "limactl", bundlePath: nil, memory: 5)])[0].held)
    }
    func testAContainerStandsBesideTheSessionInItsFolder() throws {
        var e = try sample(); let h = "/Users/me"; e.beside([(h, "home"), (h + "/dev", "dev"), (h + "/dev/shop", "shop"), (h + "/other/data/x", "deep"), (h + "/dev/shopping", "not it")], home: h)
        XCTAssertEqual(e.all.map(\.session), ["deep", "shop", "shop", nil]); XCTAssertTrue(e.all[1].words.contains("same folder as shop")); XCTAssertFalse(String(decoding: try JSONEncoder().encode(e.told), as: UTF8.self).contains("Users"), "folders are compared and never shown")
    }
    func testAnswersWholeInPiecesAndBroken() {
        func b(_ s: String) -> String? { ContainerEngine.body(Array(s.utf8)).map { String(decoding: $0, as: UTF8.self) } }
        XCTAssertEqual(b("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n[]"), "[]"); XCTAssertEqual(b("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n[1,\r\n2;x=y\r\n2]\r\n0\r\n\r\n"), "[1,2]")
        for bad in ["HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\n[1", "HTTP/1.1 404 Not Found\r\n\r\n{}", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n[1", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n7fffffffffffffff\r\n[", "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n-5\r\n[", "nonsense", ""] { XCTAssertNil(b(bad), bad) }
    }
    func testWhatItKeepsOnTheDisk() throws {
        let g = 1 << 30, d: ContainerEngine.Disk = try decode("{\"LayersSize\":1,\"ImageUsage\":{\"TotalSize\":\(142 * g),\"Reclaimable\":\(112 * g)},\"VolumeUsage\":{\"TotalSize\":\(43 * g),\"Reclaimable\":\(42 * g)},\"BuildCacheUsage\":{}}"), v = d.places("Docker")
        XCTAssertEqual(v.map(\.name), ["Docker images", "Docker volumes"]); XCTAssertEqual(v[0].words(0), "First measurement. 112 GB in images no container uses"); XCTAssertTrue(v[1].words(0).hasSuffix("They can hold data"))
        let old: ContainerEngine.Disk = try decode("{\"LayersSize\":\(5 * g),\"BuildCache\":[{\"Size\":\(g)},{\"Size\":\(g)}],\"Volumes\":[{\"UsageData\":{\"Size\":-1}},{\"UsageData\":{\"Size\":\(g)}},{\"UsageData\":null}],\"Containers\":[{\"SizeRw\":\(g)},{}]}")
        XCTAssertEqual(old.places("Docker").map { $0.mb >> 10 }, [5, 2, 1, 1], "older engines list every piece")
    }
    func testEveryEngineIsAskedOnce() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent("tg-\(UUID().uuidString.prefix(8))").path; defer { try? fm.removeItem(atPath: home) }
        for d in [".docker/run", ".colima/default", ".colima/work", ".colima/empty"] { try fm.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        for f in [".docker/run", ".colima/default", ".colima/work"] { XCTAssertTrue(fm.createFile(atPath: home + "/\(f)/docker.sock", contents: nil)) }; try fm.createSymbolicLink(atPath: home + "/system", withDestinationPath: home + "/.docker/run/docker.sock")
        XCTAssertEqual(ContainerEngine.lines(home: home, system: home + "/system").map(\.name), ["Docker", "Colima", "Colima work"]); _ = ContainerEngine.look(within: 2)
    }
}
