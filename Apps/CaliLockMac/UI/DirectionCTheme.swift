import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Studio Black Design Tokens

/// Production SwiftUI design tokens for CaliLock's "Studio Black" surfaces.
/// Deep black ground (`#000000`) with raised `#0B0B0A` and control-fill `#131210`
/// layers, warm bone ink (`#F3EFE6`) at 100 / 66 / 42 / 16 % alphas, Volt Lime (`#D4F04C`) for work and the
/// primary accent, Ember (`#FFA24A`) for rest, and Signal Coral (`#FF5A36`) for form faults and lock warnings.
///
/// The lock overlay, menu bar popover and Preferences are always dark regardless of the system appearance.
///
/// Also hosts the three type voices (Avenir Next Condensed posters, SF Pro labels, Seravek coach voice via
/// `coach(_:weight:)`), the single motion family in ``Motion`` and the lock screen light-rig values in
/// ``StudioLight``. Everything here is nonisolated so the constants are usable in default arguments.
public enum DirectionCTheme {
    // MARK: - Studio Black Palette

    /// Deep black ground for every Studio Black canvas (`#000000`).
    public static let ground = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
    /// Raised surface: cards, drawers, popover panels (`#0B0B0A`).
    public static let raised = Color(.sRGB, red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 10.0 / 255.0, opacity: 1)
    /// Fill behind secondary buttons, rows and inset fields (`#131210`).
    public static let controlFill = Color(.sRGB, red: 19.0 / 255.0, green: 18.0 / 255.0, blue: 16.0 / 255.0, opacity: 1)
    /// Primary warm bone ink (`#F3EFE6`).
    public static let bone = Color(.sRGB, red: 243.0 / 255.0, green: 239.0 / 255.0, blue: 230.0 / 255.0, opacity: 1)
    /// Secondary bone ink (bone at 66 %).
    public static let boneSecondary = Color(.sRGB, red: 243.0 / 255.0, green: 239.0 / 255.0, blue: 230.0 / 255.0, opacity: 0.66)
    /// Tertiary bone ink (bone at 42 %).
    public static let boneTertiary = Color(.sRGB, red: 243.0 / 255.0, green: 239.0 / 255.0, blue: 230.0 / 255.0, opacity: 0.42)
    /// Quaternary bone: tracks, inactive rails, faint rules (bone at 16 %).
    public static let boneQuaternary = Color(.sRGB, red: 243.0 / 255.0, green: 239.0 / 255.0, blue: 230.0 / 255.0, opacity: 0.16)
    /// Hairline divider (`rgba(243,239,230,.12)`).
    public static let hairline = Color(.sRGB, red: 243.0 / 255.0, green: 239.0 / 255.0, blue: 230.0 / 255.0, opacity: 0.12)

    /// Volt Lime: work phase, CALI's eyes and soles, primary accent (`#D4F04C`).
    public static let volt = Color(.sRGB, red: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0, opacity: 1)
    /// Ember: rest phase key and floor light (`#FFA24A`).
    public static let ember = Color(.sRGB, red: 255.0 / 255.0, green: 162.0 / 255.0, blue: 74.0 / 255.0, opacity: 1)
    /// Signal Coral: form faults and lock warnings (`#FF5A36`).
    public static let coral = Color(.sRGB, red: 255.0 / 255.0, green: 90.0 / 255.0, blue: 54.0 / 255.0, opacity: 1)

    /// AppKit pure-black ground (sRGB `0, 0, 0, 1`) for kiosk windows, `CALayer` and `NSView` hosts.
    public static let groundNSColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    // MARK: - Phase Tint

    /// Accent tint for a lock light phase: Volt for work and the celebration, Ember for rest.
    public static func tint(for phase: LockLightPhase) -> Color {
        switch phase {
        case .work, .celebrating:
            return volt
        case .rest:
            return ember
        }
    }

    // MARK: - Typography Helpers

