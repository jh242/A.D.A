import Foundation

/// Host platform identifier sent with `0x2C` (`BLE_CMD_DEVICE_INFO_GET`).
/// Per v1.66 `ble_proto.c:3238-3245`:
/// - `0x01` sets `phone_is_ios = 0` (Android — 30 s idle disconnect ENABLED)
/// - `0x02` sets `phone_is_ios = 1` (iOS — 30 s idle disconnect DISABLED)
enum G1PhonePlatform: UInt8, Sendable {
    case android = 0x01
    case ios = 0x02
}

/// Stateless wire-level packet encoder/decoder matching G1 firmware v1.66 (`1.66_exact`).
enum G1PacketCodec {
    /// Flash destination address for `0x15` custom BMP uploads (`DEMO_IMAGE_ADDR`).
    static let bmpFlashAddress = Data([0x00, 0x1C, 0x00, 0x00])
    /// Firmware max payload bytes after `[0x15, chunkIndex]` per BMP upload packet.
    static let bmpMaxChunkPayloadBytes = 194
    /// Default safe ATT write-without-response length on iOS (ATT MTU 185 - 3).
    static let defaultIOSMaxWriteLength = 182
    /// Firmware `0x4E` reassembly buffer cap (firmware performs NO bounds check).
    static let textSetMaxUTF8Bytes = 480
    /// Firmware max UTF-8 bytes after the 9-byte `0x4E` header.
    static let textSetMaxChunkPayloadBytes = 191
    /// Bounds enforced by `BLE_CMD_NAVIGATION_INFO` (`0x0A`) parser.
    static let navMaxX: UInt16 = 488
    static let navMaxY: UInt16 = 136

    struct BMPUploadSequence: Sendable, Equatable {
        let chunks: [Data]
        let finish: Data
        let show: Data
        let crc32: UInt32
    }

    // MARK: - Session & Device Settings

    static func mtuHandshake() -> Data {
        Data([G1Opcode.mtuSet.rawValue, 0xFB])
    }

    /// Sets panel brightness. Per v1.66, the manual level acts as a floor under
    /// auto-brightness, so `auto == true` always emits level `0`.
    static func setBrightness(level: Int, auto: Bool) -> Data {
        let clamped = auto ? 0 : UInt8(min(max(level, 0), 42))
        return Data([G1Opcode.brightnessSet.rawValue, clamped, auto ? 0x01 : 0x00])
    }

    static func getBrightness() -> Data {
        Data([G1Opcode.brightnessGet.rawValue])
    }

    static func setSilentMode(_ enabled: Bool) -> Data {
        Data([G1Opcode.silentModeSet.rawValue, enabled ? 0x0C : 0x0A])
    }

    static func setHeadUpAngle(_ degrees: Int) -> Data {
        Data([G1Opcode.headUpAngleSet.rawValue, UInt8(min(max(degrees, 0), 60)), 0x01])
    }

    static func setWearDetection(_ enabled: Bool) -> Data {
        Data([G1Opcode.wearDetectionSet.rawValue, enabled ? 0x01 : 0x00])
    }

    /// Queries device info and declares the host platform (`0x02` = iOS, required
    /// so `threads.c:2992` disables the 30-second idle disconnect).
    static func getDeviceInfo(platform: G1PhonePlatform = .ios) -> Data {
        Data([G1Opcode.deviceInfoGet.rawValue, platform.rawValue])
    }

    /// Queries the currently active display task/screen ID (`0x39`).
    /// Per `ble_proto.c:3350`, requires a 5-byte LE length header.
    static func getRunningApp(seq: UInt8 = 0) -> Data {
        Data([G1Opcode.runningAppGet.rawValue, 0x05, 0x00, seq, 0x00])
    }

    /// On-demand diagnostic status query (`0x22`). Never poll periodically.
    static func queryStatus(seq: UInt8) -> Data {
        Data([G1Opcode.status.rawValue, 0x05, 0x00, seq, 0x01])
    }

