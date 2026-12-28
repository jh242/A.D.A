import Foundation

/// Verified v1.66 BLE opcodes from `src/ble/ble_cmd.h`.
enum G1Opcode: UInt8, Sendable, CaseIterable {
    // PUT (0x01–0x27)
    case brightnessSet = 0x01
    case antiShakeSet = 0x02
    case silentModeSet = 0x03
    case notifWhitelistSet = 0x04
    case debugControl = 0x05
    case dashboardSet = 0x06
    case countdownTimer = 0x07
    case headUpActionSet = 0x08
    case teleprompterInfo = 0x09
    case navigationInfo = 0x0A
    case headUpAngleSet = 0x0B
    case translateSrcText = 0x0D
    case microphoneSet = 0x0E
    case translateDstText = 0x0F
    case headUpCalibration = 0x10
    case notifyEnable = 0x14
    case fileUpload = 0x15
    case bitmapShow = 0x16
    case upgradeControl = 0x17
    case bitmapHide = 0x18
    case translateControl = 0x1C
    case quickNoteControl = 0x1E
    case tutorialControl = 0x1F
    case fileUploadComplete = 0x20
    case status = 0x22
    case teleprompterSuspend = 0x24
    case teleprompterPositionSet = 0x25
    case hardwareSet = 0x26
    case wearDetectionSet = 0x27

    // GET (0x29–0x3F)
    case brightnessGet = 0x29
    case antiShakeGet = 0x2A
    case silentModeGet = 0x2B
    case deviceInfoGet = 0x2C
    case macGet = 0x2D
    case notifWhitelistGet = 0x2E
    case headUpAngleGet = 0x32
    case glassesSNGet = 0x33
    case deviceSNGet = 0x34
    case esbChannelGet = 0x35
    case notifCountGet = 0x36
    case timeSinceBootGet = 0x37
    case ancsEnableGet = 0x38
    case runningAppGet = 0x39
    case wearDetectionGet = 0x3A
    case rasterConfigGet = 0x3B
    case notifAutoDisplayGet = 0x3C
    case languageSet = 0x3D
    case burialPointGet = 0x3E
    case hardwareGet = 0x3F

    // POST (0x47–0x56)
    case btUnpair = 0x47
    case post49 = 0x49
    case syncDisplay = 0x4A
    case notificationSend = 0x4B
    case notificationClear = 0x4C
    case mtuSet = 0x4D
    case textSet = 0x4E
    case notifAutoDisplaySet = 0x4F
    case dashboardLockProbe = 0x50
    case quickNoteUpdateTask = 0x51
    case transcribeControl = 0x52
    case transcribeStatus = 0x53
    case evenAI = 0x54
    case evenAIStatus = 0x55
    case evenAIExit = 0x56

    // Reports (glasses → phone)
    case audioReport = 0xF1
    case debugReport = 0xF4
    case eventReport = 0xF5

