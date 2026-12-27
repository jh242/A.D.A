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
    let glance: GlanceSession
    let sources: ContextSources
    private let watch: WatchBridge
    @ObservationIgnored private var started = false

    private init() {
        let logStore = G1PacketLogStore()
        let session = G1DeviceSession(logStore: logStore)
        self.logStore = logStore
        self.session = session
        let display = G1DisplayController(session: session)
        let glance = GlanceSession(display: display)
        let sources = ContextSources(device: session)
        self.sources = sources
        glance.loadContext = { await sources.cardsForDisplay() }
        self.display = display
        self.glance = glance
        self.watch = WatchBridge(glance: glance)
        display.glance = glance
        session.onWearLost = { [weak display, weak glance] in
            guard let display, display.isBusy || display.activeSurface != .idle || glance?.isOpen == true else { return }
            Task { await display.clear() }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        watch.start()
        session.start()
    }
}
