import Foundation

/// Bluetooth identifiers and arm-role constants for Even Realities G1 (v1.66).
enum G1Identifiers {
    /// Nordic UART Service UUID exposed by each arm.
    static let uartServiceUUIDString = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    /// Phone → glasses characteristic (write without response).
    static let uartTXCharacteristicUUIDString = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
    /// Glasses → phone characteristic (notify).
    static let uartRXCharacteristicUUIDString = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
    /// CoreBluetooth state-restoration identifier so iOS can suspend safely.
    static let centralRestoreIdentifier = "com.jackhu.cogos.g1.central"
}

/// Physical temple arm. Per v1.66 `ble_ancs.c`, right (`_R_`) is master and
/// left (`_L_`) is slave. Left arm declares ANCS as a connection requirement.
enum G1Arm: String, CaseIterable, Sendable, Identifiable {
    case left = "L"
    case right = "R"

    var id: String { rawValue }

    var isMaster: Bool { self == .right }

    var requiresANCS: Bool { self == .left }

    var bleToken: String { self == .left ? "_L_" : "_R_" }

    var displayName: String {
        switch self {
        case .left: "Left (Slave)"
        case .right: "Right (Master)"
        }
    }
}

/// Target arm(s) for outbound BLE commands.
enum G1Target: Sendable, Equatable {
    case left
    case right
    case both

    var arms: [G1Arm] {
        switch self {
        case .left: [.left]
        case .right: [.right]
        case .both: [.left, .right]
        }
    }
}
