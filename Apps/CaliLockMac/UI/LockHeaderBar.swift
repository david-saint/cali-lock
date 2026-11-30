import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Header (calm vitals)

struct LockHeaderBar: View {
    let coordinator: AppSessionCoordinator
    let motion: ResolvedStudioMotion

    @Environment(\.lockLayoutScale) private var k
    @Environment(\.lockRailWidth) private var railWidth

    var body: some View {
        HStack(alignment: .top, spacing: LockStageLayout.gutter * k) {
            // Both sentences when they fit the header, else the lead alone.
            ViewThatFits(in: .vertical) {
                titleRows(withTail: true)
                titleRows(withTail: false)
            }
            .frame(maxWidth: railWidth + LockStageLayout.gutter * k + 600, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 16)

            LockHeaderVitals(coordinator: coordinator, motion: motion)
        }
    }

    /// The wordmark and the stage line sit on the baselines of the framing lead and its tail beside them: the lead
    /// in bone on the first row, the rest in secondary on the next.
    private func titleRows(withTail: Bool) -> some View {
        let split = FramingCopy.split(resolvedFramingText)
        let tail = withTail ? split.tail.trimmingCharacters(in: .whitespaces) : ""
        let profile = coordinator.profile
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: LockStageLayout.gutter * k) {
                Text("CALILOCK")
                    .font(DirectionCTheme.displayHeavy(21))
                    .tracking(1.9)
                    .foregroundStyle(DirectionCTheme.bone)
                    .frame(width: railWidth, alignment: .leading)
                Text(split.lead)
                    .font(DirectionCTheme.coach(leadSize))
                    .foregroundStyle(DirectionCTheme.bone)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: LockStageLayout.gutter * k) {
                Text("Stage \(profile.currentStage.rawValue) · \(profile.currentStage.displayName) · Day \(coordinator.programDayNumber)")
                    .font(DirectionCTheme.body(13, weight: .medium).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .lineLimit(1)
                    .frame(width: railWidth, alignment: .leading)
                // A blank line without the tail, so the stage line keeps its baseline.
                Text(tail.isEmpty ? " " : tail)
                    .font(DirectionCTheme.coach(leadSize))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var leadSize: CGFloat { 23 * LockStageLayout.textScale(k) }

    private var resolvedFramingText: String {
        if let framing = coordinator.activePlan?.framingMessage, !framing.isEmpty {
            return framing
        }
        return FramingCopy.fallback(stage: coordinator.profile.currentStage)
    }
}

/// Form + heart rate (and, behind the Preferences toggle, the sensor diagnostics). Reads fusion / Watch data itself.
struct LockHeaderVitals: View {
    let coordinator: AppSessionCoordinator
    let motion: ResolvedStudioMotion

    var body: some View {
        let fusion = coordinator.latestFusionSnapshot
        // A zero fused pose quality with no pose samples means "no camera reading", not "0 % form".
        let form = coordinator.currentFormScore ?? fusion?.poseQualityScore.nonZeroFinite
        let heartRate = freshHeartRate(fusion: fusion)

        HStack(alignment: .top, spacing: 30) {
            if coordinator.preferences.showSensorDiagnostics {
                LockSensorDiagnosticsBlock(coordinator: coordinator)
                    .transition(.opacity)
            }

            let formPercent = form.map { Int((min(1, max(0, $0)) * 100).rounded()) }
            vital(label: "Form", value: formPercent.map { "\($0) percent" }) {
                HStack(alignment: .center, spacing: 9) {
                    LockFormArc(score: form, motion: motion)
                        .frame(width: 30, height: 30)
                    if let formPercent {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(formPercent)")
                                .font(DirectionCTheme.displayHeavy(34).monospacedDigit())
                                .foregroundStyle(DirectionCTheme.bone)
                            Text("%")
                                .font(DirectionCTheme.body(12, weight: .semibold))
                                .foregroundStyle(DirectionCTheme.boneSecondary)
                        }
                        .alignmentGuide(VerticalAlignment.center, computeValue: Self.digitCentre)
                    } else {
                        missingValue
                    }
                }
                // Fixed width: the strip is trailing-aligned, so a narrower dash must not slide the block.
                // 112 pt holds "100 %" (about 109 pt).
                .frame(width: 112, alignment: .leading)
            }

            vital(label: "Heart rate", value: heartRate.map { "\($0) beats per minute" }) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(heartRate == nil ? DirectionCTheme.boneTertiary : coordinatorTint)
                    if let heartRate {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(heartRate)")
                                .font(DirectionCTheme.displayHeavy(34).monospacedDigit())
                                .foregroundStyle(DirectionCTheme.bone)
                                .contentTransition(motion.allowsMovement ? .numericText(value: Double(heartRate)) : .identity)
                                .animation(motion.animates ? DirectionCTheme.Motion.base : nil, value: heartRate)
                            Text("bpm")
                                .font(DirectionCTheme.body(12, weight: .semibold))
                                .foregroundStyle(DirectionCTheme.boneSecondary)
                        }
                        .alignmentGuide(VerticalAlignment.center, computeValue: Self.digitCentre)
                    } else {
                        missingValue
                    }
                }
                // Fixed like Form: a dash or a two-digit bpm must not slide the strip. 112 pt holds "♥ 117 bpm".
                .fixedSize()
                .frame(width: 112, alignment: .leading)
            }
        }
        .animation(motion.animates ? .easeInOut(duration: 0.3) : nil, value: coordinator.preferences.showSensorDiagnostics)
    }

    @Environment(\.lockPhaseTint) private var coordinatorTint

    private var missingValue: some View {
        Text("—")
            .font(DirectionCTheme.displayHeavy(34))
            .foregroundStyle(DirectionCTheme.boneTertiary)
            .alignmentGuide(VerticalAlignment.center, computeValue: Self.digitCentre)
    }

    /// Centres the ring and the heart on the 34 pt digits (baseline minus half the cap height), not on the line box,
    /// whose descender band would sit them 2 pt low.
    nonisolated private static let digitHalfHeight = DirectionCTheme.displayHeavyNSFont(34).capHeight / 2
    nonisolated private static func digitCentre(_ d: ViewDimensions) -> CGFloat {
        d[.firstTextBaseline] - digitHalfHeight
    }

    private func vital<Content: View>(label: String, value: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(DirectionCTheme.body(12, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneTertiary)
            content()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? JointAngleReadout.noReadingText)
    }

    private func freshHeartRate(fusion: FusionSnapshot?) -> Int? {
        let isFresh: Bool
        if let mode = fusion?.sensorMode {
            isFresh = mode == .bothActive || mode == .watchOnly
        } else {
            isFresh = coordinator.watchConnectionState.isConnected || coordinator.latestWatchSample != nil
        }
        guard isFresh,
              let bpm = coordinator.latestWatchSample?.heartRateBPM,
              bpm.isFinite, bpm > 0
        else {
            return nil
        }
        return Int(bpm.rounded())
    }
}

