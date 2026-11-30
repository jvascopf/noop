import Foundation
import WhoopProtocol
import WhoopStore

/// One workout's heart rate from a chest strap and a wrist sensor together (personal fork).
///
/// A chest strap (Polar H10 and the like) reads the heart's electrical signal; a wrist sensor reads blood
/// flow optically, lags at the start of an effort and runs a few bpm low at pace. On a run recorded with
/// both, the wrist alone set the saved figures while the chest strap's minutes were ignored. Here the chest
/// strap wins wherever it was recording and the wrist fills only the time it was not.
enum WorkoutHRMerge {
    /// A wrist sample within this many seconds of a chest sample is inside the chest strap's coverage and is
    /// dropped. A chest strap reports about once a second but skips the odd second, and a wrist reading
    /// slotted into each skip would pull the average toward the wrist.
    static let chestCoverSeconds = 5

    /// How much of a workout one device supplied, for "recorded by" on the workout screen.
    struct Source: Equatable {
        let deviceId: String
        let name: String
        /// Samples this device contributed to the merged series.
        let samples: Int
        let firstTs: Int
        let lastTs: Int
    }

    /// `chest` wherever it covers, `wrist` elsewhere, sorted by time. One sample per second: a chest sample
    /// wins a second both report.
    static func merged(chest: [HRSample], wrist: [HRSample]) -> [HRSample] {
        guard !chest.isEmpty else { return wrist.sorted { $0.ts < $1.ts } }
        let chestSorted = chest.sorted { $0.ts < $1.ts }
        var out = chestSorted
        var seen = Set(chestSorted.map(\.ts))
        var j = 0
        for w in wrist.sorted(by: { $0.ts < $1.ts }) {
            // Advance to the first chest sample not too far before `w`.
            while j < chestSorted.count && chestSorted[j].ts < w.ts - chestCoverSeconds { j += 1 }
            let covered = j < chestSorted.count && chestSorted[j].ts <= w.ts + chestCoverSeconds
            if !covered && seen.insert(w.ts).inserted { out.append(w) }
        }
        return out.sorted { $0.ts < $1.ts }
    }

    /// The devices behind `merged(chest:wrist:)`, chest straps first, each with the samples it kept.
    /// `chest` is keyed by device id; `names` maps an id to its display name.
    static func sources(chest: [String: [HRSample]], wristId: String, wrist: [HRSample],
                        names: [String: String]) -> [Source] {
        let allChest = chest.values.flatMap { $0 }
        let chestTs = Set(allChest.map(\.ts))
        let keptWrist = merged(chest: allChest, wrist: wrist).filter { !chestTs.contains($0.ts) }
        var out: [Source] = []
        for id in chest.keys.sorted() {
            guard let xs = chest[id], let first = xs.map(\.ts).min(), let last = xs.map(\.ts).max() else { continue }
            out.append(Source(deviceId: id, name: names[id] ?? id, samples: xs.count, firstTs: first, lastTs: last))
        }
        if let first = keptWrist.first?.ts, let last = keptWrist.last?.ts {
            out.append(Source(deviceId: wristId, name: names[wristId] ?? wristId, samples: keptWrist.count,
                              firstTs: first, lastTs: last))
        }
        return out
    }

    /// Mean, minimum and maximum bpm per `bucketSeconds`, keyed by bucket start, for the workout chart.
    static func buckets(_ samples: [HRSample], bucketSeconds: Int) -> [HRBucket] {
        let size = max(1, bucketSeconds)
        var groups: [Int: [Int]] = [:]
        for s in samples where s.bpm > 0 { groups[(s.ts / size) * size, default: []].append(s.bpm) }
        return groups.keys.sorted().map { key in
            let xs = groups[key]!
            return HRBucket(ts: key, bpm: Double(xs.reduce(0, +)) / Double(xs.count),
                            minBpm: Double(xs.min()!), maxBpm: Double(xs.max()!))
        }
    }

    /// Whether `device` is a chest-type heart-rate strap: a live BLE heart-rate source that is neither a
    /// WHOOP nor an Oura ring.
    static func isChestStrap(_ device: PairedDevice) -> Bool {
        guard device.sourceKind == .liveBLE, device.capabilities.contains(.hr) else { return false }
        let brand = device.brand.lowercased()
        return brand != "whoop" && brand != "oura"
    }
}
