import CoreLocation
import XCTest
@testable import COGOS

@MainActor
final class ContextSourcesTests: XCTestCase {
    private let origin = CLLocation(latitude: 40.758, longitude: -73.985)
    private let now = ISO8601DateFormatter().date(from: "2026-12-27T17:40:00-05:00")!

    func testSubwaySortsAndLimitsEachDirectionAndRecomputesFromAbsoluteTimes() throws {
        let data = Data("""
        {"data":[
          {"id":"far","name":"Remote","location":[41,-73],"N":[],"S":[],"last_update":"2026-12-27T17:39:53-05:00"},
          {"id":"bad","name":"Bad","location":[],"N":[],"S":[],"last_update":"2026-12-27T17:39:53-05:00"},
          {"id":"127","name":"Times Sq-42 St","location":[40.7553555,-73.98704225],"N":[],"S":[],"last_update":"2026-12-27T17:39:53-05:00"},
          {"id":"R15","name":"49 St","location":[40.759901,-73.984139],"last_update":"2026-12-27T17:39:53-05:00",
           "N":[{"route":"R","time":"2026-12-27T17:44:05-05:00"},
                {"route":"N","time":"2026-12-27T17:40:25-05:00"},
                {"route":"Q","time":"2026-12-27T17:42:05-05:00"},
                {"route":"X","time":"2026-12-27T17:39:59-05:00"},
                {"route":"W","time":"2026-12-27T17:49:00-05:00"}],
           "S":[{"route":"R","time":"2026-12-27T17:45:00-05:00"}]}
        ]}
        """.utf8)
        let stations = try Subway.decode(data, near: origin)
        XCTAssertEqual(stations.map(\.id), ["R15", "127"])
        let station = try XCTUnwrap(stations.first)
        let card = try XCTUnwrap(station.card(now: now, origin: origin, pinned: false))
        XCTAssertTrue(card.available(at: now))
        XCTAssertEqual(card.attention, .ambient)
        XCTAssertEqual(card.board?.rows[0].value, "N <1m Q 2m R 4m")
        XCTAssertEqual(card.board?.rows[1].value, "R 5m")
        XCTAssertEqual(card.expiresAt, now.addingTimeInterval(25))
        let later = try XCTUnwrap(station.card(now: now.addingTimeInterval(30), origin: origin, pinned: true))
        XCTAssertEqual(later.board?.rows[0].value, "Q 1m R 3m W 8m")
        XCTAssertEqual(later.board?.rows[2].label, "Pinned")
        XCTAssertNil(station.card(now: now.addingTimeInterval(180), origin: origin, pinned: true))
        XCTAssertNil(station.card(now: now.addingTimeInterval(-120), origin: origin, pinned: true))
        let noService = stations[1].card(now: now, origin: origin, pinned: false)
        XCTAssertEqual(noService?.board?.rows[1].value, "No predictions")
    }

    func testRejectsOldOrImpreciseFixes() {
        func usable(age: Double, accuracy: Double) -> Bool {
            let fix = CLLocation(coordinate: origin.coordinate, altitude: 0, horizontalAccuracy: accuracy,
                                 verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
            return ContextLocation.usable(fix, now: now)
        }
        XCTAssertTrue(usable(age: 10, accuracy: 40))
        XCTAssertFalse(usable(age: 121, accuracy: 10))
        XCTAssertFalse(usable(age: 0, accuracy: -1))
        XCTAssertFalse(usable(age: 0, accuracy: 500))
    }

    func testExternalTextHasFixedRowsAndFitsG1Buffer() {
        let long = String(repeating: "👩🏾‍🚀\n📆 ", count: 100)
        let board = ContextBoard(long, rows: Array(repeating: .init(long, long), count: 10))
        XCTAssertEqual(board.text.split(separator: "\n").count, 4)
        XCTAssertLessThanOrEqual(board.text.utf8.count, 480)
    }

    func testDefaultDeckNeedsNoPermissionsAndPinnedStationSurvivesRestart() async {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let device = G1DeviceSession()
        let sources = ContextSources(device: device, defaults: defaults)
        let cards = await sources.cardsForDisplay()
        XCTAssertEqual(cards.map(\.id), ["context.status"])
        XCTAssertFalse(sources.calendarEnabled || sources.weatherEnabled || sources.subwayEnabled)
        sources.pinned = .init(id: "R15", name: "49 St", latitude: 40.759901, longitude: -73.984139)
        let restored = ContextSources(device: device, defaults: defaults)
        XCTAssertEqual(restored.pinned, sources.pinned)
        restored.pinned = nil
        XCTAssertNil(ContextSources(device: device, defaults: defaults).pinned)
    }

    func testPinnedDeckUsesExactStationCachesAndDropsDisabledSource() async {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var calls = 0
        let sources = ContextSources(device: G1DeviceSession(), defaults: defaults) { location in
            calls += 1
            XCTAssertEqual(location.coordinate.latitude, 40.759901)
            return ["Other", "R15"].map {
                Subway.Station(id: $0, name: $0, location: [40.759901, -73.984139], N: [], S: [], last_update: Date())
            }
        }
        sources.pinned = .init(id: "R15", name: "49 St", latitude: 40.759901, longitude: -73.984139)
        sources.subwayEnabled = true
        let first = await sources.cardsForDisplay()
        XCTAssertEqual(first.map(\.id), ["context.subway", "context.status"])
        XCTAssertEqual(first.first?.board?.title, "R15")
        _ = await sources.cardsForDisplay()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(sources.cards(at: Date().addingTimeInterval(61)).map(\.id), ["context.status"])
        sources.subwayEnabled = false
        let last = await sources.cardsForDisplay()
        XCTAssertEqual(last.map(\.id), ["context.status"])
        XCTAssertEqual(calls, 1)
    }

    func testCustomBoardUsesSafeCanvasAndSparsePixels() throws {
        let board = ContextBoard("Times Sq-42 St", rows: [
            .init("N", "Q <1m N 3m R 10m"), .init("S", "7 3m 1 5m 2 12m"), .init("Pinned", "As of 5:40 PM")
        ])
        let image = try XCTUnwrap(G1CanvasRenderer.snapshotView(ContextBoardView(board: board)))
        XCTAssertEqual(image.width, 576)
        XCTAssertEqual(image.height, 136)
        let pixels = G1CanvasRenderer.extractGrayscale(from: image)
        let lit = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: pixels)
        XCTAssertGreaterThan(lit, 1)
        XCTAssertLessThan(lit, 20)
        XCTAssertEqual(G1CanvasRenderer.encodePanelBMP(from576x136: pixels).count, 16_062)
    }
}
