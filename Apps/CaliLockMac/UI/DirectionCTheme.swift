import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Direction C — Mirror Design System Tokens

/// Production SwiftUI design tokens resolved losslessly from Direction C — Mirror (`calilock-dir-c-mirror`).
/// Kinetic sports-poster polarity on near-black (`#0B0B0A`) with Volt Lime (`#D4F04C`) primary accent,
/// Signal Coral (`#FF5A36`) form-fault / emergency accent, and adaptive Light-mode variants for
/// native macOS MenuBar and Preferences surfaces.
public enum DirectionCTheme {
    // MARK: - Layer 2 Resolved Numeric & Layout Tokens

    /// Resolved `--agd-display-weight: 800`.
    public static let displayWeight: Int = 800
    /// Resolved `--agd-type-scale: 1.0`.
    public static let typeScale: CGFloat = 1.0
    /// Resolved `--agd-figure: 1.0`.
    public static let figureOpacity: Double = 1.0
    /// Resolved `--agd-rail-names: block`.
    public static let showRailNames: Bool = true

    // MARK: - Dark Poster Core Palette

    /// Near-black primary canvas (`--cc-bg: #0B0B0A`).
    public static let background = Color(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 10.0 / 255.0)
    /// Elevated companion / drawer surface (`#161614`).
    public static let elevatedSurface = Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 20.0 / 255.0)
    /// Interactive control well (`#1F1F1C`).
    public static let controlWell = Color(red: 31.0 / 255.0, green: 31.0 / 255.0, blue: 28.0 / 255.0)
    /// Primary warm bone ink (`--cc-bone: #F2F0EA`).
    public static let bone = Color(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0)
    /// Secondary warm grey (`--cc-d1: #A3A097`).
    public static let secondaryText = Color(red: 163.0 / 255.0, green: 160.0 / 255.0, blue: 151.0 / 255.0)
    /// Tertiary muted stone (`--cc-d2: #67645D`).
    public static let tertiaryText = Color(red: 103.0 / 255.0, green: 100.0 / 255.0, blue: 93.0 / 255.0)
    /// Track / inactive rail bar (`--cc-d3: #2E2D2A`).
    public static let track = Color(red: 46.0 / 255.0, green: 45.0 / 255.0, blue: 42.0 / 255.0)
    /// Hairline divider (`--cc-line: rgba(242,240,234,0.12)`).
    public static let hairline = Color(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0).opacity(0.12)
    /// High-contrast agency control border (`rgba(242,240,234,0.30)`).
    public static let controlBorder = Color(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0).opacity(0.30)

    /// Primary kinetic Volt Lime accent (`--agd-accent: #D4F04C`).
    public static let accent = Color(red: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0)
    /// Caution / form-fault / emergency Signal Coral accent (`#FF5A36`).
    public static let caution = Color(red: 255.0 / 255.0, green: 90.0 / 255.0, blue: 54.0 / 255.0)

    /// AppKit near-black background matching `#0B0B0A` for `CALayer` / `NSView` hosts.
    public static let backgroundNSColor = NSColor(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 10.0 / 255.0, alpha: 1.0)

    // MARK: - Adaptive Light / Dark Tokens (MenuBar & Preferences)

    /// Adaptive Direction C accent: Volt Lime `#D4F04C` in Dark mode, deep olive-moss `#3D6E1C` in Light mode.
    public static let adaptiveAccent = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0, alpha: 1.0)
                : NSColor(red: 61.0 / 255.0, green: 110.0 / 255.0, blue: 28.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive caution accent: Signal Coral `#FF5A36` in Dark mode, deep vermilion `#C43C1F` in Light mode.
    public static let adaptiveCaution = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 255.0 / 255.0, green: 90.0 / 255.0, blue: 54.0 / 255.0, alpha: 1.0)
                : NSColor(red: 196.0 / 255.0, green: 60.0 / 255.0, blue: 31.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive companion popover canvas: `#161614` in Dark mode, warm alabaster `#F8F7F3` in Light mode.
    public static let adaptiveCompanionBackground = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
                : NSColor(red: 248.0 / 255.0, green: 247.0 / 255.0, blue: 243.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive subtle surface well for secondary buttons & rows.
    public static let adaptiveSurfaceWell = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 31.0 / 255.0, green: 31.0 / 255.0, blue: 28.0 / 255.0, alpha: 1.0)
                : NSColor(red: 238.0 / 255.0, green: 236.0 / 255.0, blue: 229.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive primary ink (`#F2F0EA` dark, `#141412` light).
    public static let adaptivePrimaryText = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0, alpha: 1.0)
                : NSColor(red: 20.0 / 255.0, green: 20.0 / 255.0, blue: 18.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive secondary ink (`#A3A097` dark, `#55524B` light).
    public static let adaptiveSecondaryText = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 163.0 / 255.0, green: 160.0 / 255.0, blue: 151.0 / 255.0, alpha: 1.0)
                : NSColor(red: 85.0 / 255.0, green: 82.0 / 255.0, blue: 75.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive tertiary ink (`#67645D` dark, `#7A766E` light).
    public static let adaptiveTertiaryText = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 103.0 / 255.0, green: 100.0 / 255.0, blue: 93.0 / 255.0, alpha: 1.0)
                : NSColor(red: 122.0 / 255.0, green: 118.0 / 255.0, blue: 110.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive progress track (`#2E2D2A` dark, `#DCD9D0` light).
    public static let adaptiveTrack = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 46.0 / 255.0, green: 45.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0)
                : NSColor(red: 220.0 / 255.0, green: 217.0 / 255.0, blue: 208.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive crisp hairline border.
    public static let adaptiveHairline = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0, alpha: 0.14)
                : NSColor(red: 20.0 / 255.0, green: 20.0 / 255.0, blue: 18.0 / 255.0, alpha: 0.14)
        }
    )

    /// Adaptive primary inverted button fill (`#F2F0EA` dark, `#141412` light).
    public static let adaptivePrimaryButtonFill = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 242.0 / 255.0, green: 240.0 / 255.0, blue: 234.0 / 255.0, alpha: 1.0)
                : NSColor(red: 20.0 / 255.0, green: 20.0 / 255.0, blue: 18.0 / 255.0, alpha: 1.0)
        }
    )

    /// Adaptive primary inverted button foreground (`#0B0B0A` dark, `#F8F7F3` light).
    public static let adaptivePrimaryButtonLabel = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 10.0 / 255.0, alpha: 1.0)
                : NSColor(red: 248.0 / 255.0, green: 247.0 / 255.0, blue: 243.0 / 255.0, alpha: 1.0)
        }
    )

    // MARK: - Typography Helpers

    private static let hasAvenirCondensedHeavy: Bool = NSFont(name: "AvenirNextCondensed-Heavy", size: 16) != nil
    private static let hasAvenirCondensedBold: Bool = NSFont(name: "AvenirNextCondensed-Bold", size: 16) != nil
    private static let hasAvenirCondensedDemi: Bool = NSFont(name: "AvenirNextCondensed-DemiBold", size: 16) != nil

    /// Heavy condensed poster display font (`--agd-display-weight: 800`, `"AvenirNextCondensed-Heavy"` with SF Pro fallback).
    public static func displayHeavy(_ size: CGFloat) -> Font {
        let scaled = size * typeScale
        if hasAvenirCondensedHeavy {
            return .custom("AvenirNextCondensed-Heavy", size: scaled)
        }
        return .system(size: scaled, weight: .heavy)
    }

    /// Bold condensed display font (`"AvenirNextCondensed-Bold"` with SF Pro fallback).
    public static func displayBold(_ size: CGFloat) -> Font {
        let scaled = size * typeScale
        if hasAvenirCondensedBold {
            return .custom("AvenirNextCondensed-Bold", size: scaled)
        }
        return .system(size: scaled, weight: .bold)
    }

    /// Demi-bold condensed display font (`"AvenirNextCondensed-DemiBold"` with SF Pro fallback).
    public static func displayDemi(_ size: CGFloat) -> Font {
        let scaled = size * typeScale
        if hasAvenirCondensedDemi {
            return .custom("AvenirNextCondensed-DemiBold", size: scaled)
        }
        return .system(size: scaled, weight: .semibold)
    }

    /// Clean SF Pro body typography.
    public static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// SF Mono tabular typography for biomechanical labels, angles, and keycaps.
    public static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Testable Direction C Layout & Telemetry Calculations

