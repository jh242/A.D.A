import Foundation
import Observation

/// Minimal root container wiring the zero-polling G1 session, isolated log store,
/// and display controller. Created eagerly in `AppDelegate` so CoreBluetooth state
/// restoration never misses a background relaunch.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    let logStore: G1PacketLogStore
    let session: G1DeviceSession
    let display: G1DisplayController
    @ObservationIgnored private var started = false

    private init() {
        let logStore = G1PacketLogStore()
        let session = G1DeviceSession(logStore: logStore)
        self.logStore = logStore
        self.session = session
        self.display = G1DisplayController(session: session)
    }

    func start() {
        guard !started else { return }
        started = true
        session.start()
    }
}
