import XCTest
@testable import COGOS

private actor RecordingTransport: G1CommandTransport {
    struct Write: Equatable {
        var arm: G1Arm
        var data: Data
    }
    private(set) var writes: [Write] = []
    let didWrite: @Sendable (Write) -> Void

    init(didWrite: @escaping @Sendable (Write) -> Void) {
        self.didWrite = didWrite
    }

    func writeWithBackpressure(_ data: Data, to arm: G1Arm, log: Bool, timeout: Duration) async -> Bool {
        let write = Write(arm: arm, data: data)
        writes.append(write)
        didWrite(write)
        await Task.yield()
        return true
    }
    nonisolated func reportError(category: G1DiagnosticError.Category, arm: G1Arm?, message: String) {}
}

/// Models the v1.66 upload path (`ble_proto.c:2830-2883`, `file_storage.c:125-273`): in-order chunk
/// IDs, a 30-entry queue that evicts its oldest entry, a CRC over what was stored, a wipe on `0x16`,
/// and a storage thread that stores nothing while it debounces a settings write.
private actor FakeGlasses: G1CommandTransport {
    static let debounce = Duration.milliseconds(600)

    private struct ArmState {
        var nextChunk: UInt8 = 0
        var queue: [Data] = []
        var stored = Data()
        var crc: UInt32 = 0
        var debouncingUntil: ContinuousClock.Instant?
    }

    private(set) var writes: [(arm: G1Arm, data: Data)] = []
    /// Flash addresses the storage thread took from the first chunk of each file.
    private(set) var flashAddresses: Set<Data> = []
    private var arms: [G1Arm: ArmState] = [.left: ArmState(), .right: ArmState()]
    private var evictions: [G1Arm: Int]
    private var queue: G1CommandQueue?
    private var onChunk: (@Sendable (G1Arm, UInt8) -> Void)?
    private let onUnansweredImageFinish: (@Sendable () -> Void)?

    /// `evictions` is how many image uploads lose a chunk to a full queue, per arm.
    /// With `onUnansweredImageFinish`, `0x20` after an image is reported there instead of ACKed.
    init(evictions: [G1Arm: Int] = [:], onUnansweredImageFinish: (@Sendable () -> Void)? = nil) {
        self.evictions = evictions
        self.onUnansweredImageFinish = onUnansweredImageFinish
    }

    func attach(_ queue: G1CommandQueue, onChunk: (@Sendable (G1Arm, UInt8) -> Void)? = nil) {
        self.queue = queue
        self.onChunk = onChunk
    }

    /// Image chunks only, so probes don't count.
    func imageChunks(_ arm: G1Arm) -> Int { writes.filter { $0.arm == arm && $0.data.first == 0x15 && $0.data.count > 6 }.count }

    func writeWithBackpressure(_ data: Data, to arm: G1Arm, log: Bool, timeout: Duration) async -> Bool {
        writes.append((arm, data))
        let reply = receive(data, on: arm)
        if data.first == 0x15, data.count > 6 { onChunk?(arm, data[1]) }
        if let reply, let queue { Task { await queue.deliver(arm: arm, data: reply) } }
        await Task.yield()
        return true
    }

    private func receive(_ data: Data, on arm: G1Arm) -> Data? {
        switch data.first {
        case 0x15:
            guard data[1] == arms[arm]!.nextChunk else { return Data([0x15, arms[arm]!.nextChunk, 0xCA]) }
            arms[arm]!.nextChunk &+= 1
            if data[1] == 1, data.count > 6, let left = evictions[arm], left > 0 {
                evictions[arm] = left - 1
                return nil
            }
            enqueue(data, on: arm)
            return nil
        case 0x20:
            arms[arm]!.nextChunk = 0
            enqueue(data, on: arm)
            if let onUnansweredImageFinish, imageChunks(arm) > 0 {
                onUnansweredImageFinish()
                return nil
            }
            return Data([0x20, 0xC9])
        case 0x16:
            let expected = data.dropFirst().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let status: UInt8 = arms[arm]!.crc == expected ? 0xC9 : 0xCA
            if storageIsRunning(arm) {
                arms[arm]!.stored = Data()
                arms[arm]!.crc = 0
            }
            return data + Data([status])
        case 0x2B: return Data([0x2B, 0x69, 0x0A, 0x06])
        case 0x01:
            arms[arm]!.debouncingUntil = .now + Self.debounce
            return Data([0x01, 0xC9])
        default: return nil
        }
    }

    private func enqueue(_ data: Data, on arm: G1Arm) {
        if arms[arm]!.queue.count == 30 { arms[arm]!.queue.removeFirst() }
        arms[arm]!.queue.append(data)
        guard storageIsRunning(arm) else { return }
        for message in arms[arm]!.queue where message.first == 0x15 {
            if arms[arm]!.stored.isEmpty { flashAddresses.insert(Data(message.dropFirst(2).prefix(4))) }
            arms[arm]!.stored.append(message.dropFirst(2))
        }
        arms[arm]!.queue = []
        arms[arm]!.crc = arms[arm]!.stored.isEmpty ? 0 : G1CRC32.checksum(arms[arm]!.stored)
    }

    private func storageIsRunning(_ arm: G1Arm) -> Bool {
        guard let until = arms[arm]!.debouncingUntil else { return true }
        if until > .now {
            arms[arm]!.debouncingUntil = .now + Self.debounce
            return false
        }
        arms[arm]!.debouncingUntil = nil
        return true
    }

    nonisolated func reportError(category: G1DiagnosticError.Category, arm: G1Arm?, message: String) {}
}