    /// Closes/exits the active display surface back to idle (`0x18`).
    static func exitDisplay() -> Data {
        Data([G1Opcode.bitmapHide.rawValue])
    }

    // MARK: - Dashboard (`0x06`)

    /// Fixed 22-byte `0x06 0x01` time + weather packet (LE epoch32 + LE epoch64 ms).
    static func dashboardTimeAndWeather(
        date: Date,
        weatherIcon: UInt8 = 0x00,
        tempCelsius: Int8 = 0,
        fahrenheit: Bool = false,
        hour24: Bool = true,
        seq: UInt8
    ) -> Data {
        let seconds = UInt32(max(0, Int64(date.timeIntervalSince1970)))
        let millis = UInt64(max(0, Int64(date.timeIntervalSince1970 * 1000.0)))

        var data = Data(capacity: 22)
        data.append(G1Opcode.dashboardSet.rawValue)
        data.append(22)
        data.append(0x00)
        data.append(seq)
        data.append(G1DashboardSub.timeAndWeather.rawValue)
        appendLE(seconds, to: &data)
        appendLE(millis, to: &data)
        data.append(weatherIcon)
        data.append(UInt8(bitPattern: tempCelsius))
        data.append(fahrenheit ? 0x01 : 0x00)
        data.append(hour24 ? 0x00 : 0x01)
        data.append(0x00)
        return data
    }

    /// Fixed 7-byte `0x06 0x06` dashboard mode packet.
    static func dashboardMode(mode: UInt8, secondaryPane: UInt8, seq: UInt8) -> Data {
        Data([
            G1Opcode.dashboardSet.rawValue,
            7,
            0x00,
            seq,
            G1DashboardSub.paneMode.rawValue,
            mode,
            secondaryPane
        ])
    }

    // MARK: - Custom 1-bpp BMP (`0x15` / `0x20` / `0x16`)

    /// Encodes a 1-bpp Windows BMP into the v1.66 flash upload sequence.
    /// Per `file_storage.c`, `LAST_FILE_CRC` includes the 4-byte BE flash address prefix.
    /// `maxWriteLength` should be the live `peripheral.maximumWriteValueLength(for: .withoutResponse)`
    /// so every packet fits within the negotiated ATT MTU (e.g., 182 B on iOS -> 180 B payload).
    static func bmpUploadSequence(
        bmpData: Data,
        maxWriteLength: Int = 196
    ) -> BMPUploadSequence {
        var stream = Data(capacity: bmpFlashAddress.count + bmpData.count)
        stream.append(bmpFlashAddress)
        stream.append(bmpData)

        let crc = G1CRC32.checksum(stream)
        let maxPayload = min(bmpMaxChunkPayloadBytes, max(20, maxWriteLength - 2))

        var chunks: [Data] = []
        chunks.reserveCapacity((stream.count + maxPayload - 1) / maxPayload)
        var offset = 0
        var index = 0
        while offset < stream.count {
            let end = min(offset + maxPayload, stream.count)
            var packet = Data(capacity: 2 + (end - offset))
            packet.append(G1Opcode.fileUpload.rawValue)
            packet.append(UInt8(index & 0xFF))
            packet.append(stream.subdata(in: offset..<end))
            chunks.append(packet)
            offset = end
            index += 1
        }

        let finish = Data([G1Opcode.fileUploadComplete.rawValue, 0x0D, 0x0E])
        let show = Data([
            G1Opcode.bitmapShow.rawValue,
            UInt8((crc >> 24) & 0xFF),
            UInt8((crc >> 16) & 0xFF),
            UInt8((crc >> 8) & 0xFF),
            UInt8(crc & 0xFF)
        ])

        return BMPUploadSequence(chunks: chunks, finish: finish, show: show, crc32: crc)
    }

    // MARK: - Hybrid Navigation Card (`0x0A`)

