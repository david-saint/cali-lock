import CaliLockCore
import SwiftUI

// MARK: - Victory scene (the "Done" screen)

/// The victory frame laid over the studio light once the work chrome has fallen away: a tap catcher that skips to
/// the unlock, the coach headline and subline, confetti from the floor light and the counted stats.
/// It renders identically whether it is fed the live `celebration` or the kept `lastCelebration` during the
/// unlock fade: everything is derived from the `SessionCelebration` value and the motion policy.
struct VictoryScene: View {
    let celebration: SessionCelebration
    let floorOrigin: CGPoint
    let motion: ResolvedStudioMotion
    let onSkip: () -> Void

    @State private var revealed = false

    var body: some View {
        let stats = VictoryCopy.stats(celebration)
        let headline = VictoryCopy.headline(celebration)
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onSkip)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Skip to unlock")

            if motion.allowsMovement || motion.frozenDate != nil {
                LockConfettiCanvas(
                    origin: floorOrigin,
                    burstAt: celebration.startedAt.addingTimeInterval(DirectionCTheme.Motion.confettiDelay),
                    motion: motion
                )
                .allowsHitTesting(false)
            }

            VStack(spacing: 14) {
                Text(headline)
                    .font(DirectionCTheme.coach(60, weight: .medium))
                    .foregroundStyle(DirectionCTheme.bone)
                Text(VictoryCopy.subline)
                    .font(DirectionCTheme.body(16, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 96)
            .frame(maxHeight: .infinity, alignment: .top)
            .opacity(revealed ? 1 : 0)
            .animation(motion.animates ? .easeOut(duration: 0.7).delay(0.45) : nil, value: revealed)
            .allowsHitTesting(false)

            LockVictoryStatsRow(stats: stats, revealed: revealed, motion: motion)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 92)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
        }
        .onAppear {
            guard !revealed else { return }
            if motion.animates {
                revealed = true
            } else {
                withTransaction(Transaction(animation: nil)) { revealed = true }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Stats

/// Each label centred under its numeral, 66 pt between the columns, the row centred. Every numeral keeps the width of
/// its final value while it counts up, so the row never shifts.
private struct LockVictoryStatsRow: View {
    let stats: [VictoryStat]
    let revealed: Bool
    let motion: ResolvedStudioMotion

    var body: some View {
        HStack(alignment: .top, spacing: 66) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                let delay = DirectionCTheme.Motion.statsDelay + Double(index) * DirectionCTheme.Motion.statsStagger
                VStack(spacing: 8) {
                    Text(stat.formatted(stat.value))
                        .hidden()
                        .overlay(alignment: .leading) {
                            LockCountingNumber(
                                value: (revealed || !motion.allowsMovement) ? Double(stat.value) : 0,
                                stat: stat
                            )
                            .animation(
                                motion.allowsMovement
                                    ? .timingCurve(0.33, 1, 0.68, 1, duration: DirectionCTheme.Motion.countUpSeconds).delay(delay)
                                    : nil,
                                value: revealed
                            )
                            .accessibilityLabel("\(stat.formatted(stat.value)) \(stat.label)")
                        }
                        .font(DirectionCTheme.displayHeavy(64).monospacedDigit())
                        .foregroundStyle(stat.isAccent ? DirectionCTheme.volt : DirectionCTheme.bone)

                    Text(stat.label)
                        .font(DirectionCTheme.body(13, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed || !motion.allowsMovement ? 0 : 14)
                .animation(motion.animates ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.8).delay(delay) : nil, value: revealed)
            }
        }
    }
}

/// A numeral that counts up through intermediate values while its `value` animates.
private struct LockCountingNumber: View, Animatable {
    var value: Double
    let stat: VictoryStat

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(stat.formatted(Int(value.rounded())))
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Confetti

/// 150 pieces from the floor light (`ConfettiField`, closed-form physics). Frozen draws the burst at
/// `frozenDate − burstAt`; live drives a 60 fps `TimelineView` until the burst has faded.
private struct LockConfettiCanvas: View {
    let origin: CGPoint
    let burstAt: Date
    let motion: ResolvedStudioMotion

    @State private var burstDone = false

    private static let field = ConfettiField()
    private static let palette: [Color] = [
        DirectionCTheme.volt, DirectionCTheme.volt, DirectionCTheme.bone, DirectionCTheme.ember
    ]

    var body: some View {
        if let frozen = motion.frozenDate {
            Canvas { context, size in
                Self.draw(in: &context, size: size, origin: origin, elapsed: frozen.timeIntervalSince(burstAt))
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: burstDone)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(burstAt)
                Canvas(rendersAsynchronously: true) { context, size in
                    Self.draw(in: &context, size: size, origin: origin, elapsed: elapsed)
                }
            }
            .task {
                let remaining = DirectionCTheme.Motion.confettiDelay + ConfettiField.lifetimeSeconds + 0.2
                try? await Task.sleep(for: .seconds(remaining))
                burstDone = true
            }
        }
    }

    static func draw(in context: inout GraphicsContext, size: CGSize, origin: CGPoint, elapsed: TimeInterval) {
        guard elapsed >= 0 else { return }
        let alpha = ConfettiField.opacity(elapsed: elapsed)
        guard alpha > 0 else { return }
        for particle in field.particles {
            let point = ConfettiField.position(of: particle, origin: origin, elapsed: elapsed)
            guard point.y <= size.height + 20, point.x > -20, point.x < size.width + 20 else { continue }
            let flip = ConfettiField.flip(of: particle, elapsed: elapsed)
            var piece = context
            piece.opacity = alpha
            piece.translateBy(x: point.x, y: point.y)
            piece.rotate(by: .radians(ConfettiField.rotation(of: particle, elapsed: elapsed)))
            let rect = CGRect(
                x: -particle.size.width / 2,
                y: -particle.size.height / 2,
                width: particle.size.width,
                height: particle.size.height * flip
            )
            piece.fill(Path(rect), with: .color(palette[particle.colorIndex % palette.count]))
        }
    }
}
