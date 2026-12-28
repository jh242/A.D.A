import XCTest
@testable import COGOS

final class G1PacketCodecTests: XCTestCase {
    func testGetDeviceInfoDefaultsToIOSPlatformFlag() {
        XCTAssertEqual(Array(G1PacketCodec.getDeviceInfo()), [0x2C, 0x02])
        XCTAssertEqual(Array(G1PacketCodec.getDeviceInfo(platform: .ios)), [0x2C, 0x02])
        XCTAssertEqual(Array(G1PacketCodec.getDeviceInfo(platform: .android)), [0x2C, 0x01])
    }

    func testGetRunningAppEmitsFiveByteLittleEndianFrame() {
        XCTAssertEqual(Array(G1PacketCodec.getRunningApp()), [0x39, 0x05, 0x00, 0x00, 0x00])
        XCTAssertEqual(Array(G1PacketCodec.getRunningApp(seq: 0x12)), [0x39, 0x05, 0x00, 0x12, 0x00])
    }

    func testPostureAndRasterLabOpcodesMatchV166DecompFraming() {
        // 0x08 head-up startup mode set (sub 0x03) & get (sub 0x04)
        XCTAssertEqual(
            Array(G1PacketCodec.setHeadUpMode(.none, seq: 0x0A)),
            [0x08, 0x06, 0x00, 0x0A, 0x03, 0x02]
        )
        XCTAssertEqual(
            Array(G1PacketCodec.getHeadUpMode(seq: 0x0B)),
            [0x08, 0x06, 0x00, 0x0B, 0x04, 0x00]
        )

        // 0x03 silent mode enter (0x0C, 0x00) and quiet exit (0x0A, 0x01)
        XCTAssertEqual(Array(G1PacketCodec.setSilentMode(true)), [0x03, 0x0C, 0x00])
        XCTAssertEqual(Array(G1PacketCodec.setSilentMode(false, suppressPopup: true)), [0x03, 0x0A, 0x01])
        XCTAssertEqual(Array(G1PacketCodec.setSilentMode(false, suppressPopup: false)), [0x03, 0x0A, 0x00])

        // 0x26 sub 0x02 raster height (clamped 0..8) & uniform depth gear (clamped 1..9)
        XCTAssertEqual(
            Array(G1PacketCodec.setRasterHeightAndDepth(previewOpen: true, heightGear: 12, distanceGear: 0, seq: 0x04)),
            [0x26, 0x08, 0x00, 0x04, 0x02, 0x01, 0x08, 0x01]
        )

        // 0x26 sub 0x08 head-up mic disable (RAM-only; 1 = disabled) and 0x3F 0x08 readback
        XCTAssertEqual(
            Array(G1PacketCodec.setHeadUpMicDisabled(true, seq: 0x11)),
            [0x26, 0x06, 0x00, 0x11, 0x08, 0x01]
        )
        XCTAssertEqual(
            Array(G1PacketCodec.setHeadUpMicDisabled(false, seq: 0x12)),
            [0x26, 0x06, 0x00, 0x12, 0x08, 0x00]
        )
        XCTAssertEqual(Array(G1PacketCodec.getHeadUpMicDisabled()), [0x3F, 0x08])
        XCTAssertEqual(Array(G1PacketCodec.getSilentMode()), [0x2B])
    }

