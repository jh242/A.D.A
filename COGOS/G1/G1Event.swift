import Foundation

/// Parsed incoming `0xF5` event from either G1 temple arm.
enum G1Event: Equatable, Sendable {
    case close(G1Arm)
    case singleTap(G1Arm)
    case headUp(G1Arm)
    case headDown(G1Arm)
    /// `F5 04` is emitted both for triple-tap silent mode enable and by
    /// `fuel_gauge.c` on abnormal temperature (60–120 °C or -50 to -20 °C).
    case silentModeEnabledOrThermalAlert(G1Arm)
    case silentModeDisabled(G1Arm)
    case worn(G1Arm)
    case notWorn(G1Arm)
    case inCaseLidOpen(G1Arm)
    case glassesCharging(G1Arm, isCharging: Bool)
    case glassesBattery(G1Arm, percent: Int)
    case inCaseLidClosed(G1Arm)
    case caseCharging(isCharging: Bool)
    case caseBattery(percent: Int)
    case bindComplete(G1Arm)
    case brightnessEcho(G1Arm, level: Int)
    case longPressStart(G1Arm)
    case longPressRelease(G1Arm)
    case doubleTapHostAction(G1Arm)
    case unknown(G1Arm, subcode: UInt8, payload: Data)

    static func parse(arm: G1Arm, data: Data) -> G1Event? {
        guard data.count >= 2, data[data.startIndex] == G1Opcode.eventReport.rawValue else {
            return nil
        }
        let subcode = data[data.startIndex + 1]
        let payload = data.count > 2 ? data[data.startIndex + 2] : 0

        switch subcode {
        case 0x00:
            return .close(arm)
        case 0x01:
            return .singleTap(arm)
        case 0x02:
            return .headUp(arm)
        case 0x03:
            return .headDown(arm)
        case 0x04:
            return .silentModeEnabledOrThermalAlert(arm)
        case 0x05:
            return .silentModeDisabled(arm)
        case 0x06:
            return .worn(arm)
        case 0x07:
            return .notWorn(arm)
        case 0x08:
            return .inCaseLidOpen(arm)
        case 0x09:
            return .glassesCharging(arm, isCharging: payload == 0x01)
        case 0x0A:
            return .glassesBattery(arm, percent: Int(min(payload, 100)))
        case 0x0B:
            return .inCaseLidClosed(arm)
        case 0x0E:
            return .caseCharging(isCharging: payload == 0x01)
        case 0x0F:
            return .caseBattery(percent: Int(min(payload, 100)))
        case 0x11:
            return .bindComplete(arm)
        case 0x12:
            return .brightnessEcho(arm, level: Int(min(payload, 42)))
        case 0x17:
            return .longPressStart(arm)
        case 0x18:
            return .longPressRelease(arm)
        case 0x20:
            return .doubleTapHostAction(arm)
        default:
            let trailing = data.count > 2 ? Data(data[(data.startIndex + 2)...]) : Data()
            return .unknown(arm, subcode: subcode, payload: trailing)
        }
    }

    var summary: String {
        switch self {
        case .close(let arm): "Close (\(arm.rawValue))"
        case .singleTap(let arm): "Single Tap (\(arm.rawValue))"
        case .headUp(let arm): "Head Up (\(arm.rawValue))"
        case .headDown(let arm): "Head Down (\(arm.rawValue))"
        case .silentModeEnabledOrThermalAlert(let arm): "Silent/Thermal Alert (\(arm.rawValue))"
        case .silentModeDisabled(let arm): "Silent Off (\(arm.rawValue))"
        case .worn(let arm): "Worn (\(arm.rawValue))"
        case .notWorn(let arm): "Not Worn (\(arm.rawValue))"
        case .inCaseLidOpen(let arm): "Case Lid Open (\(arm.rawValue))"
        case .glassesCharging(let arm, let c): "Charging \(arm.rawValue): \(c ? "on" : "off")"
        case .glassesBattery(let arm, let p): "Battery \(arm.rawValue): \(p)%"
        case .inCaseLidClosed(let arm): "Case Lid Closed (\(arm.rawValue))"
        case .caseCharging(let c): "Case Charging: \(c ? "on" : "off")"
        case .caseBattery(let p): "Case Battery: \(p)%"
        case .bindComplete(let arm): "Bind Complete (\(arm.rawValue))"
        case .brightnessEcho(let arm, let lvl): "Brightness Echo (\(arm.rawValue)): \(lvl)"
        case .longPressStart(let arm): "Long Press Start (\(arm.rawValue))"
        case .longPressRelease(let arm): "Long Press Release (\(arm.rawValue))"
        case .doubleTapHostAction(let arm): "Double Tap Host Action (\(arm.rawValue))"
        case .unknown(let arm, let sub, _):
            String(format: "F5 %02X (%@)", sub, arm.rawValue)
        }
    }
}
