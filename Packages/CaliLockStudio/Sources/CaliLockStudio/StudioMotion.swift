import SwiftUI

/// The single Studio Black motion family (mirrors the Mac's `DirectionCTheme.Motion`).
///
/// Motion happens only when the session changes. Under Reduce Motion, use ``resolved(_:reduceMotion:)`` so
/// moves become short crossfades.
public enum StudioMotion {
    /// Base spring for every state change.
    public static let base: Animation = .spring(response: 0.55, dampingFraction: 0.72)
    /// Critically damped variant for bars, rings and the edge clock (no overshoot).
    public static let settle: Animation = .spring(response: 0.55, dampingFraction: 1.0)
    /// Rep numeral roll.
    public static let repRoll: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: 0.55)
    /// Phase tint shift (Volt ↔ Ember).
    public static let tintShift: Animation = .easeInOut(duration: 0.8)
    /// Fault arrival.
    public static let faultIn: Animation = .easeOut(duration: 0.45)
    /// Rest breathing ring: inhale and exhale lengths (seconds).
    public static let breathIn: Double = 4
    public static let breathOut: Double = 6

    /// `animation`, or a 0.2 s crossfade when Reduce Motion is on.
    public static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : animation
    }
}
