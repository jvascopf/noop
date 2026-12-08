import Foundation

/// A small, durable record of how the live heart-rate source behaved: a chest strap connecting, dropping and
/// reconnecting, and NOOP switching between straps (personal fork).
///
/// The strap log rotates by size and keeps about a day, so a strap that dropped mid-workout had left no
/// trace by the time anyone asked why. This file holds only those lifecycle lines, for 30 days, next to the
/// strap log (`OpenWhoop/device-events.log`). Diagnostic only: nothing reads it back.
enum DeviceEventLog {
    static let retentionDays = 30
    static let fileName = "device-events.log"

    /// Whether `line` is a lifecycle event worth keeping, as opposed to the source coordinator's routine
    /// chatter.
    static func isEvent(_ line: String) -> Bool {
        line.contains("HR-strap:") || line.contains("Source:")
    }

    /// Append `line`, stamped with the local date and time, then drop lines older than `retentionDays`.
    static func append(_ line: String, now: Date = Date()) {
        guard let url = fileURL() else { return }
        let stamped = stampFormatter.string(from: now) + " " + line + "\n"
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let kept = pruned(existing, now: now)
        try? (kept + stamped).write(to: url, atomically: true, encoding: .utf8)
    }

    /// `text` without the lines stamped more than `retentionDays` before `now`. A line whose stamp cannot be
    /// read is kept.
    static func pruned(_ text: String, now: Date) -> String {
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86_400)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).filter { line in
            guard line.count >= 19, let date = stampFormatter.date(from: String(line.prefix(19))) else { return true }
            return date >= cutoff
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    private static func fileURL() -> URL? {
        try? StorePaths.strapLogDirectory().deletingLastPathComponent().appendingPathComponent(fileName)
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}
