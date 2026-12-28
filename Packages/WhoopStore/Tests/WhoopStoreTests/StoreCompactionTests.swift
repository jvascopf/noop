import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// The lossless rewrite of a large store (personal fork).
final class StoreCompactionTests: XCTestCase {
    private var path = ""

    override func setUp() {
        path = NSTemporaryDirectory() + "compaction-\(UUID().uuidString).sqlite"
    }

    override func tearDown() {
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) }
        StoreCompaction.removeStaging(for: path)
    }

    private func streams(_ range: Range<Int>) -> Streams {
        Streams(hr: range.map { HRSample(ts: $0, bpm: 60 + $0 % 50) },
                rr: range.map { RRInterval(ts: $0, rrMs: 900 + $0 % 50) },
                spo2: range.map { SpO2Sample(ts: $0, red: $0, ir: $0 + 1) },
                skinTemp: range.map { SkinTempSample(ts: $0, raw: $0) },
                resp: range.map { RespSample(ts: $0, raw: $0) },
                gravity: range.map { GravitySample(ts: $0, x: 0.1, y: Double($0), z: -1) },
                events: [], battery: [])
    }

    private func seed() async throws -> String {
        let store = try await WhoopStore(path: path)
        // Out of time order, as a backfill lands.
        _ = try await store.insert(streams(5_000..<6_000), deviceId: "b")
        _ = try await store.insert(streams(1_000..<4_000), deviceId: "a")
        let fingerprint = try await store.analysisFingerprint()
        try await store.checkpointWAL()
        try (store.registryWriter as? DatabasePool)?.close()
        return fingerprint
    }

    private func dump(_ p: String) throws -> [String: [Row]] {
        try DatabaseQueue(path: p).read { db in
            var out: [String: [Row]] = [:]
            for t in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite%'")
            where t != StoreCompaction.frontierTable {
                let n = try db.columns(in: t).count
                out[t] = try Row.fetchAll(db, sql: "SELECT * FROM \(t) ORDER BY " + (1...n).map(String.init).joined(separator: ","))
            }
            return out
        }
    }

    func testEveryRowSurvivesAndTheFileShrinks() async throws {
        _ = try await seed()
        let before = try dump(path)
        let outcome = try StoreCompaction.run(path: path, freeBytes: .max)
        XCTAssertEqual(try dump(path), before)
        XCTAssertLessThan(outcome.bytesAfter, outcome.bytesBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: StoreCompaction.stagingPath(path)))
        let queue = try DatabaseQueue(path: path)
        let pending = try await queue.read { try StoreCompaction.pendingTables($0) }
        XCTAssertEqual(pending, [])
    }

    func testTheFingerprintHoldsThroughCompactionAndDuplicatesAndMovesOnNewRows() async throws {
        let original = try await seed()
        _ = try StoreCompaction.run(path: path, freeBytes: .max)
        let store = try await WhoopStore(path: path)
        let compacted = try await store.analysisFingerprint()
        XCTAssertEqual(compacted, original)
        _ = try await store.insert(streams(1_000..<1_100), deviceId: "a")
        let duplicate = try await store.analysisFingerprint()
        XCTAssertEqual(duplicate, original)
        let counts = try await store.insert(streams(100..<110), deviceId: "a")
        XCTAssertEqual(counts.hr, 10)
        let older = try await store.analysisFingerprint()
        XCTAssertNotEqual(older, original)
        let hr = try await store.hrSamples(deviceId: "a", from: 0, to: 1_001, limit: 100)
        XCTAssertEqual(hr.count, 12)
    }

    func testTooLittleSpaceLeavesTheOriginalAlone() async throws {
        _ = try await seed()
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try StoreCompaction.run(path: path, freeBytes: 1_000))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before)
    }
}
