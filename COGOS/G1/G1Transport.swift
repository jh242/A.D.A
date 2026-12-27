import Foundation
import CoreBluetooth

struct G1DiscoveredPair: Identifiable, Hashable, Sendable {
    var id: String { channelNumber }
    let channelNumber: String
    let leftName: String
    let rightName: String
}

struct G1PacketLogEntry: Identifiable, Sendable {
    enum Direction: String, Sendable {
        case tx = "TX"
        case rx = "RX"
    }

    let id = UUID()
    let timestamp: Date
    let direction: Direction
    let arm: G1Arm
    let data: Data
    let summary: String
}

enum G1ConnectionState: Equatable, Sendable {
    case disconnected
    case scanning
    case connecting
    case connected(name: String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .disconnected: "Disconnected"
        case .scanning: "Scanning"
        case .connecting: "Connecting"
        case .connected(let name): "Connected (\(name))"
        }
    }
}

struct G1StoredPair: Equatable, Sendable {
    let pairKey: String
    let leftID: UUID
    let rightID: UUID
}

struct G1ParsedArmName: Equatable, Sendable {
    let channelNumber: String
    let arm: G1Arm
    var pairKey: String { "Pair_\(channelNumber)" }
}

enum G1PairStore {
    static let deviceNameKey = "g1.lastDeviceName"
    static let leftUUIDKey = "g1.lastLeftUUID"
    static let rightUUIDKey = "g1.lastRightUUID"

    // Legacy keys written by A.D.A <= 2.0.0 (`BluetoothManager.swift`).
    static let legacyDeviceNameKey = "lastDeviceName"
    static let legacyLeftUUIDKey = "lastLeftUUID"
    static let legacyRightUUIDKey = "lastRightUUID"

    static func normalizePairKey(_ rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("Pair_") {
            return trimmed
        }
        if let parsed = G1Transport.parseArmIdentity(from: trimmed) {
            return parsed.pairKey
        }
        let stripped = trimmed.replacingOccurrences(of: "G1 #", with: "")
        return "Pair_\(stripped)"
    }

    static func load(from defaults: UserDefaults = .standard) -> G1StoredPair? {
        let rawName = defaults.string(forKey: deviceNameKey)
            ?? defaults.string(forKey: legacyDeviceNameKey)
        let leftStr = defaults.string(forKey: leftUUIDKey)
            ?? defaults.string(forKey: legacyLeftUUIDKey)
        let rightStr = defaults.string(forKey: rightUUIDKey)
            ?? defaults.string(forKey: legacyRightUUIDKey)
        guard let rawName, !rawName.isEmpty,
              let leftStr, let leftID = UUID(uuidString: leftStr),
              let rightStr, let rightID = UUID(uuidString: rightStr) else {
            return nil
        }
        return G1StoredPair(
            pairKey: normalizePairKey(rawName),
            leftID: leftID,
            rightID: rightID
        )
    }

    static func savedArm(for identifier: UUID, defaults: UserDefaults = .standard) -> G1Arm? {
        let idString = identifier.uuidString
        if let left = defaults.string(forKey: leftUUIDKey) ?? defaults.string(forKey: legacyLeftUUIDKey),
           left.caseInsensitiveCompare(idString) == .orderedSame {
            return .left
        }
        if let right = defaults.string(forKey: rightUUIDKey) ?? defaults.string(forKey: legacyRightUUIDKey),
           right.caseInsensitiveCompare(idString) == .orderedSame {
            return .right
        }
        return nil
    }

    static func save(
        pairKey: String,
        leftID: UUID,
        rightID: UUID,
        to defaults: UserDefaults = .standard
    ) {
        let normalized = normalizePairKey(pairKey)
        defaults.set(normalized, forKey: deviceNameKey)
        defaults.set(leftID.uuidString, forKey: leftUUIDKey)
        defaults.set(rightID.uuidString, forKey: rightUUIDKey)
    }
}

/// Dual-arm CoreBluetooth transport running on a dedicated serial queue with
/// proper state restoration, ANCS on the left arm, `didUpdateNotificationStateFor`
/// readiness gating, dynamic ATT MTU reporting, and `canSendWriteWithoutResponse`
/// backpressure.
///
/// Threading invariant: all mutable CoreBluetooth and flow-control state is
/// accessed exclusively on `bleQueue`. Callbacks to observers dispatch to main.
final class G1Transport: NSObject, @unchecked Sendable {
    private struct ReadyWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let bleQueue = DispatchQueue(label: "com.jackhu.cogos.g1.ble", qos: .userInitiated)
    private let uartService = CBUUID(string: G1Identifiers.uartServiceUUIDString)
    private let uartTX = CBUUID(string: G1Identifiers.uartTXCharacteristicUUIDString)
    private let uartRX = CBUUID(string: G1Identifiers.uartRXCharacteristicUUIDString)

    // Strictly `bleQueue`-confined state.
    private var centralManager: CBCentralManager!
    private var discoveredPairs: [String: (left: CBPeripheral?, right: CBPeripheral?)] = [:]
    private var restoredPeripherals: [(arm: G1Arm?, peripheral: CBPeripheral)] = []
    private var currentDeviceName: String?
    private var shouldReconnect = false
    private var pendingReconnect = false
    private var autoAdoptPairKey: String?
    private var autoAdoptScanToken = UUID()

    private var leftPeripheral: CBPeripheral?
    private var rightPeripheral: CBPeripheral?
    private var leftTX: CBCharacteristic?
    private var rightTX: CBCharacteristic?
    private var leftRX: CBCharacteristic?
    private var rightRX: CBCharacteristic?
    private var leftReady = false
    private var rightReady = false
    private var leftMaxWriteLen: Int?
    private var rightMaxWriteLen: Int?
    private var writeReadyWaiters: [G1Arm: ReadyWaiter] = [:]

