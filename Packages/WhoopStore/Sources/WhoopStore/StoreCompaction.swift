import Foundation
import GRDB

/// Rewrites a large store into a smaller, lossless layout (personal fork).
///
/// The per-second streams are keyed on `(deviceId, ts)` but stored as rowid tables, so SQLite keeps every key
/// twice: once in the table and once in the primary-key index. On a 77-day WHOOP 4.0 store (2.2 GB) those
/// indexes were a third of the file. `WITHOUT ROWID` stores the row in the key index itself, with the same
/// columns, constraints and queries.
///
/// The rewrite builds a new file beside the live one, checks it, and renames it over the original, so an
/// interruption at any point leaves the original untouched. It runs from `StoreOpenGate`, before the first
/// connection of the process is handed out, and only when the app allows it (`WhoopStore.compactionAllowed`).
///
/// `rrInterval` keeps its rowid: its second index would then carry the whole four-column key and give the
/// space back. Tables created by a migration stay rowid tables until a store is compacted, so both layouts
/// are supported everywhere; the one reader that needed `rowid` is `streamFrontierSQL`.
enum StoreCompaction {
    static let compactTables = ["hrSample", "gravitySample", "spo2Sample", "skinTempSample", "respSample"]
    /// Below this a rewrite is not worth a wait at launch.
    static let minimumBytes: Int64 = 300_000_000
    /// Holds, per compacted stream, what `MAX(rowid)` was for a rowid table: a number that grows with every
    /// row inserted and never with a duplicate. Kept by an insert trigger on each table.
    static let frontierTable = "streamFrontier"

    struct Failure: Error, CustomStringConvertible { let description: String }
    struct Outcome { let bytesBefore: Int64; let bytesAfter: Int64; let seconds: Double }

    static func triggerName(_ table: String) -> String { "streamFrontier_\(table)" }
    static func stagingPath(_ path: String) -> String { path + ".compacting" }

