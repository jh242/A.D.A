import XCTest
@testable import COGOS

final class G1EventParserTests: XCTestCase {
    func testRejectsNonF5OrTooShortPackets() {
        XCTAssertNil(G1Event.parse(arm: .left, data: Data()))
        XCTAssertNil(G1Event.parse(arm: .left, data: Data([0xF5])))
        XCTAssertNil(G1Event.parse(arm: .right, data: Data([0x4E, 0x01])))
    }

    func testParsesAllKnownF5Events() {
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x00])), .close(.right))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x01])), .singleTap(.left))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x02])), .headUp(.right))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x03])), .headDown(.right))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x04])), .silentModeEnabledOrThermalAlert(.left))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x05])), .silentModeDisabled(.left))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x06])), .worn(.right))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x07])), .notWorn(.right))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x08])), .inCaseLidOpen(.left))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x09, 0x01])), .glassesCharging(.left, isCharging: true))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x0A, 87])), .glassesBattery(.right, percent: 87))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x0A, 150])), .glassesBattery(.right, percent: 100))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x0B])), .inCaseLidClosed(.left))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x0E, 0x00])), .caseCharging(isCharging: false))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x0F, 64])), .caseBattery(percent: 64))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x11])), .bindComplete(.right))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x12, 24])), .brightnessEcho(.right, level: 24))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x17])), .longPressStart(.left))
        XCTAssertEqual(G1Event.parse(arm: .left, data: Data([0xF5, 0x18])), .longPressRelease(.left))
        XCTAssertEqual(G1Event.parse(arm: .right, data: Data([0xF5, 0x20])), .doubleTapHostAction(.right))
        XCTAssertEqual(
            G1Event.parse(arm: .left, data: Data([0xF5, 0x99, 0xAA])),
            .unknown(.left, subcode: 0x99, payload: Data([0xAA]))
        )
    }
}
