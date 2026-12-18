import CoreMotion
import Foundation

@MainActor
final class ShakeDetector {
    private let motion = CMMotionManager()
    private var gate = ShakeGate()
    private var generation = 0
    var threshold = 1.25
    var cooldown = ShakeGate.cooldown

    func start(onShake: @escaping (Double) -> Void, onUnavailable: @escaping () -> Void) {
        stop()
        guard motion.isDeviceMotionAvailable else {
            onUnavailable()
            return
        }

        let currentGeneration = generation
        motion.deviceMotionUpdateInterval = 1.0 / 80
        // Core Motion delivers the callback on the main operation queue.
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, error in
            MainActor.assumeIsolated {
                guard let self, self.generation == currentGeneration else { return }
                if error != nil {
                    self.stop()
                    onUnavailable()
                    return
                }
                guard let sample else { return }
                let a = sample.userAcceleration
                let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
                if self.gate.detect(magnitude: magnitude, at: sample.timestamp,
                                    threshold: self.threshold, cooldown: self.cooldown) { onShake(magnitude) }
            }
        }
    }

    func stop() {
        generation += 1
        motion.stopDeviceMotionUpdates()
        gate = ShakeGate()
    }
}