    private static let hasAvenirCondensedHeavy: Bool = NSFont(name: "AvenirNextCondensed-Heavy", size: 16) != nil

    /// Heavy condensed poster display font (`"AvenirNextCondensed-Heavy"` with SF Pro fallback).
    public static func displayHeavy(_ size: CGFloat) -> Font {
        if hasAvenirCondensedHeavy {
            return .custom("AvenirNextCondensed-Heavy", size: size)
        }
        return .system(size: size, weight: .heavy)
    }

    /// AppKit twin of `displayHeavy` (same face and fallback), for measuring poster text.
    static func displayHeavyNSFont(_ size: CGFloat) -> NSFont {
        NSFont(name: "AvenirNextCondensed-Heavy", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }

    /// Ink bounds of `text` set in `font` (glyph outlines, relative to the text origin and baseline). `minX` is the
    /// first glyph's side bearing: display type pads its leading edge by `-minX` so the ink, not the advance box,
    /// sits on the column edge.
    static func inkBounds(_ text: String, font: NSFont) -> CGRect {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return bounds.isNull ? .zero : bounds
    }

    /// Joins the last two words with a no-break space, so a wrapped line never ends on a single word.
    static func keepingLastWords(_ text: String) -> String {
        guard let space = text.range(of: " ", options: .backwards) else { return text }
        return text.replacingCharacters(in: space, with: "\u{00A0}")
    }

    /// Clean SF Pro body typography: labels in sentence case, `.monospacedDigit()` for counts. Nothing on these
    /// surfaces is set in SF Mono except the emergency recovery phrase (Preferences), which must be retyped exactly.
    public static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    // MARK: - Coach Voice (Seravek)

    /// Whether the Seravek family (shipped with macOS) is installed; resolved once.
    public static let isCoachFontAvailable: Bool = NSFont(name: "Seravek", size: 16) != nil

    /// Every Seravek face `coachFontName(for:)` can return, mapped to whether it resolves; resolved once.
    private static let coachFaceAvailability: [String: Bool] = {
        let faces = ["Seravek-ExtraLight", "Seravek-Light", "Seravek", "Seravek-Medium", "Seravek-Bold"]
        var availability: [String: Bool] = [:]
        for face in faces {
            availability[face] = NSFont(name: face, size: 16) != nil
        }
        return availability
    }()

    /// PostScript name of the Seravek face used for a SwiftUI weight. Seravek ships ExtraLight, Light, Regular
    /// (`"Seravek"`), Medium and Bold; there is no `"Seravek-Regular"` or `"Seravek-Semibold"`.
    public static func coachFontName(for weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin:
            return "Seravek-ExtraLight"
        case .light:
            return "Seravek-Light"
        case .medium, .semibold:
            return "Seravek-Medium"
        case .bold, .heavy, .black:
            return "Seravek-Bold"
        default:
            return "Seravek"
        }
    }

    /// Coach voice: everything the coach says (cues, fault cues, rest copy, lead lines, the menu bar sentence).
    /// Seravek at a fixed size, falling back to the system font when the face is missing.
    public static func coach(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let name = coachFontName(for: weight)
        if isCoachFontAvailable, coachFaceAvailability[name] == true {
            return .custom(name, fixedSize: size)
        }
        return .system(size: size, weight: weight)
    }

    /// AppKit coach voice with the same face mapping and an `NSFont.systemFont` fallback.
    public static func coachNSFont(_ size: CGFloat, weight: Font.Weight = .regular) -> NSFont {
        let name = coachFontName(for: weight)
        if isCoachFontAvailable, coachFaceAvailability[name] == true, let font = NSFont(name: name, size: size) {
            return font
        }
        return NSFont.systemFont(ofSize: size, weight: appKitWeight(for: weight))
    }