/// State of a single vertical bar inside Direction C's 60-bar work/rest timing strip.
public enum TimelineBarState: String, Sendable, Equatable, Hashable {
    case done
    case current
    case workRemaining
    case restRemaining
}

/// Pure, deterministic model for Direction C's 60-bar work/rest segmented timeline strip.
public struct SixtyBarTimelineModel: Sendable, Equatable {
    public static let totalBars: Int = 60

    public let workBarCount: Int
    public let restBarCount: Int
    public let activeBarIndex: Int?
    public let states: [TimelineBarState]

    /// Fraction (`0...1`) along the strip width where the Rest segment begins.
    public var restSplitFraction: Double {
        Double(workBarCount) / Double(Self.totalBars)
    }

    /// Computes exact 60-bar segment states for a station's work/rest schedule and current progress.
    ///
    /// - Parameters:
    ///   - workSeconds: Total planned work duration for the active station.
    ///   - restSeconds: Total planned rest duration for the active station.
    ///   - phase: Current `.work` or `.rest` phase.
    ///   - phaseProgress: Clamped progress (`0...1`) within the active phase (`0` at start, `1` at completion).
    public init(
        workSeconds: Int,
        restSeconds: Int,
        phase: StationPhase,
        phaseProgress: Double
    ) {
        let safeWork = max(0, workSeconds)
        let safeRest = max(0, restSeconds)
        let clampedProgress: Double = phaseProgress.isFinite
            ? min(1.0, max(0.0, phaseProgress))
            : 0.0

        let computedWorkBars: Int
        if safeWork == 0 && safeRest == 0 {
            computedWorkBars = Self.totalBars
        } else if safeRest == 0 {
            computedWorkBars = Self.totalBars
        } else if safeWork == 0 {
            computedWorkBars = 0
        } else {
            let ratio = Double(safeWork) / Double(safeWork + safeRest)
            computedWorkBars = min(Self.totalBars - 1, max(1, Int((ratio * Double(Self.totalBars)).rounded())))
        }

        let computedRestBars = Self.totalBars - computedWorkBars
        self.workBarCount = computedWorkBars
        self.restBarCount = computedRestBars

        var barStates: [TimelineBarState] = []
        barStates.reserveCapacity(Self.totalBars)

        let activeIdx: Int?
        switch phase {
        case .work:
            let completedWork = min(computedWorkBars, Int(floor(clampedProgress * Double(computedWorkBars))))
            activeIdx = completedWork < computedWorkBars ? completedWork : nil

            for index in 0..<Self.totalBars {
                if index < completedWork {
                    barStates.append(.done)
                } else if index == activeIdx {
                    barStates.append(.current)
                } else if index < computedWorkBars {
                    barStates.append(.workRemaining)
                } else {
                    barStates.append(.restRemaining)
                }
            }

        case .rest:
            let completedRest = min(computedRestBars, Int(floor(clampedProgress * Double(computedRestBars))))
            let totalCompleted = computedWorkBars + completedRest
            activeIdx = totalCompleted < Self.totalBars ? totalCompleted : nil

            for index in 0..<Self.totalBars {
                if index < totalCompleted {
                    barStates.append(.done)
                } else if index == activeIdx {
                    barStates.append(.current)
                } else {
                    barStates.append(.restRemaining)
                }
            }
        }

        self.activeBarIndex = activeIdx
        self.states = barStates
    }
}