    var label: String {
        switch self {
        case .brightnessSet: "BRIGHTNESS_SET"
        case .antiShakeSet: "ANTI_SHAKE_SET"
        case .silentModeSet: "SILENT_MODE_SET"
        case .notifWhitelistSet: "NOTIF_WHITELIST_SET"
        case .debugControl: "DEBUG_CONTROL"
        case .dashboardSet: "DASHBOARD_SET"
        case .countdownTimer: "COUNTDOWN_TIMER"
        case .headUpActionSet: "HEAD_UP_ACTION_SET"
        case .teleprompterInfo: "TELEPROMPTER_INFO"
        case .navigationInfo: "NAVIGATION_INFO"
        case .headUpAngleSet: "HEAD_UP_ANGLE_SET"
        case .translateSrcText: "TRANSLATE_SRC_TEXT"
        case .microphoneSet: "MICROPHONE_SET"
        case .translateDstText: "TRANSLATE_DST_TEXT"
        case .headUpCalibration: "HEAD_UP_CALIBRATION"
        case .notifyEnable: "NOTIFY_ENABLE"
        case .fileUpload: "FILE_UPLOAD"
        case .bitmapShow: "BITMAP_SHOW"
        case .upgradeControl: "UPGRADE_CONTROL"
        case .bitmapHide: "BITMAP_HIDE"
        case .translateControl: "TRANSLATE_CONTROL"
        case .quickNoteControl: "QUICK_NOTE_CONTROL"
        case .tutorialControl: "TUTORIAL_CONTROL"
        case .fileUploadComplete: "FILE_UPLOAD_COMPLETE"
        case .status: "STATUS"
        case .teleprompterSuspend: "TELEPROMPTER_SUSPEND"
        case .teleprompterPositionSet: "TELEPROMPTER_POS_SET"
        case .hardwareSet: "HARDWARE_SET"
        case .wearDetectionSet: "WEAR_DETECTION_SET"
        case .brightnessGet: "BRIGHTNESS_GET"
        case .antiShakeGet: "ANTI_SHAKE_GET"
        case .silentModeGet: "SILENT_MODE_GET"
        case .deviceInfoGet: "DEVICE_INFO_GET"
        case .macGet: "MAC_GET"
        case .notifWhitelistGet: "NOTIF_WHITELIST_GET"
        case .headUpAngleGet: "HEAD_UP_ANGLE_GET"
        case .glassesSNGet: "GLASSES_SN_GET"
        case .deviceSNGet: "DEVICE_SN_GET"
        case .esbChannelGet: "ESB_CHANNEL_GET"
        case .notifCountGet: "NOTIF_COUNT_GET"
        case .timeSinceBootGet: "TIME_SINCE_BOOT_GET"
        case .ancsEnableGet: "ANCS_ENABLE_GET"
        case .runningAppGet: "RUNNING_APP_GET"
        case .wearDetectionGet: "WEAR_DETECTION_GET"
        case .rasterConfigGet: "RASTER_CONFIG_GET"
        case .notifAutoDisplayGet: "NOTIF_AUTO_DISPLAY_GET"
        case .languageSet: "LANGUAGE_SET"
        case .burialPointGet: "BURIAL_POINT_GET"
        case .hardwareGet: "HARDWARE_GET"
        case .btUnpair: "BT_UNPAIR"
        case .post49: "POST_49"
        case .syncDisplay: "SYNC_DISPLAY"
        case .notificationSend: "NOTIFICATION_SEND"
        case .notificationClear: "NOTIFICATION_CLEAR"
        case .mtuSet: "MTU_SET"
        case .textSet: "TEXT_SET"
        case .notifAutoDisplaySet: "NOTIF_AUTO_DISPLAY_SET"
        case .dashboardLockProbe: "DASHBOARD_LOCK_PROBE"
        case .quickNoteUpdateTask: "QUICK_NOTE_UPDATE"
        case .transcribeControl: "LIVE_STREAM_TEXT"
        case .transcribeStatus: "LIVE_STREAM_KEEPALIVE"
        case .evenAI: "EVEN_AI"
        case .evenAIStatus: "EVEN_AI_STATUS"
        case .evenAIExit: "EVEN_AI_EXIT"
        case .audioReport: "AUDIO_REPORT"
        case .debugReport: "DEBUG_REPORT"
        case .eventReport: "EVENT_REPORT"
        }
    }
}

/// Sub-commands for `0x06` (`BLE_CMD_DASHBOARD_SET`).
enum G1DashboardSub: UInt8, Sendable {
    case timeAndWeather = 0x01
    case weatherOnly = 0x02
    case calendarPane = 0x03
    case stockPane = 0x04
    case newsPane = 0x05
    case paneMode = 0x06
    case canvasPane = 0x07
}

/// Sub-commands for `0x26` (`BLE_CMD_HARDWARE_SET`).
enum G1HardwareSub: UInt8, Sendable {
    case userDataReset = 0x01
    case heightDepth = 0x02
    case giveMicTransmSem = 0x03
    case lumGear = 0x04
    case doubleTapAction = 0x05
    case lumCoefficient = 0x06
    case longPressEnable = 0x07
    case micOnHeadUp = 0x08
}

/// Generic firmware acknowledgment status codes.
enum G1AckStatus: UInt8, Sendable, Equatable {
    case done = 0xC9
    case error = 0xCA
    case more = 0xCB
}

/// Screen status bytes for `0x4E` (`BLE_CMD_TEXT_SET`).
/// High nibble `0x3x`–`0x6x` is Even AI (types 7–11). Default cards use `0x71`.
enum G1TextScreenStatus: UInt8, Sendable, Equatable {
    /// Even AI displaying (`0x3x`, type 7): narrow 472 px layout, 16 s stay, `F5 01` taps.
    case openTapSurface = 0x31
    /// Even AI manual mode (`0x5x`, type 9): pinned tap layout when sent after `0x31`.
    case pinTapSurface = 0x51
    /// Full-width 576 px plain text (type 15). Single taps stay firmware-local.
    case fullWidth = 0x71

    /// Default glance/card surface. Avoids Even AI chrome and the `0x3x` listening flash.
    static let glanceDefault: G1TextScreenStatus = .fullWidth
}

/// Startup action triggered by firmware head-up gesture (`0x08` `BLE_CMD_HEAD_UP_ACTION_SET`, `ble_proto.c:360-389`).
enum G1HeadUpMode: UInt8, Sendable, Equatable, CaseIterable, Identifiable {
    /// Opens stock firmware dashboard on head-up.
    case dashboard = 0x00
    /// Opens stock quick-note pane on head-up.
    case quickNote = 0x01
    /// Suppresses stock head-up popup while `imu_fusion.c:393` still emits `F5 02`/`03`.
    case none = 0x02

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .dashboard: "Dashboard (0x00)"
        case .quickNote: "QuickNote (0x01)"
        case .none: "Suppressed (0x02)"
        }
    }
}

