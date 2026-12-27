import Observation
import XCTest
@testable import COGOS

@MainActor
private final class FakeGlanceDisplay: GlanceDisplay {
    var canShowGlance = true
    var policy = GlancePolicy(quiet: false, conservingPower: false)
    var events: [String] = []
    var boards: [ContextBoard] = []
    var write: () async -> Bool = { true }
    var cleared: (() -> Void)?

    func showGlance(_ text: String, board: ContextBoard?) async -> Bool {
        if let board { boards.append(board) }
        events.append(text)
        return await write()
    }

    func clearGlance() async {
        events.append("clear")
        cleared?()
    }
}

@MainActor
final class GlanceSessionTests: XCTestCase {
    private func card(_ name: String, _ attention: GlanceCard.Attention = .ambient) -> GlanceCard {
        GlanceCard(id: name, pages: [name, "\(name) detail"],
                   expiresAt: Date().addingTimeInterval(60), attention: attention)
    }

    private func makeSession(_ display: FakeGlanceDisplay) -> GlanceSession {
        GlanceSession(display: display, preferences: UserDefaults(suiteName: UUID().uuidString)!)
    }

    func testAmbientIsAlwaysBrowsableWithoutInterruptingOrDuplicatingWrites() async {
        let display = FakeGlanceDisplay()
        display.policy = GlancePolicy(quiet: true, conservingPower: true)
        let session = makeSession(display)
        let a = card("a")
        await session.offer(a)
        await session.offer(card("b", .urgent))
        XCTAssertTrue(display.events.isEmpty)
        await session.handle(.show)
        session.publish(card("a"))
        await session.handle(.show)
        session.publish(GlanceCard(id: a.id, pages: ["replacement"], expiresAt: a.expiresAt))
        await session.handle(.next)
        await session.handle(.next)
        await session.handle(.previous)
        await session.handle(.dismiss)
        XCTAssertEqual(display.events, ["a", "a detail", "b", "replacement", "clear"])
        XCTAssertFalse(session.isOpen)
    }