    // Observer callbacks (always invoked on main queue).
    var onConnectionState: ((G1ConnectionState) -> Void)?
    var onArmReadyChange: ((G1Arm, Bool) -> Void)?
    var onArmDisconnected: ((G1Arm) -> Void)?
    var onMaxWriteLengthChange: ((G1Arm, Int?) -> Void)?
    var onDiscoveredPairs: (([G1DiscoveredPair]) -> Void)?
    var onPacketReceived: ((G1Arm, Data) -> Void)?
    var onPacketLogged: ((G1PacketLogEntry) -> Void)?
    var onDiagnosticError: ((G1DiagnosticError) -> Void)?
    var onBluetoothState: ((CBManagerState) -> Void)?

    override init() {
        super.init()
        centralManager = CBCentralManager(
            delegate: self,
            queue: bleQueue,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: G1Identifiers.centralRestoreIdentifier,
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    /// Parses Even G1 BLE peripheral names (e.g. `"Even G1_74_L_571234"`, `"G1_74_R_575678"`).
    /// Rejects unrelated Nordic UART devices that lack a G1 prefix and `_L_`/`_R_` token.
    static func parseArmIdentity(from rawName: String?) -> G1ParsedArmName? {
        guard let rawName else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.contains("Even G1") || name.hasPrefix("G1_") || name.hasPrefix("Even_G1_") else {
            return nil
        }
        let parts = name.split(separator: "_").map(String.init)
        guard let armIdx = parts.firstIndex(where: { $0 == "L" || $0 == "R" }),
              armIdx >= 1 else {
            return nil
        }
        let channel = parts[armIdx - 1]
        guard !channel.isEmpty, channel != "G1", channel != "Even G1" else {
            return nil
        }
        let arm: G1Arm = parts[armIdx] == "L" ? .left : .right
        return G1ParsedArmName(channelNumber: channel, arm: arm)
    }

    // MARK: - Public API

    func startScan() {
        bleQueue.async { [weak self] in
            guard let self, self.centralManager.state == .poweredOn else { return }
            self.shouldReconnect = false
            self.autoAdoptPairKey = nil
            self.autoAdoptScanToken = UUID()
            self.discoveredPairs.removeAll()
            self.publishPairsOnQueue()
            // Immediately surface G1 arms already connected to iOS via ANCS (they don't advertise).
            _ = self.seedConnectedPeripheralsOnQueue()
            self.emitState(.scanning)
            self.centralManager.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
        }
    }

    func stopScan() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.autoAdoptPairKey = nil
            self.autoAdoptScanToken = UUID()
            guard self.centralManager.isScanning else { return }
            self.centralManager.stopScan()
            if !self.leftReady && !self.rightReady {
                self.emitState(.disconnected)
            }
        }
    }

    func connect(channelNumber: String) {
        bleQueue.async { [weak self] in
            guard let self else { return }
            let key = "Pair_\(channelNumber)"
            guard let pair = self.discoveredPairs[key],
                  let left = pair.left,
                  let right = pair.right else {
                return
            }
            self.connectPairOnQueue(key: key, left: left, right: right)
        }
    }