struct LockFormArc: View {
    let score: Double?
    let motion: ResolvedStudioMotion
    @Environment(\.lockPhaseTint) private var tint

    var body: some View {
        ZStack {
            Circle()
                .stroke(DirectionCTheme.bone.opacity(0.14), lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, score ?? 0))))
                .rotation(.degrees(-90))
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .animation(motion.animates ? DirectionCTheme.Motion.base : nil, value: score ?? 0)
        }
        .padding(1.5)
    }
}

struct LockSensorDiagnosticsBlock: View {
    let coordinator: AppSessionCoordinator

    var body: some View {
        let fusion = coordinator.latestFusionSnapshot
        let frame = coordinator.latestVisionFrame
        let blend = SensorBlendRatio.compute(snapshot: fusion, exercise: coordinator.currentExercise)
        let thermal = frame?.thermalMode ?? coordinator.cameraThermalMode
        let fps = Int((frame?.currentFPS ?? thermal.targetFPS).rounded())
        let cameraOff = coordinator.cameraErrorMessage != nil

        VStack(alignment: .leading, spacing: 0) {
            Text("Sensor blend")
                .font(DirectionCTheme.body(12, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneTertiary)

            SensorBlendBar(ratio: blend)
                .frame(width: 92, height: 7)
                .padding(.top, 10)

            (
                Text(blend.isDegradedOffline ? "offline" : "W\(blend.watchPercent) · P\(blend.posePercent)")
                    .foregroundStyle(blend.isDegradedOffline ? DirectionCTheme.coral : DirectionCTheme.boneSecondary)
                + Text(cameraOff ? " · camera off" : " · \(fps) fps")
                    .foregroundStyle(cameraOff ? DirectionCTheme.coral : DirectionCTheme.boneSecondary)
                + Text(thermal == .throttled8FPS && !cameraOff ? " · thermal" : "")
                    .foregroundStyle(DirectionCTheme.coral)
            )
            .font(DirectionCTheme.body(11, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .padding(.top, 7)

            Text(watchStatus)
                .font(DirectionCTheme.body(11, weight: .medium).monospacedDigit())
                .foregroundStyle(DirectionCTheme.boneTertiary)
                .padding(.top, 3)
        }
    }

    private var watchStatus: String {
        switch coordinator.watchConnectionState {
        case .connected: "watch live"
        case .searching: "watch sync"
        case .disconnected, .failed: "watch off"
        }
    }
}

struct SensorBlendBar: View {
    let ratio: SensorBlendRatio
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Canvas { context, size in
            let fullRect = CGRect(origin: .zero, size: size)
            guard !ratio.isDegradedOffline else {
                context.fill(Path(roundedRect: fullRect, cornerRadius: 2), with: .color(DirectionCTheme.coral.opacity(0.28)))
                return
            }

            let gap: CGFloat = (ratio.watchPercent > 0 && ratio.posePercent > 0) ? 3.0 : 0.0
            let usableWidth = max(0, size.width - gap)
            // Whole pixels, so both segment edges at the gap are crisp.
            let watchWidth = (usableWidth * CGFloat(ratio.watchFraction) * displayScale).rounded() / displayScale
            let poseWidth = usableWidth - watchWidth

            if watchWidth > 0 {
                let leftRect = CGRect(x: 0, y: 0, width: watchWidth, height: size.height)
                context.fill(Path(roundedRect: leftRect, cornerRadius: 2), with: .color(DirectionCTheme.bone))
            }
            if poseWidth > 0 {
                let rightRect = CGRect(x: watchWidth + gap, y: 0, width: poseWidth, height: size.height)
                context.fill(Path(roundedRect: rightRect, cornerRadius: 2), with: .color(DirectionCTheme.boneQuaternary))
            }
        }
    }
}

private extension Double {
    /// `self` when finite and above zero, else `nil`.
    var nonZeroFinite: Double? { isFinite && self > 0 ? self : nil }
}
