import CoreLocation
import UIKit

/// A pocket wake can reuse a recent fix. It must never prompt, start a
/// background location session or wait indefinitely for a GPS fix.
@MainActor
final class ContextLocation: NSObject, @MainActor CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var pending: CheckedContinuation<CLLocation?, Never>?
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.delegate = self
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    var authorized: Bool {
        [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus)
    }

    static func usable(_ location: CLLocation, now: Date) -> Bool {
        (0...250).contains(location.horizontalAccuracy)
            && (-5...120).contains(now.timeIntervalSince(location.timestamp))
    }

    func current() async -> CLLocation? {
        guard authorized, !Task.isCancelled else { return nil }
        if let fix = manager.location, Self.usable(fix, now: Date()) { return fix }
        guard UIApplication.shared.applicationState == .active, pending == nil else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    self?.finish(nil)
                }
                manager.requestLocation()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(nil) }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last { Self.usable($0, now: Date()) })
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    private func finish(_ location: CLLocation?) {
        guard let pending else { return }
        self.pending = nil
        timeout?.cancel()
        manager.stopUpdatingLocation()
        pending.resume(returning: location)
    }
}
