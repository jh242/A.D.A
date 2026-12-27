import Foundation
import Observation

/// Isolated `@Observable` ring buffer for BLE packet logs.
/// Keeping logs separate from `G1DeviceSession` prevents high-frequency TX/RX
/// frames from invalidating `ConnectView` or `DisplayHarnessView`.
@MainActor
@Observable
final class G1PacketLogStore {
    static let maxEntries = 300

    private(set) var entries: [G1PacketLogEntry] = []
    private(set) var suppressedBatteryDuplicates: Int = 0

    private var lastGlassesBattery: [G1Arm: Int] = [:]
    private var lastCaseBattery: Int?

    func append(_ entry: G1PacketLogEntry) {
        if entry.direction == .rx, let event = G1Event.parse(arm: entry.arm, data: entry.data) {
            switch event {
            case .glassesBattery(let arm, let pct):
                if lastGlassesBattery[arm] == pct {
                    suppressedBatteryDuplicates += 1
                    return
                }
                lastGlassesBattery[arm] = pct
            case .caseBattery(let pct):
                if lastCaseBattery == pct {
                    suppressedBatteryDuplicates += 1
                    return
                }
                lastCaseBattery = pct
            default:
                break
            }
        }

        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
        suppressedBatteryDuplicates = 0
        lastGlassesBattery.removeAll()
        lastCaseBattery = nil
    }
}
