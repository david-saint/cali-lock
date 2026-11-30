import SwiftUI

// MARK: - Studio light

/// "A studio, not a void": a warm radial key light behind the subject.
public struct StudioKeyLight: View {
    public var color: Color
    public var intensity: Double
    public var center: UnitPoint

    public init(color: Color = StudioPalette.keyLight, intensity: Double = 0.12, center: UnitPoint = UnitPoint(x: 0.5, y: 0.45)) {
        self.color = color
        self.intensity = intensity
        self.center = center
    }

    public var body: some View {
        GeometryReader { proxy in
            let radius = max(proxy.size.width, proxy.size.height) * 0.62
            RadialGradient(
                colors: [color.opacity(intensity), color.opacity(0)],
                center: center,
                startRadius: 0,
                endRadius: radius
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The floor pool under CALI's sneakers, tinted by phase.
public struct FloorGlow: View {
    public var color: Color
    public var intensity: Double

    public init(color: Color = StudioPalette.volt, intensity: Double = 0.28) {
        self.color = color
        self.intensity = intensity
    }

    public var body: some View {
        Ellipse()
            .fill(
                EllipticalGradient(
                    colors: [color.opacity(intensity), color.opacity(0)],
                    center: .center,
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.5
                )
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Timing strip

/// State of one bar in the work/rest timing strip.
public enum TimingBarState: Equatable, Sendable {
    case done
    case current
    case workRemaining
    case restRemaining
    /// A work bar already behind you while resting.
    case workDoneDuringRest
    /// A rest bar already behind you.
    case restDone
}

/// Pure model for the Mac's work/rest timing strip, at any bar count (30 on the wrist, 40 on the phone).
public struct TimingStripModel: Equatable, Sendable {
    public let barCount: Int
    public let workBars: Int
    public let states: [TimingBarState]

    /// - Parameters:
    ///   - barCount: Number of bars (at least 2).
    ///   - workSeconds / restSeconds: The station's planned split.
    ///   - isResting: Whether the rest interval is running.
    ///   - phaseProgress: `0...1` through the running interval.
    public init(barCount: Int, workSeconds: Int, restSeconds: Int, isResting: Bool, phaseProgress: Double) {
        let count = max(2, barCount)
        let work = max(0, workSeconds)
        let rest = max(0, restSeconds)
        let progress = phaseProgress.isFinite ? min(1, max(0, phaseProgress)) : 0
        let workBars: Int
        if rest == 0 || work + rest == 0 {
            workBars = count
        } else if work == 0 {
            workBars = 0
        } else {
            workBars = min(count - 1, max(1, Int((Double(work) / Double(work + rest) * Double(count)).rounded())))
        }
        let restBars = count - workBars
        var states: [TimingBarState] = []
        states.reserveCapacity(count)
        if !isResting {
            let done = min(workBars, Int(progress * Double(workBars)))
            for index in 0..<count {
                if index < done { states.append(.done) }
                else if index == done && done < workBars { states.append(.current) }
                else if index < workBars { states.append(.workRemaining) }
                else { states.append(.restRemaining) }
            }
        } else {
            let done = min(restBars, Int(progress * Double(restBars)))
            for index in 0..<count {
                if index < workBars { states.append(.workDoneDuringRest) }
                else if index < workBars + done { states.append(.restDone) }
                else if index == workBars + done { states.append(.current) }
                else { states.append(.restRemaining) }
            }
        }
        self.barCount = count
        self.workBars = workBars
        self.states = states
    }

    /// Colour for a bar state.
    public static func color(for state: TimingBarState) -> Color {
        switch state {
        case .done: StudioPalette.volt
        case .current: StudioPalette.bone
        case .workRemaining: StudioPalette.boneQuaternary
        case .restRemaining: StudioPalette.ember.opacity(0.20)
        case .workDoneDuringRest: StudioPalette.volt.opacity(0.34)
        case .restDone: StudioPalette.ember
        }
    }
}

/// The work/rest timing strip.
public struct TimingStrip: View {
    public var model: TimingStripModel
    public var height: CGFloat
    public var spacing: CGFloat

    public init(model: TimingStripModel, height: CGFloat = 24, spacing: CGFloat = 3) {
        self.model = model
        self.height = height
        self.spacing = spacing
    }

    public var body: some View {
        HStack(spacing: spacing) {
            ForEach(model.states.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(TimingStripModel.color(for: model.states[index]))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Capsule buttons

/// Primary agency button: bone fill, black label (or a Volt fill for the one action that starts a session).
public struct StudioPrimaryButtonStyle: ButtonStyle {
    public var fill: Color
    public var height: CGFloat

    public init(fill: Color = StudioPalette.bone, height: CGFloat = 50) {
        self.fill = fill
        self.height = height
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioType.ui(17))
            .foregroundStyle(StudioPalette.ground)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Secondary agency button: well fill or outline, bone label.
public struct StudioSecondaryButtonStyle: ButtonStyle {
    public var outlined: Bool
    public var height: CGFloat
    public var tint: Color

    public init(outlined: Bool = false, height: CGFloat = 50, tint: Color = StudioPalette.bone) {
        self.outlined = outlined
        self.height = height
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioType.ui(17))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                if outlined {
                    Capsule().strokeBorder(StudioPalette.controlBorder, lineWidth: 1.5)
                } else {
                    Capsule().fill(StudioPalette.wristWell)
                }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
