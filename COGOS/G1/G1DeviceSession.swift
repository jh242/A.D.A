import Foundation
import CoreBluetooth
import Observation
import SwiftUI
import UIKit

/// Battery snapshot updated solely from passive `0xF5` telemetry pushes.
struct G1BatteryState: Equatable, Sendable {
    var leftPercent: Int?
    var rightPercent: Int?
    var casePercent: Int?
    var leftCharging = false
    var rightCharging = false
    var caseCharging = false
}

enum G1WearState: String, Equatable, Sendable {
    case unknown = "Unknown"
    case worn = "Worn"
    case notWorn = "Not Worn"
    case inCaseLidOpen = "In Case (Open)"
    case inCaseLidClosed = "In Case (Closed)"

    /// Maps the wear byte from `0x2B` (`2B 69 <mode> <06/07/08/0B>`) and the
    /// matching `0xF5` wear events. Firmware infers wear from inter-arm RSSI
    /// and does not re-push it after a reconnect (`threads.c:507-514`).
    init?(firmwareWearByte byte: UInt8) {
        switch byte {
        case 0x06: self = .worn
        case 0x07: self = .notWorn
        case 0x08: self = .inCaseLidOpen
        case 0x0B: self = .inCaseLidClosed
        default: return nil
        }
    }
}

/// High-level, zero-polling G1 device session.
///
/// Verified invariants against v1.66 `1.66_exact`:
/// - Handshake sends `[0x2C, 0x02]` so `ble_proto.c:3242` sets `phone_is_ios = 1`,
///   disabling the 30 s idle disconnect in `threads.c:2992`.
/// - No `0x22` / `0x25` keepalive timer, no periodic `0x06 0x01` push, no battery poll.
/// - Packet logs live in a separate `@Observable` `G1PacketLogStore` so log bursts
///   never invalidate `ConnectView` or `DisplayHarnessView`.
@MainActor
@Observable
final class G1DeviceSession {
    let transport: G1Transport
    let commandQueue: G1CommandQueue
    let logStore: G1PacketLogStore

    private(set) var bluetoothState: CBManagerState = .unknown
    private(set) var connectionState: G1ConnectionState = .disconnected
    private(set) var leftReady = false
    private(set) var rightReady = false
    private(set) var leftMaxWriteLength: Int?
    private(set) var rightMaxWriteLength: Int?
    private(set) var iosModeConfirmed = false
    private(set) var discoveredPairs: [G1DiscoveredPair] = []
    private(set) var battery = G1BatteryState()
    @ObservationIgnored var onWearLost: (() -> Void)?
    private(set) var wearState: G1WearState = .unknown {
        didSet {
            if oldValue == .worn && wearState != .worn { onWearLost?() }
        }
    }
    private(set) var brightnessLevel: Int = 0
    private(set) var autoBrightness: Bool = true
    private(set) var headUpAngle: Int = 25
    private(set) var wearDetectionEnabled: Bool = true
    private(set) var firmwareDebugLogsEnabled: Bool = false
    private(set) var readbacks = G1ProtocolReadbacks()
    private(set) var lastEvent: G1Event?
    private(set) var isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState

    @ObservationIgnored private var eventContinuations: [UUID: AsyncStream<G1Event>.Continuation] = [:]
    @ObservationIgnored private var seqCounter: UInt8 = 0
    @ObservationIgnored private var didSendConnectHandshake = false
    @ObservationIgnored private var systemObservers: [NSObjectProtocol] = []

    init(logStore: G1PacketLogStore? = nil) {
        let transport = G1Transport()
        self.transport = transport
        self.commandQueue = G1CommandQueue(transport: transport)
        self.logStore = logStore ?? G1PacketLogStore()

        wireCallbacks()
        observeSystemPowerAndThermal()
    }

    deinit {
        let center = NotificationCenter.default
        for token in systemObservers {
            center.removeObserver(token)
        }
    }