    func testInterruptionPolicyAndRepeatSuppression() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        await session.offer(card("ambient"))
        await session.handle(.show)
        await session.offer(card("contextual", .contextual))
        await session.offer(card("urgent", .urgent))
        await session.offer(card("second", .urgent))
        await session.handle(.dismiss)
        await session.offer(card("urgent", .urgent))
        display.policy.conservingPower = true
        await session.offer(card("contextual", .contextual))
        XCTAssertEqual(display.events, ["ambient", "urgent", "clear"])
    }

    func testUnavailableInvalidAndExpiredCardsNeverWrite() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        session.publish(GlanceCard(id: "bad", pages: [String(repeating: "你", count: 161)], expiresAt: .distantFuture))
        session.publish(GlanceCard(id: "empty", pages: [], expiresAt: .distantFuture))
        session.publish(GlanceCard(id: "old", pages: ["gone"], expiresAt: .distantPast))
        await session.handle(.show)
        display.canShowGlance = false
        session.publish(card("valid"))
        await session.handle(.show)
        XCTAssertTrue(display.events.isEmpty)
    }

    func testExpiryClearsAndStopsSession() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        let clear = expectation(description: "Cleared")
        display.cleared = { clear.fulfill() }
        session.publish(GlanceCard(id: "short", pages: ["short"], expiresAt: Date().addingTimeInterval(0.1)))
        await session.handle(.show)
        await fulfillment(of: [clear], timeout: 2)
        XCTAssertEqual(display.events, ["short", "clear"])
    }

    func testTiltRequiresExplicitOptInAndSuppressedDashboardAndSharesSelection() async {
        let display = FakeGlanceDisplay()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defer { defaults.removeObject(forKey: "glance.tilt") }
        let session = GlanceSession(display: display, preferences: defaults)
        session.publish(card("a"))
        session.receive(.headUp(.right), dashboardSuppressed: true)
        session.tiltEnabled = true
        session.receive(.headUp(.right), dashboardSuppressed: false)
        await Task.yield()
        XCTAssertTrue(display.events.isEmpty)
        let first = expectation(description: "Head-up opens overview")
        withObservationTracking {
            _ = session.selection
        } onChange: {
            first.fulfill()
        }
        session.receive(.headUp(.right), dashboardSuppressed: true)
        await fulfillment(of: [first], timeout: 1)
        await session.handle(.next)
        XCTAssertEqual(session.selection?.text, "a detail")
        let cleared = expectation(description: "Stopped on case close")
        display.cleared = { cleared.fulfill() }
        session.receive(.inCaseLidClosed(.left), dashboardSuppressed: true)
        await fulfillment(of: [cleared], timeout: 1)
        XCTAssertEqual(display.events, ["a", "a detail", "clear"])
    }

    func testDismissDuringWriteDrainsBeforeClearAndRejectsLateCompletion() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        let started = expectation(description: "Writing")
        display.write = {
            started.fulfill()
            do { try await Task.sleep(for: .seconds(3)) } catch {}
            display.events.append("drained")
            return true
        }
        session.publish(card("a"))
        let pending = Task { await session.handle(.show) }
        await fulfillment(of: [started], timeout: 1)
        await session.handle(.dismiss)
        let result = await pending.value
        XCTAssertFalse(result.success)
        XCTAssertEqual(display.events, ["a", "drained", "clear"])
        XCTAssertNil(session.selection)
        XCTAssertFalse(session.isOpen)
    }

    func testSourcesLoadOncePerWearGatedOpenAndUseTextUnderPowerLimits() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        var requests = 0
        let board = ContextBoard("Station", rows: [.init("N", "Q 3m")])
        session.customBoards = true
        session.loadContext = {
            requests += 1
            return [GlanceCard(id: "station", board: board, expiresAt: Date().addingTimeInterval(30)),
                    self.card("calendar")]
        }
        display.canShowGlance = false
        await session.handle(.show)
        XCTAssertEqual(requests, 0)
        display.canShowGlance = true
        await session.handle(.show)
        await session.handle(.show)
        await session.handle(.next)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(display.events, [board.text, "calendar"])
        await session.handle(.dismiss)
        display.policy.conservingPower = true
        await session.handle(.show)
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(display.events.last, board.text)
        XCTAssertEqual(display.boards, [board])
        await session.handle(.dismiss)
    }

    func testDismissCancelsPendingSourceAndCannotRelightGlasses() async {
        let display = FakeGlanceDisplay()
        let session = makeSession(display)
        let started = expectation(description: "Started refresh")
        session.loadContext = {
            started.fulfill()
            try? await Task.sleep(for: .seconds(3))
            return [self.card("late")]
        }
        let opening = Task { await session.handle(.show) }
        await fulfillment(of: [started], timeout: 1)
        XCTAssertTrue(session.isOpen)
        await session.handle(.dismiss)
        let result = await opening.value
        XCTAssertFalse(result.success)
        XCTAssertNil(session.selection)
        XCTAssertFalse(display.events.contains("late"))
    }

    func testHeadphoneMovementRequiresReturnAndRejectsStaleSamples() {
        var detector = HeadGestureDetector()
        XCTAssertNil(detector.sample(pitch: 0, yaw: 0, at: 0))
        XCTAssertNil(detector.sample(pitch: 0.32, yaw: 0, at: 0.1))
        XCTAssertEqual(detector.sample(pitch: 0, yaw: 0, at: 0.3), .next)
        XCTAssertNil(detector.sample(pitch: 0, yaw: 0.5, at: 0.4))
        XCTAssertNil(detector.sample(pitch: 0, yaw: 3.1, at: 2))
        XCTAssertNil(detector.sample(pitch: 0, yaw: -3.1, at: 2.1))
        XCTAssertNil(detector.sample(pitch: 0, yaw: 2.5, at: 2.2))
        XCTAssertEqual(detector.sample(pitch: 0, yaw: 3.1, at: 2.4), .dismiss)
        XCTAssertNil(detector.sample(pitch: 0, yaw: 0, at: 4))
        XCTAssertNil(detector.sample(pitch: 0.32, yaw: 0, at: 4.1))
        XCTAssertNil(detector.sample(pitch: 0, yaw: 0, at: 6))
    }
}