/// Pure, deterministic model for Direction C's linear joint-angle target-range gauge.
public struct JointAngleTargetRange: Sendable, Equatable {
    public let jointLabel: String
    public let scaleMinDeg: Double
    public let scaleMaxDeg: Double
    public let targetMinDeg: Double
    public let targetMaxDeg: Double
    public let targetSubtitle: String

    public init(
        jointLabel: String,
        scaleMinDeg: Double,
        scaleMaxDeg: Double,
        targetMinDeg: Double,
        targetMaxDeg: Double,
        targetSubtitle: String
    ) {
        self.jointLabel = jointLabel
        self.scaleMinDeg = scaleMinDeg
        self.scaleMaxDeg = max(scaleMinDeg + 1.0, scaleMaxDeg)
        self.targetMinDeg = targetMinDeg
        self.targetMaxDeg = max(targetMinDeg, targetMaxDeg)
        self.targetSubtitle = targetSubtitle
    }

    /// Derives a clean ruler scale and target zone directly from an exercise's `VisionPoseSpec`.
    public static func from(spec: VisionPoseSpec?) -> JointAngleTargetRange {
        guard let spec else {
            return JointAngleTargetRange(
                jointLabel: "JOINT ANGLE",
                scaleMinDeg: 60,
                scaleMaxDeg: 180,
                targetMinDeg: 85,
                targetMaxDeg: 105,
                targetSubtitle: "TARGET 85–105°"
            )
        }

        let vertexJoint = spec.primaryTriplet.count >= 2 ? spec.primaryTriplet[1] : nil
        let jointLabel: String = switch vertexJoint {
        case .knee: "KNEE ANGLE"
        case .elbow: "ELBOW ANGLE"
        case .hip: "HIP ANGLE"
        case .shoulder: "SHOULDER ANGLE"
        case .ankle: "ANKLE ANGLE"
        case .wrist: "WRIST ANGLE"
        default: "JOINT ANGLE"
        }

        switch spec.trackingMode {
        case .isometricHold:
            let rawMin = spec.holdMinValidDeg ?? 160
            let rawMax = spec.holdMaxValidDeg ?? 185
            let tMin = min(rawMin, rawMax)
            let tMax = max(rawMin, rawMax)
            let sMin = max(0.0, floor((tMin - 20.0) / 10.0) * 10.0)
            let sMax = min(200.0, ceil((tMax + 15.0) / 10.0) * 10.0)
            return JointAngleTargetRange(
                jointLabel: jointLabel,
                scaleMinDeg: sMin,
                scaleMaxDeg: max(sMin + 20.0, sMax),
                targetMinDeg: tMin,
                targetMaxDeg: tMax,
                targetSubtitle: "TARGET \(Int(tMin.rounded()))–\(Int(tMax.rounded()))°"
            )

        case .isotonicRep:
            let down = spec.downThresholdDeg ?? 95
            let hyst = max(10.0, spec.hysteresisDeg ?? 10)
            let span = max(15.0, hyst)
            let tMin = max(0.0, down - span)
            let tMax = down
            let sMin = max(0.0, floor((tMin - 25.0) / 10.0) * 10.0)
            let sMax = min(180.0, ceil((tMax + 20.0) / 10.0) * 10.0)
            return JointAngleTargetRange(
                jointLabel: jointLabel,
                scaleMinDeg: sMin,
                scaleMaxDeg: max(sMin + 20.0, sMax),
                targetMinDeg: tMin,
                targetMaxDeg: tMax,
                targetSubtitle: "TARGET \(Int(tMin.rounded()))–\(Int(tMax.rounded()))°"
            )

        case .rhythmicCadence:
            let amp = max(25.0, spec.cadenceAmplitudeMinDeg ?? 35.0)
            let tMin = 65.0
            let tMax = min(160.0, tMin + amp)
            let cpm = Int((spec.targetCadenceCyclesPerMin ?? 60.0).rounded())
            return JointAngleTargetRange(
                jointLabel: jointLabel,
                scaleMinDeg: 40,
                scaleMaxDeg: 170,
                targetMinDeg: tMin,
                targetMaxDeg: tMax,
                targetSubtitle: "CADENCE · TARGET \(cpm) CPM"
            )
        }
    }

