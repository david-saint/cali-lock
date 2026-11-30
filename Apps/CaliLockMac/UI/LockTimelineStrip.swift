import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Timeline (clock + 60 bars)

struct LockTimelineStrip: View {
    let coordinator: AppSessionCoordinator
    let rail: StationRailModel
    let motion: ResolvedStudioMotion

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k
    @Environment(\.lockRailWidth) private var railWidth
    @Environment(\.displayScale) private var displayScale

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    private static func width(_ text: String) -> CGFloat { NSAttributedString(string: text, attributes: [.font: labelFont]).size().width }

    var body: some View {
        let station = coordinator.currentStation
        let workSec = station?.workSeconds ?? 30
        // The last station unlocks as soon as its work ends: no rest bars or label for a rest that never happens.
        let restSec = coordinator.nextStation == nil ? 0 : (station?.restSeconds ?? 30)
        let phase = coordinator.stationPhase
        let remaining = coordinator.phaseRemainingSeconds
        let isFinal = remaining > 0 && remaining <= DirectionCTheme.Motion.finalCountdownSeconds
        let timeline = SixtyBarTimelineModel(
            workSeconds: workSec,
            restSeconds: restSec,
            phase: phase,
            phaseProgress: coordinator.currentRingProgressFraction
        )
        let pulses = isFinal && motion == .full
        let clock = AppSessionCoordinator.formatDuration(remaining)
        let clockSize = 78 * k

        HStack(alignment: .bottom, spacing: LockStageLayout.gutter * k) {
            VStack(alignment: .leading, spacing: 0) {
                // The final five turn the clock to the phase tint under every motion policy (a crossfade); the
                // numeric roll is the full-motion extra.
                Text(clock)
                    .font(DirectionCTheme.displayHeavy(clockSize).monospacedDigit())
                    .foregroundStyle(isFinal ? tint : DirectionCTheme.bone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(isFinal && motion.allowsMovement ? .numericText(countsDown: true) : .identity)
                    .animation(motion.animates ? .snappy(duration: 0.3) : nil, value: remaining)
                    .animation(motion.animates ? .easeInOut(duration: 0.3) : nil, value: isFinal)
                    .padding(.vertical, -22 * k)
                    // A 2 pt side bearing at this size: the digits' ink, not their box, starts on the rail's edge.
                    .padding(.leading, -DirectionCTheme.inkBounds(clock, font: DirectionCTheme.displayHeavyNSFont(clockSize)).minX)

                Text(phase == .work ? "Work left" : "Rest left")
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .padding(.top, 10)
            }
            .frame(width: railWidth, alignment: .leading)

            GeometryReader { geo in
                // Small screens can put the strip between pixels: the bar canvas starts on the next whole pixel and is a
                // whole number of pixels wide, so it is never resampled.
                let originPixels = geo.frame(in: .global).minX * displayScale
                let snap = (originPixels.rounded(.up) - originPixels) / displayScale
                let canvasWidth = ((geo.size.width - snap) * displayScale).rounded(.down) / displayScale
                let fit = SixtyBarTimelineModel.barGeometry(width: canvasWidth, scale: displayScale)
                let bars = (x: fit.x.map { $0 + snap }, barWidth: fit.barWidth)
                VStack(alignment: .leading, spacing: 10) {
                    ZStack(alignment: .topLeading) {
                        Text("Work · \(workSec) s")
                            .foregroundStyle(phase == .work ? tint : DirectionCTheme.boneTertiary)
                        let barsEnd = (bars.x.last ?? 0) + bars.barWidth
                        let hasRestLabel = restSec > 0 && bars.x.indices.contains(timeline.workBarCount)
                        let restX = hasRestLabel ? bars.x[timeline.workBarCount] : 0
                        // The rest label always starts on the first rest bar; a callout that would come within
                        // 16 pt of it shortens to "Next".
                        let restEnd = restX + Self.width("Rest · \(restSec) s") + 16
                        let fits = restEnd <= barsEnd - Self.width("\(nextStationCallout) →")
                        let callout = !hasRestLabel || fits ? nextStationCallout : "Next"
                        if hasRestLabel {
                            Text("Rest · \(restSec) s")
                                .foregroundStyle(phase == .rest ? tint : DirectionCTheme.boneTertiary)
                                .offset(x: restX)
                        }
                        // The callout ends on the last bar's edge; the short form still reads the whole callout.
                        Text("\(callout) →")
                            .accessibilityLabel(nextStationCallout)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .foregroundStyle(DirectionCTheme.bone.opacity(0.85))
                            .lineLimit(1)
                            .padding(.trailing, geo.size.width - barsEnd)
                    }
                    .font(DirectionCTheme.body(12.5, weight: .semibold).monospacedDigit())
                    .frame(height: 18)

                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !pulses)) { context in
                        // 2 Hz halo in the final five; reduced and frozen motion hold its peak instead.
                        let pulse = pulses ? 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 4 * .pi) : (isFinal ? 1 : 0)
                        SixtyBarCanvas(model: timeline, x: fit.x, barWidth: fit.barWidth, tint: tint, pulse: pulse)
                    }
                    .frame(width: canvasWidth, height: (36 * k * displayScale).rounded() / displayScale)
                    .padding(.leading, snap)
                }
            }
            .frame(height: 28 + 36 * k)
        }
    }

    /// The callout's words; the "→" after them is drawn on its own.
    private var nextStationCallout: String {
        guard let next = coordinator.nextStation else {
            return "Then unlock"
        }
        let index = coordinator.currentStationIndex
        let nextRound = rail.roundNumber(forStation: index + 1)
        let roundSuffix = nextRound > rail.roundNumber(forStation: index) ? " · round \(nextRound)" : ""
        return "Then \(next.exerciseName)\(roundSuffix)"
    }
}

/// The 60 bars on whole pixels (`SixtyBarTimelineModel.barGeometry`): every bar the same width, flush at both ends.
struct SixtyBarCanvas: View {
    let model: SixtyBarTimelineModel
    let x: [CGFloat]
    let barWidth: CGFloat
    let tint: Color
    var pulse: Double = 0

    var body: some View {
        Canvas { context, size in
            guard size.height > 0, x.count == model.states.count else { return }
            for (index, state) in model.states.enumerated() {
                let rect = CGRect(x: x[index], y: 0, width: barWidth, height: size.height)
                let shape = Path(roundedRect: rect, cornerRadius: 2)

                switch state {
                case .done:
                    context.fill(shape, with: .color(tint))
                case .current:
                    let inset = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 2)
                    if pulse > 0 {
                        context.stroke(inset, with: .color(tint.opacity(0.35 * pulse)), lineWidth: 4)
                    }
                    context.stroke(inset, with: .color(tint), lineWidth: 2)
                case .workRemaining:
                    context.fill(shape, with: .color(DirectionCTheme.bone.opacity(0.30)))
                case .restRemaining:
                    context.fill(shape, with: .color(DirectionCTheme.bone.opacity(0.10)))
                }
            }
        }
    }
}
