import Foundation
import GRDB

/// Rolling age limit for the bulky per-second sensor rows (personal fork).
///
/// Motion, respiration, SpO2 and skin-temperature rows are read to score a recent day and to draw its detailed
/// charts; the results live in `dailyMetric`, `sleepSession` and `metricSeries`, which are never touched here.
/// Heart rate and R-R are kept in full: every daily score can still be traced to them.
public enum SensorRetention {
    public static let days = 60
    public static let tables = ["gravitySample", "respSample", "spo2Sample", "skinTempSample"]

    /// Rows before this go: local noon, `days` days before today. Noon, so a night is kept or dropped whole;
    /// the step calibration, the longest reader, needs the 60 calendar days up to today and keeps them.
    public static func cutoff(now: Int, tzOffsetSeconds: Int) -> Int {
        let local = now + tzOffsetSeconds
        return local - local % 86_400 - tzOffsetSeconds - days * 86_400 + 43_200
    }

    /// How many days ending today a scoring pass may cover once rows before `prunedBefore` are gone. The oldest
    /// one must still have its whole read window, `lookbackSeconds` before its midnight: scoring a day from
    /// heart rate alone would replace a good result with a worse one.
    public static func scorableDays(requested: Int, nowLocalMidnight: Int, prunedBefore: Int?,
                                    lookbackSeconds: Int) -> Int {
        guard let prunedBefore else { return requested }
        let covered = (nowLocalMidnight - lookbackSeconds - prunedBefore) / 86_400 + 1
        return min(requested, max(1, covered))
    }
}

extension WhoopStore {
    /// Delete sensor rows older than `cutoff`, `batch` rows per transaction with a short rest between, so
    /// strap writes and reads get their turn and an interruption costs nothing. The file does not shrink: the
    /// freed pages take the rows that come next. Returns the rows deleted; `shouldStop` ends it early.
    @discardableResult
    public func pruneSensorRows(before cutoff: Int, batch: Int = 20_000,
                                shouldStop: @Sendable () async -> Bool = { false }) async throws -> Int {
        var deleted = 0
        for table in SensorRetention.tables {
            for deviceId in try sensorDeviceIds(table) {
                while true {
                    if Task.isCancelled { return deleted }
                    if await shouldStop() { return deleted }
                    let n = try deleteOldestSensorRows(table, deviceId: deviceId, before: cutoff, batch: batch)
                    deleted += n
                    if n < batch { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        }
        return deleted
    }

    /// The table's device ids, found by stepping through its key rather than reading every row.
    private func sensorDeviceIds(_ table: String) throws -> [String] {
        try syncRead { db in
            var ids: [String] = []
            while let next = try String.fetchOne(
                db, sql: "SELECT MIN(deviceId) FROM \(table) WHERE deviceId > ?", arguments: [ids.last ?? ""]) {
                ids.append(next)
            }
            return ids
        }
    }

    private func deleteOldestSensorRows(_ table: String, deviceId: String, before cutoff: Int, batch: Int) throws -> Int {
        try syncWrite { db in
            // `ts` is unique per device, so a bound on it is a bound on the row count.
            let bound = try Int.fetchOne(db, sql: """
                SELECT MAX(ts) FROM (SELECT ts FROM \(table) WHERE deviceId = ? AND ts < ? ORDER BY ts LIMIT ?)
                """, arguments: [deviceId, cutoff, batch])
            guard let bound else { return 0 }
            try db.execute(sql: "DELETE FROM \(table) WHERE deviceId = ? AND ts <= ?", arguments: [deviceId, bound])
            return db.changesCount
        }
    }
}
