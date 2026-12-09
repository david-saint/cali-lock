import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Rest: Ember everything, a synced breathing ring around the animated next move, plus Skip / Pause / Gentle controls.
struct RestScreen: View {
    let session: ActiveSession
    let nextExercise: ExerciseSpec?
    let isMuted: Bool
    let now: Date
    var onToggleMute: () -> Void
    var onSkipRest: () -> Void
    var onTogglePause: () -> Void
    var onSwap: () -> Void
    var onEndVoluntary: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = true
    @State private var showingEndConfirm = false
    @State private var showingNextGuide = false

    private var station: WorkoutStation { session.station }
    private var elapsed: Double { session.phaseElapsed(at: now) }
    private var remaining: Int { max(0, station.restSeconds - Int(elapsed)) }
    private var next: WorkoutStation? { session.nextStation }

    var body: some View {
        ZStack {
            StudioBackdrop()

            VStack(spacing: 0) {
                // Top bar
                HStack {
                    Text(session.isPaused ? "Rest · Paused" : "Rest")
                        .studioLabel(11.5, color: StudioPalette.ember)
                    Spacer()
                    Button(action: onToggleMute) {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isMuted ? StudioPalette.boneTertiary : StudioPalette.bone)
                            .frame(width: 34, height: 34)
                            .background(StudioPalette.wristWell, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(isMuted ? "Unmute coach" : "Mute coach"))

                    if session.isVoluntary {
                        Button { showingEndConfirm = true } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(StudioPalette.bone)
                                .frame(width: 34, height: 34)
                                .background(StudioPalette.wristWell, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("End session"))
                    }
                }
                .padding(.horizontal, PhoneLayout.side)
                .padding(.top, 8)

                VStack(spacing: 2) {
                    Text(clockString(remaining))
                        .posterStyle(104, color: StudioPalette.ember)
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .frame(height: 96)
                    Text(session.isPaused ? "Timer paused" : (inhale ? "Breathe in — four seconds" : "Breathe out — six seconds"))
                        .coachStyle(19, color: StudioPalette.boneLabel)
                        .contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)

                ZStack {
                    Circle()
                        .stroke(StudioPalette.ember.opacity(0.20), lineWidth: 1)
                        .frame(width: 264, height: 264)
                    Circle()
                        .stroke(StudioPalette.ember.opacity(0.7), lineWidth: 2)
                        .frame(width: 228, height: 228)
                        .shadow(color: StudioPalette.ember.opacity(0.45), radius: 12)
                        .scaleEffect(reduceMotion || session.isPaused ? 1 : (inhale ? 1.05 : 0.94))
                    CaliMascotVideoView(
                        exerciseId: next?.exerciseId ?? CaliArt.waiting,
                        isPlaying: !session.isPaused,
                        glow: StudioPalette.ember,
                        accessibilityLabel: Text("CALI showing the next move")
                    )
                    .frame(width: 204, height: 204)
                }
                .frame(maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 0) {
                    if let next {
                        Button {
                            if nextExercise != nil { showingNextGuide = true }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("Next · \(session.stationIndex + 2) of \(session.plan.stations.count)")
                                        .studioLabel(11)
                                    if nextExercise != nil {
                                        Image(systemName: "info.circle")
                                            .font(.system(size: 12))
                                            .foregroundStyle(StudioPalette.boneTertiary)
                                    }
                                }
                                Text(ExerciseCopy.shortName(for: next.exerciseId, fallback: next.exerciseName))
                                    .posterStyle(44)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(nextExercise?.coaching.framingCue ?? ExerciseCopy.cue(for: next.pattern))
                                    .coachStyle(15, color: StudioPalette.boneLabel)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }

                    TimingStrip(
                        model: TimingStripModel(
                            barCount: 40,
                            workSeconds: station.workSeconds,
                            restSeconds: station.restSeconds,
                            isResting: true,
                            phaseProgress: elapsed / Double(max(1, station.restSeconds))
                        ),
                        height: 22
                    )
                    .padding(.top, 14)

                    // Interactive rest controls: Skip rest, Pause, Gentle
                    HStack(spacing: 10) {
                        Button(action: onSkipRest) {
                            Label("Skip rest", systemImage: "forward.fill")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.ember, height: 46))

                        Button(action: onTogglePause) {
                            Image(systemName: session.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 46))
                        .frame(width: 56)
                        .accessibilityLabel(Text(session.isPaused ? "Resume rest" : "Pause rest"))

                        if !session.path.isGentle {
                            Button(action: onSwap) {
                                Image(systemName: "leaf")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 46))
                            .frame(width: 56)
                            .accessibilityLabel(Text("Swap to gentle recovery"))
                        }
                    }
                    .padding(.top, 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 10)
            }
        }
        .task(id: session.isPaused) { await breathe() }
        .sheet(isPresented: $showingNextGuide) {
            if let nextExercise {
                ExerciseGuideSheet(exercise: nextExercise)
            }
        }
        .confirmationDialog("End this reset early?", isPresented: $showingEndConfirm, titleVisibility: .visible) {
            Button("End session", role: .destructive, action: onEndVoluntary)
            Button("Keep resting", role: .cancel) {}
        } message: {
            Text("This was a voluntary reset, so ending early won't lock your apps or add debt.")
        }
    }

    private func breathe() async {
        guard !reduceMotion, !session.isPaused else { return }
        while !Task.isCancelled {
            withAnimation(.easeInOut(duration: StudioMotion.breathIn)) { inhale = true }
            try? await Task.sleep(for: .seconds(StudioMotion.breathIn))
            guard !Task.isCancelled else { break }
            withAnimation(.easeInOut(duration: StudioMotion.breathOut)) { inhale = false }
            try? await Task.sleep(for: .seconds(StudioMotion.breathOut))
        }
    }
}

