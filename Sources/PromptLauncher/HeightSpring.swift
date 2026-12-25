import Foundation

/// A critically damped spring: gets to its target fast, without overshooting, and stays smooth when the target
/// moves on the way, as it does while an answer streams in.
struct HeightSpring {
    private(set) var value: Double
    private(set) var velocity = 0.0
    var target: Double
    /// Roughly how long a change takes, in seconds.
    static let response = 0.3

    init(_ value: Double) {
        self.value = value
        target = value
    }

    var isSettled: Bool { value == target && velocity == 0 }

    mutating func jump() {
        value = target
        velocity = 0
    }

    mutating func step(_ dt: Double) {
        let omega = 2 * Double.pi / Self.response
        let distance = value - target
        let c = velocity + omega * distance
        let decay = exp(-omega * dt)
        value = target + (distance + c * dt) * decay
        velocity = (velocity - omega * c * dt) * decay
        if abs(value - target) < 0.25, abs(velocity) < 4 { jump() }
    }
}