/// BLE transmission ordering for dual-arm `0x15` → `0x20` → `0x16` BMP uploads.
enum G1StereoUploadStrategy: String, Sendable, Equatable, CaseIterable, Identifiable {
    case parallel = "Parallel (L ‖ R)"
    case serialLeftThenRight = "Serial (L → R)"
    case serialRightThenLeft = "Serial (R → L)"
    case rawLeftOnly = "Raw Left TX Only"
    case rawRightOnly = "Raw Right TX Only"

    var id: String { rawValue }

    /// Target arms in send order.
    var arms: [G1Arm] {
        switch self {
        case .parallel, .serialLeftThenRight: [.left, .right]
        case .serialRightThenLeft: [.right, .left]
        case .rawLeftOnly: [.left]
        case .rawRightOnly: [.right]
        }
    }
}

/// Timing for one `0x15` → `0x20` → `0x16` upload attempt.
struct G1BMPPace: Sendable, Equatable {
    /// Time between consecutive `0x15` chunks on one arm.
    let chunkIntervalMs: UInt64
    /// Wait after the last chunk arrives so `0x20` finds the storage thread idle. If `0x20` lands
    /// during a sector write, its leftover wake-up is taken for a settings change and arms the 5 s
    /// debounce. `0x16` can still answer `C9` then, but the image never appears.
    var drainMs: UInt64 = 0
    /// Wait between the `0x20` ACK and `0x16` while the last sector is written and the CRC finalized.
    let settleMs: UInt64
}

/// Paces to try in order until both arms accept the image.
struct G1BMPTransferPolicy: Sendable, Equatable {
    let paces: [G1BMPPace]

    init(_ first: G1BMPPace, retries: [G1BMPPace] = []) {
        paces = [first] + retries
    }

    /// A sector write usually finishes within 100 ms of the last chunk, but not always: a 100 ms
    /// drain needed a retry in 1 of 60 back-to-back uploads on G1 #57.
    static let standard = G1BMPTransferPolicy(
        G1BMPPace(chunkIntervalMs: 14, drainMs: 200, settleMs: 50),
        retries: [G1BMPPace(chunkIntervalMs: 24, drainMs: 400, settleMs: 300)]
    )

    /// Starts at a hand-picked pace and keeps the standard retries.
    static func starting(at pace: G1BMPPace) -> G1BMPTransferPolicy {
        G1BMPTransferPolicy(pace, retries: Array(standard.paces.dropFirst()))
    }

    var label: String { "\(paces[0].chunkIntervalMs)/\(paces[0].drainMs)/\(paces[0].settleMs)ms" }

    /// Extra settle when the hidden rows are sent too: their sector is only written after `0x20`.
    static let hiddenRowsSettleMs: UInt64 = 200
    /// Time the storage thread needs to act on `0x16` before the next chunk may arrive.
    static let resetSettleMs = 200
    static let recoveryPace = G1BMPPace(chunkIntervalMs: 14, drainMs: 200, settleMs: 200)
    /// `storage_commit_thread` stores no chunks until 5 s pass without a wake-up after a settings
    /// write (`file_storage.c:262-266`). Every chunk sent in that window restarts it.
    static let settingsDebounce = Duration.milliseconds(5_200)
}

/// Optical eye isolation mode (keeps dual-arm ESB barrier satisfied by sending a blank BMP to the muted eye).
enum G1StereoEyeMask: String, Sendable, Equatable, CaseIterable, Identifiable {
    case both = "Both Eyes"
    case leftBlankRight = "Left (Blank R)"
    case rightBlankLeft = "Right (Blank L)"

    var id: String { rawValue }
}

/// Physical BMP raster size sent over `0x15` → `0x20` → `0x16`.
/// Per `src/gui/gui.h:16-19`, `src/gui/gui.c:1307-1327`, and `src/notify/demo_image.c:18, 83`,
/// the firmware framebuffer is `640×200` and stock UI places the `576×136` window at `(32, 32)`.
enum G1BMPFrameMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case fullPanel640x200 = "640×200 Panel (31,56)"
    case legacyWindow576x136 = "576×136 Raw (0,0)"

    var id: String { rawValue }
}

/// Per-arm result & phase timing snapshot for a mono or stereoscopic BMP upload.
struct G1StereoUploadReport: Sendable, Equatable {
    let strategy: G1StereoUploadStrategy
    let durationMs: Int
    let encodeMs: Int
    let streamMs: Int
    let finishAckMs: Int
    let showAckMs: Int
    let leftSucceeded: Bool?
    let rightSucceeded: Bool?
    let leftCRC32: UInt32
    let rightCRC32: UInt32
    let leftChunks: Int
    let rightChunks: Int
    let bytesTransferred: Int
    let pacingMs: Int
    let attempts: Int

