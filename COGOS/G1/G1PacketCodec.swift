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
    /// The three 4 KB flash sectors that hold every visible row of a 640×200 BMP. Rows are stored
    /// bottom-up, so the fourth sector is rows 0–47, which sit above the waveguide cutoff.
    static let bmpVisibleBytes = 3 * 4096
    /// Enough chunks to displace the 30-entry `file_msgq`. On stock v1.66 the 33rd short packet in a
    /// row went missing, so stay below that with the query that follows.
    static let bmpProbeChunkCounts = [30, 31]
    static let bmpUploadFinish = Data([G1Opcode.fileUploadComplete.rawValue, 0x0D, 0x0E])
    /// `0x16` with a zero CRC. It is always rejected, and the rejection wipes a partial upload.
    static let bmpUploadReset = Data([G1Opcode.bitmapShow.rawValue, 0, 0, 0, 0])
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
        /// The same image without its blank hidden rows, for glasses that already store them blank.
        var short: Short?

        var shortened: BMPUploadSequence {
            guard let short else { return self }
            return BMPUploadSequence(chunks: short.chunks, finish: finish, show: short.show, crc32: short.crc32)
        }

        var byteCount: Int { chunks.reduce(finish.count + show.count) { $0 + $1.count } }

        struct Short: Sendable, Equatable {
            let chunks: [Data]
            let show: Data
            let crc32: UInt32
        }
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

    /// Sets display/silent mode (`0x03`).
    /// - `0x0C` (12): Silent/DND ON (parks IMU loop at 1 Hz).
    /// - `0x0A` (10): Normal mode; `suppressPopup = true` passes `0x01` in byte 2 to skip the stock exit banner (`ble_req.c:168`).
    static func setSilentMode(_ enabled: Bool, suppressPopup: Bool = true) -> Data {
        let suppress: UInt8 = (!enabled && suppressPopup) ? 0x01 : 0x00
        return Data([G1Opcode.silentModeSet.rawValue, enabled ? 0x0C : 0x0A, suppress])
    }

    static func getSilentMode() -> Data {
        Data([G1Opcode.silentModeGet.rawValue])
    }

    /// Disables (`true`) or re-enables (`false`) firmware auto-start of the right-arm
    /// mic when the stock dashboard opens on head-up (`0x26` sub `0x08`,
    /// `ble_proto.c:3010-3015`). `data[5] == 1` sets `head_up_mic_disabled`;
    /// any other value clears it. The flag is RAM-only and defaults to enabled,
    /// so this must be sent on every connect. ACK is
    /// `[0x26, 0x06, 0x00, seq, 0x08, 0xC9]` (`ble_proto.c:2920-3024`).
    static func setHeadUpMicDisabled(_ disabled: Bool, seq: UInt8) -> Data {
        Data([
            G1Opcode.hardwareSet.rawValue,
            0x06,
            0x00,
            seq,
            G1HardwareSub.micOnHeadUp.rawValue,
            disabled ? 0x01 : 0x00
        ])
    }

    /// Reads `head_up_mic_disabled` (`0x3F` sub `0x08`). Reply is
    /// `[0x3F, 0x08, 0xC9, 0 = mic on / 1 = off]` (`ble_proto.c:3426-3446`).
    static func getHeadUpMicDisabled() -> Data {
        Data([G1Opcode.hardwareGet.rawValue, G1HardwareSub.micOnHeadUp.rawValue])
    }

    /// Sets firmware head-up startup action (`0x08` sub `0x03`, `ble_proto.c:377-388`).
    static func setHeadUpMode(_ mode: G1HeadUpMode, seq: UInt8) -> Data {
        Data([G1Opcode.headUpActionSet.rawValue, 0x06, 0x00, seq, 0x03, mode.rawValue])
    }

    /// Reads current firmware head-up startup action (`0x08` sub `0x04`, `ble_proto.c:371-376`).
    static func getHeadUpMode(seq: UInt8) -> Data {
        Data([G1Opcode.headUpActionSet.rawValue, 0x06, 0x00, seq, 0x04, 0x00])
    }

    static func setHeadUpAngle(_ degrees: Int) -> Data {
        Data([G1Opcode.headUpAngleSet.rawValue, UInt8(min(max(degrees, 0), 60)), 0x01])
    }

    static func getHeadUpAngle() -> Data {
        Data([G1Opcode.headUpAngleGet.rawValue])
    }

    /// Reads hardware raster height (`0..8`) and uniform canvas distance gear (`1..9`) (`0x3B`, `ble_proto.c:3373`).
    static func getRasterConfig() -> Data {
        Data([G1Opcode.rasterConfigGet.rawValue])
    }

    /// Adjusts hardware raster vertical height (`0..8`) and uniform binocular canvas distance gear (`1..9`)
    /// via `0x26` sub `0x02` (`HW_SUB_HEIGHT_DEPTH`, `ble_proto.c:2934`, `ble_req.c:231-251`).
    static func setRasterHeightAndDepth(
        previewOpen: Bool,
        heightGear: Int,
        distanceGear: Int,
        seq: UInt8
    ) -> Data {
        let h = UInt8(min(max(heightGear, 0), 8))
        let d = UInt8(min(max(distanceGear, 1), 9))
        return Data([
            G1Opcode.hardwareSet.rawValue,
            0x08,
            0x00,
            seq,
            G1HardwareSub.heightDepth.rawValue,
            previewOpen ? 0x01 : 0x00,
            h,
            d
        ])
    }

    static func setWearDetection(_ enabled: Bool) -> Data {
        Data([G1Opcode.wearDetectionSet.rawValue, enabled ? 0x01 : 0x00])
    }

    /// Queries device info and declares the host platform (`0x02` = iOS, required
    /// so `threads.c:2992` disables the 30-second idle disconnect).
    static func getDeviceInfo(platform: G1PhonePlatform = .ios) -> Data {
        Data([G1Opcode.deviceInfoGet.rawValue, platform.rawValue])
    }

    /// Toggles firmware `BLE_DEBUG` streaming over opcode `0xF4` (`ble_proto.c:4907-4914`).
    /// `"#l0"` sets `BLE_DEBUG = 1` (enable); `"#l1"` sets `BLE_DEBUG = 0` (disable).
    static func setFirmwareDebugLogs(_ enabled: Bool) -> Data {
        Data((enabled ? "#l0" : "#l1").utf8)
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

    /// `0x4E` with an all-zero header and no text. It empties the card without changing its type.
    static let blankText = Data([G1Opcode.textSet.rawValue, 0, 1, 0, 0, 0, 0, 0, 0])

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

    /// Settings writes that make the storage thread debounce for 5 s (`ble_req.c:146-287`,
    /// `ble_proto.c:2861,2925-3010`), during which it does not drain BMP chunks.
    static func armsSettingsDebounce(_ packet: Data) -> Bool {
        guard let first = packet.first, let opcode = G1Opcode(rawValue: first) else { return false }
        switch opcode {
        case .brightnessSet, .silentModeSet, .headUpAngleSet, .wearDetectionSet: return true
        // `08 .. 03 <mode>` writes the head-up mode; sub `04` only reads it.
        case .headUpActionSet: return packet.count > 4 && packet[packet.startIndex + 4] == 0x03
        // `26 .. 08` (head-up mic) stays in RAM.
        case .hardwareSet: return packet.count > 4 && packet[packet.startIndex + 4] != 0x08
        default: return false
        }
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
        // QSPI writes must be a multiple of 4 bytes. An unaligned last sector fails and is retried
        // for over a second unless it happens to be blank (`flash_settings.c:273-330`).
        var file = bmpData
        while file.count % 4 != 0 { file.append(0xFF) }

        let (chunks, crc) = bmpChunks(file: file, maxWriteLength: maxWriteLength)
        var sequence = BMPUploadSequence(chunks: chunks, finish: bmpUploadFinish, show: bmpShow(crc: crc), crc32: crc)

        if file.count > bmpVisibleBytes, file.dropFirst(bmpVisibleBytes).allSatisfy({ $0 == 0xFF }) {
            let (chunks, crc) = bmpChunks(file: file.prefix(bmpVisibleBytes), maxWriteLength: maxWriteLength)
            sequence.short = .init(chunks: chunks, show: bmpShow(crc: crc), crc32: crc)
        }
        return sequence
    }

    private static func bmpChunks(file: Data, maxWriteLength: Int) -> (chunks: [Data], crc: UInt32) {
        let stream = bmpFlashAddress + file
        let maxPayload = min(bmpMaxChunkPayloadBytes, max(20, maxWriteLength - 2))
        let chunks = stride(from: 0, to: stream.count, by: maxPayload).enumerated().map { index, offset in
            Data([G1Opcode.fileUpload.rawValue, UInt8(index & 0xFF)])
                + stream[offset..<min(offset + maxPayload, stream.count)]
        }
        return (chunks, G1CRC32.checksum(stream))
    }

    /// An upload of nothing: every chunk carries flash address `0` and no data, so the firmware
    /// neither writes flash nor opens the display, yet its `0x16` passes only if the storage thread
    /// processed the chunks (`file_storage.c:125-187`).
    ///
    /// `file_msgq` holds 30 entries, so 30 or more chunks also displace anything stuck in it. That
    /// matters because the firmware reads the first chunk it dequeues as a flash address.
    static func bmpProbeSequence(chunkCount: Int) -> BMPUploadSequence {
        let address = Data(count: 4)
        let chunks = (0..<chunkCount).map { Data([G1Opcode.fileUpload.rawValue, UInt8($0)]) + address }
        let crc = G1CRC32.checksum(Data(count: address.count * chunkCount))
        return BMPUploadSequence(chunks: chunks, finish: bmpUploadFinish, show: bmpShow(crc: crc), crc32: crc)
    }

    static func bmpShow(crc: UInt32) -> Data {
        withUnsafeBytes(of: crc.bigEndian) { Data([G1Opcode.bitmapShow.rawValue]) + $0 }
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

    // MARK: - ACK & Response Parsing

    static func decodeResponse(from data: Data) -> G1ResponsePayload? {
        guard let opcode = data.first else { return nil }
        let s = data.startIndex

        switch opcode {
        case G1Opcode.deviceInfoGet.rawValue:
            // [0x2C, 0x66, battL, battR, volt, curr, temp, m0, m1, m2, s0, s1, s2, ...] (`ble_proto.c:3247-3267`)
            guard data.count >= 13, data[s + 1] == 0x66 else { return nil }
            let mFW = "v\(data[s + 7]).\(data[s + 8]).\(data[s + 9])"
            let sFW = "v\(data[s + 10]).\(data[s + 11]).\(data[s + 12])"
            return .deviceInfo(
                masterFW: mFW,
                slaveFW: sFW,
                leftBattery: Int(data[s + 2]),
                rightBattery: Int(data[s + 3])
            )

        case G1Opcode.brightnessGet.rawValue:
            // [0x29, 0x65, level, auto, ...] (`ble_proto.c:3231-3235`)
            guard data.count >= 4, data[s + 1] == 0x65 else { return nil }
            return .brightness(level: Int(data[s + 2]), auto: data[s + 3] != 0)

        case G1Opcode.silentModeGet.rawValue:
            // [0x2B, 0x69, displayMode(10/12), wearEvent, ...] (`ble_proto.c:3285-3288`)
            guard data.count >= 4, data[s + 1] == 0x69 else { return nil }
            return .silentMode(enabled: data[s + 2] == 0x0C, wearByte: data[s + 3])

        case G1Opcode.headUpActionSet.rawValue:
            // [0x08, 0x06, 0x00, seq, 0x03|0x04, mode] (`ble_proto.c:371-388`)
            guard data.count >= 6,
                  data[s + 1] == 0x06,
                  (data[s + 4] == 0x03 || data[s + 4] == 0x04),
                  let mode = G1HeadUpMode(rawValue: data[s + 5]) else {
                return nil
            }
            return .headUpMode(mode)

        case G1Opcode.headUpAngleGet.rawValue:
            // [0x32, 0x6D, degrees, wearFlag, ...] (`ble_proto.c:3300-3304`)
            guard data.count >= 4, data[s + 1] == 0x6D else { return nil }
            return .headUpAngle(degrees: Int(data[s + 2]), wearFlag: data[s + 3])

        case G1Opcode.runningAppGet.rawValue:
            // [0x39, 0x05, 0x00, seq, 0x00, screenID] (`ble_proto.c:3358-3371`)
            guard data.count >= 6, data[s + 1] == 0x05, data[s + 5] != 0xFF else { return nil }
            return .runningApp(screenID: data[s + 5])

        case G1Opcode.rasterConfigGet.rawValue:
            // [0x3B, 0xC9, rasterHeight, canvasDistance, ...] (`ble_proto.c:3374-3379`)
            guard data.count >= 4, data[s + 1] == G1AckStatus.done.rawValue else { return nil }
            return .rasterConfig(heightGear: Int(data[s + 2]), distanceGear: Int(data[s + 3]))

        case G1Opcode.hardwareGet.rawValue:
            // [0x3F, sub, 0xC9, value, ...] (`ble_proto.c:3426-3446`)
            guard data.count >= 4,
                  data[s + 2] == G1AckStatus.done.rawValue,
                  data[s + 1] == G1HardwareSub.micOnHeadUp.rawValue else {
                return nil
            }
            return .headUpMicDisabled(data[s + 3] != 0)

        default:
            return nil
        }
    }

    static func decodeAck(from data: Data) -> (opcode: UInt8, status: G1AckStatus)? {
        guard let opcode = data.first else { return nil }
        let start = data.startIndex

        // `0x2C` DEVICE_INFO_GET (`0x66`), `0x29` BRIGHTNESS_GET (`0x65`),
        // `0x2B` SILENT_MODE_GET (`0x69`), `0x32` HEAD_UP_ANGLE_GET (`0x6D`).
        if data.count >= 2 {
            let tag = data[start + 1]
            if (opcode == G1Opcode.deviceInfoGet.rawValue && tag == 0x66) ||
               (opcode == G1Opcode.brightnessGet.rawValue && tag == 0x65) ||
               (opcode == G1Opcode.silentModeGet.rawValue && tag == 0x69) ||
               (opcode == G1Opcode.headUpAngleGet.rawValue && tag == 0x6D) {
                return (opcode, .done)
            }
        }

        // `0x08` HEAD_UP_ACTION_SET echoes [0x08, 0x06, 0x00, seq, sub, mode].
        if opcode == G1Opcode.headUpActionSet.rawValue,
           data.count >= 6,
           data[start + 1] == 0x06,
           data[start + 5] <= 2 {
            return (opcode, .done)
        }

        // `0x39` RUNNING_APP_GET returns [0x39, 0x05, 0x00, seq, 0x00, screenID|0xFF].
        if opcode == G1Opcode.runningAppGet.rawValue,
           data.count >= 6,
           data[start + 1] == 0x05 {
            return (opcode, data[start + 5] == 0xFF ? .error : .done)
        }

        // `0x15` FILE_UPLOAD chunk mismatch returns [0x15, expectedChunkID, 0xCA] (`ble_proto.c:2833`).
        if opcode == G1Opcode.fileUpload.rawValue,
           data.count >= 3,
           data[start + 2] == G1AckStatus.error.rawValue {
            return (opcode, .error)
        }

        // `0x16` BMP_SHOW returns [0x16, crc3, crc2, crc1, crc0, status, ...]
        // `0x26` HARDWARE_SET returns [0x26, 0x06, 0x00, seq, sub, status, ...]
        if (opcode == G1Opcode.bitmapShow.rawValue || opcode == G1Opcode.hardwareSet.rawValue),
           data.count >= 6,
           let status = G1AckStatus(rawValue: data[start + 5]) {
            return (opcode, status)
        }

        // `0x3F` HARDWARE_GET returns [0x3F, sub, status, value, ...] (`ble_proto.c:3426-3446`).
        // Status lives in byte 2 because byte 1 echoes the hardware sub-command.
        if opcode == G1Opcode.hardwareGet.rawValue,
           data.count >= 3,
           let status = G1AckStatus(rawValue: data[start + 2]) {
            return (opcode, status)
        }

        // `0x54` EVEN_AI sub 2/3/4 returns [0x54, 0x0A, 0x00, seq, sub, totL, totH, idxL, idxH, status]
        if opcode == G1Opcode.evenAI.rawValue, data.count >= 10,
           let status = G1AckStatus(rawValue: data[start + 9]) {
            return (opcode, status)
        }

        // `0x0A` NAVIGATION_INFO init echoes 6 bytes [0x0A, lenLo, lenHi, seq, sub, status]
        // where `0x00` == OK and `0x01` == error (`ble_proto.c:2216, 2258`).
        if opcode == G1Opcode.navigationInfo.rawValue, data.count == 6 {
            let statusByte = data[start + 5]
            if statusByte == 0x00 { return (opcode, .done) }
            if statusByte == 0x01 { return (opcode, .error) }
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
            if opcode == .debugReport, data.count > 1 {
                var payload = Data(data.dropFirst())
                while let last = payload.last, last == 0x00 || last == 0x0D || last == 0x0A {
                    payload.removeLast()
                }
                let text = String(decoding: payload, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? "DEBUG_REPORT (\(data.count)B)" : "FW_LOG: \(text)"
            }
            if opcode == .fileUpload, data.count >= 3, data[data.startIndex + 2] == G1AckStatus.error.rawValue {
                return "FILE_UPLOAD SEQ ERR (expected chunk #\(data[data.startIndex + 1]))"
            }
            if opcode == .fileUpload, data.count >= 2 {
                return "\(opcode.label) chunk #\(data[data.startIndex + 1]) (\(data.count)B)"
            }
            if let payload = decodeResponse(from: data) {
                return "\(opcode.label) → \(payload.summary)"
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
