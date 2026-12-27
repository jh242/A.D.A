import XCTest
@testable import COGOS

final class G1CRC32Tests: XCTestCase {
    func testStandardCheckVector() {
        let data = Data("123456789".utf8)
        XCTAssertEqual(G1CRC32.checksum(data), 0xCBF4_3926)
    }

    func testEmptyDataReturnsZero() {
        XCTAssertEqual(G1CRC32.checksum(Data()), 0x0000_0000)
    }

    func testIncrementalMatchesCombinedWithFlashAddressPrefix() {
        let addr = G1PacketCodec.bmpFlashAddress
        let payload = Data((0..<512).map { UInt8($0 & 0xFF) })
        var combined = Data()
        combined.append(addr)
        combined.append(payload)

        let combinedCRC = G1CRC32.checksum(combined)
        let prefixCRC = G1CRC32.checksum(addr)
        let incrementalCRC = G1CRC32.checksum(payload, initial: prefixCRC)

        XCTAssertEqual(incrementalCRC, combinedCRC)
    }
}