final class G1CommandQueueTests: XCTestCase {
    func testConcurrentRequestsDoNotReplaceWaitersOrAcceptPreviousEcho() async {
        let first = expectation(description: "First command")
        let second = expectation(description: "Second command")
        let transport = RecordingTransport { write in
            if write.data[3] == 1 { first.fulfill() } else { second.fulfill() }
        }
        let queue = G1CommandQueue(transport: transport)
        let a = G1PacketCodec.getRunningApp(seq: 1)
        let b = G1PacketCodec.getRunningApp(seq: 2)
        let initial = Task { await queue.send(a, to: .right) }
        await fulfillment(of: [first], timeout: 1)
        let next = Task { await queue.send(b, to: .right) }
        await Task.yield()
        await queue.deliver(arm: .right, data: a + Data([4]))
        await fulfillment(of: [second], timeout: 1)
        await queue.deliver(arm: .right, data: a + Data([0xFF]))
        await queue.deliver(arm: .right, data: b + Data([4]))
        let results = await [initial.value, next.value]
        XCTAssertEqual(results, [true, true])
    }

    func testNativeUpdatesKeepAllChunksAndArmsTogether() async {
        let transport = RecordingTransport { _ in }
        let queue = G1CommandQueue(transport: transport)
        let a = [Data([0x4E, 1]), Data([0x4E, 2])]
        let b = [Data([0x4E, 3]), Data([0x4E, 4])]
        async let first = queue.sendDisplayPackets(a)
        async let second = queue.sendDisplayPackets(b)
        let results = await [first, second]
        XCTAssertEqual(results, [true, true])
        let writes = await transport.writes
        let packets = writes.map(\.data)
        let expected = (a + b).flatMap { [$0, $0] }
        let alternate = (b + a).flatMap { [$0, $0] }
        XCTAssertTrue(packets == expected || packets == alternate)
        XCTAssertEqual(writes.map(\.arm), [.left, .right, .left, .right, .left, .right, .left, .right])
    }

    func testGlanceWaitsForMatchingFinalRedraw() async {
        let right = expectation(description: "Master sent")
        let transport = RecordingTransport { write in
            if write.arm == .right { right.fulfill() }
        }
        let queue = G1CommandQueue(transport: transport)
        let packets = G1PacketCodec.textSetPackets(text: "hello", seq: 42, status: .openTapSurface)
        let task = Task { await queue.sendDisplayPackets(packets, confirmTextRedraw: true) }
        await fulfillment(of: [right], timeout: 1)
        await queue.deliver(arm: .right, data: Data([0x4E, 0xCA, 41, 1, 0]))
        await queue.deliver(arm: .right, data: Data([0x4E, 0xCA, 42, 2, 1]))
        await queue.deliver(arm: .right, data: Data([0x4E, 0xC9, 42, 1, 0]))
        let sent = await task.value
        XCTAssertTrue(sent)
    }

