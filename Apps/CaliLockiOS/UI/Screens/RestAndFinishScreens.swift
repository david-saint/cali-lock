import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Rest: Ember everything, a breathing ring around the next move.
struct RestScreen: View {
    let session: ActiveSession
    let now: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = false

    private var station: WorkoutStation { session.station }
    private var elapsed: Double { max(0, now.timeIntervalSince(session.phaseStartedAt)) }
    private var remaining: Int { max(0, station.restSeconds - Int(elapsed)) }
    private var next: WorkoutStation? { session.nextStation }

    var body: some View {
        ZStack {
            StudioBackdrop(light: StudioPalette.ember, intensity: 0.10, center: UnitPoint(x: 0.5, y: 0.45))

            VStack(spacing: 0) {
                VStack(spacing: 4) {
                    Text("Rest").studioLabel(11.5, color: StudioPalette.ember)
                    Text(clockString(remaining))
                        .posterStyle(128, color: StudioPalette.ember)
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .frame(height: 118)
                    Text("Breathe in for four, out for six.")
                        .coachStyle(21, color: StudioPalette.boneLabel)
                }
                .padding(.top, 8)
                .accessibilityElement(children: .combine)

                ZStack {
                    Circle()
                        .stroke(StudioPalette.ember.opacity(0.22), lineWidth: 1)
                        .frame(width: 320, height: 320)
                    Circle()
                        .stroke(StudioPalette.ember.opacity(0.7), lineWidth: 2)
                        .frame(width: 280, height: 280)
                        .shadow(color: StudioPalette.ember.opacity(0.45), radius: 12)
                        .scaleEffect(reduceMotion ? 1 : (inhale ? 1.04 : 0.95))
                    CaliFigure(next?.exerciseId ?? CaliArt.waiting, glow: StudioPalette.ember,
                               accessibilityLabel: Text("CALI showing the next move"))
                        .frame(width: 240, height: 240)
                        .caliComposite()
                }
                .frame(height: 330)
                .padding(.top, 10)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 0) {
                    if let next {
                        Text("Next · \(session.stationIndex + 2) of \(session.plan.stations.count)")
                            .studioLabel(11.5)
                        Text(ExerciseCopy.shortName(for: next.exerciseId, fallback: next.exerciseName))
                            .posterStyle(56)
                            .padding(.top, 4)
                        Text(ExerciseCopy.cue(for: next.pattern))
                            .coachStyle(17, color: StudioPalette.boneLabel)
                            .padding(.top, 2)
                    }
                    TimingStrip(
                        model: TimingStripModel(
                            barCount: 40,
                            workSeconds: station.workSeconds,
                            restSeconds: station.restSeconds,
                            isResting: true,
                            phaseProgress: elapsed / Double(max(1, station.restSeconds))
                        ),
                        height: 26
                    )
                    .padding(.top, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 12)
            }
        }
        .task { await breathe() }
    }

    /// In for four, out for six, until the view goes away (`.task` cancels the loop).
    private func breathe() async {
        guard !reduceMotion else { return }
        while !Task.isCancelled {
            withAnimation(.easeInOut(duration: StudioMotion.breathIn)) { inhale = true }
            try? await Task.sleep(for: .seconds(StudioMotion.breathIn))
            withAnimation(.easeInOut(duration: StudioMotion.breathOut)) { inhale = false }
            try? await Task.sleep(for: .seconds(StudioMotion.breathOut))
        }
    }
}

/// Finish: the closed ring of the day — CALI's victory, the proof, the ledger line.
struct FinishScreen: View {
    let summary: FinishSummary
    var onDone: () -> Void

    var body: some View {
        ZStack {
            StudioBackdrop(intensity: 0.16, center: UnitPoint(x: 0.5, y: 0.36))
            FloorGlow(color: StudioPalette.volt, intensity: 0.32)
                .frame(width: 250, height: 50)
                .offset(y: -38)

            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    Text(summary.unlockedLock ? "Unlocked" : "Banked")
                        .studioLabel(11.5, color: StudioPalette.volt)
                    Text("Day \(summary.dayNumber). Done.")
                        .posterStyle(72)
                        .lineLimit(1)
                }
                .padding(.top, 8)

                CaliFigure(CaliArt.victory, glow: nil, accessibilityLabel: Text("CALI celebrating"))
                    .frame(width: 330, height: 330)
                    .caliComposite()
                    .padding(.top, -8)

                Text(summary.unlockedLock ? "Your Mac and phone are open again." : "That one counts. The next lock moves back.")
                    .coachStyle(19, color: StudioPalette.boneLabel)
                    .multilineTextAlignment(.center)
                    .padding(.top, -14)

                stats
                    .padding(.top, 26)

                ledgerLine
                    .padding(.top, 22)

                Spacer(minLength: 12)

                Button("Back to today", action: onDone)
                    .buttonStyle(StudioPrimaryButtonStyle(height: 56))
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, 6)
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            stat(clockString(summary.durationSeconds), "Time")
            divider
            stat("\(summary.totalReps)", "Reps")
            divider
            stat("\(Int((summary.averageFormScore * 100).rounded()))%", "Form", tint: StudioPalette.volt)
            divider
            stat(summary.averageHeartRate.map(String.init) ?? "—", "Avg BPM")
        }
        .frame(height: 64)
    }

    private var divider: some View {
        Rectangle().fill(StudioPalette.hairline).frame(width: 1, height: 44)
    }

    private func stat(_ value: String, _ label: String, tint: Color = StudioPalette.bone) -> some View {
        VStack(spacing: 4) {
            Text(value).posterStyle(32, color: tint).monospacedDigit()
            Text(label).studioLabel(9.5, color: StudioPalette.boneTertiary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var ledgerLine: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.debtPaid > 0 ? "Debt paid back" : (summary.path.isGentle ? "Gentle reset" : "Nothing borrowed"))
                        .coachStyle(17, weight: .medium)
                    Text(ledgerDetail)
                        .font(StudioType.ui(13, weight: .regular))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                Spacer()
                if summary.debtPaid > 0 {
                    Text("−\(summary.debtPaid) min")
                        .font(StudioType.ui(16, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(StudioPalette.volt)
                }
            }
            .padding(.vertical, 14)
            Hairline()
        }
        .accessibilityElement(children: .combine)
    }

    private var ledgerDetail: String {
        if summary.debtAfter > 0 { return "Ledger · \(summary.debtAfter) min left to carry" }
        return summary.debtBefore > 0 ? "Ledger · all clear" : "Ledger · still clear"
    }
}