    static func navigationInit(seq: UInt8) -> Data {
        Data([G1Opcode.navigationInfo.rawValue, 0x06, 0x00, seq, 0x00, 0x01])
    }

    static func navigationCardText(
        seq: UInt8,
        direction: UInt8,
        x: UInt16,
        y: UInt16,
        eta: String,
        distance: String,
        road: String,
        turnDistance: String,
        speed: String = ""
    ) -> Data {
        let clampedX = min(x, navMaxX)
        let clampedY = min(y, navMaxY)

        var payload = Data()
        for field in [eta, distance, road, turnDistance, speed] {
            payload.append(Data(field.utf8))
            payload.append(0x00)
        }

        let totalLength = UInt16(10 + payload.count)
        var data = Data(capacity: Int(totalLength))
        data.append(G1Opcode.navigationInfo.rawValue)
        appendLE(totalLength, to: &data)
        data.append(seq)
        data.append(0x01)
        data.append(direction)
        appendLE(clampedX, to: &data)
        appendLE(clampedY, to: &data)
        data.append(payload)
        return data
    }

    static func navigationEnd(seq: UInt8) -> Data {
        Data([G1Opcode.navigationInfo.rawValue, 0x06, 0x00, seq, 0x05, 0x01])
    }

    // MARK: - Paged Text (`0x4E`)

    /// Encodes text into `0x4E` packets, safely truncating UTF-8 at `480` bytes on
    /// Unicode scalar boundaries to prevent firmware buffer overflow, and respecting
    /// `maxWriteLength` so each packet fits the negotiated iOS ATT MTU.
    static func textSetPackets(
        text: String,
        seq: UInt8,
        status: G1TextScreenStatus,
        pos: UInt16 = 0,
        currentPage: UInt8 = 1,
        maxPage: UInt8 = 1,
        maxWriteLength: Int = 200
    ) -> [Data] {
        let utf8 = truncateUTF8(text, maxBytes: textSetMaxUTF8Bytes)
        let sliceSize = min(textSetMaxChunkPayloadBytes, max(16, maxWriteLength - 9))
        var slices: [Data] = []

        if utf8.isEmpty {
            slices.append(Data())
        } else {
            var offset = 0
            while offset < utf8.count {
                let end = min(offset + sliceSize, utf8.count)
                slices.append(utf8.subdata(in: offset..<end))
                offset = end
            }
        }

        let total = UInt8(slices.count)
        return slices.enumerated().map { idx, slice in
            var packet = Data(capacity: 9 + slice.count)
            packet.append(G1Opcode.textSet.rawValue)
            packet.append(seq)
            packet.append(total)
            packet.append(UInt8(idx))
            packet.append(status.rawValue)
            packet.append(UInt8((pos >> 8) & 0xFF))
            packet.append(UInt8(pos & 0xFF))
            packet.append(currentPage)
            packet.append(maxPage)
            packet.append(slice)
            return packet
        }
    }

    // MARK: - Live Streaming Text (`0x52` / `0x53`)

    static func liveStreamInit() -> Data {
        Data([G1Opcode.transcribeControl.rawValue, 0x06, 0x00, 0x00, 0x01, 0x01])
    }

    static func liveStreamStop(seq: UInt8) -> Data {
        Data([G1Opcode.transcribeControl.rawValue, 0x06, 0x00, seq, 0x01, 0x00])
    }

    static func liveStreamText(seq: UInt8, line: UInt8, text: String, confirmed: Bool = false) -> Data {
        let textBytes = Data(text.utf8)
        let totalLength = UInt16(12 + textBytes.count + 1)
        var data = Data(capacity: Int(totalLength))
        data.append(G1Opcode.transcribeControl.rawValue)
        appendLE(totalLength, to: &data)
        data.append(seq)
        data.append(0x02)
        data.append(0x02)
        data.append(0x00)
        data.append(line)
        data.append(0x00)
        data.append(confirmed ? 0x01 : 0x00)
        data.append(0x00)
        data.append(0x00)
        data.append(textBytes)
        data.append(0x0A)
        return data
    }

