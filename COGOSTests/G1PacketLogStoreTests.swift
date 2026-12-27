import XCTest
@testable import COGOS

@MainActor
final class G1PacketLogStoreTests: XCTestCase {
    func testTextAndBitmapPayloadsAreNotRetainedInShareableLogs() {
        let store = G1PacketLogStore()
        let packet = G1PacketCodec.textSetPackets(text: "Private", seq: 1, status: .openTapSurface)[0]
        for data in [packet, Data([0x15, 0x00, 0xAA, 0xBB])] {
            store.append(.init(timestamp: Date(), direction: .tx, arm: .left, data: data, summary: "Private"))
        }
        XCTAssertEqual(store.entries.map(\.data), [Data(packet.prefix(9)), Data([0x15, 0x00])])
        XCTAssertFalse(store.entries.contains { $0.summary.contains("Private") })
    }

    func testCoalescesIdenticalConsecutiveBatteryEchoesPerArmAndCase() {
        let store = G1PacketLogStore()

        let right85 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0A, 85]), summary: "Battery R: 85%")
        let left85 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .left, data: Data([0xF5, 0x0A, 85]), summary: "Battery L: 85%")
        let right84 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0A, 84]), summary: "Battery R: 84%")
        let case60 = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x0F, 60]), summary: "Case Battery: 60%")
        let case60Dup = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .left, data: Data([0xF5, 0x0F, 60]), summary: "Case Battery: 60%")

        store.append(right85)
        store.append(right85)
        store.append(left85)
        store.append(right84)
        store.append(case60)
        store.append(case60Dup)

        XCTAssertEqual(store.entries.count, 4)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 2)

        store.clear()
        XCTAssertEqual(store.entries.count, 0)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 0)
    }

    func testDoesNotSuppressNonBatteryEvents() {
        let store = G1PacketLogStore()
        let tap = G1PacketLogEntry(timestamp: Date(), direction: .rx, arm: .right, data: Data([0xF5, 0x01]), summary: "Single Tap (R)")

        store.append(tap)
        store.append(tap)

        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.suppressedBatteryDuplicates, 0)
    }

    func testAutoRecordsFirmwareSequenceDropAndRunningAppLengthErrors() {
        let store = G1PacketLogStore()
        let seqDrop = G1PacketLogEntry(
            timestamp: Date(),
            direction: .rx,
            arm: .left,
            data: Data([0x15, 0x07, 0xCA]),
            summary: G1PacketCodec.describe(Data([0x15, 0x07, 0xCA]))
        )
        let bad39 = G1PacketLogEntry(
            timestamp: Date(),
            direction: .rx,
            arm: .right,
            data: Data([0x39, 0x05, 0x00, 0x01, 0x00, 0xFF]),
            summary: "RUNNING_APP_GET ERR"
        )

        XCTAssertEqual(G1PacketCodec.decodeAck(from: seqDrop.data)?.opcode, 0x15)
        XCTAssertEqual(G1PacketCodec.decodeAck(from: seqDrop.data)?.status, .error)
        XCTAssertEqual(seqDrop.summary, "FILE_UPLOAD SEQ ERR (expected chunk #7)")

        store.append(seqDrop)
        store.append(bad39)

        XCTAssertEqual(store.errors.count, 2)
        XCTAssertEqual(store.errors[0].category, .firmware)
        XCTAssertEqual(store.errors[0].arm, .left)
        XCTAssertTrue(store.errors[0].message.contains("#7"))
        XCTAssertEqual(store.errors[1].category, .firmware)
        XCTAssertEqual(store.errors[1].arm, .right)
    }

    func testMakeLabReportIncludesStateBenchmarksErrorsAndFrames() {
        let store = G1PacketLogStore()
        let session = G1DeviceSession(logStore: store)

        store.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "Stereo: Vernier Ladder",
                strategy: "Parallel (L ‖ R) (2ms)",
                totalMs: 245,
                encodeMs: 12,
                streamMs: 165,
                finishAckMs: 28,
                showAckMs: 40,
                bytesTransferred: 19_740,
                succeeded: true,
                detail: "L:1234ABCD R:5678EF01"
            )
        )
        store.recordError(
            G1DiagnosticError(
                timestamp: Date(),
                category: .timeout,
                arm: .right,
                message: "BITMAP_SHOW ACK timeout after 2001 ms"
            )
        )
        store.append(
            G1PacketLogEntry(
                timestamp: Date(),
                direction: .tx,
                arm: .left,
                data: Data([0x16, 0x12, 0x34, 0xAB, 0xCD]),
                summary: "BITMAP_SHOW (5B)"
            )
        )

        let report = store.makeLabReport(session: session, activeSurfaceLabel: "Stereo 3D (Vernier Ladder)")

        XCTAssertTrue(report.contains("Hardware Lab Report"))
        XCTAssertTrue(report.contains("Latency & Throughput Benchmarks (1)"))
        XCTAssertTrue(report.contains("Stereo: Vernier Ladder"))
        XCTAssertTrue(report.contains("245ms"))
        XCTAssertTrue(report.contains("KB/s"))
        XCTAssertTrue(report.contains("Errors & Timeouts (1)"))
        XCTAssertTrue(report.contains("[TIMEOUT:R] BITMAP_SHOW ACK timeout after 2001 ms"))
        XCTAssertTrue(report.contains("Recent BLE Frames (1 of 1"))
        XCTAssertTrue(report.contains("[TX:L] BITMAP_SHOW (5B)"))

        store.clear()
        XCTAssertTrue(store.benchmarks.isEmpty)
        XCTAssertTrue(store.errors.isEmpty)
        XCTAssertTrue(store.entries.isEmpty)
    }
}
