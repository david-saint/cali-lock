import Foundation
import SwiftUI

// MARK: - Studio Black Lock Light Phase

/// Which light the lock screen studio is in. Drives the key and floor light colours
/// (`DirectionCTheme.StudioLight`) and the accent tint (`DirectionCTheme.tint(for:)`).
public enum LockLightPhase: String, Sendable, Equatable, CaseIterable {
    /// Work: warm key light, Volt floor light.
    case work
    /// Rest: Ember key light and floor glow, CALI dimmed.
    case rest
    /// Celebration before the kiosk unlocks: brighter warm key, stronger Volt floor.
    case celebrating

    /// Resolves the light phase for a station phase; the celebration always wins.
    public static func resolve(stationPhase: StationPhase, isCelebrating: Bool) -> LockLightPhase {
        if isCelebrating {
            return .celebrating
        }
        switch stationPhase {
        case .work:
            return .work
        case .rest:
            return .rest
        }
    }
}

// MARK: - Studio Motion Policy

/// How Studio Black surfaces animate. Injected through `EnvironmentValues.studioMotionPolicy`.
///
/// - `automatic`: follow the system Reduce Motion setting.
/// - `full`: springs, moves and staggers.
/// - `reduced`: crossfades instead of moves (Reduce Motion).
/// - `frozen(referenceDate:)`: every element at its settled pose, `TimelineView` content drawn at
///   `referenceDate` (deterministic snapshots).
public enum StudioMotionPolicy: Sendable, Equatable {
    case automatic
    case full
    case reduced
    case frozen(referenceDate: Date)

    /// Resolves the policy against the system Reduce Motion setting
    /// (`automatic` becomes `reduced` when Reduce Motion is on, otherwise `full`).
    public func resolved(systemReduceMotion: Bool) -> ResolvedStudioMotion {
        switch self {
        case .automatic:
            return systemReduceMotion ? .reduced : .full
        case .full:
            return .full
        case .reduced:
            return .reduced
        case .frozen(let referenceDate):
            return .frozen(referenceDate: referenceDate)
        }
    }
}

/// A `StudioMotionPolicy` after resolving `automatic` against the system setting.
public enum ResolvedStudioMotion: Sendable, Equatable {
    case full
    case reduced
    case frozen(referenceDate: Date)

    /// Whether anything animates at all (false only when frozen).
    public var animates: Bool {
        switch self {
        case .full, .reduced:
            return true
        case .frozen:
            return false
        }
    }

    /// Whether elements may move, scale or travel (true only for `full`; `reduced` crossfades instead).
    public var allowsMovement: Bool {
        switch self {
        case .full:
            return true
        case .reduced, .frozen:
            return false
        }
    }

    /// The reference date frozen content is drawn at, if frozen.
    public var frozenDate: Date? {
        switch self {
        case .frozen(let referenceDate):
            return referenceDate
        case .full, .reduced:
            return nil
        }
    }
}

// MARK: - Environment

public extension EnvironmentValues {
    /// Motion policy for Studio Black surfaces (lock overlay, menu bar). Defaults to `automatic`.
    @Entry var studioMotionPolicy: StudioMotionPolicy = .automatic
}