    /// Normalizes an angle in degrees onto the gauge's `0...1` horizontal coordinate range.
    public func normalizedPosition(for angleDeg: Double) -> Double {
        guard angleDeg.isFinite else { return 0.5 }
        let span = max(1.0, scaleMaxDeg - scaleMinDeg)
        return min(1.0, max(0.0, (angleDeg - scaleMinDeg) / span))
    }

    /// Normalized start (`0...1`) of the shaded target zone bar.
    public var normalizedTargetStart: Double {
        normalizedPosition(for: targetMinDeg)
    }

    /// Normalized width (`0...1`) of the shaded target zone bar.
    public var normalizedTargetWidth: Double {
        max(0.04, normalizedPosition(for: targetMaxDeg) - normalizedTargetStart)
    }

    /// Returns `true` when `angleDeg` lies cleanly within the target window.
    public func isAngleInTarget(_ angleDeg: Double) -> Bool {
        guard angleDeg.isFinite else { return false }
        return angleDeg >= targetMinDeg && angleDeg <= targetMaxDeg
    }
}

/// Pure, deterministic model for the live Watch / Pose hybrid fusion blend bar (`W38 · P62`).
public struct SensorBlendRatio: Sendable, Equatable {
    public let watchPercent: Int
    public let posePercent: Int
    public let isDegradedOffline: Bool