    func disconnect() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.shouldReconnect = false
            self.pendingReconnect = false
            self.autoAdoptPairKey = nil
            self.autoAdoptScanToken = UUID()
            if self.centralManager.isScanning {
                self.centralManager.stopScan()
            }
            if let left = self.leftPeripheral {
                self.centralManager.cancelPeripheralConnection(left)
            }
            if let right = self.rightPeripheral {
                self.centralManager.cancelPeripheralConnection(right)
            }
            self.resetPeripheralsOnQueue(failWaiters: true)
            self.emitArmReady(.left, false)
            self.emitArmReady(.right, false)
            self.emitMaxWriteLength(.left, nil)
            self.emitMaxWriteLength(.right, nil)
            self.emitArmDisconnected(.left)
            self.emitArmDisconnected(.right)
            self.emitState(.disconnected)
        }
    }

    func reconnectLastDevice() {
        bleQueue.async { [weak self] in
            self?.reconnectLastDeviceOnQueue()
        }
    }

    /// Returns the live minimum `maximumWriteValueLength(for: .withoutResponse)`
    /// across `target` arms. Defaults to `182` only when disconnected (for preview),
    /// and clamps to `>= 20` when connected so writes never exceed ATT MTU.
    func maxWriteLength(for target: G1Target) -> Int {
        bleQueue.sync {
            let values: [Int] = target.arms.compactMap { arm in
                let (p, cached) = arm == .left ? (leftPeripheral, leftMaxWriteLen) : (rightPeripheral, rightMaxWriteLen)
                if let p, p.state == .connected {
                    return max(20, p.maximumWriteValueLength(for: .withoutResponse))
                }
                return cached
            }
            guard let minVal = values.min() else {
                return G1PacketCodec.defaultIOSMaxWriteLength
            }
            return max(20, minVal)
        }
    }

    /// Writes `data` immediately if CoreBluetooth reports `canSendWriteWithoutResponse`.
    /// Otherwise suspends until `peripheralIsReady(toSendWriteWithoutResponse:)`,
    /// disconnect, or `timeout`.
    @discardableResult
    func writeWithBackpressure(
        _ data: Data,
        to arm: G1Arm,
        log: Bool = true,
        timeout: Duration = .seconds(2)
    ) async -> Bool {
        let ready = await waitUntilReadyToWrite(arm: arm, timeout: timeout)
        guard ready, !Task.isCancelled else { return false }
        return await withCheckedContinuation { cont in
            bleQueue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: false)
                    return
                }
                let ok = self.performWriteOnQueue(data, to: arm, log: log)
                cont.resume(returning: ok)
            }
        }
    }

    // MARK: - `bleQueue` Helpers

    private func waitUntilReadyToWrite(arm: G1Arm, timeout: Duration) async -> Bool {
        await withCheckedContinuation { cont in
            bleQueue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: false)
                    return
                }
                let peripheral = arm == .left ? self.leftPeripheral : self.rightPeripheral
                let tx = arm == .left ? self.leftTX : self.rightTX
                guard let peripheral, tx != nil, peripheral.state == .connected else {
                    cont.resume(returning: false)
                    return
                }
                if peripheral.canSendWriteWithoutResponse {
                    cont.resume(returning: true)
                    return
                }

                // Replace any stale waiter for this arm.
                if let prev = self.writeReadyWaiters.removeValue(forKey: arm) {
                    prev.continuation.resume(returning: false)
                }
                let waiterID = UUID()
                self.writeReadyWaiters[arm] = ReadyWaiter(id: waiterID, continuation: cont)

                Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    self?.expireWriteReadyWaiter(arm: arm, waiterID: waiterID)
                }
            }
        }
    }

    private func expireWriteReadyWaiter(arm: G1Arm, waiterID: UUID) {
        bleQueue.async { [weak self] in
            guard let self, let waiter = self.writeReadyWaiters[arm], waiter.id == waiterID else {
                return
            }
            self.writeReadyWaiters.removeValue(forKey: arm)
            self.reportError(
                category: .backpressure,
                arm: arm,
                message: "canSendWriteWithoutResponse timed out (BLE queue stalled)"
            )
            waiter.continuation.resume(returning: false)
        }
    }

    func reportError(category: G1DiagnosticError.Category, arm: G1Arm?, message: String) {
        let err = G1DiagnosticError(
            timestamp: Date(),
            category: category,
            arm: arm,
            message: message
        )
        DispatchQueue.main.async { [weak self] in
            self?.onDiagnosticError?(err)
        }
    }

    private func failAllWriteReadyWaiters(for arm: G1Arm? = nil) {
        if let arm {
            if let waiter = writeReadyWaiters.removeValue(forKey: arm) {
                waiter.continuation.resume(returning: false)
            }
            return
        }
        let waiters = writeReadyWaiters.values
        writeReadyWaiters.removeAll()
        for waiter in waiters {
            waiter.continuation.resume(returning: false)
        }
    }

    @discardableResult
    private func performWriteOnQueue(_ data: Data, to arm: G1Arm, log: Bool) -> Bool {
        let (peripheral, char) = arm == .left ? (leftPeripheral, leftTX) : (rightPeripheral, rightTX)
        guard let peripheral, let char, peripheral.state == .connected else { return false }
        peripheral.writeValue(data, for: char, type: .withoutResponse)
        if log {
            emitLog(direction: .tx, arm: arm, data: data, summary: G1PacketCodec.describe(data))
        }
        return true
    }

    @discardableResult
    private func ingestPeripheralOnQueue(
        _ peripheral: CBPeripheral,
        advertisedName: String? = nil
    ) -> String? {
        guard let parsed = Self.parseArmIdentity(from: advertisedName ?? peripheral.name) else {
            return nil
        }
        var entry = discoveredPairs[parsed.pairKey] ?? (nil, nil)
        if parsed.arm == .left {
            entry.left = peripheral
        } else {
            entry.right = peripheral
        }
        discoveredPairs[parsed.pairKey] = entry
        return (entry.left != nil && entry.right != nil) ? parsed.pairKey : nil
    }

    @discardableResult
    private func seedConnectedPeripheralsOnQueue() -> [String] {
        let connected = centralManager.retrieveConnectedPeripherals(withServices: [uartService])
        for peripheral in connected {
            _ = ingestPeripheralOnQueue(peripheral)
        }
        let completeKeys = discoveredPairs.compactMap { key, pair in
            (pair.left != nil && pair.right != nil) ? key : nil
        }.sorted()
        if !completeKeys.isEmpty {
            publishPairsOnQueue()
        }
        return completeKeys
    }

    private func connectPairOnQueue(key: String, left: CBPeripheral, right: CBPeripheral) {
        autoAdoptPairKey = nil
        autoAdoptScanToken = UUID()
        if centralManager.isScanning {
            centralManager.stopScan()
        }
        discoveredPairs[key] = (left, right)
        currentDeviceName = key
        shouldReconnect = true
        resetPeripheralsOnQueue(failWaiters: true)
        leftPeripheral = left
        rightPeripheral = right
        emitState(.connecting)

        for (side, peripheral) in [(G1Arm.left, left), (G1Arm.right, right)] {
            peripheral.delegate = self
            if peripheral.state == .connected {
                attachOrDiscover(peripheral, arm: side)
            } else {
                centralManager.connect(peripheral, options: connectOptions(for: side))
            }
        }
    }

    private func reconnectLastDeviceOnQueue() {
        guard centralManager.state == .poweredOn else {
            pendingReconnect = true
            return
        }

        // 1. Saved UUID reconnect (`g1.last*` with seamless fallback to v2.0.0 `last*`).
        if let saved = G1PairStore.load() {
            let connected = centralManager.retrieveConnectedPeripherals(withServices: [uartService])
            let retrieved = centralManager.retrievePeripherals(withIdentifiers: [saved.leftID, saved.rightID])
            let pool = connected + retrieved

            let left = pool.first { $0.identifier == saved.leftID }
            let right = pool.first { $0.identifier == saved.rightID }
            if let left, let right {
                connectPairOnQueue(key: saved.pairKey, left: left, right: right)
                return
            }
        }

        // 2. Zero-config OS-level BLE adoption: inspect G1 arms already connected to iOS
        // via ANCS/`bluetoothd` even if UserDefaults were cleared or absent.
        let completeKeys = seedConnectedPeripheralsOnQueue()
        if completeKeys.count == 1,
           let key = completeKeys.first,
           let pair = discoveredPairs[key],
           let left = pair.left,
           let right = pair.right {
            connectPairOnQueue(key: key, left: left, right: right)
            return
        }

        // 3. Half-connected ANCS adoption: if iOS holds one arm (typically Left via ANCS)
        // while its sibling dropped during an app update and is advertising, run a bounded
        // 8 s scan to catch and auto-connect the sibling arm.
        if completeKeys.isEmpty, discoveredPairs.count == 1, let halfKey = discoveredPairs.keys.first {
            let token = UUID()
            autoAdoptPairKey = halfKey
            autoAdoptScanToken = token
            emitState(.scanning)
            centralManager.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
            bleQueue.asyncAfter(deadline: .now() + .seconds(8)) { [weak self] in
                guard let self,
                      self.autoAdoptScanToken == token,
                      self.autoAdoptPairKey == halfKey else {
                    return
                }
                self.autoAdoptPairKey = nil
                if self.centralManager.isScanning {
                    self.centralManager.stopScan()
                }
                if !self.leftReady && !self.rightReady {
                    self.emitState(.disconnected)
                }
            }
        }
    }

    private func drainRestoredPeripheralsOnQueue() {
        guard !restoredPeripherals.isEmpty else { return }
        let items = restoredPeripherals
        restoredPeripherals.removeAll()

        let saved = G1PairStore.load()
        if let saved {
            currentDeviceName = saved.pairKey
            shouldReconnect = true
        }

        var sawAny = false
        for item in items {
            let p = item.peripheral
            let side = item.arm ?? resolveArmOnQueue(for: p)
            guard let side else { continue }
            sawAny = true
            p.delegate = self
            if side == .left { leftPeripheral = p } else { rightPeripheral = p }

            if p.state == .connected {
                attachOrDiscover(p, arm: side)
            } else if shouldReconnect {
                centralManager.connect(p, options: connectOptions(for: side))
            }
        }

        if shouldReconnect, let saved, (leftPeripheral == nil || rightPeripheral == nil) {
            let connected = centralManager.retrieveConnectedPeripherals(withServices: [uartService])
            let retrieved = centralManager.retrievePeripherals(withIdentifiers: [saved.leftID, saved.rightID])
            let pool = connected + retrieved
            if leftPeripheral == nil, let left = pool.first(where: { $0.identifier == saved.leftID }) {
                sawAny = true
                left.delegate = self
                leftPeripheral = left
                if left.state == .connected {
                    attachOrDiscover(left, arm: .left)
                } else {
                    centralManager.connect(left, options: connectOptions(for: .left))
                }
            }
            if rightPeripheral == nil, let right = pool.first(where: { $0.identifier == saved.rightID }) {
                sawAny = true
                right.delegate = self
                rightPeripheral = right
                if right.state == .connected {
                    attachOrDiscover(right, arm: .right)
                } else {
                    centralManager.connect(right, options: connectOptions(for: .right))
                }
            }
        }

        if sawAny && !(leftReady && rightReady) {
            emitState(.connecting)
        }
    }

    private func attachOrDiscover(_ peripheral: CBPeripheral, arm: G1Arm) {
        if let service = peripheral.services?.first(where: { $0.uuid == uartService }),
           let chars = service.characteristics {
            let tx = chars.first { $0.uuid == uartTX }
            let rx = chars.first { $0.uuid == uartRX }
            if let tx, let rx {
                if arm == .left { leftTX = tx; leftRX = rx }
                else { rightTX = tx; rightRX = rx }
                if rx.isNotifying {
                    markArmReadyOnQueue(arm, peripheral: peripheral)
                } else {
                    peripheral.setNotifyValue(true, for: rx)
                }
                return
            }
        }
        peripheral.discoverServices([uartService])
    }

    private func markArmReadyOnQueue(_ arm: G1Arm, peripheral: CBPeripheral) {
        let maxLen = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        if arm == .left {
            leftReady = true
            leftMaxWriteLen = maxLen
        } else {
            rightReady = true
            rightMaxWriteLen = maxLen
        }
        emitMaxWriteLength(arm, maxLen)
        emitArmReady(arm, true)
        checkDualReadyOnQueue()
    }

    private func connectOptions(for arm: G1Arm) -> [String: Any] {
        var options: [String: Any] = [
            CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
        ]
        if arm.requiresANCS {
            options[CBConnectPeripheralOptionRequiresANCS] = true
        }
        return options
    }

    private func resetPeripheralsOnQueue(failWaiters: Bool) {
        if failWaiters {
            failAllWriteReadyWaiters()
        }
        leftPeripheral = nil
        rightPeripheral = nil
        leftTX = nil
        rightTX = nil
        leftRX = nil
        rightRX = nil
        leftReady = false
        rightReady = false
        leftMaxWriteLen = nil
        rightMaxWriteLen = nil
    }

    /// Resolves arm identity using saved UUIDs first (restored peripherals may have `name == nil`).
    private func resolveArmOnQueue(for peripheral: CBPeripheral) -> G1Arm? {
        if peripheral.identifier == leftPeripheral?.identifier { return .left }
        if peripheral.identifier == rightPeripheral?.identifier { return .right }

        if let savedArm = G1PairStore.savedArm(for: peripheral.identifier) {
            return savedArm
        }

        if let parsed = Self.parseArmIdentity(from: peripheral.name) {
            return parsed.arm
        }
        return nil
    }

    private func checkDualReadyOnQueue() {
        guard leftReady && rightReady, let name = currentDeviceName else { return }
        if let lID = leftPeripheral?.identifier,
           let rID = rightPeripheral?.identifier {
            G1PairStore.save(pairKey: name, leftID: lID, rightID: rID)
        }
        emitState(.connected(name: name.replacingOccurrences(of: "Pair_", with: "G1 #")))
    }

    private func publishPairsOnQueue() {
        let pairs = discoveredPairs.compactMap { key, val -> G1DiscoveredPair? in
            guard let left = val.left, let right = val.right else { return nil }
            return G1DiscoveredPair(
                channelNumber: key.replacingOccurrences(of: "Pair_", with: ""),
                leftName: left.name ?? "Left",
                rightName: right.name ?? "Right"
            )
        }
        .sorted { $0.channelNumber < $1.channelNumber }
        DispatchQueue.main.async { [weak self] in
            self?.onDiscoveredPairs?(pairs)
        }
    }

    private func emitState(_ state: G1ConnectionState) {
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionState?(state)
        }
    }

    private func emitArmReady(_ arm: G1Arm, _ ready: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onArmReadyChange?(arm, ready)
        }
    }

    private func emitArmDisconnected(_ arm: G1Arm) {
        DispatchQueue.main.async { [weak self] in
            self?.onArmDisconnected?(arm)
        }
    }

    private func emitMaxWriteLength(_ arm: G1Arm, _ value: Int?) {
        DispatchQueue.main.async { [weak self] in
            self?.onMaxWriteLengthChange?(arm, value)
        }
    }

    private func emitLog(direction: G1PacketLogEntry.Direction, arm: G1Arm, data: Data, summary: String) {
        let entry = G1PacketLogEntry(
            timestamp: Date(),
            direction: direction,
            arm: arm,
            data: data,
            summary: summary
        )
        DispatchQueue.main.async { [weak self] in
            self?.onPacketLogged?(entry)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension G1Transport: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        DispatchQueue.main.async { [weak self] in
            self?.onBluetoothState?(state)
        }
        guard state == .poweredOn else { return }

        if !restoredPeripherals.isEmpty {
            pendingReconnect = false
            drainRestoredPeripheralsOnQueue()
        } else if pendingReconnect {
            pendingReconnect = false
            reconnectLastDeviceOnQueue()
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // Do NOT call discoverServices/connect here — BT may not be `.poweredOn` yet.
        guard let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }
        restoredPeripherals = peripherals.map { p in
            p.delegate = self
            return (arm: resolveArmOnQueue(for: p), peripheral: p)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let completedKey = ingestPeripheralOnQueue(peripheral, advertisedName: advertisedName) else {
            return
        }
        publishPairsOnQueue()

        if autoAdoptPairKey == completedKey,
           let pair = discoveredPairs[completedKey],
           let left = pair.left,
           let right = pair.right {
            connectPairOnQueue(key: completedKey, left: left, right: right)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        let side = resolveArmOnQueue(for: peripheral)
        if let side {
            if side == .left { leftPeripheral = peripheral }
            else { rightPeripheral = peripheral }
            attachOrDiscover(peripheral, arm: side)
        } else {
            peripheral.discoverServices([uartService])
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let side = resolveArmOnQueue(for: peripheral)
        reportError(
            category: .ble,
            arm: side,
            message: "didFailToConnect (\(peripheral.name ?? peripheral.identifier.uuidString)): \(error?.localizedDescription ?? "unknown")"
        )
        if let side {
            failAllWriteReadyWaiters(for: side)
            emitMaxWriteLength(side, nil)
            emitArmReady(side, false)
            emitArmDisconnected(side)
        }
        emitState(.disconnected)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let side = resolveArmOnQueue(for: peripheral)
        if let error {
            reportError(
                category: .ble,
                arm: side,
                message: "didDisconnectPeripheral (\(peripheral.name ?? peripheral.identifier.uuidString)): \(error.localizedDescription)"
            )
        }
        if let side {
            failAllWriteReadyWaiters(for: side)
            if side == .left {
                leftReady = false
                leftTX = nil
                leftRX = nil
                leftMaxWriteLen = nil
            } else {
                rightReady = false
                rightTX = nil
                rightRX = nil
                rightMaxWriteLen = nil
            }
            emitMaxWriteLength(side, nil)
            emitArmReady(side, false)
            emitArmDisconnected(side)
        }
        emitState(.disconnected)
        if shouldReconnect {
            central.connect(peripheral, options: connectOptions(for: side ?? .right))
        }
    }
}

// MARK: - CBPeripheralDelegate

extension G1Transport: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            reportError(
                category: .ble,
                arm: resolveArmOnQueue(for: peripheral),
                message: "didDiscoverServices failed: \(error.localizedDescription)"
            )
            return
        }
        guard let services = peripheral.services else { return }
        for service in services where service.uuid == uartService {
            peripheral.discoverCharacteristics([uartTX, uartRX], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            reportError(
                category: .ble,
                arm: resolveArmOnQueue(for: peripheral),
                message: "didDiscoverCharacteristics failed: \(error.localizedDescription)"
            )
            return
        }
        guard let chars = service.characteristics, let side = resolveArmOnQueue(for: peripheral) else {
            return
        }
        for char in chars {
            if char.uuid == uartTX {
                if side == .left { leftTX = char } else { rightTX = char }
            } else if char.uuid == uartRX {
                if side == .left { leftRX = char } else { rightRX = char }
                // Readiness is deferred until `didUpdateNotificationStateFor`.
                peripheral.setNotifyValue(true, for: char)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            reportError(
                category: .ble,
                arm: resolveArmOnQueue(for: peripheral),
                message: "didUpdateNotificationState failed: \(error.localizedDescription)"
            )
            return
        }
        guard characteristic.uuid == uartRX,
              characteristic.isNotifying,
              let side = resolveArmOnQueue(for: peripheral) else {
            return
        }
        let hasTX = (side == .left ? leftTX : rightTX) != nil
        if hasTX {
            markArmReadyOnQueue(side, peripheral: peripheral)
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard let side = resolveArmOnQueue(for: peripheral),
              let waiter = writeReadyWaiters.removeValue(forKey: side) else {
            return
        }
        waiter.continuation.resume(returning: true)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            reportError(
                category: .ble,
                arm: resolveArmOnQueue(for: peripheral),
                message: "didUpdateValue failed: \(error.localizedDescription)"
            )
            return
        }
        guard let data = characteristic.value, !data.isEmpty,
              let side = resolveArmOnQueue(for: peripheral) else {
            return
        }
        let summary: String
        if let event = G1Event.parse(arm: side, data: data) {
            summary = event.summary
        } else {
            summary = G1PacketCodec.describe(data)
        }
        emitLog(direction: .rx, arm: side, data: data, summary: summary)
        DispatchQueue.main.async { [weak self] in
            self?.onPacketReceived?(side, data)
        }
    }
}

// MARK: - Command Queue Actor

protocol G1CommandTransport: Sendable {
    func writeWithBackpressure(_ data: Data, to arm: G1Arm, log: Bool, timeout: Duration) async -> Bool
    func reportError(category: G1DiagnosticError.Category, arm: G1Arm?, message: String)
}
extension G1Transport: G1CommandTransport {}

/// Actor isolation alone doesn't serialize transactions across an await. Hold
/// one FIFO slot for the entire logical update; ACK delivery never takes a slot.
actor G1CommandQueue {
    private struct WaiterKey: Hashable {
        let arm: G1Arm
        let opcode: UInt8
    }

    private enum WaitOutcome {
        case ack(G1AckStatus)
        case timeout
        case writeFailed
        case cancelled
    }

    private struct Waiter {
        let id: UUID
        let request: Data
        let continuation: CheckedContinuation<WaitOutcome, Never>
        let writer: Task<Void, Never>
    }

    private let transport: any G1CommandTransport
    private var waiters: [WaiterKey: Waiter] = [:]
    private var queued: [CheckedContinuation<Void, Never>] = []
    private var connectionGeneration = 0
    private var transactionGeneration: Int?

    init(transport: any G1CommandTransport) {
        self.transport = transport
    }

    private func begin() async {
        let generation = connectionGeneration
        if transactionGeneration != nil {
            await withCheckedContinuation { queued.append($0) }
        }
        transactionGeneration = generation
    }

    private func end() {
        if queued.isEmpty { transactionGeneration = nil }
        else { queued.removeFirst().resume() }
    }

    private var valid: Bool {
        transactionGeneration == connectionGeneration && !Task.isCancelled
    }

    /// Feeds incoming non-event packets to resolve matching ACK waiters.
    func deliver(arm: G1Arm, data: Data) {
        guard let ack = G1PacketCodec.decodeAck(from: data) else { return }
        let key = WaiterKey(arm: arm, opcode: ack.opcode)
        guard let waiter = waiters[key] else { return }
        // Where the firmware echoes a correlation field, ignore late replies
        // for a previous transaction even if the opcode is identical.
        let request = waiter.request
        switch G1Opcode(rawValue: ack.opcode) {
        case .hardwareSet, .headUpActionSet, .navigationInfo, .runningAppGet:
            guard data.count >= 5, request.count >= 5,
                  data.dropFirst(3).prefix(2) == request.dropFirst(3).prefix(2) else { return }
        case .hardwareGet:
            guard data.count >= 2, request.count >= 2, data.prefix(2) == request.prefix(2) else { return }
        case .bitmapShow:
            guard data.prefix(5) == request.prefix(5) else { return }
        case .textSet:
            // Final master redraw ACK: [4E, status, seq, count, lastIndex].
            guard data.count >= 5, request.count >= 4,
                  data.dropFirst(2).prefix(3) == request.dropFirst().prefix(3) else { return }
        default: break
        }
        waiters.removeValue(forKey: key)
        waiter.writer.cancel()
        waiter.continuation.resume(returning: .ack(ack.status))
    }

    /// Immediately fails pending ACK waiters on disconnect so callers never hang.
    func cancelAllWaiters(for arm: G1Arm? = nil) {
        connectionGeneration &+= 1
        if let arm {
            let matchingKeys = waiters.keys.filter { $0.arm == arm }
            for key in matchingKeys {
                if let waiter = waiters.removeValue(forKey: key) {
                    waiter.writer.cancel()
                    waiter.continuation.resume(returning: .cancelled)
                }
            }
            return
        }
        let all = waiters.values
        waiters.removeAll()
        for waiter in all {
            waiter.writer.cancel()
            waiter.continuation.resume(returning: .cancelled)
        }
    }

    /// Sends a single packet to `.left`, `.right`, or `.both` (serial L→R).
    @discardableResult
    func send(
        _ data: Data,
        to target: G1Target = .both,
        waitForAck: Bool = true,
        timeout: Duration = .milliseconds(800)
    ) async -> Bool {
        await begin()
        defer { end() }
        return await sendPacket(data, to: target, waitForAck: waitForAck, timeout: timeout)
    }

    /// Keep the chunks of a native text update together on both arms.
    func sendDisplayPackets(_ packets: [Data], confirmTextRedraw: Bool = false) async -> Bool {
        await begin()
        defer { end() }
        for (index, packet) in packets.enumerated() {
            guard await sendPacket(packet, to: .left, waitForAck: false, timeout: .seconds(2)) else { return false }
            if confirmTextRedraw && index == packets.count - 1 {
                guard packet.first == G1Opcode.textSet.rawValue,
                      await sendAndAwaitAck(packet, arm: .right, opcode: G1Opcode.textSet.rawValue,
                                            timeout: .seconds(1)) == .done else { return false }
            } else {
                guard await sendPacket(packet, to: .right, waitForAck: false, timeout: .seconds(2)) else { return false }
            }
        }
        return !packets.isEmpty && valid
    }

    /// Cleanup is best-effort on each available arm. A failed stop must not
    /// suppress the subsequent exit, or prevent the other lens from clearing.
    func sendCleanup(_ packets: [Data], to target: G1Target) async {
        await begin()
        defer { end() }
        for packet in packets {
            _ = await sendPacket(packet, to: target, waitForAck: false, timeout: .seconds(2))
        }
    }

    private func sendPacket(_ data: Data, to target: G1Target, waitForAck: Bool, timeout: Duration) async -> Bool {
        var allSucceeded = true
        for arm in target.arms {
            guard valid else { return false }
            if waitForAck, let opcode = data.first {
                let status = await sendAndAwaitAck(data, arm: arm, opcode: opcode, timeout: timeout)
                if status == .error || status == nil {
                    allSucceeded = false
                }
            } else {
                let dispatched = await transport.writeWithBackpressure(data, to: arm, log: true, timeout: .seconds(2))
                if !dispatched { allSucceeded = false }
            }
        }
        return allSucceeded && valid
    }

    /// Streams identical `0x15` BMP upload packets concurrently to both L and R arms.
    @discardableResult
    func sendBMP(
        _ sequence: G1PacketCodec.BMPUploadSequence,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250
    ) async -> Bool {
        let report = await sendStereoBMP(
            left: sequence,
            right: sequence,
            strategy: .parallel,
            interChunkDelayMs: interChunkDelayMs,
            postFinishDelayMs: postFinishDelayMs
        )
        return report.succeeded
    }

    /// Streams independent per-eye `0x15` → `0x20` → (settle) → `0x16` BMP sequences to Left (`_L_`)
    /// and Right (`_R_`) arms.
    ///
    /// Per `ble_proto.c:2847-2883`, `file_storage.c:229-237`, and `ui_even_ai.c:185-192`:
    /// - `14 ms` pacing matches the physical BLE air rate so `file_msgq` (depth 30) never evicts
    ///   unread chunks during 4 KB MX25R6435F NOR flash erases.
    /// - `0x20` ACKs immediately when enqueued, *before* `storage_commit_thread` finishes flashing
    ///   the final 4 KB sector and computing `LAST_FILE_CRC`. Waiting `postFinishDelayMs` lets `0x16`
    ///   validate the finalized CRC cleanly (`ACK 0xC9` instead of `ERR 0xCA`).
    /// - Each arm validates `0x16` against its own local `LAST_FILE_CRC` (`left.crc32` vs `right.crc32`).
    /// - Left sets `dash_buf->type = 0x0c` and Right sets `0x0d`; ESB frame-sync advances both
    ///   to `0x0e` (`14`) so both micro-LED panels refresh on the same ESB tick.
    func sendStereoBMP(
        left: G1PacketCodec.BMPUploadSequence,
        right: G1PacketCodec.BMPUploadSequence,
        strategy: G1StereoUploadStrategy = .parallel,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250,
        encodeMs: Int = 0
    ) async -> G1StereoUploadReport {
        await begin()
        defer { end() }
        let start = Date()
        let leftOK: Bool?
        let rightOK: Bool?
        var streamMs = 0
        var finishAckMs = 0
        var showAckMs = 0

        let leftBytes = left.chunks.reduce(0) { $0 + $1.count } + left.finish.count + left.show.count
        let rightBytes = right.chunks.reduce(0) { $0 + $1.count } + right.finish.count + right.show.count
        let bytesTransferred: Int

        switch strategy {
        case .parallel:
            bytesTransferred = leftBytes + rightBytes
            let tStream = Date()
            async let lChunks = streamChunks(left.chunks, to: .left, interChunkDelayMs: interChunkDelayMs)
            async let rChunks = streamChunks(right.chunks, to: .right, interChunkDelayMs: interChunkDelayMs)
            let (lc, rc) = await (lChunks, rChunks)
            streamMs = Int(Date().timeIntervalSince(tStream) * 1000)

            if lc && rc {
                let tFin = Date()
                async let lFin = sendArmStep(left.finish, arm: .left, timeout: .seconds(2))
                async let rFin = sendArmStep(right.finish, arm: .right, timeout: .seconds(2))
                let (lf, rf) = await (lFin, rFin)
                finishAckMs = Int(Date().timeIntervalSince(tFin) * 1000)

                if lf && rf {
                    if postFinishDelayMs > 0 {
                        try? await Task.sleep(for: .milliseconds(postFinishDelayMs))
                    }
                    let tShow = Date()
                    async let lShow = sendArmStep(left.show, arm: .left, timeout: .seconds(3))
                    async let rShow = sendArmStep(right.show, arm: .right, timeout: .seconds(3))
                    let (ls, rs) = await (lShow, rShow)
                    showAckMs = Int(Date().timeIntervalSince(tShow) * 1000)
                    leftOK = ls
                    rightOK = rs
                } else {
                    leftOK = lf
                    rightOK = rf
                }
            } else {
                leftOK = lc
                rightOK = rc
            }

        case .serialLeftThenRight:
            bytesTransferred = leftBytes + rightBytes
            let tStream = Date()
            let lc = await streamChunks(left.chunks, to: .left, interChunkDelayMs: interChunkDelayMs)
            let rc = await streamChunks(right.chunks, to: .right, interChunkDelayMs: interChunkDelayMs)
            streamMs = Int(Date().timeIntervalSince(tStream) * 1000)

            let tFin = Date()
            let lf = lc ? await sendArmStep(left.finish, arm: .left, timeout: .seconds(2)) : false
            let rf = rc ? await sendArmStep(right.finish, arm: .right, timeout: .seconds(2)) : false
            finishAckMs = Int(Date().timeIntervalSince(tFin) * 1000)

            if postFinishDelayMs > 0 && (lf || rf) {
                try? await Task.sleep(for: .milliseconds(postFinishDelayMs))
            }
            let tShow = Date()
            let ls = lf ? await sendArmStep(left.show, arm: .left, timeout: .seconds(3)) : false
            let rs = rf ? await sendArmStep(right.show, arm: .right, timeout: .seconds(3)) : false
            showAckMs = Int(Date().timeIntervalSince(tShow) * 1000)
            leftOK = ls
            rightOK = rs

        case .serialRightThenLeft:
            bytesTransferred = leftBytes + rightBytes
            let tStream = Date()
            let rc = await streamChunks(right.chunks, to: .right, interChunkDelayMs: interChunkDelayMs)
            let lc = await streamChunks(left.chunks, to: .left, interChunkDelayMs: interChunkDelayMs)
            streamMs = Int(Date().timeIntervalSince(tStream) * 1000)

            let tFin = Date()
            let rf = rc ? await sendArmStep(right.finish, arm: .right, timeout: .seconds(2)) : false
            let lf = lc ? await sendArmStep(left.finish, arm: .left, timeout: .seconds(2)) : false
            finishAckMs = Int(Date().timeIntervalSince(tFin) * 1000)

            if postFinishDelayMs > 0 && (rf || lf) {
                try? await Task.sleep(for: .milliseconds(postFinishDelayMs))
            }
            let tShow = Date()
            let rs = rf ? await sendArmStep(right.show, arm: .right, timeout: .seconds(3)) : false
            let ls = lf ? await sendArmStep(left.show, arm: .left, timeout: .seconds(3)) : false
            showAckMs = Int(Date().timeIntervalSince(tShow) * 1000)
            leftOK = ls
            rightOK = rs

        case .rawLeftOnly:
            bytesTransferred = leftBytes
            let res = await uploadSingleArmTimed(
                left,
                arm: .left,
                interChunkDelayMs: interChunkDelayMs,
                postFinishDelayMs: postFinishDelayMs
            )
            streamMs = res.streamMs
            finishAckMs = res.finishAckMs
            showAckMs = res.showAckMs
            leftOK = res.ok
            rightOK = nil

        case .rawRightOnly:
            bytesTransferred = rightBytes
            let res = await uploadSingleArmTimed(
                right,
                arm: .right,
                interChunkDelayMs: interChunkDelayMs,
                postFinishDelayMs: postFinishDelayMs
            )
            streamMs = res.streamMs
            finishAckMs = res.finishAckMs
            showAckMs = res.showAckMs
            leftOK = nil
            rightOK = res.ok
        }

        let elapsed = Int(Date().timeIntervalSince(start) * 1000) + encodeMs
        return G1StereoUploadReport(
            strategy: strategy,
            durationMs: elapsed,
            encodeMs: encodeMs,
            streamMs: streamMs,
            finishAckMs: finishAckMs,
            showAckMs: showAckMs,
            leftSucceeded: leftOK.map { $0 && valid },
            rightSucceeded: rightOK.map { $0 && valid },
            leftCRC32: left.crc32,
            rightCRC32: right.crc32,
            leftChunks: left.chunks.count,
            rightChunks: right.chunks.count,
            bytesTransferred: bytesTransferred,
            pacingMs: Int(interChunkDelayMs)
        )
    }

    private func uploadSingleArmTimed(
        _ sequence: G1PacketCodec.BMPUploadSequence,
        arm: G1Arm,
        interChunkDelayMs: UInt64,
        postFinishDelayMs: UInt64
    ) async -> (ok: Bool, streamMs: Int, finishAckMs: Int, showAckMs: Int) {
        let tStream = Date()
        let cOK = await streamChunks(sequence.chunks, to: arm, interChunkDelayMs: interChunkDelayMs)
        let sMs = Int(Date().timeIntervalSince(tStream) * 1000)
        guard cOK else { return (false, sMs, 0, 0) }

        let tFin = Date()
        let fOK = await sendArmStep(sequence.finish, arm: arm, timeout: .seconds(2))
        let fMs = Int(Date().timeIntervalSince(tFin) * 1000)
        guard fOK else { return (false, sMs, fMs, 0) }

        if postFinishDelayMs > 0 {
            try? await Task.sleep(for: .milliseconds(postFinishDelayMs))
        }
        let tShow = Date()
        let shOK = await sendArmStep(sequence.show, arm: arm, timeout: .seconds(3))
        let shMs = Int(Date().timeIntervalSince(tShow) * 1000)
        return (shOK, sMs, fMs, shMs)
    }

    private func streamChunks(
        _ chunks: [Data],
        to arm: G1Arm,
        interChunkDelayMs: UInt64
    ) async -> Bool {
        for (idx, chunk) in chunks.enumerated() {
            guard valid, chunks.count <= 256 else { return false }
            let shouldLog = idx == 0 || idx == chunks.count - 1 || idx % 15 == 0
            let ok = await transport.writeWithBackpressure(chunk, to: arm, log: shouldLog, timeout: .seconds(2))
            guard ok else {
                transport.reportError(
                    category: .ble,
                    arm: arm,
                    message: "FILE_UPLOAD aborted at chunk #\(idx)/\(chunks.count)"
                )
                return false
            }
            if interChunkDelayMs > 0 {
                try? await Task.sleep(nanoseconds: interChunkDelayMs * 1_000_000)
            }
        }
        return true
    }

    private func sendArmStep(_ data: Data, arm: G1Arm, timeout: Duration) async -> Bool {
        guard valid, let opcode = data.first else { return false }
        let status = await sendAndAwaitAck(data, arm: arm, opcode: opcode, timeout: timeout)
        return status != nil && status != .error
    }

    private func sendAndAwaitAck(
        _ data: Data,
        arm: G1Arm,
        opcode: UInt8,
        timeout: Duration
    ) async -> G1AckStatus? {
        let key = WaiterKey(arm: arm, opcode: opcode)
        guard valid, waiters[key] == nil else { return nil }

        let startedAt = Date()
        let waiterID = UUID()
        let outcome: WaitOutcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let writer = Task { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    let wrote = await self.transport.writeWithBackpressure(data, to: arm, log: true, timeout: .seconds(2))
                    if !wrote {
                        await self.resolveWaiter(key: key, waiterID: waiterID, outcome: .writeFailed)
                        return
                    }
                    do { try await Task.sleep(for: timeout) } catch { return }
                    await self.resolveWaiter(key: key, waiterID: waiterID, outcome: .timeout)
                }
                self.waiters[key] = Waiter(id: waiterID, request: data, continuation: continuation, writer: writer)
            }
        } onCancel: {
            Task { await self.resolveWaiter(key: key, waiterID: waiterID, outcome: .cancelled) }
        }

        let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        let opName = G1Opcode(rawValue: opcode)?.label ?? String(format: "0x%02X", opcode)
        switch outcome {
        case .ack(let status):
            if status == .error {
                transport.reportError(
                    category: .firmware,
                    arm: arm,
                    message: "\(opName) returned firmware ERR (0xCA) in \(elapsedMs) ms"
                )
            }
            return status
        case .timeout:
            transport.reportError(
                category: .timeout,
                arm: arm,
                message: "\(opName) ACK timeout after \(elapsedMs) ms"
            )
            return nil
        case .writeFailed:
            transport.reportError(
                category: .ble,
                arm: arm,
                message: "\(opName) write failed (arm not connected/ready)"
            )
            return nil
        case .cancelled:
            return nil
        }
    }

    private func resolveWaiter(key: WaiterKey, waiterID: UUID, outcome: WaitOutcome) {
        guard let current = waiters[key], current.id == waiterID else { return }
        waiters.removeValue(forKey: key)
        current.writer.cancel()
        current.continuation.resume(returning: outcome)
    }
}