    func testClearBlanksTheCardAndWaitsForTheRedrawBeforeExiting() async {
        let blanked = expectation(description: "Blank sent to the right arm")
        let transport = RecordingTransport { write in
            if write.arm == .right, write.data == G1PacketCodec.blankText { blanked.fulfill() }
        }
        let queue = G1CommandQueue(transport: transport)
        let clear = Task { await queue.sendCleanup([G1PacketCodec.exitDisplay()], to: .both, blankingText: true) }
        await fulfillment(of: [blanked], timeout: 2)
        let beforeRedraw = await transport.writes.map(\.data)
        XCTAssertFalse(beforeRedraw.contains(G1PacketCodec.exitDisplay()))
        await queue.deliver(arm: .right, data: Data([0x4E, 0xC9, 0, 1, 0]))
        await clear.value
        let writes = await transport.writes
        XCTAssertEqual(writes.suffix(2), [.init(arm: .left, data: Data([0x18])), .init(arm: .right, data: Data([0x18]))])
    }

    func testDisconnectAbortsWaitingUpdateAndClearsSurvivingArm() async {
        let right = expectation(description: "Waiting for master ACK")
        let transport = RecordingTransport { write in
            if write.arm == .right { right.fulfill() }
        }
        let queue = G1CommandQueue(transport: transport)
        let packets = G1PacketCodec.textSetPackets(text: "hello", seq: 42, status: .openTapSurface)
        let task = Task { await queue.sendDisplayPackets(packets, confirmTextRedraw: true) }
        await fulfillment(of: [right], timeout: 1)
        await queue.cancelAllWaiters(for: .right)
        await queue.sendCleanup([G1PacketCodec.exitDisplay()], to: .left)
        let sent = await task.value
        let writes = await transport.writes
        XCTAssertFalse(sent)
        XCTAssertEqual(writes.last, .init(arm: .left, data: Data([0x18])))
    }

    // MARK: - BMP retries

    private static let image = G1PacketCodec.bmpUploadSequence(bmpData: Data((0..<16_062).map { UInt8($0 % 251) }))
    private static func card(litRow: Int) -> G1PacketCodec.BMPUploadSequence {
        var pixels = [UInt8](repeating: 0, count: 640 * 200)
        for x in 40..<80 { pixels[litRow * 640 + x] = 255 }
        return G1PacketCodec.bmpUploadSequence(bmpData: G1CanvasRenderer.encodeBMP(grayscaleTopDown: pixels, width: 640, height: 200))
    }
    private static let fast = G1BMPPace(chunkIntervalMs: 0, settleMs: 0)
    private static let slow = G1BMPPace(chunkIntervalMs: 1, settleMs: 5)
    private static let safeAddresses: Set<Data> = [G1PacketCodec.bmpFlashAddress, Data(count: 4)]

    private func makeQueue(_ glasses: FakeGlasses, onChunk: (@Sendable (G1Arm, UInt8) -> Void)? = nil) async -> G1CommandQueue {
        let queue = G1CommandQueue(transport: glasses, settingsDebounce: FakeGlasses.debounce + .milliseconds(80))
        await glasses.attach(queue, onChunk: onChunk)
        return queue
    }

    private func send(_ queue: G1CommandQueue, _ first: G1BMPPace = fast, retries: [G1BMPPace] = []) async -> G1StereoUploadReport {
        await queue.sendStereoBMP(left: Self.image, right: Self.image, policy: .init(first, retries: retries))
    }

