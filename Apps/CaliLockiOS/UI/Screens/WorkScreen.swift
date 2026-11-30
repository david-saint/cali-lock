import CaliLockCore
import CaliLockStudio
import SwiftUI

/// The Mirror: CALI demonstrates, your skeleton rides on top, the rep count is the poster.
struct WorkScreen: View {
    let session: ActiveSession
    let overlay: PoseOverlayFrame?
    let exercise: ExerciseSpec?
    let now: Date
    var onSwap: () -> Void

    private var station: WorkoutStation { session.station }
    private var elapsed: Double { max(0, now.timeIntervalSince(session.phaseStartedAt)) }
    private var remaining: Int { max(0, station.workSeconds - Int(elapsed)) }
    private var targetReps: Int { max(1, station.workSeconds / 3) }
    private var tint: Color { session.path.isGentle ? StudioPalette.ember : StudioPalette.volt }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                StudioBackdrop(intensity: 0.13, center: UnitPoint(x: 0.42, y: 0.42))

                FloorGlow(color: tint, intensity: 0.30)
                    .frame(width: 300, height: 56)
                    .position(x: size.width * 0.46, y: 150 + 420 * 0.86)

                CaliArt.image(named: station.exerciseId)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 420, height: 420)
                    .position(x: -10 + 210, y: 150 + 210)
                    .opacity(overlay == nil ? 1 : 0.92)
                    .caliComposite()
                    .accessibilityLabel(Text("CALI demonstrating \(displayName)"))

                if let overlay {
                    PoseSkeletonView(
                        overlay: overlay,
                        depthThresholdDeg: exercise?.visionSpec.downThresholdDeg,
                        fitRect: CGRect(x: 0.38, y: 0.24, width: 0.46, height: 0.40)
                    )
                    .frame(width: 420, height: 420)
                    .position(x: -10 + 210, y: 150 + 210)
                }

                angleReadout
                    .position(x: PhoneLayout.side + 75, y: 318)

                header
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 10)

                footer
                    .padding(.horizontal, PhoneLayout.side)
                    .frame(width: size.width)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private var displayName: String {
        ExerciseCopy.shortName(for: station.exerciseId, fallback: station.exerciseName)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(session.path.isGentle ? "Gentle" : "Work").studioLabel(11.5, color: tint)
                Text("\(station.pattern.displayName) · \(session.stationIndex + 1) of \(session.plan.stations.count)")
                    .studioLabel(11.5)
            }
            Text(displayName)
                .posterStyle(60)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var angleReadout: some View {
        if let angle = overlay?.result.primaryAngleDeg, let exercise {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(angle.rounded()))°")
                    .posterStyle(62, color: tint)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                // Two short lines: one long line ran into CALI's leg at 402 pt.
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(jointLabel(for: exercise), id: \.self) { line in
                        Text(line)
                            .studioLabel(9.5, color: StudioPalette.boneSecondary)
                            .fixedSize()
                    }
                }
            }
            .frame(width: 150, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func jointLabel(for exercise: ExerciseSpec) -> [String] {
        let joint = exercise.visionSpec.primaryTriplet.count == 3 ? exercise.visionSpec.primaryTriplet[1].rawValue.capitalized : "Joint"
        if let down = exercise.visionSpec.downThresholdDeg {
            return [joint, "Under \(Int(down))°"]
        }
        return [joint]
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%02d", session.currentReps))
                    .posterStyle(150, color: tint)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("/\(targetReps) reps")
                    .posterStyle(32, color: StudioPalette.boneSecondary)
            }
            .frame(height: 132, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(session.currentReps) of \(targetReps) reps"))

            Text(ExerciseCopy.cue(for: station.pattern))
                .coachStyle(15, color: StudioPalette.boneLabel)
                .padding(.top, 2)

            TimingStrip(
                model: TimingStripModel(
                    barCount: 40,
                    workSeconds: station.workSeconds,
                    restSeconds: station.restSeconds,
                    isResting: false,
                    phaseProgress: elapsed / Double(max(1, station.workSeconds))
                ),
                height: 26
            )
            .padding(.top, 18)

            HStack {
                Text("\(clockString(remaining)) work left")
                    .font(StudioType.ui(14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(StudioPalette.bone)
                Spacer()
                if let bpm = session.latestHeartRate {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(StudioPalette.coral)
                        Text("\(bpm)").font(StudioType.ui(14, weight: .semibold)).monospacedDigit().foregroundStyle(StudioPalette.bone)
                        Text("Watch").studioLabel(9.5, color: StudioPalette.boneTertiary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 12)

            if !session.path.isGentle {
                Button("Sore? Swap to active recovery", action: onSwap)
                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 46))
                    .padding(.top, 18)
            }
        }
        .padding(.bottom, 6)
    }
}
