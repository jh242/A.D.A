import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct GlanceRemote: App {
    @StateObject private var remote = RemoteSession()
    @State private var crown = 0.0

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(remote.status).font(.caption).multilineTextAlignment(.center)
                Button("Show cards") { remote.send(.show) }
                HStack {
                    Button("Back") { remote.send(.previous) }
                    Button("Next") { remote.send(.next) }
                        .handGestureShortcut(.primaryAction)
                }
                Button("Dismiss", role: .destructive) { remote.send(.dismiss) }
            }
            .focusable()
            .digitalCrownRotation($crown, from: -1000, through: 1000, by: 1,
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: false)
            .onChange(of: crown) { old, new in
                guard old.rounded() != new.rounded() else { return }
                remote.send(new > old ? .next : .previous)
            }
        }
    }
}

final class RemoteSession: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var status = "A.D.A"
    private var pending: UUID?

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if error != nil {
            DispatchQueue.main.async { self.status = "iPhone unavailable" }
        }
    }

    @MainActor
    func send(_ command: GlanceCommand) {
        guard pending == nil || command == .dismiss else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            status = "iPhone unavailable"
            return
        }
        let id = UUID()
        pending = id
        session.sendMessage(["command": command.rawValue]) { reply in
            let message = reply["message"] as? String ?? "No reply"
            let success = reply["success"] as? Bool == true
            Task { @MainActor in self.finish(id, message: message, success: success) }
        } errorHandler: { _ in
            Task { @MainActor in self.finish(id, message: "iPhone unavailable", success: false) }
        }
    }

    @MainActor
    private func finish(_ id: UUID, message: String, success: Bool) {
        guard id == pending else { return }
        pending = nil
        status = message
        WKInterfaceDevice.current().play(success ? .click : .failure)
    }
}