    func testBMPUploadsBackToBackWithoutRetryingOrReprobing() async {
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses)
        for _ in 0..<3 {
            let report = await send(queue, retries: [Self.slow])
            XCTAssertTrue(report.succeeded)
            XCTAssertEqual(report.attempts, 1)
        }
        let chunks = await glasses.imageChunks(.left)
        XCTAssertEqual(chunks, 3 * Self.image.chunks.count)
        let probes = await glasses.writes.filter { $0.arm == .left && $0.data.first == 0x15 && $0.data.count == 6 && $0.data[1] == 0 }
        XCTAssertEqual(probes.count, 1, "Only the first upload of a process starts from unknown state")
    }

    func testBMPRejectedByOneArmIsResentToBothArmsAtTheNextPace() async {
        let glasses = FakeGlasses(evictions: [.left: 1])
        let queue = await makeQueue(glasses)
        let report = await send(queue, retries: [Self.slow])
        XCTAssertEqual(report.leftSucceeded, true)
        XCTAssertEqual(report.rightSucceeded, true)
        XCTAssertEqual(report.attempts, 2)
        XCTAssertEqual(report.pacingMs, Int(Self.slow.chunkIntervalMs))
        for arm in G1Arm.allCases {
            let chunks = await glasses.imageChunks(arm)
            XCTAssertEqual(chunks, 2 * Self.image.chunks.count, "The ESB frame lock needs both arms to run 0x16 again")
        }
    }

    func testBMPReportsFailureAfterTheLastPace() async {
        let glasses = FakeGlasses(evictions: [.right: 5])
        let queue = await makeQueue(glasses)
        let report = await send(queue, retries: [Self.fast])
        XCTAssertEqual(report.leftSucceeded, true)
        XCTAssertEqual(report.rightSucceeded, false)
        XCTAssertEqual(report.attempts, 2)
    }

    func testBMPFinishWaitsForEveryChunkToArrive() async {
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses)
        let report = await send(queue)
        XCTAssertTrue(report.succeeded)
        let sent = await glasses.writes.filter { $0.arm == .right }.suffix(4).map(\.data)
        XCTAssertEqual(sent, [Self.image.chunks.last!, G1PacketCodec.getSilentMode(), Self.image.finish, Self.image.show])
    }

    func testBMPLeavesOutBlankHiddenRowsOnceTheGlassesHaveThem() async {
        let glasses = FakeGlasses(evictions: [:])
        let queue = await makeQueue(glasses)
        let card = Self.card(litRow: 100)
        let full = card.chunks.count, short = card.short!.chunks.count
        XCTAssertEqual([full, short], [83, 64])

        let policy = G1BMPTransferPolicy(Self.fast, retries: [Self.fast])
        var expected = 0
        for (sequence, chunks) in [(card, full), (card, short), (Self.card(litRow: 10), 83), (card, full), (card, short)] {
            let report = await queue.sendStereoBMP(left: sequence, right: sequence, policy: policy)
            XCTAssertTrue(report.succeeded)
            expected += chunks
            let sent = await glasses.imageChunks(.left)
            XCTAssertEqual(sent, expected)
        }
    }

    func testBMPAfterSettingsWriteWaitsOutTheFirmwareDebounce() async {
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses)
        _ = await queue.send(G1PacketCodec.setBrightness(level: 0, auto: true))
        let report = await send(queue)
        XCTAssertTrue(report.succeeded)
        XCTAssertGreaterThanOrEqual(report.durationMs, 600)
    }

    /// The glasses can start a debounce the phone never hears about, such as a triple tap.
    func testBMPRecoversFromADebounceThePhoneDidNotCause() async {
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses)
        let first = await send(queue)
        XCTAssertTrue(first.succeeded)
        for arm in G1Arm.allCases {
            _ = await glasses.writeWithBackpressure(Data([0x01, 0x00, 0x01]), to: arm, log: false, timeout: .seconds(1))
        }
        let report = await send(queue, retries: [Self.slow])
        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.attempts, 2)
        let addresses = await glasses.flashAddresses
        XCTAssertTrue(addresses.isSubset(of: Self.safeAddresses), "A stuck pixel chunk was read as a flash address")
    }

    func testFailedBMPLeavesNoPixelChunksForTheStorageThreadToFindLater() async throws {
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses)
        let first = await send(queue)
        XCTAssertTrue(first.succeeded)
        for arm in G1Arm.allCases {
            _ = await glasses.writeWithBackpressure(Data([0x01, 0x00, 0x01]), to: arm, log: false, timeout: .seconds(1))
        }
        let failed = await send(queue)
        XCTAssertFalse(failed.succeeded)
        try await Task.sleep(for: FakeGlasses.debounce + .milliseconds(50))
        let next = await send(queue)
        XCTAssertTrue(next.succeeded)
        XCTAssertEqual(next.attempts, 1)
        let addresses = await glasses.flashAddresses
        XCTAssertTrue(addresses.isSubset(of: Self.safeAddresses), "A stuck pixel chunk was read as a flash address")
    }

    func testBMPClearsAPartialUploadLeftByAnEarlierProcess() async {
        let glasses = FakeGlasses()
        for chunk in Self.image.chunks.prefix(5) {
            _ = await glasses.writeWithBackpressure(chunk, to: .left, log: false, timeout: .seconds(1))
        }
        let queue = await makeQueue(glasses)
        let report = await send(queue)
        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.attempts, 1)
    }

    func testCancelledBMPIsClearedSoTheNextUploadSucceedsFirstTime() async {
        let midway = expectation(description: "Upload under way on both arms")
        midway.expectedFulfillmentCount = 2
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses) { _, index in if index == 3 { midway.fulfill() } }
        let pace = G1BMPPace(chunkIntervalMs: 20, settleMs: 0)
        let first = Task { await self.send(queue, pace) }
        await fulfillment(of: [midway], timeout: 5)
        first.cancel()
        let cancelled = await first.value
        XCTAssertFalse(cancelled.succeeded)

        await glasses.attach(queue)
        await queue.sendCleanup([G1PacketCodec.exitDisplay()], to: .both)
        let report = await send(queue)
        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.attempts, 1)
        let right = await glasses.writes.filter { $0.arm == .right }.map(\.data)
        let exit = right.firstIndex(of: G1PacketCodec.exitDisplay())!
        XCTAssertEqual(Array(right[(exit + 1)...(exit + 2)]), [G1PacketCodec.getSilentMode(), G1PacketCodec.bmpUploadFinish],
                       "0x20 must not collide with the cancelled upload's last sector write")
    }

    func testCancelDuringBMPFinishPreventsShowAndLetsClearDrain() async {
        let finishing = expectation(description: "Both arms waiting for finish ACK")
        finishing.expectedFulfillmentCount = 2
        let glasses = FakeGlasses(onUnansweredImageFinish: { finishing.fulfill() })
        let queue = await makeQueue(glasses)
        let upload = Task { await self.send(queue) }
        await fulfillment(of: [finishing], timeout: 5)
        upload.cancel()
        let cleared = await queue.send(G1PacketCodec.exitDisplay(), waitForAck: false)
        let result = await upload.value
        let writes = await glasses.writes
        XCTAssertTrue(cleared)
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(writes.suffix(4).compactMap(\.data.first), [0x20, 0x20, 0x18, 0x18])
    }

    func testDisconnectDuringBMPDoesNotRetry() async {
        let midway = expectation(description: "Upload under way on both arms")
        midway.expectedFulfillmentCount = 2
        let glasses = FakeGlasses()
        let queue = await makeQueue(glasses) { _, index in if index == 3 { midway.fulfill() } }
        let pace = G1BMPPace(chunkIntervalMs: 20, settleMs: 0)
        let upload = Task { await self.send(queue, pace, retries: [pace, pace]) }
        await fulfillment(of: [midway], timeout: 5)
        await queue.cancelAllWaiters(for: .right)
        let report = await upload.value
        XCTAssertFalse(report.succeeded)
        XCTAssertEqual(report.attempts, 1)
        let show = Self.image.show
        let shows = await glasses.writes.filter { $0.data == show }.count
        XCTAssertEqual(shows, 0)
    }
}
