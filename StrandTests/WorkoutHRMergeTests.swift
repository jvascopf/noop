import XCTest
import WhoopProtocol
import WhoopStore
@testable import Strand

/// A workout's heart rate takes the chest strap wherever it recorded and the wrist elsewhere, and says which
/// device supplied what (personal fork).
final class WorkoutHRMergeTests: XCTestCase {
    private func run(_ from: Int, _ to: Int, bpm: Int) -> [HRSample] {
        (from..<to).map { HRSample(ts: $0, bpm: bpm) }
    }

    func testTheChestStrapWinsWhereItRecordedAndTheWristFillsTheRest() {
        let chest = run(0, 600, bpm: 185)
        let wrist = run(0, 1200, bpm: 180)
        let merged = WorkoutHRMerge.merged(chest: chest, wrist: wrist)
        // 600 s of chest, then the wrist from just past the chest's cover window.
        XCTAssertEqual(merged.filter { $0.bpm == 185 }.count, 600)
        XCTAssertEqual(merged.filter { $0.bpm == 180 }.first?.ts, 600 + WorkoutHRMerge.chestCoverSeconds)
        XCTAssertEqual(merged.map(\.ts), merged.map(\.ts).sorted())
    }

    func testAChestStrapSkippingASecondDoesNotLetTheWristIn() {
        let chest = run(0, 100, bpm: 185).filter { $0.ts % 3 != 0 }
        let wrist = run(0, 100, bpm: 170)
        XCTAssertFalse(WorkoutHRMerge.merged(chest: chest, wrist: wrist).contains { $0.bpm == 170 })
    }

    func testWithoutAChestStrapTheWristIsUnchanged() {
        let wrist = run(0, 60, bpm: 150)
        XCTAssertEqual(WorkoutHRMerge.merged(chest: [], wrist: wrist), wrist)
    }

    func testSourcesNameEachDeviceWithWhatItSupplied() {
        let sources = WorkoutHRMerge.sources(chest: ["strap-1": run(0, 1080, bpm: 185)], wristId: "my-whoop",
                                             wrist: run(0, 4020, bpm: 180),
                                             names: ["strap-1": "Polar H10", "my-whoop": "WHOOP 4.0"])
        XCTAssertEqual(sources.map(\.name), ["Polar H10", "WHOOP 4.0"])
        XCTAssertEqual(sources[0].samples, 1080)
        XCTAssertEqual(sources[1].samples, 4020 - 1080 - WorkoutHRMerge.chestCoverSeconds)
        XCTAssertEqual(WorkoutDetailView.recordedByText(sources),
                       "Heart rate recorded by Polar H10, 18 min · WHOOP 4.0, 49 min")
        XCTAssertEqual(WorkoutDetailView.recordedByText([sources[1]]), "Heart rate recorded by WHOOP 4.0")
        XCTAssertNil(WorkoutDetailView.recordedByText([]))
    }

    func testBucketsAverageEachBucket() {
        let b = WorkoutHRMerge.buckets([HRSample(ts: 0, bpm: 100), HRSample(ts: 10, bpm: 120), HRSample(ts: 60, bpm: 90)],
                                       bucketSeconds: 60)
        XCTAssertEqual(b.map(\.ts), [0, 60])
        XCTAssertEqual(b[0].bpm, 110)
        XCTAssertEqual(b[0].maxBpm, 120)
    }

    func testOnlyNonWhoopLiveHeartRateStrapsCountAsChestStraps() {
        func device(_ brand: String, _ kind: SourceKind, _ caps: Set<Metric>) -> PairedDevice {
            PairedDevice(id: brand, brand: brand, model: "", sourceKind: kind, capabilities: caps,
                         status: .paired, addedAt: 0, lastSeenAt: 0)
        }
        XCTAssertTrue(WorkoutHRMerge.isChestStrap(device("Polar", .liveBLE, [.hr, .hrv])))
        XCTAssertFalse(WorkoutHRMerge.isChestStrap(device("WHOOP", .liveBLE, [.hr, .hrv])))
        XCTAssertFalse(WorkoutHRMerge.isChestStrap(device("Oura", .liveBLE, [.hr])))
        XCTAssertFalse(WorkoutHRMerge.isChestStrap(device("Apple", .cloudImport, [.hr])))
    }

    private func workout(_ start: Int, _ end: Int, _ sport: String, _ source: String) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: Double(end - start),
                   energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil)
    }

    func testASessionAnotherAppLoggedIsNotWrittenToHealthAgain() {
        let noop = workout(0, 4000, "Workout", "manual")
        let strava = workout(130, 4020, "Running", "apple-health")
        XCTAssertTrue(WorkoutSource.coveredInHealth(noop, byImported: [strava]))
        let unrelated = workout(5000, 6000, "Running", "apple-health")
        XCTAssertFalse(WorkoutSource.coveredInHealth(noop, byImported: [unrelated]))
        XCTAssertFalse(WorkoutSource.coveredInHealth(noop, byImported: []))
    }
}
