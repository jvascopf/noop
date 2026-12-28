import XCTest
import WhoopProtocol
@testable import WhoopStore

/// The 60-day limit on raw sensor rows (personal fork).
final class SensorRetentionTests: XCTestCase {
    private let day = 86_400

    func testTheCutoffIsLocalNoonSixtyDaysBack() {
        // 2026-12-28 10:00 UTC, and the same instant one hour east.
        let now = 1_798_452_000
        let midnight = now - now % day
        XCTAssertEqual(SensorRetention.cutoff(now: now, tzOffsetSeconds: 0), midnight - 60 * day + 43_200)
        XCTAssertEqual(SensorRetention.cutoff(now: now, tzOffsetSeconds: 3_600), midnight - 3_600 - 60 * day + 43_200)
        // The 60 calendar days the step calibration reads are all kept.
        XCTAssertLessThan(SensorRetention.cutoff(now: now, tzOffsetSeconds: 0), midnight - 59 * day)
    }

    func testAPassNeverReachesADayWithoutItsSensorRows() {
        let midnight = 20_000 * day, lookback = 30 * 3_600
        func days(_ requested: Int, _ pruned: Int?) -> Int {
            SensorRetention.scorableDays(requested: requested, nowLocalMidnight: midnight, prunedBefore: pruned,
                                         lookbackSeconds: lookback)
        }
        let pruned = midnight - 60 * day + 43_200
        XCTAssertEqual(days(4_000, nil), 4_000)
        XCTAssertEqual(days(21, pruned), 21)
        let wide = days(4_000, pruned)
        XCTAssertGreaterThanOrEqual(midnight - (wide - 1) * day - lookback, pruned)
        XCTAssertLessThan(midnight - wide * day - lookback, pruned)
    }

    func testOnlyOldSensorRowsGo() async throws {
        let store = try await WhoopStore.inMemory()
        let ts = Array(0..<1_000)
        let s = Streams(hr: ts.map { HRSample(ts: $0, bpm: 60) }, rr: ts.map { RRInterval(ts: $0, rrMs: 900) },
                        spo2: ts.map { SpO2Sample(ts: $0, red: 1, ir: 2) },
                        skinTemp: ts.map { SkinTempSample(ts: $0, raw: 3) },
                        resp: ts.map { RespSample(ts: $0, raw: 4) },
                        gravity: ts.map { GravitySample(ts: $0, x: 0, y: 0, z: 1) })
        for id in ["a", "b"] { _ = try await store.insert(s, deviceId: id) }
        let before = try await store.analysisFingerprint()
        let deleted = try await store.pruneSensorRows(before: 600, batch: 70)
        XCTAssertEqual(deleted, 600 * 4 * 2)
        for id in ["a", "b"] {
            let grav = try await store.gravitySamples(deviceId: id, from: 0, to: 2_000, limit: 5_000)
            XCTAssertEqual(grav.map(\.ts), Array(600..<1_000))
            let hr = try await store.hrSamples(deviceId: id, from: 0, to: 2_000, limit: 5_000)
            XCTAssertEqual(hr.count, 1_000)
            let rr = try await store.rrIntervals(deviceId: id, from: 0, to: 2_000, limit: 5_000)
            XCTAssertEqual(rr.count, 1_000)
        }
        let after = try await store.analysisFingerprint()
        XCTAssertEqual(after, before, "a prune must not trigger a rescore")
        let again = try await store.pruneSensorRows(before: 600)
        XCTAssertEqual(again, 0)
        let stopped = try await store.pruneSensorRows(before: 900) { true }
        XCTAssertEqual(stopped, 0)
    }
}
