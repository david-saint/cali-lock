import CaliLockCore
import SwiftUI

// MARK: - Secondary display lock

/// The black lock window on secondary displays during a session; shows the victory headline during the celebration and
/// skips to the unlock on a click.
public struct SecondaryDisplayLockView: View {
    private let coordinator: AppSessionCoordinator?

    @Environment(\.studioMotionPolicy) private var motionPolicy
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    public init(coordinator: AppSessionCoordinator?) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let motion = motionPolicy.resolved(systemReduceMotion: systemReduceMotion)
        let victory = coordinator.flatMap {
            VictoryPresentation.celebration(current: $0.celebration, last: $0.lastCelebration, isLocked: $0.isLocked)
        }
        let lightPhase = LockLightPhase.resolve(
            stationPhase: coordinator?.stationPhase ?? .work,
            isCelebrating: victory != nil
        )
        let tint = DirectionCTheme.tint(for: lightPhase)

        GeometryReader { proxy in
            let size = proxy.size
            let light = StudioLightGeometry(
                keyCenter: CGPoint(x: size.width / 2, y: size.height * 0.48),
                keyRadii: CGSize(
                    width: size.width * DirectionCTheme.StudioLight.keyRadiusFraction.width,
                    height: size.height * DirectionCTheme.StudioLight.keyRadiusFraction.height
                ),
                floorCenter: CGPoint(x: size.width / 2, y: size.height * 0.48),
                floorRadii: .zero
            )
            ZStack {
                StudioLightView(phase: lightPhase, geometry: light, isLit: true, motion: motion)

                if let victory {
                    VStack(spacing: 16) {
                        Text(VictoryCopy.headline(victory))
                            .font(DirectionCTheme.coach(44, weight: .medium))
                            .foregroundStyle(DirectionCTheme.bone)
                        Text(VictoryCopy.subline)
                            .font(DirectionCTheme.body(14, weight: .medium))
                            .foregroundStyle(DirectionCTheme.boneSecondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(48)
                    .transition(.opacity)
                } else {
                    SecondaryDisplaySessionContent(coordinator: coordinator, tint: tint, motion: motion)
                        .padding(48)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(motion.animates ? .easeInOut(duration: 0.6) : nil, value: victory != nil)
        }
        .background(DirectionCTheme.ground.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture {
            if victory != nil {
                coordinator?.skipCelebration()
            }
        }
        .environment(\.lockPhaseTint, tint)
        .environment(\.colorScheme, .dark)
    }
}

struct SecondaryDisplaySessionContent: View {
    let coordinator: AppSessionCoordinator?
    let tint: Color
    let motion: ResolvedStudioMotion

    var body: some View {
        VStack(spacing: 0) {
            Text("CALILOCK")
                .font(DirectionCTheme.displayHeavy(16))
                .tracking(1.9)
                .foregroundStyle(DirectionCTheme.boneTertiary)

            // A name too long for one line wraps as a centred paragraph.
            Text((coordinator?.currentStation?.exerciseName ?? "Movement reset in progress").uppercased())
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .font(DirectionCTheme.displayHeavy(64))
                .foregroundStyle(DirectionCTheme.bone)
                .padding(.top, 26)

            if let coordinator {
                let remaining = coordinator.phaseRemainingSeconds
                let isFinal = remaining > 0 && remaining <= DirectionCTheme.Motion.finalCountdownSeconds
                Text(AppSessionCoordinator.formatDuration(remaining))
                    .font(DirectionCTheme.displayHeavy(56).monospacedDigit())
                    .foregroundStyle(tint)
                    .contentTransition(isFinal && motion.allowsMovement ? .numericText(countsDown: true) : .identity)
                    .animation(motion.animates ? .snappy(duration: 0.3) : nil, value: remaining)
                    .padding(.top, 18)

                Text(coordinator.stationPhase == .work ? "Work left" : "Rest left")
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .padding(.top, 6)

                // The same per-phase progress as the primary timeline, as one quiet line under the clock.
                let progress = coordinator.currentRingProgressFraction
                ZStack(alignment: .leading) {
                    Capsule().fill(DirectionCTheme.bone.opacity(0.12))
                    Capsule().fill(tint).frame(width: 320 * progress)
                }
                .frame(width: 320, height: 3)
                .animation(motion.animates ? .linear(duration: 1) : nil, value: progress)
                .padding(.top, 26)

                if coordinator.escapeProgress.isHolding || coordinator.escapeProgress.elapsedSeconds > 0 {
                    HStack(spacing: 10) {
                        EmergencyTickRing(progress: coordinator.escapeProgress)
                            .frame(width: 20, height: 20)
                        Text(
                            "Emergency hold \(coordinator.escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1))) s of \(Int(coordinator.escapeProgress.requiredSeconds)) s"
                        )
                        .font(DirectionCTheme.body(12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(DirectionCTheme.coral)
                    }
                    .padding(.top, 18)
                }
            }

            Text("Active on your primary display")
                .font(DirectionCTheme.body(12.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneTertiary)
                .padding(.top, 28)
        }
    }
}