    private static func appKitWeight(for weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    // MARK: - Motion (one spring family)

    /// The single Studio Black motion family. Motion happens only when the session changes; nothing loops for
    /// decoration except the rest breathing ring and CALI's clip. Under Reduce Motion, moves become crossfades
    /// (see `StudioMotionPolicy`). All members are nonisolated constants, usable in default arguments.
    public enum Motion {
        /// Base spring for every state change.
        public static let base: Animation = .spring(response: 0.55, dampingFraction: 0.72)
        /// Critically damped variant for bars and lines (no overshoot).
        public static let settle: Animation = .spring(response: 0.55, dampingFraction: 1.0)
        /// Lock entrance spring; delayed per element by `entranceStagger`.
        public static let entrance: Animation = .spring(response: 0.6, dampingFraction: 0.85)
        /// Delay between staggered entrance elements (header, rail, counter, dock).
        public static let entranceStagger: Double = 0.06
        /// Distance CALI and the chrome rise during the entrance (points).
        public static let entranceRise: CGFloat = 18

        /// Kiosk window fade-in when the lock engages.
        public static let windowFadeInSeconds: TimeInterval = 0.55
        /// Kiosk window fade-out when the lock releases.
        public static let windowFadeOutSeconds: TimeInterval = 0.35

        /// Studio light colour crossfade (work, rest, celebration).
        public static let lightCrossfade: Animation = .timingCurve(0.2, 0.7, 0.2, 1, duration: 1.4)
        /// Studio light position move (key light travels to centre for the celebration).
        public static let lightMove: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: 1.1)
        /// Accent tint shift between phases.
        public static let tintShift: Animation = .easeInOut(duration: 0.8)
        /// Form fault arrival (coral angle, fault cue, edge glow).
        public static let faultIn: Animation = .easeOut(duration: 0.45)
        /// Form fault release.
        public static let faultOut: Animation = .easeInOut(duration: 0.6)
        /// Live joint-angle needle tracking.
        public static let needle: Animation = .interactiveSpring(response: 0.25)

        /// Rep numeral roll.
        public static let repRoll: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: 0.55)
        /// Peak scale of the rep numeral settle bump (7 %).
        public static let repBump: CGFloat = 1.07
        /// Coaching cue arrival.
        public static let cueIn: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: 0.6)
        /// Delay between headline lines rising in on a station change.
        public static let lineRiseStagger: Double = 0.07

        /// Rest breathing ring inhale.
        public static let breathInSeconds: Double = 4
        /// Rest breathing ring exhale.
        public static let breathOutSeconds: Double = 6
        /// Length of the final countdown with the doubled timing-bar pulse.
        public static let finalCountdownSeconds: Int = 5

        /// Length of the celebration before the kiosk unlocks; the only source of the celebration length. It outlasts the
        /// 3.84 s CALI Bleeps sound, so the closing coach line never plays over it.
        public static let celebrationSeconds: TimeInterval = 3.9
        /// Delay before confetti leaves the floor light.
        public static let confettiDelay: Double = 0.6
        /// Delay before the first stat counts up.
        public static let statsDelay: Double = 0.9
        /// Delay between consecutive stats.
        public static let statsStagger: Double = 0.11
        /// Count-up length of each stat.
        public static let countUpSeconds: Double = 1.1
    }

    // MARK: - Studio Light (lock screen light rig)

    /// Light-rig values for the lock screen ("a studio, not a void"): a warm radial key behind CALI, a floor light
    /// under the sneakers tinted by phase, film grain, a vignette and the coral fault edge. Z-order: ground, light
    /// rigs, grain, vignette, fault edge, content.
    public enum StudioLight {
        private static let warmKeyRed: Double = 255.0 / 255.0
        private static let warmKeyGreen: Double = 238.0 / 255.0
        private static let warmKeyBlue: Double = 210.0 / 255.0

        /// Radial key light colour: warm `rgb(255,238,210)` at 13 % for work, Ember at 13 % for rest,
        /// warm at 16 % for the celebration.
        public static func key(_ phase: LockLightPhase) -> Color {
            switch phase {
            case .work:
                return Color(.sRGB, red: warmKeyRed, green: warmKeyGreen, blue: warmKeyBlue, opacity: 0.13)
            case .rest:
                return Color(.sRGB, red: 255.0 / 255.0, green: 162.0 / 255.0, blue: 74.0 / 255.0, opacity: 0.13)
            case .celebrating:
                return Color(.sRGB, red: warmKeyRed, green: warmKeyGreen, blue: warmKeyBlue, opacity: 0.16)
            }
        }

        /// Floor light colour: Volt at 16 % for work, Ember at 16 % for rest, Volt at 26 % for the celebration.
        public static func floor(_ phase: LockLightPhase) -> Color {
            switch phase {
            case .work:
                return Color(.sRGB, red: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0, opacity: 0.16)
            case .rest:
                return Color(.sRGB, red: 255.0 / 255.0, green: 162.0 / 255.0, blue: 74.0 / 255.0, opacity: 0.16)
            case .celebrating:
                return Color(.sRGB, red: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0, opacity: 0.26)
            }
        }

        /// Key light ellipse radii as fractions of the stage width and height.
        public static let keyRadiusFraction = CGSize(width: 0.38, height: 0.46)
        /// Fraction of the key radius where the key light reaches transparent.
        public static let keyFalloff: Double = 0.70
        /// Floor light ellipse radii as fractions of the stage width and height.
        public static let floorRadiusFraction = CGSize(width: 0.22, height: 0.07)
        /// Fraction of the floor radius where the light reaches transparent.
        public static let floorFalloff: Double = 0.72
        /// Sneaker line inside the aspect-fit stage square (fraction of its height from the top).
        public static let floorLineFraction: CGFloat = 0.82
        /// Corner vignette colour (black at 65 %).
        public static let vignette = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.65)
        /// Film grain layer opacity.
        public static let grainOpacity: Double = 0.06
        /// Upper bound of any grain tile pixel alpha (255 × 0.06 × 0.5 ≤ 8 on bare ground).
        public static let grainMaxTileAlpha: Double = 0.5
        /// Coral inner edge glow shown during a form fault (coral at 22 %).
        public static let faultEdge = Color(.sRGB, red: 255.0 / 255.0, green: 90.0 / 255.0, blue: 54.0 / 255.0, opacity: 0.22)
        /// Scale of CALI's stage square (and the floor light radii) during the celebration.
        public static let celebrationScale: CGFloat = 1.06
        /// How far below the work stage centre CALI's celebration square is centred (points).
        public static let celebrationDrop: CGFloat = 36
    }
}