    /// Creates a bounded multi-subscriber stream of parsed `0xF5` events.
    func eventStream() -> AsyncStream<G1Event> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(32)) { [weak self] continuation in
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.eventContinuations.removeValue(forKey: id)
                }
            }
            self?.eventContinuations[id] = continuation
        }
    }

    func start() {
        transport.reconnectLastDevice()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .background && connectionState == .scanning {
            // iOS ignores `withServices: nil` scans in background anyway.
            stopScan()
        }
    }

    func startScan() {
        transport.startScan()
    }

    func stopScan() {
        transport.stopScan()
    }

    func connect(pair: G1DiscoveredPair) {
        transport.connect(channelNumber: pair.channelNumber)
    }

    func disconnect() {
        didSendConnectHandshake = false
        iosModeConfirmed = false
        wearState = .unknown
        transport.disconnect()
        Task { await commandQueue.cancelAllWaiters() }
    }

    func nextSeq() -> UInt8 {
        seqCounter &+= 1
        return seqCounter
    }

    // MARK: - One-Shot Device Controls

    func pushBrightness(level: Int, auto: Bool) async {
        autoBrightness = auto
        brightnessLevel = auto ? 0 : min(max(level, 0), 42)
        let pkt = G1PacketCodec.setBrightness(level: brightnessLevel, auto: auto)
        _ = await commandQueue.send(pkt, to: .both, waitForAck: false)
    }

    func pushHeadUpAngle(_ degrees: Int) async {
        headUpAngle = min(max(degrees, 0), 60)
        _ = await commandQueue.send(G1PacketCodec.setHeadUpAngle(headUpAngle), to: .both, waitForAck: false)
    }

    func pushWearDetection(_ enabled: Bool) async {
        wearDetectionEnabled = enabled
        _ = await commandQueue.send(G1PacketCodec.setWearDetection(enabled), to: .both, waitForAck: false)
    }

    func syncClockOnce() async {
        let pkt = G1PacketCodec.dashboardTimeAndWeather(date: Date(), seq: nextSeq())
        _ = await commandQueue.send(pkt, to: .both, waitForAck: false)
    }

    func queryStatusOnce() async {
        _ = await commandQueue.send(G1PacketCodec.queryStatus(seq: nextSeq()), to: .right, waitForAck: false)
    }

    func pushHeadUpMode(_ mode: G1HeadUpMode) async {
        let pkt = G1PacketCodec.setHeadUpMode(mode, seq: nextSeq())
        _ = await commandQueue.send(pkt, to: .both, waitForAck: true)
    }

    func queryHeadUpModeOnce() async {
        let pkt = G1PacketCodec.getHeadUpMode(seq: nextSeq())
        _ = await commandQueue.send(pkt, to: .right, waitForAck: true)
    }

    func pushSilentMode(_ enabled: Bool, suppressPopup: Bool = true) async {
        let pkt = G1PacketCodec.setSilentMode(enabled, suppressPopup: suppressPopup)
        _ = await commandQueue.send(pkt, to: .both, waitForAck: true)
        await querySilentModeOnce()
    }

    func querySilentModeOnce() async {
        _ = await commandQueue.send(G1PacketCodec.getSilentMode(), to: .right, waitForAck: true)
    }

    func queryRasterConfigOnce() async {
        _ = await commandQueue.send(G1PacketCodec.getRasterConfig(), to: .right, waitForAck: true)
    }

    func pushRasterHeightAndDepth(previewOpen: Bool, heightGear: Int, distanceGear: Int) async {
        let pkt = G1PacketCodec.setRasterHeightAndDepth(
            previewOpen: previewOpen,
            heightGear: heightGear,
            distanceGear: distanceGear,
            seq: nextSeq()
        )
        _ = await commandQueue.send(pkt, to: .both, waitForAck: true)
        await queryRasterConfigOnce()
    }

    func queryRunningAppOnce() async {
        let pkt = G1PacketCodec.getRunningApp(seq: nextSeq())
        _ = await commandQueue.send(pkt, to: .right, waitForAck: true)
    }

    func setFirmwareDebugLogs(_ enabled: Bool) async {
        firmwareDebugLogsEnabled = enabled
        let pkt = G1PacketCodec.setFirmwareDebugLogs(enabled)
        _ = await commandQueue.send(pkt, to: .both, waitForAck: false)
    }

    func queryAllReadbacksOnce() async {
        let start = Date()
        let ok1 = await commandQueue.send(G1PacketCodec.getDeviceInfo(platform: .ios), to: .right, waitForAck: true)
        let ok2 = await commandQueue.send(G1PacketCodec.getBrightness(), to: .right, waitForAck: true)
        let ok3 = await commandQueue.send(G1PacketCodec.getSilentMode(), to: .right, waitForAck: true)
        let ok4 = await commandQueue.send(G1PacketCodec.getHeadUpMode(seq: nextSeq()), to: .right, waitForAck: true)
        let ok5 = await commandQueue.send(G1PacketCodec.getHeadUpAngle(), to: .right, waitForAck: true)
        let ok6 = await commandQueue.send(G1PacketCodec.getRasterConfig(), to: .right, waitForAck: true)
        let ok7 = await commandQueue.send(G1PacketCodec.getRunningApp(seq: nextSeq()), to: .right, waitForAck: true)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        let passed = [ok1, ok2, ok3, ok4, ok5, ok6, ok7].filter { $0 }.count
        logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "Probe: All 7 Readbacks",
                strategy: "Serial GET (R)",
                totalMs: elapsed,
                encodeMs: nil,
                streamMs: nil,
                finishAckMs: nil,
                showAckMs: nil,
                bytesTransferred: nil,
                succeeded: passed == 7,
                detail: "\(passed)/7 ACKed"
            )
        )
    }

    func resetHeadTiltCounters() {
        readbacks.headUpEventCount = 0
        readbacks.headDownEventCount = 0
    }

    func exitDisplay() async {
        _ = await commandQueue.send(G1PacketCodec.exitDisplay(), to: .both, waitForAck: false)
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        transport.onBluetoothState = { [weak self] state in
            guard let self, self.bluetoothState != state else { return }
            self.bluetoothState = state
        }

        transport.onDiscoveredPairs = { [weak self] pairs in
            guard let self, self.discoveredPairs != pairs else { return }
            self.discoveredPairs = pairs
        }

        transport.onArmReadyChange = { [weak self] arm, ready in
            guard let self else { return }
            if arm == .left {
                if self.leftReady != ready { self.leftReady = ready }
            } else {
                if self.rightReady != ready { self.rightReady = ready }
            }
        }

        transport.onArmDisconnected = { [weak self] arm in
            guard let self else { return }
            Task { await self.commandQueue.cancelAllWaiters(for: arm) }
        }

        transport.onMaxWriteLengthChange = { [weak self] arm, value in
            guard let self else { return }
            if arm == .left {
                if self.leftMaxWriteLength != value { self.leftMaxWriteLength = value }
            } else {
                if self.rightMaxWriteLength != value { self.rightMaxWriteLength = value }
            }
        }

        transport.onConnectionState = { [weak self] state in
            guard let self else { return }
            if self.connectionState != state {
                self.connectionState = state
            }
            if state.isConnected {
                if !self.didSendConnectHandshake {
                    self.didSendConnectHandshake = true
                    Task { await self.performOneShotHandshake() }
                }
            } else {
                self.didSendConnectHandshake = false
                if self.iosModeConfirmed { self.iosModeConfirmed = false }
                self.readbacks.headUpMode = nil
                self.readbacks.headUpMicDisabled = nil
                self.readbacks.silentModeEnabled = nil
                if self.wearState != .unknown { self.wearState = .unknown }
            }
        }

        transport.onPacketLogged = { [weak self] entry in
            self?.logStore.append(entry)
        }

        transport.onDiagnosticError = { [weak self] error in
            self?.logStore.recordError(error)
        }

        transport.onPacketReceived = { [weak self] arm, data in
            guard let self else { return }
            if let event = G1Event.parse(arm: arm, data: data) {
                self.handleEvent(event)
            } else {
                if let payload = G1PacketCodec.decodeResponse(from: data) {
                    self.applyResponsePayload(payload)
                }
                Task { await self.commandQueue.deliver(arm: arm, data: data) }
            }
        }
    }

    private func observeSystemPowerAndThermal() {
        let center = NotificationCenter.default
        let powerToken = center.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            Task { @MainActor [weak self] in
                guard let self, self.isLowPowerMode != lowPower else { return }
                self.isLowPowerMode = lowPower
            }
        }
        let thermalToken = center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let state = ProcessInfo.processInfo.thermalState
            Task { @MainActor [weak self] in
                guard let self, self.thermalState != state else { return }
                self.thermalState = state
            }
        }
        systemObservers = [powerToken, thermalToken]
    }

    /// Runs once per dual-arm connect inside a background task guard — zero repeating timers.
    private func performOneShotHandshake() async {
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "G1ConnectHandshake") {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        // Let GATT notification & SMP encryption settle on the Left (ANCS) arm before first write.
        try? await Task.sleep(for: .milliseconds(150))

        // Critical: declare iOS platform (`0x2C 0x02`) so `threads.c:2992` disables
        // the 30 s idle disconnect. Retry briefly while SMP encryption settles.
        var confirmed = false
        for attempt in 0..<3 {
            let ok = await commandQueue.send(
                G1PacketCodec.getDeviceInfo(platform: .ios),
                to: .both,
                waitForAck: true,
                timeout: .milliseconds(900)
            )
            if ok {
                confirmed = true
                break
            }
            if attempt < 2 {
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        if iosModeConfirmed != confirmed {
            iosModeConfirmed = confirmed
        }

        _ = await commandQueue.send(G1PacketCodec.mtuHandshake(), to: .both, waitForAck: true)

        // Stock dashboard auto-starts the right-arm mic on head-up unless
        // `head_up_mic_disabled` is set (`dashboard.c:322`, `message_task.c:367-373`).
        // The flag is RAM-only and defaults to enabled, so send `26 06 00 <seq> 08 01`
        // to the master on every connect, then confirm with `3F 08`.
        await disableHeadUpMicOnce()

        // Read-only state queries on connect: avoid unconditional `0x27` / `0x01` / `0x06 0x01`
        // writes here so `storage_commit_thread` (`file_storage.c:262-271`) does NOT arm its
        // 5-second flash debounce loop and starve immediate BMP uploads.
        // Wear is not re-pushed after reconnect (`threads.c:507-514`); `0x2B` recovers it.
        await queryWearStateOnce()
        _ = await commandQueue.send(G1PacketCodec.getBrightness(), to: .right, waitForAck: true)
        await queryHeadUpModeOnce()
        await queryRasterConfigOnce()
        if readbacks.reportedAutoBrightness == false {
            await pushBrightness(level: 0, auto: true)
        }
    }

    /// Sends `26 06 00 <seq> 08 01` to the right arm and confirms with `3F 08`.
    private func disableHeadUpMicOnce() async {
        let pkt = G1PacketCodec.setHeadUpMicDisabled(true, seq: nextSeq())
        _ = await commandQueue.send(pkt, to: .right, waitForAck: true)
        _ = await commandQueue.send(G1PacketCodec.getHeadUpMicDisabled(), to: .right, waitForAck: true)
    }

    /// Reads silent-mode + last wear from both arms (`0x2B` → `2B 69 <mode> <wear>`).
    private func queryWearStateOnce() async {
        _ = await commandQueue.send(G1PacketCodec.getSilentMode(), to: .both, waitForAck: true)
    }

    private func applyResponsePayload(_ payload: G1ResponsePayload) {
        var next = readbacks
        switch payload {
        case .deviceInfo(let masterFW, let slaveFW, _, _):
            next.masterFirmware = masterFW
            next.slaveFirmware = slaveFW
        case .brightness(let level, let auto):
            next.reportedBrightness = level
            next.reportedAutoBrightness = auto
        case .silentMode(let enabled, let wearByte):
            next.silentModeEnabled = enabled
            if let wear = G1WearState(firmwareWearByte: wearByte), wearState != wear {
                wearState = wear
            }
        case .headUpMode(let mode):
            next.headUpMode = mode
        case .headUpAngle(let degrees, _):
            next.reportedHeadUpAngle = degrees
            headUpAngle = degrees
        case .runningApp(let screenID):
            next.runningAppID = screenID
        case .rasterConfig(let h, let d):
            next.rasterHeightGear = h
            next.canvasDistanceGear = d
        case .headUpMicDisabled(let disabled):
            next.headUpMicDisabled = disabled
        }
        if next != readbacks {
            readbacks = next
        }
    }

    private func handleEvent(_ event: G1Event) {
        if lastEvent != event {
            lastEvent = event
        }

        var updatedBattery = battery
        switch event {
        case .glassesBattery(let arm, let pct):
            if arm == .left { updatedBattery.leftPercent = pct }
            else { updatedBattery.rightPercent = pct }
        case .glassesCharging(let arm, let charging):
            if arm == .left { updatedBattery.leftCharging = charging }
            else { updatedBattery.rightCharging = charging }
        case .caseBattery(let pct):
            updatedBattery.casePercent = pct
        case .caseCharging(let charging):
            updatedBattery.caseCharging = charging
        case .worn:
            if wearState != .worn { wearState = .worn }
        case .notWorn:
            if wearState != .notWorn { wearState = .notWorn }
        case .inCaseLidOpen:
            if wearState != .inCaseLidOpen { wearState = .inCaseLidOpen }
        case .inCaseLidClosed:
            if wearState != .inCaseLidClosed { wearState = .inCaseLidClosed }
        case .silentModeEnabledOrThermalAlert:
            // Ambiguous event: suppress unsolicited content until a readback
            // or explicit silent-off event confirms normal operation.
            readbacks.silentModeEnabled = nil
        case .silentModeDisabled:
            readbacks.silentModeEnabled = false
        case .brightnessEcho(_, let level):
            if brightnessLevel != level { brightnessLevel = level }
        case .headUp:
            readbacks.headUpEventCount += 1
        case .headDown:
            readbacks.headDownEventCount += 1
        default:
            break
        }

        if updatedBattery != battery {
            battery = updatedBattery
        }

        for continuation in eventContinuations.values {
            continuation.yield(event)
        }
    }
}
