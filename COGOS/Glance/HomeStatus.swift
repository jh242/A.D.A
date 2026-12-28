import CoreBluetooth
import Foundation

/// What the glasses can do right now, derived only from state the session
/// already holds. The first matching case wins.
enum HomeMode: Equatable {
    case bluetoothOff, bluetoothDenied, disconnected, scanning, connecting
    case showingCards, sending
    case displayInUse(String)
    case inCase, silent, unconfirmed, notWorn, wearUnknown, powerSaving, ready

    init(connection: G1ConnectionState, bluetooth: CBManagerState, cardsOpen: Bool, sending: Bool,
         otherSurface: String?, wear: G1WearState, silent: Bool?, conservingPower: Bool) {
        switch connection {
        case .disconnected:
            switch bluetooth {
            case .poweredOff: self = .bluetoothOff
            case .unauthorized: self = .bluetoothDenied
            default: self = .disconnected
            }
            return
        case .scanning: self = .scanning; return
        case .connecting: self = .connecting; return
        case .connected: break
        }
        if cardsOpen {
            self = .showingCards
        } else if sending {
            self = .sending
        } else if let otherSurface {
            self = .displayInUse(otherSurface)
        } else if wear == .inCaseLidOpen || wear == .inCaseLidClosed {
            self = .inCase
        } else if silent == true {
            self = .silent
        } else if silent == nil {
            self = .unconfirmed
        } else if wear == .notWorn {
            self = .notWorn
        } else if wear == .unknown {
            self = .wearUnknown
        } else {
            self = conservingPower ? .powerSaving : .ready
        }
    }

    var title: String {
        switch self {
        case .bluetoothOff: "Bluetooth is off"
        case .bluetoothDenied: "Bluetooth not allowed"
        case .disconnected: "Not connected"
        case .scanning: "Looking for glasses"
        case .connecting: "Connecting"
        case .showingCards: "Showing cards"
        case .sending: "Sending"
        case .displayInUse: "Display in use"
        case .inCase: "In case"
        case .silent: "Silent"
        case .unconfirmed: "Mode not confirmed"
        case .notWorn: "Not worn"
        case .wearUnknown: "Wear not confirmed"
        case .powerSaving: "Power saving"
        case .ready: "Ready"
        }
    }

    var symbol: String {
        switch self {
        case .bluetoothOff, .bluetoothDenied: "antenna.radiowaves.left.and.right.slash"
        case .scanning, .connecting: "dot.radiowaves.left.and.right"
        case .showingCards: "rectangle.stack.fill"
        case .sending: "arrow.up"
        case .displayInUse: "rectangle.on.rectangle"
        case .inCase: "tray.fill"
        case .silent: "moon.fill"
        case .unconfirmed, .wearUnknown: "questionmark"
        case .disconnected, .notWorn: "eyeglasses"
        case .powerSaving: "leaf.fill"
        case .ready: "checkmark"
        }
    }

    func detail(headUp: HeadUpAction?) -> String {
        switch self {
        case .bluetoothOff: "Turn on Bluetooth to connect your G1."
        case .bluetoothDenied: "Allow Bluetooth for A.D.A in iPhone Settings."
        case .disconnected: "Connect your G1 to show cards."
        case .scanning: "Keep both arms nearby."
        case .connecting: "Waiting for both arms."
        case .showingCards: "Cards close on their own after a few seconds."
        case .sending: "A display transfer is in progress."
        case .displayInUse(let surface): "\(surface). Clear it in Settings or Lab to show cards."
        case .inCase: "Take the glasses out and wear them to show cards."
        case .silent: "Looking up does nothing. While wearing them, you can still show cards from here."
        // `F5 04` means silent mode or a temperature alert, so the app waits for a read.
        case .unconfirmed: "The glasses may be silent. Cards won’t open when you look up."
        case .notWorn: "Put the glasses on to show cards."
        case .wearUnknown: "Waiting for the glasses to report that they’re worn."
        case .powerSaving: "Cards use fast text and close sooner."
        case .ready:
            switch headUp {
            case .cards: "Look up to open your cards."
            case .dashboard: "Looking up opens the Even dashboard."
            case .quickNote: "Looking up opens quick notes."
            case .nothing, nil: "Cards open when you ask for them."
            }
        }
    }
}

/// The glasses push charging only when it changes, so a missing report is not
/// proof that nothing is charging, and a report from a lost connection is stale.
enum ChargingStatus {
    static func summary(_ battery: G1BatteryState, connected: Bool) -> String {
        guard connected else {
            let known = [battery.leftPercent, battery.rightPercent, battery.casePercent].contains { $0 != nil }
            return known ? "Last levels before disconnecting" : "Connect to see battery and charging"
        }
        let glasses: String? = switch (battery.leftCharging, battery.rightCharging) {
        case (true, true): "Glasses charging"
        case (true, false): "Left arm charging"
        case (false, true): "Right arm charging"
        case (false, false): nil
        }
        let parts = [glasses, battery.caseCharging ? "Case charging" : nil].compactMap { $0 }
        return parts.isEmpty ? "No charging reported" : parts.joined(separator: " · ")
    }
}

/// One choice over two settings that must agree: the firmware head-up mode and
/// the app's own head-up trigger, which only works with the stock popup off.
enum HeadUpAction: String, CaseIterable, Identifiable {
    case cards = "Cards"
    case dashboard = "Even dashboard"
    case quickNote = "Quick notes"
    case nothing = "Nothing"

    var id: String { rawValue }

    init?(firmware: G1HeadUpMode?, opensCards: Bool) {
        guard let firmware else { return nil }
        switch firmware {
        case .dashboard: self = .dashboard
        case .quickNote: self = .quickNote
        case .none: self = opensCards ? .cards : .nothing
        }
    }

    var firmware: G1HeadUpMode {
        switch self {
        case .dashboard: .dashboard
        case .quickNote: .quickNote
        case .cards, .nothing: G1HeadUpMode.none
        }
    }
}
