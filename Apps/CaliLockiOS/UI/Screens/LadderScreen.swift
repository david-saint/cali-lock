import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Interactive four-stage progression ladder: tap any stage to inspect its rules, cadence, and unlocked exercise library.
struct LadderScreen: View {
    let model: LadderModel
    let catalog: CalisthenicsCatalog
    var onSelectHaptic: () -> Void

    @State private var inspectedStage: ProgressionStage?
    @State private var selectedExercise: ExerciseSpec?

    private var activeStage: ProgressionStage {
        inspectedStage ?? model.stage
    }

    private let steps: [(stage: ProgressionStage, height: CGFloat, caption: String)] = [
        (.ignition, 90, "5 min"),
        (.momentum, 128, "10"),
        (.resilience, 172, "15"),
        (.mastery, 220, "15 + gear")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("The ladder · tap a stage to explore").studioLabel(11.5)
                    .padding(.top, 18)
                Text("Stage \(activeStage.rawValue) · \(activeStage.displayName)")
                    .posterStyle(52)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 8)
                Text(subtitle)
                    .coachStyle(18, color: StudioPalette.boneLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                stairs
                    .padding(.top, 26)

                if activeStage == model.stage, let next = model.nextStage, !model.gates.isEmpty {
                    Text("Gate to \(next.displayName)").studioLabel(11.5)
                        .padding(.top, 38)
                    VStack(spacing: 0) {
                        ForEach(model.gates) { gate in
                            GateRow(gate: gate)
                            if gate.id != model.gates.last?.id { Hairline() }
                        }
                    }
                    .padding(.top, 8)
                }

                stageRulesSection(for: activeStage)
                    .padding(.top, 34)

                stageMovesSection(for: activeStage)
                    .padding(.top, 34)
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $selectedExercise) { spec in
            ExerciseGuideSheet(exercise: spec)
        }
    }

    private var subtitle: String {
        if activeStage == model.stage {
            guard let next = model.nextStage else { return "Top of the ladder. Keep the streak honest." }
            return "\(next.displayName) opens when you're ready — not on a date."
        }
        if activeStage < model.stage {
            return "Unlocked stage. \(activeStage.anchorDurationMinutes)-minute anchors · Tier \(activeStage.maxExerciseTier) moves."
        }
        return "Future stage preview. Earns \(activeStage.anchorDurationMinutes)-minute anchors and Tier \(activeStage.maxExerciseTier) leverage."
    }

    private var stairs: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(steps, id: \.stage) { step in
                    let current = step.stage == model.stage
                    let done = step.stage < model.stage
                    let inspected = step.stage == activeStage
                    Button {
                        withAnimation(StudioMotion.base) { inspectedStage = step.stage }
                        onSelectHaptic()
                    } label: {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(current || done ? StudioPalette.volt.opacity(done ? 0.45 : 1) : StudioPalette.wristWell)
                                .frame(height: step.height)
                                .overlay {
                                    if inspected {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(current ? StudioPalette.bone : StudioPalette.volt, lineWidth: 2)
                                    }
                                }
                                .overlay(alignment: .topLeading) {
                                    Text(step.caption)
                                        .posterStyle(step.caption.count > 4 ? 17 : 21,
                                                     color: current ? StudioPalette.ground : StudioPalette.boneTertiary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 10)
                                        .padding(.top, 10)
                                }
                            if current {
                                CaliMascotVideoView(
                                    exerciseId: CaliArt.waiting,
                                    isPlaying: true,
                                    glow: nil,
                                    accessibilityLabel: Text("CALI on your current step")
                                )
                                .frame(width: 108, height: 108)
                                .offset(y: -step.height + 12)
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Stage \(step.stage.rawValue), \(step.stage.displayName)"))
                    .accessibilityAddTraits(inspected ? .isSelected : [])
                }
            }
            .padding(.top, 92)

            HStack(spacing: 8) {
                ForEach(steps, id: \.stage) { step in
                    let highlighted = step.stage == activeStage
                    Text(step.stage.displayName)
                        .studioLabel(9.5, color: highlighted ? StudioPalette.volt : StudioPalette.boneTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func stageRulesSection(for stage: ProgressionStage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(stage.displayName) rules").studioLabel(11.5)
                .padding(.bottom, 8)
            specRow("Daily anchor", "\(stage.anchorDurationMinutes) min · \(stage.workIntervalSeconds)s work / \(stage.restIntervalSeconds)s rest")
            Hairline()
            specRow("Movement snacks", "Every \(stage.snackIntervalMinutes) min · \(stage.snackDurationSeconds) s")
            Hairline()
            specRow("Snooze budget", stage.dailyFreeSnoozes > 0 ? "\(stage.dailyFreeSnoozes) free/day · +2 min debt after" : "0 free · debt override with reason tag")
            Hairline()
            specRow("Lock strictness", strictnessLabel(stage.lockStrictness))
        }
    }

    private func stageMovesSection(for stage: ProgressionStage) -> some View {
        let moves = catalog.exercises
            .filter { $0.tier == stage.rawValue }
            .sorted { $0.pattern.rawValue < $1.pattern.rawValue }
        return VStack(alignment: .leading, spacing: 0) {
            Text("Tier \(stage.rawValue) moves · tap for form guide").studioLabel(11.5)
                .padding(.bottom, 8)
            ForEach(moves) { move in
                Button {
                    onSelectHaptic()
                    selectedExercise = move
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ExerciseCopy.shortName(for: move.id, fallback: move.name))
                                .coachStyle(16.5, weight: .medium)
                            Text("\(move.pattern.displayName) · \(move.requiresFloorMat ? "Floor mat" : "Standing quiet")")
                                .font(StudioType.ui(12.5))
                                .foregroundStyle(StudioPalette.boneTertiary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioPalette.boneTertiary)
                    }
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if move.id != moves.last?.id { Hairline() }
            }
        }
    }

    private func specRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).coachStyle(15.5, weight: .medium)
            Spacer(minLength: 12)
            Text(value)
                .font(StudioType.ui(13.5, weight: .medium))
                .foregroundStyle(StudioPalette.boneSecondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 12)
    }

    private func strictnessLabel(_ strictness: LockStrictness) -> String {
        switch strictness {
        case .soft: "Soft"
        case .firm: "Firm"
        case .strict: "Strict"
        case .strictWithPartnerPIN: "Strict + optional Partner PIN"
        }
    }
}

private struct GateRow: View {
    let gate: LadderGate

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(gate.title).coachStyle(17, weight: .medium)
                Spacer()
                Text(gate.value)
                    .font(StudioType.ui(15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(gate.isMet ? StudioPalette.volt : StudioPalette.bone)
                if gate.isMet {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(StudioPalette.volt)
                        .accessibilityLabel(Text("met"))
                }
            }
            if let meter = gate.meter {
                StudioMeter(progress: meter, tint: gate.isMet ? StudioPalette.volt : StudioPalette.bone, height: 4)
            }
        }
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }
}
