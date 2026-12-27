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

    func testCancelDuringBitmapFinishPreventsShowAndLetsClearDrain() async {
        let finishing = expectation(description: "Both arms waiting for finish ACK")
        finishing.expectedFulfillmentCount = 2
        let transport = RecordingTransport { write in
            if write.data.first == 0x20 { finishing.fulfill() }
        }
        let queue = G1CommandQueue(transport: transport)
        let image = G1PacketCodec.bmpUploadSequence(bmpData: Data([1]))
        let upload = Task { await queue.sendBMP(image, interChunkDelayMs: 0, postFinishDelayMs: 0) }
        await fulfillment(of: [finishing], timeout: 1)
        upload.cancel()
        let cleared = await queue.send(G1PacketCodec.exitDisplay(), waitForAck: false)
        let result = await upload.value
        let writes = await transport.writes
        XCTAssertTrue(cleared)
        XCTAssertFalse(result)
        XCTAssertEqual(writes.compactMap { $0.data.first }, [0x15, 0x15, 0x20, 0x20, 0x18, 0x18])
    }
}