    func testDecodeResponseParsesFirmwareReadbacksAndAcks() {
        let devInfo = Data([0x2C, 0x66, 84, 81, 0x25, 0x01, 0x1E, 1, 6, 6, 1, 6, 6, 1, 2])
        XCTAssertEqual(
            G1PacketCodec.decodeResponse(from: devInfo),
            .deviceInfo(masterFW: "v1.6.6", slaveFW: "v1.6.6", leftBattery: 84, rightBattery: 81)
        )

        let headUpReply = Data([0x08, 0x06, 0x00, 0x03, 0x04, 0x02])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: headUpReply), .headUpMode(.none))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpReply)?.status, .done)

        let silentReply = Data([0x2B, 0x69, 0x0C, 0x06])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: silentReply), .silentMode(enabled: true, wearByte: 0x06))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: silentReply)?.status, .done)

        let rasterReply = Data([0x3B, 0xC9, 0x04, 0x03])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: rasterReply), .rasterConfig(heightGear: 4, distanceGear: 3))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: rasterReply)?.status, .done)

        let runningReply = Data([0x39, 0x05, 0x00, 0x01, 0x00, 0x10])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: runningReply), .runningApp(screenID: 0x10))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: runningReply)?.status, .done)

        let hwSetAck = Data([0x26, 0x06, 0x00, 0x04, 0x02, 0xC9])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: hwSetAck)?.opcode, 0x26)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: hwSetAck)?.status, .done)

        let headUpMicSetAck = Data([0x26, 0x06, 0x00, 0x11, 0x08, 0xC9])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpMicSetAck)?.opcode, 0x26)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpMicSetAck)?.status, .done)

        let headUpMicGet = Data([0x3F, 0x08, 0xC9, 0x01])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: headUpMicGet), .headUpMicDisabled(true))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpMicGet)?.opcode, 0x3F)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpMicGet)?.status, .done)

        let headUpMicStillOn = Data([0x3F, 0x08, 0xC9, 0x00])
        XCTAssertEqual(G1PacketCodec.decodeResponse(from: headUpMicStillOn), .headUpMicDisabled(false))

        let headUpMicGetErr = Data([0x3F, 0x08, 0xCA, 0x00])
        XCTAssertNil(G1PacketCodec.decodeResponse(from: headUpMicGetErr))
        XCTAssertEqual(G1PacketCodec.decodeAck(from: headUpMicGetErr)?.status, .error)
    }

    func testWearStateMapsFirmware2BWearBytes() {
        XCTAssertEqual(G1WearState(firmwareWearByte: 0x06), .worn)
        XCTAssertEqual(G1WearState(firmwareWearByte: 0x07), .notWorn)
        XCTAssertEqual(G1WearState(firmwareWearByte: 0x08), .inCaseLidOpen)
        XCTAssertEqual(G1WearState(firmwareWearByte: 0x0B), .inCaseLidClosed)
        XCTAssertNil(G1WearState(firmwareWearByte: 0x00))
        XCTAssertNil(G1WearState(firmwareWearByte: 0x09))
    }

    func testSetBrightnessAutoForcesZeroFloor() {
        let pkt = G1PacketCodec.setBrightness(level: 35, auto: true)
        XCTAssertEqual(Array(pkt), [0x01, 0x00, 0x01])
    }

    func testSetBrightnessManualClampsRange() {
        XCTAssertEqual(Array(G1PacketCodec.setBrightness(level: -5, auto: false)), [0x01, 0x00, 0x00])
        XCTAssertEqual(Array(G1PacketCodec.setBrightness(level: 21, auto: false)), [0x01, 21, 0x00])
        XCTAssertEqual(Array(G1PacketCodec.setBrightness(level: 99, auto: false)), [0x01, 42, 0x00])
    }

    func testDashboardTimeAndWeatherIsExact22BytesWithLittleEndianTimestamps() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.25)
        let pkt = G1PacketCodec.dashboardTimeAndWeather(
            date: date,
            weatherIcon: 0x04,
            tempCelsius: -3,
            fahrenheit: true,
            hour24: false,
            seq: 0x09
        )

        XCTAssertEqual(pkt.count, 22)
        XCTAssertEqual(pkt[0], 0x06)
        XCTAssertEqual(pkt[1], 22)
        XCTAssertEqual(pkt[2], 0x00)
        XCTAssertEqual(pkt[3], 0x09)
        XCTAssertEqual(pkt[4], 0x01)

        let sec = pkt.subdata(in: 5..<9).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let ms = pkt.subdata(in: 9..<17).withUnsafeBytes { $0.load(as: UInt64.self).littleEndian }
        XCTAssertEqual(sec, 1_700_000_000)
        XCTAssertEqual(ms, 1_700_000_000_250)

        XCTAssertEqual(pkt[17], 0x04)
        XCTAssertEqual(Int8(bitPattern: pkt[18]), -3)
        XCTAssertEqual(pkt[19], 0x01)
        XCTAssertEqual(pkt[20], 0x01)
        XCTAssertEqual(pkt[21], 0x00)
    }

    func testDashboardModeIsExact7Bytes() {
        let pkt = G1PacketCodec.dashboardMode(mode: 0x00, secondaryPane: 0x02, seq: 0x07)
        XCTAssertEqual(Array(pkt), [0x06, 0x07, 0x00, 0x07, 0x06, 0x00, 0x02])
    }

    func testBMPUploadSequencePrependsFlashAddressChunksAt194AndUsesBigEndianCRC() {
        let bmp = Data(repeating: 0xAA, count: 400)
        let seq = G1PacketCodec.bmpUploadSequence(bmpData: bmp)

        // stream = 4-byte addr + 400-byte bmp = 404 bytes => 194 + 194 + 16
        XCTAssertEqual(seq.chunks.count, 3)
        XCTAssertEqual(seq.chunks[0].count, 2 + 194)
        XCTAssertEqual(Array(seq.chunks[0].prefix(6)), [0x15, 0x00, 0x00, 0x1C, 0x00, 0x00])
        XCTAssertEqual(seq.chunks[1].count, 2 + 194)
        XCTAssertEqual(Array(seq.chunks[1].prefix(2)), [0x15, 0x01])
        XCTAssertEqual(seq.chunks[2].count, 2 + 16)
        XCTAssertEqual(Array(seq.chunks[2].prefix(2)), [0x15, 0x02])

        XCTAssertEqual(Array(seq.finish), [0x20, 0x0D, 0x0E])

        var expectedStream = Data([0x00, 0x1C, 0x00, 0x00])
        expectedStream.append(bmp)
        let expectedCRC = G1CRC32.checksum(expectedStream)
        XCTAssertEqual(seq.crc32, expectedCRC)
        XCTAssertEqual(
            Array(seq.show),
            [
                0x16,
                UInt8((expectedCRC >> 24) & 0xFF),
                UInt8((expectedCRC >> 16) & 0xFF),
                UInt8((expectedCRC >> 8) & 0xFF),
                UInt8(expectedCRC & 0xFF)
            ]
        )
    }

    func testBMPUploadSequenceRespectsIOS182ByteMTUCapWithIdenticalCRC() {
        let bmp = Data((0..<9854).map { UInt8($0 & 0xFF) })
        let full = G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: 196)
        let ios = G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: 182)

        XCTAssertEqual(ios.crc32, full.crc32)
        XCTAssertEqual(ios.show, full.show)
        XCTAssertEqual(Array(ios.chunks[0].prefix(6)), [0x15, 0x00, 0x00, 0x1C, 0x00, 0x00])
        XCTAssertTrue(ios.chunks.allSatisfy { $0.count <= 182 })
        XCTAssertEqual(ios.chunks[0].count, 182)
        XCTAssertGreaterThan(ios.chunks.count, full.chunks.count)
    }

    func testBMPUploadSequencePadsToAWholeFlashWord() {
        let seq = G1PacketCodec.bmpUploadSequence(bmpData: Data(repeating: 0xAA, count: 9854))
        let file = Data(seq.chunks.flatMap { $0.dropFirst(2) }).dropFirst(4)
        XCTAssertEqual(file.count, 9856)
        XCTAssertEqual(Array(file.suffix(3)), [0xAA, 0xFF, 0xFF])
    }

    func testBMPShortSequenceIsAPrefixOfTheVisibleSectors() throws {
        var bmp = Data(repeating: 0xAA, count: 12_288)
        bmp.append(Data(repeating: 0xFF, count: 3_774))
        let seq = G1PacketCodec.bmpUploadSequence(bmpData: bmp)
        let short = try XCTUnwrap(seq.short)
        let stream = Data(short.chunks.flatMap { $0.dropFirst(2) })
        XCTAssertEqual(stream, G1PacketCodec.bmpFlashAddress + bmp.prefix(12_288))
        XCTAssertEqual(short.crc32, G1CRC32.checksum(stream))
        XCTAssertEqual(short.show, G1PacketCodec.bmpShow(crc: short.crc32))

        bmp[12_288] = 0xFE
        XCTAssertNil(G1PacketCodec.bmpUploadSequence(bmpData: bmp).short)
    }

    func testOnlySettingsWritesArmTheStorageDebounce() {
        XCTAssertTrue(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.setBrightness(level: 0, auto: true)))
        XCTAssertTrue(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.setWearDetection(true)))
        XCTAssertTrue(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.setHeadUpMode(.none, seq: 1)))
        XCTAssertFalse(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.getHeadUpMode(seq: 1)))
        XCTAssertFalse(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.setHeadUpMicDisabled(true, seq: 1)))
        XCTAssertFalse(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.getBrightness()))
        XCTAssertFalse(G1PacketCodec.armsSettingsDebounce(G1PacketCodec.exitDisplay()))
    }

    func testNavigationCardTextClampsBoundsAndEncodesFiveNullTerminatedStrings() {
        let pkt = G1PacketCodec.navigationCardText(
            seq: 0x05,
            direction: 0x03,
            x: 999,
            y: 500,
            eta: "10 min",
            distance: "1 km",
            road: "Main St",
            turnDistance: "50 m",
            speed: "4 km/h"
        )

        let declaredLen = pkt.subdata(in: 1..<3).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
        XCTAssertEqual(Int(declaredLen), pkt.count)
        XCTAssertEqual(pkt[0], 0x0A)
        XCTAssertEqual(pkt[3], 0x05)
        XCTAssertEqual(pkt[4], 0x01)
        XCTAssertEqual(pkt[5], 0x03)

        let x = pkt.subdata(in: 6..<8).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
        let y = pkt.subdata(in: 8..<10).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
        XCTAssertEqual(x, 488)
        XCTAssertEqual(y, 136)

        let fields = pkt.subdata(in: 10..<pkt.count)
            .split(separator: 0x00, omittingEmptySubsequences: false)
            .dropLast()
            .map { String(decoding: $0, as: UTF8.self) }
        XCTAssertEqual(fields, ["10 min", "1 km", "Main St", "50 m", "4 km/h"])
    }

    func testGlanceDefaultTextStatusIsFullWidthPlainText() {
        XCTAssertEqual(G1TextScreenStatus.glanceDefault, .fullWidth)
        XCTAssertEqual(G1TextScreenStatus.glanceDefault.rawValue, 0x71)
        XCTAssertEqual(G1TextScreenStatus.openTapSurface.rawValue & 0xF0, 0x30)

        let packets = G1PacketCodec.textSetPackets(
            text: "Time  7:33 PM",
            seq: 0x06,
            status: .glanceDefault
        )
        XCTAssertEqual(packets.count, 1)
        XCTAssertEqual(packets[0][0], 0x4E)
        XCTAssertEqual(packets[0][4], 0x71)
        XCTAssertEqual(packets[0][4] & 0xF0, 0x70)
        XCTAssertFalse([0x31, 0x41, 0x51, 0x61].contains(packets[0][4]))
    }

    func testTextSetPacketsEnforces480ByteCapAndRespectsIOSMTUCap() {
        // 300 two-byte scalars = 600 UTF-8 bytes; must truncate to <= 480 (240 scalars).
        let longText = String(repeating: "é", count: 300)
        let packets = G1PacketCodec.textSetPackets(
            text: longText,
            seq: 0x03,
            status: .pinTapSurface,
            maxWriteLength: 182
        )

        var reassembled = Data()
        for (idx, pkt) in packets.enumerated() {
            XCTAssertEqual(pkt[0], 0x4E)
            XCTAssertEqual(pkt[1], 0x03)
            XCTAssertEqual(pkt[2], UInt8(packets.count))
            XCTAssertEqual(pkt[3], UInt8(idx))
            XCTAssertEqual(pkt[4], 0x51)
            XCTAssertLessThanOrEqual(pkt.count, 182)
            XCTAssertLessThanOrEqual(pkt.count - 9, 173)
            reassembled.append(pkt.subdata(in: 9..<pkt.count))
        }

        XCTAssertEqual(reassembled.count, 480)
        XCTAssertNotNil(String(data: reassembled, encoding: .utf8))
    }

    func testLiveStreamFramesHaveExactHeadersAndLengths() {
        XCTAssertEqual(Array(G1PacketCodec.liveStreamInit()), [0x52, 0x06, 0x00, 0x00, 0x01, 0x01])
        XCTAssertEqual(Array(G1PacketCodec.liveStreamStop(seq: 4)), [0x52, 0x06, 0x00, 0x04, 0x01, 0x00])
        XCTAssertEqual(Array(G1PacketCodec.liveStreamKeepalive(seq: 9)), [0x53, 0x06, 0x00, 0x09, 0x01, 0x01])

        let txt = G1PacketCodec.liveStreamText(seq: 2, line: 2, text: "Hello", confirmed: true)
        let declaredLen = txt.subdata(in: 1..<3).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
        XCTAssertEqual(Int(declaredLen), txt.count)
        XCTAssertEqual(Array(txt.prefix(12)), [0x52, 0x12, 0x00, 0x02, 0x02, 0x02, 0x00, 0x02, 0x00, 0x01, 0x00, 0x00])
        XCTAssertEqual(txt.last, 0x0A)
        XCTAssertEqual(String(decoding: txt.subdata(in: 12..<(txt.count - 1)), as: UTF8.self), "Hello")
    }

    func testDecodeAckHandlesStandardDeviceInfoBMPShowAndEvenAI() {
        let std = Data([0x4D, 0xC9])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: std)?.opcode, 0x4D)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: std)?.status, .done)

        let devInfo = Data([0x2C, 0x66, 0x55, 0x01, 0x06])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: devInfo)?.opcode, 0x2C)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: devInfo)?.status, .done)

        let bmpErr = Data([0x16, 0x01, 0x02, 0x03, 0x04, 0xCA])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: bmpErr)?.opcode, 0x16)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: bmpErr)?.status, .error)

        let evenAI = Data([0x54, 0x0A, 0x00, 0x01, 0x03, 0x01, 0x00, 0x01, 0x00, 0xC9])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: evenAI)?.opcode, 0x54)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: evenAI)?.status, .done)
    }

    func testDecodeAckHandlesNavigation6ByteEchoAndFirmwareDebugLogs() {
        let navOK = Data([0x0A, 0x06, 0x00, 0x05, 0x00, 0x00])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: navOK)?.opcode, 0x0A)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: navOK)?.status, .done)

        let navErr = Data([0x0A, 0x06, 0x00, 0x05, 0x00, 0x01])
        XCTAssertEqual(G1PacketCodec.decodeAck(from: navErr)?.opcode, 0x0A)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: navErr)?.status, .error)

        XCTAssertEqual(G1PacketCodec.setFirmwareDebugLogs(true), Data("#l0".utf8))
        XCTAssertEqual(G1PacketCodec.setFirmwareDebugLogs(false), Data("#l1".utf8))

        let fwLog = Data([0xF4]) + Data("crc cal end crc32_value D165588E\n".utf8)
        XCTAssertEqual(G1PacketCodec.describe(fwLog), "FW_LOG: crc cal end crc32_value D165588E")
    }
}