    static func fileSize(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Free space on the volume holding `directory`; 0 when it cannot be read, which refuses the rewrite.
    private static func availableBytes(at directory: URL) -> Int64 {
        #if os(watchOS)
        return Int64((try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? 0)
        #else
        return (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        #endif
    }

    static func removeStaging(for path: String) {
        for suffix in ["", "-journal", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: stagingPath(path) + suffix)
        }
    }

    /// The rowid tables among `compactTables` that this store could still compact.
    static func pendingTables(_ db: Database) throws -> [String] {
        try compactTables.filter { table in
            let sql = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
                                          arguments: [table])
            return sql.map { !$0.uppercased().hasSuffix("WITHOUT ROWID") } ?? false
        }
    }

    /// Rewrite the store at `path`. The caller must hold the only access to it, with every connection closed
    /// and the WAL checkpointed. Throws without changing the original.
    static func run(path: String, freeBytes: Int64? = nil) throws -> Outcome {
        let started = Date()
        let fm = FileManager.default
        let staging = stagingPath(path)
        removeStaging(for: path)
        let before = fileSize(path)
        let free = freeBytes ?? availableBytes(at: URL(fileURLWithPath: path).deletingLastPathComponent())
        guard free > before + 200_000_000 else {
            throw Failure(description: "needs \(before / 1_000_000 + 200) MB free, has \(free / 1_000_000)")
        }
        do {
            let queue = try DatabaseQueue(path: staging)
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = OFF")
                try db.execute(sql: "PRAGMA synchronous = OFF")
                try db.execute(sql: "PRAGMA cache_size = -32000")
                try db.execute(sql: "ATTACH DATABASE ? AS src", arguments: [path])
                // A damaged original is left for the repair paths that know about it, never rewritten.
                try quickCheck(db, schema: "src")
                try copy(db)
                try verify(db)
                try db.execute(sql: "DETACH DATABASE src")
            }
            try queue.close()
            // The pages were written without syncing; make them durable before the file can become the store.
            let handle = try FileHandle(forUpdating: URL(fileURLWithPath: staging))
            try handle.synchronize()
            try handle.close()
            guard fileSize(path + "-wal") == 0 else { throw Failure(description: "the original gained a WAL") }
            #if os(iOS)
            try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                  ofItemAtPath: staging)
            #endif
            for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: path + suffix) }
            guard rename(staging, path) == 0 else { throw Failure(description: "rename failed (errno \(errno))") }
        } catch {
            removeStaging(for: path)
            throw error
        }
        return Outcome(bytesBefore: before, bytesAfter: fileSize(path), seconds: Date().timeIntervalSince(started))
    }

    private static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Every table with its CREATE statement, `sqlite_*` internals excluded.
    private static func tables(_ db: Database) throws -> [(name: String, sql: String)] {
        try Row.fetchAll(db, sql: """
            SELECT name, sql FROM src.sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY rowid
            """).map { ($0["name"], $0["sql"]) }
    }

    private static func isRowid(_ sql: String) -> Bool { !sql.uppercased().hasSuffix("WITHOUT ROWID") }

    private static func copy(_ db: Database) throws {
        for pragma in ["user_version", "application_id"] {
            let value = try Int.fetchOne(db, sql: "PRAGMA src.\(pragma)") ?? 0
            try db.execute(sql: "PRAGMA main.\(pragma) = \(value)")
        }
        let all = try tables(db)
        var frontiers: [(String, Int64)] = []
        for (name, sql) in all {
            let compacting = compactTables.contains(name) && isRowid(sql)
            try db.execute(sql: compacting ? sql + " WITHOUT ROWID" : sql)
            let columns = try Row.fetchAll(db, sql: "PRAGMA src.table_info(\(quoted(name)))")
                .map { quoted($0["name"] as String) }.joined(separator: ", ")
            if compacting {
                frontiers.append((name, try Int64.fetchOne(
                    db, sql: "SELECT COALESCE(MAX(rowid), 0) FROM src.\(quoted(name))") ?? 0))
                try db.execute(sql: "INSERT INTO main.\(quoted(name)) (\(columns)) SELECT \(columns) FROM src.\(quoted(name)) ORDER BY deviceId, ts")
            } else if isRowid(sql) {
                // Rowids are read by a few tables' ordering and by the fingerprint, so they are kept.
                try db.execute(sql: "INSERT INTO main.\(quoted(name)) (rowid, \(columns)) SELECT rowid, \(columns) FROM src.\(quoted(name)) ORDER BY rowid")
            } else {
                try db.execute(sql: "INSERT INTO main.\(quoted(name)) (\(columns)) SELECT \(columns) FROM src.\(quoted(name))")
            }
        }
        for sql in try String.fetchAll(db, sql: """
            SELECT sql FROM src.sqlite_master
            WHERE type IN ('index', 'trigger', 'view') AND sql IS NOT NULL ORDER BY rowid
            """) { try db.execute(sql: sql) }
        try db.execute(sql: "CREATE TABLE IF NOT EXISTS main.\(frontierTable) (name TEXT PRIMARY KEY NOT NULL, n INTEGER NOT NULL)")
        for (name, frontier) in frontiers {
            try db.execute(sql: "INSERT OR REPLACE INTO main.\(frontierTable) (name, n) VALUES (?, ?)",
                           arguments: [name, frontier])
            try db.execute(sql: """
                CREATE TRIGGER \(triggerName(name)) AFTER INSERT ON \(quoted(name))
                BEGIN UPDATE \(frontierTable) SET n = n + 1 WHERE name = '\(name)'; END
                """)
        }
    }

    private static func verify(_ db: Database) throws {
        for (name, _) in try tables(db) {
            let old = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM src.\(quoted(name))")
            let new = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM main.\(quoted(name))")
            guard old == new else {
                throw Failure(description: "\(name) has \(new ?? -1) rows, expected \(old ?? -1)")
            }
        }
        try quickCheck(db, schema: "main")
    }

    private static func quickCheck(_ db: Database, schema: String) throws {
        let check = try String.fetchOne(db, sql: "PRAGMA \(schema).quick_check(1)")
        guard check == "ok" else { throw Failure(description: "quick_check of \(schema): \(check ?? "no answer")") }
    }

    /// SQL for a stream's insertion frontier in whichever layout the table has. Keyed on the trigger rather
    /// than the counter table, so a later migration that rebuilds the table falls back to `rowid`.
    static func streamFrontierSQL(_ table: String, triggers: Set<String>) -> String {
        triggers.contains(triggerName(table))
            ? "(SELECT n FROM \(frontierTable) WHERE name = '\(table)')"
            : "(SELECT COALESCE(MAX(rowid), 0) FROM \(table))"
    }
}
