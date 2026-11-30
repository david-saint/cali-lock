import CaliLockCore
import Foundation

// MARK: - Watch Screen Resolution (Coach + Pulse)

/// What the home screen shows when no session is running.
public enum WatchLinkStatus: Equatable, Sendable {
    /// A Mac is connected over the encrypted local link.
    case linked
    /// Listening on the local network; no Mac yet.
    case searching
    /// No pairing code saved, so the encrypted link can't open.
    case unpaired
    /// The listener could not start.
    case unavailable(String)
}

/// The single screen the watch shows. Resolved from manager state by ``WatchScreenResolver``, so every
/// rule about which screen wins is testable without SwiftUI.
public enum WatchScreen: Equatable, Sendable {
    /// Home (Pulse): link state, before the lock lands.
    case linked(WatchLinkStatus)
    /// The Mac's two-minute warning with the circuit choice list (Coach).
    case headsUp(WatchSessionCue)
    /// A work station: CALI, rep count, Volt edge clock.
    case work(WatchSessionCue)
    /// Rest: Ember edge, the next station previewed.
    case rest(WatchSessionCue)
    /// A workout with no live Mac cues: the wrist counts cadence.
    case watchOnly
    /// The band needs moving before the heart rate can be trusted.
    case fitCheck(WristPlacementReminder)
    /// The verified finish (Pulse proof).
    case proof(WatchSessionCue)

    /// Stable identity for transitions (cues inside the same stage don't re-animate the whole screen).
    public var kind: String {
        switch self {
        case .linked: return "linked"
        case .headsUp: return "headsUp"
        case .work: return "work"
        case .rest: return "rest"
        case .watchOnly: return "watchOnly"
        case .fitCheck: return "fitCheck"
        case .proof: return "proof"
        }
    }
}

public struct WatchScreenInput: Equatable, Sendable {
    public var phase: WatchWorkoutPhase
    public var route: WatchTransportRoute
    public var isPaired: Bool
    public var cue: WatchSessionCue?
    public var cueReceivedAt: TimeInterval?
    public var reminder: WristPlacementReminder?
    public var now: TimeInterval

    public init(
        phase: WatchWorkoutPhase,
        route: WatchTransportRoute,
        isPaired: Bool,
        cue: WatchSessionCue? = nil,
        cueReceivedAt: TimeInterval? = nil,
        reminder: WristPlacementReminder? = nil,
        now: TimeInterval
    ) {
        self.phase = phase
        self.route = route
        self.isPaired = isPaired
        self.cue = cue
        self.cueReceivedAt = cueReceivedAt
        self.reminder = reminder
        self.now = now
    }
}

public enum WatchScreenResolver {
    /// The Mac re-sends the current cue at least every 5 s; three missed cues means it's gone.
    public static let liveCueMaxAgeSeconds: TimeInterval = 15
    /// The proof screen stays up this long unless the person dismisses it.
    public static let proofMaxAgeSeconds: TimeInterval = 600

    public static func resolve(_ input: WatchScreenInput) -> WatchScreen {
        if input.phase.isActive, let reminder = input.reminder {
            return .fitCheck(reminder)
        }

        if let cue = liveCue(input) {
            switch cue.stage {
            case .headsUp: return .headsUp(cue)
            case .work: return .work(cue)
            case .rest: return .rest(cue)
            case .finish: return .proof(cue)
            case .idle: break
            }
        }

        if input.phase.isActive {
            return .watchOnly
        }
        return .linked(linkStatus(route: input.route, isPaired: input.isPaired))
    }

    /// The cue still worth showing, or `nil` when it's stale or the link is down.
    public static func liveCue(_ input: WatchScreenInput) -> WatchSessionCue? {
        guard let cue = input.cue, let receivedAt = input.cueReceivedAt else { return nil }
        let age = input.now - receivedAt
        guard age.isFinite, age >= -1 else { return nil }
        if cue.stage == .finish {
            return age <= proofMaxAgeSeconds ? cue : nil
        }
        guard input.route.isDirectLAN, age <= liveCueMaxAgeSeconds else { return nil }
        return cue
    }

    public static func linkStatus(route: WatchTransportRoute, isPaired: Bool) -> WatchLinkStatus {
        if route.isDirectLAN { return .linked }
        guard isPaired else { return .unpaired }
        if case .failed(let message) = route { return .unavailable(message) }
        return .searching
    }

    /// Seconds left in the cue's phase, counted down locally between cues.
    public static func secondsRemaining(for cue: WatchSessionCue, receivedAt: TimeInterval?, now: TimeInterval) -> Double {
        let elapsed = max(0, now - (receivedAt ?? now))
        let remaining = cue.secondsRemaining - elapsed
        return remaining.isFinite ? max(0, remaining) : 0
    }

    /// Fraction of the phase still to run (the edge clock drains), in 0...1.
    public static func edgeRemaining(for cue: WatchSessionCue, receivedAt: TimeInterval?, now: TimeInterval) -> Double {
        guard cue.phaseDurationSeconds > 0 else { return 0 }
        let remaining = secondsRemaining(for: cue, receivedAt: receivedAt, now: now)
        return min(1, max(0, remaining / cue.phaseDurationSeconds))
    }

    /// `1:48`, `0:22`: whole seconds, rounded up so `0:00` only shows at the very end.
    public static func clockText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