final class G1TransportAdoptionTests: XCTestCase {
    func testParseArmIdentityRecognizesEvenG1VariantsAndRejectsOtherNUSDevices() {
        XCTAssertEqual(
            G1Transport.parseArmIdentity(from: "Even G1_74_L_571234"),
            G1ParsedArmName(channelNumber: "74", arm: .left)
        )
        XCTAssertEqual(
            G1Transport.parseArmIdentity(from: "Even G1_74_R_575678"),
            G1ParsedArmName(channelNumber: "74", arm: .right)
        )
        XCTAssertEqual(
            G1Transport.parseArmIdentity(from: "G1_09_L_123456"),
            G1ParsedArmName(channelNumber: "09", arm: .left)
        )
        XCTAssertEqual(
            G1Transport.parseArmIdentity(from: "Even_G1_12_R_999999"),
            G1ParsedArmName(channelNumber: "12", arm: .right)
        )

        XCTAssertNil(G1Transport.parseArmIdentity(from: nil))
        XCTAssertNil(G1Transport.parseArmIdentity(from: ""))
        XCTAssertNil(G1Transport.parseArmIdentity(from: "Nordic_UART"))
        XCTAssertNil(G1Transport.parseArmIdentity(from: "Pebble Index_01_L_001"))
        XCTAssertNil(G1Transport.parseArmIdentity(from: "G1_L_123456"))
    }

