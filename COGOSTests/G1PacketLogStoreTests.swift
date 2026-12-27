import XCTest
@testable import COGOS

@MainActor
final class G1PacketLogStoreTests: XCTestCase {
    func testCoalescesIdenticalConsecutiveBatteryEchoesPerArmAndCase() {
        let store = G1PacketLogStore()

        let right85 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0A, 85]), summary: "Battery R: 85%")
        let left85 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .left, data: Data([0xF5, 0x0A, 85]), summary: "Battery L: 85%")
        let right84 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0A, 84]), summary: "Battery R: 84%")
        let case60 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0F, 60]), summary: "Case Battery: 60%")
        let case60Dup = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .left, data: Data([0xF5, 0x0F, 60]), summary: "Case Battery: 60%")

        store.append(right85)
        store.append(right85)
        store.append(left85)
        store.append(right84)
        store.append(case60)
        store.append(case60Dup)

        XCTAssertEqual(store.entries.count, 4)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 2)

        store.clear()
        XCTAssertEqual(store.entries.count, 0)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 0)
    }

    func testDoesNotSuppressNonBatteryEvents() {
        let store = G1PacketLogStore()
        let tap = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x01]), summary: "Single Tap (R)")

        store.append(tap)
        store.append(tap)

        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 0)
    }
}