// MARK: - Testable Layout & Telemetry Calculations

/// State of a single vertical bar inside the 60-bar work/rest timing strip.
public enum TimelineBarState: String, Sendable, Equatable, Hashable {
    case done
    case current
    case workRemaining
    case restRemaining
}

/// Pure, deterministic model for the 60-bar work/rest segmented timeline strip.
public struct SixtyBarTimelineModel: Sendable, Equatable {
    public static let totalBars: Int = 60

    public let workBarCount: Int
    public let restBarCount: Int
    public let activeBarIndex: Int?
    public let states: [TimelineBarState]

    /// Whole-pixel bar geometry across `width` points at `scale` pixels per point: every bar the same whole number
    /// of pixels wide and every pitch the same, the first bar at 0. Of the pitches whose bar is 60–75 % of it, the one
    /// that leaves the fewest pixels after the last bar wins (ties: the bar nearest 70 %); any leftover stays at the end.
    /// Returns each bar's leading x and the bar width, in points.
    public static func barGeometry(width: CGFloat, scale: CGFloat, count: Int = totalBars) -> (x: [CGFloat], barWidth: CGFloat) {
        let scale = max(1, scale)
        let pixels = Int(max(0, (width * scale).rounded(.down)))
        guard count > 0, pixels >= count else { return (count > 0 ? Array(repeating: 0, count: count) : [], 0) }
        let fallbackPitch = max(1, pixels / count)
        var best = (pitch: fallbackPitch, bar: max(1, Int((CGFloat(fallbackPitch) * 0.7).rounded())), leftover: Int.max, ratioError: CGFloat.infinity)
        for pitch in max(1, pixels / count)...max(1, pixels / max(1, count - 1)) {
            let bar = min(Int((CGFloat(pitch) * 0.75).rounded(.down)), pixels - (count - 1) * pitch)
            guard bar >= Int((CGFloat(pitch) * 0.6).rounded(.up)), bar >= 1 else { continue }
            let leftover = pixels - (count - 1) * pitch - bar
            let ratioError = abs(CGFloat(bar) / CGFloat(pitch) - 0.7)
            if (leftover, ratioError) < (best.leftover, best.ratioError) {
                best = (pitch, bar, leftover, ratioError)
            }
        }
        return ((0..<count).map { CGFloat($0 * best.pitch) / scale }, CGFloat(best.bar) / scale)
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

/// Pure, deterministic model for the linear joint-angle target-range gauge.
public struct JointAngleTargetRange: Sendable, Equatable {
    public let jointLabel: String
    public let scaleMinDeg: Double
    public let scaleMaxDeg: Double
    public let targetMinDeg: Double
    public let targetMaxDeg: Double
    public let targetSubtitle: String
    /// False for cadence: the evaluator checks swing and rate, so its target values are only a nominal placement
    /// and no reading is ever "in target".
    public let hasZone: Bool

    public init(
        jointLabel: String,
        scaleMinDeg: Double,
        scaleMaxDeg: Double,
        targetMinDeg: Double,
        targetMaxDeg: Double,
        targetSubtitle: String,
        hasZone: Bool = true
    ) {
        self.jointLabel = jointLabel
        self.scaleMinDeg = scaleMinDeg
        self.scaleMaxDeg = max(scaleMinDeg + 1.0, scaleMaxDeg)
        self.targetMinDeg = targetMinDeg
        self.targetMaxDeg = max(targetMinDeg, targetMaxDeg)
        self.targetSubtitle = targetSubtitle
        self.hasZone = hasZone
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
            // The evaluator checks swing amplitude and rate, never an absolute hip zone: the caption names the
            // swing, and there is no zone (the 65° start only places the needle's resting point).
            let amp = max(25.0, spec.cadenceAmplitudeMinDeg ?? 35.0)
            let tMin = 65.0
            let tMax = min(160.0, tMin + amp)
            return JointAngleTargetRange(
                jointLabel: jointLabel,
                scaleMinDeg: 40,
                scaleMaxDeg: 170,
                targetMinDeg: tMin,
                targetMaxDeg: tMax,
                targetSubtitle: "SWING AT LEAST \(Int((spec.cadenceAmplitudeMinDeg ?? 35).rounded()))°",
                hasZone: false
            )
        }
    }

    /// Returns `true` when the range has a target zone and `angleDeg` lies cleanly within the target window.
    public func isAngleInTarget(_ angleDeg: Double) -> Bool {
        guard hasZone else { return false }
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

/// Deterministic target benchmark calculator for the hero rep/hold/cadence counter.
public enum StationHeroMetrics {
    /// Controlled ~3s-per-rep isotonic benchmark derived directly from a station's work interval.
    public static func targetRepCount(for workSeconds: Int) -> Int {
        max(6, Int((Double(max(1, workSeconds)) / 3.0).rounded()))
    }

    /// Zero-padded two-digit counter formatting (`00`, `07`, `12`) matching the condensed poster numerals.
    public static func formattedTwoDigitCount(_ value: Int) -> String {
        let clamped = max(0, value)
        return clamped < 10 ? "0\(clamped)" : "\(clamped)"
    }
}