/// Finish: the closed ring of the day — animated CALI victory, proof stats, interactive RPE rating, and breakdown.
struct FinishScreen: View {
    let summary: FinishSummary
    var onLogRPE: (Int) -> Void
    var onDone: () -> Void

    @State private var showBreakdown = false

    var body: some View {
        ZStack {
            StudioBackdrop()

            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 4) {
                        Text(summary.unlockedLock ? "Unlocked" : "Banked")
                            .studioLabel(11.5, color: StudioPalette.volt)
                        Text("Day \(summary.dayNumber). Done.")
                            .posterStyle(64)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.top, 12)

                    CaliMascotVideoView(
                        exerciseId: CaliArt.victory,
                        isPlaying: true,
                        glow: nil,
                        accessibilityLabel: Text("CALI celebrating")
                    )
                    .frame(height: 236)
                    .padding(.top, 4)

                    Text(summary.unlockedLock ? "Your Mac and phone are open again." : "That one counts. The next lock moves back.")
                        .coachStyle(18, color: StudioPalette.boneLabel)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)

                    stats
                        .padding(.top, 22)

                    rpeSelector
                        .padding(.top, 24)

                    if !summary.stations.isEmpty {
                        stationBreakdown
                            .padding(.top, 18)
                    }

                    ledgerLine
                        .padding(.top, 18)

                    Button("Back to today", action: onDone)
                        .buttonStyle(StudioPrimaryButtonStyle(height: 54))
                        .padding(.top, 22)
                        .padding(.bottom, 16)
                }
                .padding(.horizontal, PhoneLayout.side)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            stat(clockString(summary.durationSeconds), "Time")
            divider
            stat("\(summary.totalReps)", "Reps")
            divider
            stat(
                summary.averageFormScore.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                "Form",
                tint: StudioPalette.volt
            )
            divider
            stat(summary.averageHeartRate.map(String.init) ?? "—", "Avg BPM")
        }
        .frame(height: 62)
    }

    private var rpeSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("How hard did that feel? (RPE)").studioLabel(11)
                Spacer()
                Text(rpeCaption)
                    .font(StudioType.ui(12.5, weight: .semibold))
                    .foregroundStyle(summary.reportedRPE == nil ? StudioPalette.boneTertiary : StudioPalette.volt)
            }

            HStack(spacing: 5) {
                ForEach(1...10, id: \.self) { value in
                    let selected = summary.reportedRPE == value
                    Button {
                        withAnimation(StudioMotion.base) { onLogRPE(value) }
                    } label: {
                        Text("\(value)")
                            .font(StudioType.ui(13.5, weight: selected ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(selected ? StudioPalette.ground : StudioPalette.bone)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(
                                selected ? StudioPalette.volt : StudioPalette.wristWell,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("RPE \(value) of 10"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            HStack {
                Text("Easy").studioLabel(9, color: StudioPalette.boneTertiary)
                Spacer()
                Text("Steady · target ≤ 7").studioLabel(9, color: StudioPalette.boneTertiary)
                Spacer()
                Text("All out").studioLabel(9, color: StudioPalette.boneTertiary)
            }
        }
    }

    private var rpeCaption: String {
        guard let rpe = summary.reportedRPE else { return "Tap to log" }
        switch rpe {
        case 1...3: return "RPE \(rpe) · Very light"
        case 4...5: return "RPE \(rpe) · Moderate"
        case 6...7: return "RPE \(rpe) · Solid work"
        case 8...9: return "RPE \(rpe) · Hard"
        default: return "RPE 10 · Max effort"
        }
    }

    private var stationBreakdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            Button {
                withAnimation(StudioMotion.base) { showBreakdown.toggle() }
            } label: {
                HStack {
                    Text("Session breakdown (\(summary.stations.count) moves)")
                        .coachStyle(15.5, weight: .medium)
                    Spacer()
                    Image(systemName: showBreakdown ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                .padding(.vertical, 13)
            }
            .buttonStyle(.plain)

            if showBreakdown {
                VStack(spacing: 0) {
                    ForEach(Array(summary.stations.enumerated()), id: \.offset) { index, station in
                        HStack {
                            Text("\(index + 1).")
                                .font(StudioType.ui(13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(StudioPalette.boneTertiary)
                                .frame(width: 22, alignment: .leading)
                            Text(ExerciseCopy.shortName(for: station.exerciseId, fallback: station.exerciseName))
                                .font(StudioType.ui(14.5, weight: .medium))
                                .foregroundStyle(StudioPalette.bone)
                            Spacer()
                            let reps = index < summary.repsByStation.count ? summary.repsByStation[index] : 0
                            Text(reps > 0 ? "\(reps) reps" : "\(station.workSeconds) s")
                                .font(StudioType.ui(13.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(reps > 0 ? StudioPalette.volt : StudioPalette.boneSecondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(StudioPalette.hairline).frame(width: 1, height: 42)
    }

    private func stat(_ value: String, _ label: String, tint: Color = StudioPalette.bone) -> some View {
        VStack(spacing: 4) {
            Text(value).posterStyle(30, color: tint).monospacedDigit()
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