    public var watchFraction: Double {
        Double(watchPercent) / 100.0
    }

    public var poseFraction: Double {
        Double(posePercent) / 100.0
    }

    public var compactLabel: String {
        if isDegradedOffline {
            return "OFFLINE"
        }
        return "W\(watchPercent) · P\(posePercent)"
    }

    /// Computes live integer percentages summing to 100 from the active `FusionSnapshot`,
    /// falling back to the exercise's calibrated `WatchBiometricSpec` before the first frame arrives.
    public static func compute(
        snapshot: FusionSnapshot?,
        exercise: ExerciseSpec?
    ) -> SensorBlendRatio {
        if let snapshot {
            if snapshot.sensorMode == .degradedUnavailable {
                return SensorBlendRatio(watchPercent: 0, posePercent: 0, isDegradedOffline: true)
            }
            return normalized(
                watchWeight: snapshot.effectiveWatchWeight,
                poseWeight: snapshot.effectivePoseWeight
            )
        }

        if let watchSpec = exercise?.watchSpec {
            return normalized(
                watchWeight: watchSpec.watchWeight,
                poseWeight: watchSpec.poseWeight
            )
        }

        return SensorBlendRatio(watchPercent: 30, posePercent: 70, isDegradedOffline: false)
    }

    /// Normalizes raw non-negative weights into integer percentages guaranteed to sum to `100`.
    public static func normalized(watchWeight: Double, poseWeight: Double) -> SensorBlendRatio {
        let safeW = watchWeight.isFinite ? max(0.0, watchWeight) : 0.0
        let safeP = poseWeight.isFinite ? max(0.0, poseWeight) : 0.0
        let total = safeW + safeP
        guard total > 0 else {
            return SensorBlendRatio(watchPercent: 0, posePercent: 0, isDegradedOffline: true)
        }
        let watchPct = min(100, max(0, Int(((safeW / total) * 100.0).rounded())))
        let posePct = 100 - watchPct
        return SensorBlendRatio(watchPercent: watchPct, posePercent: posePct, isDegradedOffline: false)
    }
}

/// Deterministic helper computing how many of the 15 radial ticks are illuminated on the emergency escape ring.
public enum EmergencyHoldRingMetrics {
    public static let totalTicks: Int = 15

    public static func litTickCount(for progress: EmergencyEscapeProgress) -> Int {
        guard progress.isHolding || progress.elapsedSeconds > 0 || progress.triggered else {
            return 0
        }
        if progress.triggered || progress.fractionComplete >= 1.0 {
            return totalTicks
        }
        let scaled = Int(ceil(progress.fractionComplete * Double(totalTicks)))
        return min(totalTicks, max(1, scaled))
    }
}

/// Deterministic target benchmark calculator for Direction C's hero rep/hold/cadence counter.
public enum StationHeroMetrics {
    /// Controlled ~3s-per-rep isotonic benchmark derived directly from a station's work interval.
    public static func targetRepCount(for workSeconds: Int) -> Int {
        max(6, Int((Double(max(1, workSeconds)) / 3.0).rounded()))
    }

    /// Zero-padded two-digit counter formatting (`00`, `07`, `12`) matching Direction C's condensed poster numerals.
    public static func formattedTwoDigitCount(_ value: Int) -> String {
        let clamped = max(0, value)
        return clamped < 10 ? "0\(clamped)" : "\(clamped)"
    }
}