    func testPairStoreFallsBackToLegacyV200KeysAndPersistsNormalizedV210Keys() throws {
        let suiteName = "com.jackhu.cogos.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let leftID = UUID()
        let rightID = UUID()

        defaults.set("Pair_74", forKey: G1PairStore.legacyDeviceNameKey)
        defaults.set(leftID.uuidString.lowercased(), forKey: G1PairStore.legacyLeftUUIDKey)
        defaults.set(rightID.uuidString.lowercased(), forKey: G1PairStore.legacyRightUUIDKey)

        let migrated = G1PairStore.load(from: defaults)
        XCTAssertEqual(migrated, G1StoredPair(pairKey: "Pair_74", leftID: leftID, rightID: rightID))
        XCTAssertEqual(G1PairStore.savedArm(for: leftID, defaults: defaults), .left)
        XCTAssertEqual(G1PairStore.savedArm(for: rightID, defaults: defaults), .right)

        let newLeft = UUID()
        let newRight = UUID()
        G1PairStore.save(pairKey: "G1 #88", leftID: newLeft, rightID: newRight, to: defaults)

        let reloaded = G1PairStore.load(from: defaults)
        XCTAssertEqual(reloaded, G1StoredPair(pairKey: "Pair_88", leftID: newLeft, rightID: newRight))
        XCTAssertEqual(G1PairStore.savedArm(for: newLeft, defaults: defaults), .left)
        XCTAssertEqual(G1PairStore.savedArm(for: newRight, defaults: defaults), .right)
    }
}