    /// 6-byte `0x53` keepalive. Emit every ~5 s ONLY while `0x52` live stream is active.
    static func liveStreamKeepalive(seq: UInt8, op: UInt8 = 0x01, value: UInt8 = 0x01) -> Data {
        Data([G1Opcode.transcribeStatus.rawValue, 0x06, 0x00, seq, op, value])
    }

    // MARK: - Even AI v2 (`0x54`)

    static func evenAIControl(seq: UInt8, mode: UInt8, wakeupArg: UInt8 = 0, actionStatus: UInt8 = 0) -> Data {
        Data([G1Opcode.evenAI.rawValue, 0x08, 0x00, seq, 0x01, mode, wakeupArg, actionStatus])
    }

    // MARK: - ACK Parsing & Logging Helpers

    static func decodeAck(from data: Data) -> (opcode: UInt8, status: G1AckStatus)? {
        guard let opcode = data.first else { return nil }
        let start = data.startIndex

        // `0x2C` DEVICE_INFO_GET replies with [0x2C, 0x66, ...] (`ble_proto.c:3247`).
        if opcode == G1Opcode.deviceInfoGet.rawValue, data.count >= 2, data[start + 1] == 0x66 {
            return (opcode, .done)
        }

        // `0x16` BMP_SHOW returns [0x16, crc3, crc2, crc1, crc0, status, ...]
        if opcode == G1Opcode.bitmapShow.rawValue, data.count >= 6,
           let status = G1AckStatus(rawValue: data[start + 5]) {
            return (opcode, status)
        }

        // `0x54` EVEN_AI sub 2/3/4 returns [0x54, 0x0A, 0x00, seq, sub, totL, totH, idxL, idxH, status]
        if opcode == G1Opcode.evenAI.rawValue, data.count >= 10,
           let status = G1AckStatus(rawValue: data[start + 9]) {
            return (opcode, status)
        }

        // Standard [opcode, status, ...]
        if data.count >= 2, let status = G1AckStatus(rawValue: data[start + 1]) {
            return (opcode, status)
        }

        // `0x06` / `0x0A` sometimes echo status at index 9.
        if data.count >= 10,
           (opcode == G1Opcode.dashboardSet.rawValue || opcode == G1Opcode.navigationInfo.rawValue),
           let status = G1AckStatus(rawValue: data[start + 9]) {
            return (opcode, status)
        }

        return nil
    }

    static func describe(_ data: Data) -> String {
        guard let first = data.first else { return "<empty>" }
        if let opcode = G1Opcode(rawValue: first) {
            if opcode == .fileUpload, data.count >= 2 {
                return "\(opcode.label) chunk #\(data[data.startIndex + 1]) (\(data.count)B)"
            }
            if let ack = decodeAck(from: data) {
                let statusName: String = switch ack.status {
                case .done: "OK(C9)"
                case .error: "ERR(CA)"
                case .more: "MORE(CB)"
                }
                return "\(opcode.label) ACK \(statusName)"
            }
            return "\(opcode.label) (\(data.count)B)"
        }
        return String(format: "OP 0x%02X (%dB)", first, data.count)
    }

    static func hexString(_ data: Data, maxBytes: Int = 40) -> String {
        let slice = data.prefix(maxBytes)
        let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
        return data.count > maxBytes ? "\(hex) … (+\(data.count - maxBytes)B)" : hex
    }

    // MARK: - Private

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    static func truncateUTF8(_ string: String, maxBytes: Int) -> Data {
        var result = Data()
        for scalar in string.unicodeScalars {
            let encoded = Data(String(scalar).utf8)
            if result.count + encoded.count > maxBytes {
                break
            }
            result.append(encoded)
        }
        return result
    }
}
