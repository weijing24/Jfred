import Foundation

/// The modifier key a double-tap listens for, and the action it runs.
public enum DoubleTapModifier: String, Codable, CaseIterable, Sendable {
    case none
    case command
    case option
    case control
    case shift
}

public enum DoubleTapAction: String, Codable, CaseIterable, Sendable {
    case launcher
    case clipboard
    case snippets
}

/// Fires once when `target` is tapped twice by itself.
///
/// A tap is a press and release of only that modifier, held no longer than
/// `holdLimit`. The second press has to start within `threshold` of the first
/// release. Another modifier, a key down, or a hold longer than `holdLimit`
/// cancels the sequence.
public struct ModifierDoubleTapDetector: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case firstDown(TimeInterval)
        case firstUp(TimeInterval)
        case secondDown(TimeInterval)
    }

    public var target: DoubleTapModifier
    public var threshold: TimeInterval
    public var holdLimit: TimeInterval
    public private(set) var phase: Phase

    public init(target: DoubleTapModifier, threshold: TimeInterval = 0.35, holdLimit: TimeInterval = 0.3) {
        self.target = target
        self.threshold = threshold
        self.holdLimit = holdLimit
        self.phase = .idle
    }

    /// Returns true when this release completes a clean double-tap.
    public mutating func flagsChanged(modifiers: Set<DoubleTapModifier>, timestamp: TimeInterval) -> Bool {
        let pressed = modifiers.subtracting([.none])
        guard target != .none else {
            phase = .idle
            return false
        }
        if pressed.contains(where: { $0 != target }) {
            phase = .idle
            return false
        }
        let epsilon: TimeInterval = 1e-9
        if pressed.contains(target) {
            switch phase {
            case .firstDown, .secondDown:
                break
            case .firstUp(let upAt) where timestamp >= upAt && timestamp - upAt <= threshold + epsilon:
                phase = .secondDown(timestamp)
            default:
                phase = .firstDown(timestamp)
            }
            return false
        }
        switch phase {
        case .firstDown(let downAt):
            if timestamp < downAt || timestamp - downAt > holdLimit + epsilon {
                phase = .idle
            } else {
                phase = .firstUp(timestamp)
            }
            return false
        case .secondDown(let downAt):
            if timestamp < downAt || timestamp - downAt > holdLimit + epsilon {
                phase = .idle
                return false
            }
            phase = .idle
            return true
        case .idle, .firstUp:
            phase = .idle
            return false
        }
    }

    /// A non-modifier key cancels a tap that is in progress.
    public mutating func keyDown(timestamp: TimeInterval) -> Bool {
        _ = timestamp
        phase = .idle
        return false
    }
}