    var succeeded: Bool {
        (leftSucceeded ?? true) && (rightSucceeded ?? true)
    }

    var throughputKBps: Double {
        let bleMs = max(1, streamMs + finishAckMs + showAckMs)
        return (Double(bytesTransferred) / 1024.0) / (Double(bleMs) / 1000.0)
    }

    var summary: String {
        let lText = leftSucceeded.map { $0 ? String(format: "OK(%08X)", leftCRC32) : "ERR" } ?? "SKIP"
        let rText = rightSucceeded.map { $0 ? String(format: "OK(%08X)", rightCRC32) : "ERR" } ?? "SKIP"
        let retryText = attempts > 1 ? " · try \(attempts)" : ""
        return String(
            format: "%dms (enc:%d tx:%d 20:%d 16:%d · %.1f KB/s) · L:%@ · R:%@%@",
            durationMs, encodeMs, streamMs, finishAckMs, showAckMs, throughputKBps, lText, rText, retryText
        )
    }
}

/// Structured performance measurement recorded for every Lab display or protocol probe.
struct G1BenchmarkSample: Identifiable, Sendable, Equatable {
    let id = UUID()
    let timestamp: Date
    let operation: String
    let strategy: String
    let totalMs: Int
    let encodeMs: Int?
    let streamMs: Int?
    let finishAckMs: Int?
    let showAckMs: Int?
    let bytesTransferred: Int?
    let succeeded: Bool
    let detail: String

    var throughputKBps: Double? {
        guard let bytes = bytesTransferred, bytes > 0 else { return nil }
        let transferMs = max(1, (streamMs ?? totalMs) + (finishAckMs ?? 0) + (showAckMs ?? 0))
        return (Double(bytes) / 1024.0) / (Double(transferMs) / 1000.0)
    }
}

/// Explicit CoreBluetooth, timeout, or firmware error captured separately from raw hex logs.
struct G1DiagnosticError: Identifiable, Sendable, Equatable {
    enum Category: String, Sendable {
        case ble = "BLE"
        case timeout = "TIMEOUT"
        case firmware = "FW_ERR"
        case backpressure = "BACKPRESSURE"
        case render = "RENDER"
    }

    let id = UUID()
    let timestamp: Date
    let category: Category
    let arm: G1Arm?
    let message: String
}

/// Decoded structured readbacks from v1.66 GET / echo packets.
enum G1ResponsePayload: Sendable, Equatable {
    case deviceInfo(masterFW: String, slaveFW: String, leftBattery: Int, rightBattery: Int)
    case brightness(level: Int, auto: Bool)
    case silentMode(enabled: Bool, wearByte: UInt8)
    case headUpMode(G1HeadUpMode)
    case headUpAngle(degrees: Int, wearFlag: UInt8)
    case runningApp(screenID: UInt8)
    case rasterConfig(heightGear: Int, distanceGear: Int)
    case headUpMicDisabled(Bool)

    var summary: String {
        switch self {
        case .deviceInfo(let mFW, let sFW, let lBat, let rBat):
            "M:\(mFW) S:\(sFW) Bat:\(lBat)%/\(rBat)%"
        case .brightness(let level, let auto):
            "level=\(level)/42 auto=\(auto ? "ON" : "OFF")"
        case .silentMode(let enabled, let wear):
            "silent=\(enabled ? "ON(0x0C)" : "OFF(0x0A)") wear=0x\(String(format: "%02X", wear))"
        case .headUpMode(let mode):
            "headUp=\(mode.label)"
        case .headUpAngle(let deg, _):
            "angle=\(deg)°"
        case .runningApp(let id):
            "screen=\(id) (0x\(String(format: "%02X", id)))"
        case .rasterConfig(let h, let d):
            "heightGear=\(h) distanceGear=\(d)"
        case .headUpMicDisabled(let disabled):
            "headUpMic=\(disabled ? "OFF" : "ON")"
        }
    }
}

/// Live snapshot of one-shot diagnostic readbacks and gesture counters for the Protocol Lab.
struct G1ProtocolReadbacks: Sendable, Equatable {
    var masterFirmware: String?
    var slaveFirmware: String?
    var headUpMode: G1HeadUpMode?
    var silentModeEnabled: Bool?
    var rasterHeightGear: Int?
    var canvasDistanceGear: Int?
    var runningAppID: UInt8?
    var reportedHeadUpAngle: Int?
    var reportedBrightness: Int?
    var reportedAutoBrightness: Bool?
    var headUpMicDisabled: Bool?
    var headUpEventCount: Int = 0
    var headDownEventCount: Int = 0
}
