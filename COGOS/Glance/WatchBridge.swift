import WatchConnectivity

final class WatchBridge: NSObject, WCSessionDelegate {
    private let glance: GlanceSession

    init(glance: GlanceSession) {
        self.glance = glance
        super.init()
    }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        guard let name = message["command"] as? String, let command = GlanceCommand(rawValue: name) else {
            replyHandler(["success": false, "message": "Unsupported command"])
            return
        }
        Task { @MainActor in
            let result = await glance.handle(command)
            replyHandler(["success": result.success, "message": result.message])
        }
    }
}
