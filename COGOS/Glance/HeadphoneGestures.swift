import CoreMotion
import Foundation

/// A deliberate excursion and return, not a sustained head tilt. Angles are radians.
struct HeadGestureDetector {
    private var origin: (pitch: Double, yaw: Double)?
    private var departure: (time: TimeInterval, command: GlanceCommand)?
    private var cooldown = 0.0
    private var lastSample: TimeInterval?

    mutating func sample(pitch: Double, yaw: Double, at time: TimeInterval) -> GlanceCommand? {
        guard time >= cooldown else { return nil }
        defer { lastSample = time }
        guard let origin, let lastSample, (0...0.25).contains(time - lastSample) else {
            self.origin = (pitch, yaw)
            departure = nil
            return nil
        }
        let dy = abs(atan2(sin(yaw - origin.yaw), cos(yaw - origin.yaw)))
        let dp = abs(pitch - origin.pitch)
        if let departure {
            let elapsed = time - departure.time
            if elapsed > 0.75 {
                self.origin = (pitch, yaw)
                self.departure = nil
            } else if dp < 0.10 && dy < 0.12 {
                self.departure = nil
                guard elapsed >= 0.09 else { return nil }
                cooldown = time + 0.85
                self.origin = nil
                return departure.command
            }
        } else if dp > 0.24 && dy < 0.16 {
            departure = (time, .next)
        } else if dy > 0.36 && dp < 0.15 {
            departure = (time, .dismiss)
        } else {
            // Slowly follow the wearer's neutral orientation while walking.
            let fraction = (time - lastSample) * 1.5
            let yawDelta = atan2(sin(yaw - origin.yaw), cos(yaw - origin.yaw))
            self.origin = (origin.pitch + (pitch - origin.pitch) * fraction, origin.yaw + yawDelta * fraction)
        }
        return nil
    }
}

@MainActor
final class HeadphoneGestures {
    private var manager: CMHeadphoneMotionManager?
    private var generation = UUID()

    func start(_ action: @escaping (GlanceCommand) -> Void) -> Bool {
        let manager = CMHeadphoneMotionManager()
        guard manager.isDeviceMotionAvailable else { return false }
        self.manager = manager
        let token = generation
        var detector = HeadGestureDetector()
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            guard let self, token == self.generation else { return }
            if error != nil { self.stop(); return }
            guard let motion,
                  let command = detector.sample(pitch: motion.attitude.pitch, yaw: motion.attitude.yaw,
                                                at: motion.timestamp) else { return }
            action(command)
        }
        return true
    }

    func stop() {
        generation = UUID()
        manager?.stopDeviceMotionUpdates()
        manager = nil
    }
}
