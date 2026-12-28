import CoreBluetooth
import XCTest
@testable import COGOS

final class HomeStatusTests: XCTestCase {
    private func mode(_ connection: G1ConnectionState = .connected(name: "G1"), bluetooth: CBManagerState = .poweredOn,
                      cardsOpen: Bool = false, sending: Bool = false, otherSurface: String? = nil,
                      wear: G1WearState = .worn, silent: Bool? = false, conservingPower: Bool = false) -> HomeMode {
        HomeMode(connection: connection, bluetooth: bluetooth, cardsOpen: cardsOpen, sending: sending,
                 otherSurface: otherSurface, wear: wear, silent: silent, conservingPower: conservingPower)
    }

    func testConnectionStatesIgnoreStaleGlassesState() {
        XCTAssertEqual(mode(.disconnected, silent: true), .disconnected)
        XCTAssertEqual(mode(.disconnected, bluetooth: .poweredOff), .bluetoothOff)
        XCTAssertEqual(mode(.disconnected, bluetooth: .unauthorized), .bluetoothDenied)
        XCTAssertEqual(mode(.scanning), .scanning)
        XCTAssertEqual(mode(.connecting), .connecting)
    }

    func testConnectedModePriority() {
        XCTAssertEqual(mode(), .ready)
        XCTAssertEqual(mode(conservingPower: true), .powerSaving)
        XCTAssertEqual(mode(wear: .notWorn, conservingPower: true), .notWorn)
        XCTAssertEqual(mode(wear: .unknown), .wearUnknown)
        XCTAssertEqual(mode(wear: .notWorn, silent: true), .silent)
        XCTAssertEqual(mode(wear: .inCaseLidClosed, silent: true), .inCase)
        XCTAssertEqual(mode(otherSurface: "Custom BMP", wear: .inCaseLidOpen), .displayInUse("Custom BMP"))
        XCTAssertEqual(mode(sending: true, wear: .notWorn), .sending)
        XCTAssertEqual(mode(cardsOpen: true, sending: true, otherSurface: "Custom BMP"), .showingCards)
    }

    func testAmbiguousSilentReportIsNotShownAsReadyOrSilent() {
        XCTAssertEqual(mode(silent: nil), .unconfirmed)
    }

    func testChargingSummaryNamesWhatIsCharging() {
        var battery = G1BatteryState()
        XCTAssertEqual(ChargingStatus.summary(battery, connected: true), "No charging reported")
        battery.leftCharging = true
        XCTAssertEqual(ChargingStatus.summary(battery, connected: true), "Left arm charging")
        battery.rightCharging = true
        battery.caseCharging = true
        XCTAssertEqual(ChargingStatus.summary(battery, connected: true), "Glasses charging · Case charging")
    }

    func testDisconnectedNeverClaimsCharging() {
        var battery = G1BatteryState(leftCharging: true)
        XCTAssertEqual(ChargingStatus.summary(battery, connected: false), "Connect to see battery and charging")
        battery.leftPercent = 80
        XCTAssertEqual(ChargingStatus.summary(battery, connected: false), "Last levels before disconnecting")
    }

    func testHeadUpActionReflectsFirmwareBeforeAppPreference() {
        XCTAssertNil(HeadUpAction(firmware: nil, opensCards: true))
        XCTAssertEqual(HeadUpAction(firmware: .dashboard, opensCards: true), .dashboard)
        XCTAssertEqual(HeadUpAction(firmware: .quickNote, opensCards: false), .quickNote)
        XCTAssertEqual(HeadUpAction(firmware: G1HeadUpMode.none, opensCards: true), .cards)
        XCTAssertEqual(HeadUpAction(firmware: G1HeadUpMode.none, opensCards: false), .nothing)
        XCTAssertEqual(HeadUpAction.cards.firmware, G1HeadUpMode.none)
        XCTAssertEqual(HeadUpAction.nothing.firmware, G1HeadUpMode.none)
        XCTAssertEqual(HeadUpAction.dashboard.firmware, .dashboard)
    }
}
