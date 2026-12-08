import XCTest
import WhoopStore
@testable import Strand

/// Switching between the WHOOP and a chest strap (personal fork): which WHOOP comes back, what the start
/// sheet offers, and how long the device event log keeps lines.
@MainActor
final class StrapSwitchTests: XCTestCase {
    private func device(_ id: String, _ brand: String, seen: Int, status: DeviceStatus = .paired,
                        kind: SourceKind = .liveBLE, caps: Set<Metric> = [.hr]) -> PairedDevice {
        PairedDevice(id: id, brand: brand, model: "", sourceKind: kind, capabilities: caps, status: status,
                     addedAt: 0, lastSeenAt: seen)
    }

    func testTheMostRecentlySeenWhoopComesBack() {
        let devices = [device("old-whoop", "WHOOP", seen: 10), device("my-whoop", "WHOOP", seen: 20),
                       device("gone-whoop", "WHOOP", seen: 30, status: .archived), device("strap-1", "Polar", seen: 40)]
        XCTAssertEqual(SourceCoordinator.revertTarget(devices: devices)?.id, "my-whoop")
        XCTAssertNil(SourceCoordinator.revertTarget(devices: [device("strap-1", "Polar", seen: 40)]))
    }

    func testTheStartSheetOffersWhoopsAndChestStrapsOnly() {
        let devices = [device("my-whoop", "WHOOP", seen: 1), device("strap-1", "Polar", seen: 1),
                       device("apple-health", "Apple", seen: 1, kind: .cloudImport),
                       device("ring", "Oura", seen: 1)]
        XCTAssertEqual(WorkoutHRSourcePicker.options(devices).map(\.id), ["my-whoop", "strap-1"])
    }

    func testTheEventLogKeepsThirtyDays() {
        let now = DeviceEventLog.stampFormatter.date(from: "2026-12-08 12:00:00")!
        let text = "2026-11-01 10:00:00 old\n2026-11-20 10:00:00 recent\nunstamped line\n"
        XCTAssertEqual(DeviceEventLog.pruned(text, now: now), "2026-11-20 10:00:00 recent\nunstamped line\n")
        XCTAssertTrue(DeviceEventLog.isEvent("[20:01:55] HR-strap: disconnected — timeout"))
        XCTAssertFalse(DeviceEventLog.isEvent("re-score: done"))
    }
}
