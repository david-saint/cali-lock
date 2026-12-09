import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Pick the surface: Floor or Standing (with animated CALI preview and full circuit inspection), or take the gentle path.
struct ChooseScreen: View {
    let context: ChooseContext
    let catalog: CalisthenicsCatalog
    let stage: ProgressionStage
    let freeSnoozes: Int
    let debtMinutes: Int
    let maxDebtMinutes: Int
    var onSelect: (SessionSurface) -> Void
    var onBegin: () -> Void
    var onGentle: () -> Void
    var onCancel: () -> Void
    var onSnooze: () -> Void
    var onDebtOverride: (String) -> Void

    @State private var showingOverrideReasons = false
    @State private var showingCircuitPreview = false
    @State private var inspectedExercise: ExerciseSpec?

    private var minutes: Int {
        max(1, Int((Double(context.selectedPlan?.totalDurationSeconds ?? 300) / 60).rounded()))
    }

    private var isStrictStage: Bool { stage >= .resilience }
    private var isAtDebtCap: Bool { debtMinutes >= maxDebtMinutes }

    var body: some View {
        ZStack {
            StudioBackdrop()
            VStack(alignment: .leading, spacing: 0) {
                Text("\(context.selectedPlan?.stage.displayName ?? "Reset") · \(minutes) min")
                    .studioLabel(11.5, color: StudioPalette.volt)
                    .padding(.top, 14)

                (Text("Your \(minutes)-min reset is ready. ")
                    .foregroundStyle(StudioPalette.bone)
                 + Text(secondLine).foregroundStyle(StudioPalette.bone.opacity(0.55)))
                    .font(StudioType.coach(28, weight: .regular))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                HStack(spacing: 12) {
                    ForEach(SessionSurface.allCases, id: \.self) { surface in
                        tile(surface)
                    }
                }
                .padding(.top, 22)

                if let plan = context.selectedPlan, !plan.stations.isEmpty {
                    circuitPreviewButton(plan: plan)
                        .padding(.top, 16)
                }

                Spacer(minLength: 16)

                Button("Start with \(context.selected.title)", action: onBegin)
                    .buttonStyle(StudioPrimaryButtonStyle(height: 54))

                Button(action: onGentle) {
                    HStack(spacing: 8) {
                        Image(systemName: "leaf")
                            .font(.system(size: 15, weight: .medium))
                        Text("Sore or low energy? Go gentle")
                    }
                }
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.ember, size: 16))
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                bottomAction
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, 6)
        }
        .sheet(isPresented: $showingCircuitPreview) {
            if let plan = context.selectedPlan {
                circuitPreviewSheet(plan: plan)
            }
        }
    }

    private func circuitPreviewButton(plan: WorkoutPlan) -> some View {
        let work = plan.stations.first?.workSeconds ?? 30
        let rest = plan.stations.first?.restSeconds ?? 30
        return Button {
            showingCircuitPreview = true
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(context.selected.title) circuit · \(plan.stations.count) moves")
                        .font(StudioType.ui(14, weight: .semibold))
                        .foregroundStyle(StudioPalette.bone)
                    Text("\(work)s work / \(rest)s rest · tap to inspect moves & form cues")
                        .font(StudioType.ui(12.5))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                Spacer()
                Image(systemName: "list.bullet")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StudioPalette.volt)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func circuitPreviewSheet(plan: WorkoutPlan) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(context.selected.title) · \(minutes) min")
                        .studioLabel(11, color: StudioPalette.volt)
                        .padding(.top, 8)
                    Text("Your circuit")
                        .posterStyle(44)
                        .padding(.top, 4)
                    Text("Tap any move to watch CALI and read the camera framing cue.")
                        .coachStyle(15.5, color: StudioPalette.boneLabel)
                        .padding(.top, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(plan.stations.enumerated()), id: \.offset) { index, station in
                            let spec = catalog.exercise(withID: station.exerciseId)
                            Button {
                                if let spec { inspectedExercise = spec }
                            } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(StudioType.ui(12, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(StudioPalette.ground)
                                        .frame(width: 24, height: 24)
                                        .background(StudioPalette.volt, in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ExerciseCopy.shortName(for: station.exerciseId, fallback: station.exerciseName))
                                            .coachStyle(16.5, weight: .medium)
                                        Text("\(station.pattern.displayName) · \(station.workSeconds)s work · \(station.restSeconds)s rest")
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
                            if index < plan.stations.count - 1 { Hairline() }
                        }
                    }
                    .padding(.top, 18)

                    Button("Start with \(context.selected.title)") {
                        showingCircuitPreview = false
                        onBegin()
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(height: 54))
                    .padding(.top, 24)
                }
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(StudioPalette.ground.ignoresSafeArea())
            .inlineNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingCircuitPreview = false }
                        .foregroundStyle(StudioPalette.volt)
                }
            }
            .sheet(item: $inspectedExercise) { spec in
                ExerciseGuideSheet(exercise: spec)
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var bottomAction: some View {
        if context.isVoluntary {
            Button("Back", action: onCancel)
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneTertiary, size: 14))
                .frame(maxWidth: .infinity)
        } else if isStrictStage {
            if isAtDebtCap {
                Text("Debt at \(maxDebtMinutes)-min cap · complete reset to unlock")
                    .font(StudioType.ui(13, weight: .medium))
                    .foregroundStyle(StudioPalette.boneTertiary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else if showingOverrideReasons {
                StrictOverrideHoldDrawer(
                    onComplete: { tag in
                        showingOverrideReasons = false
                        onDebtOverride(tag)
                    },
                    onCancel: {
                        showingOverrideReasons = false
                    }
                )
                .padding(.top, 4)
            } else {
                Button("Debt override · +2 min debt") {
                    showingOverrideReasons = true
                }
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneTertiary, size: 13))
                .frame(maxWidth: .infinity)
            }
        } else if freeSnoozes == 0 && isAtDebtCap {
            Text("Debt at \(maxDebtMinutes)-min cap · complete reset to unlock")
                .font(StudioType.ui(13, weight: .medium))
                .foregroundStyle(StudioPalette.boneTertiary)
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Button(snoozeLine, action: onSnooze)
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneTertiary, size: 13))
                .frame(maxWidth: .infinity)
        }
    }

    private var secondLine: String {
        if let debt = context.selectedPlan?.debtMinutesIncluded, debt > 0 {
            return "\(debt) of those pay back debt."
        }
        return "Move the way your body wants today."
    }

    private var snoozeLine: String {
        switch freeSnoozes {
        case 0: "Snooze 15 min · adds 2 min debt"
        case 1: "Snooze 15 min · 1 free left today"
        default: "Snooze 15 min · \(freeSnoozes) free left today"
        }
    }

    private func tile(_ surface: SessionSurface) -> some View {
        let selected = context.selected == surface
        let plan = context.plans[surface]
        let render = heroExercise(for: surface, plan: plan)
        return Button {
            withAnimation(StudioMotion.base) { onSelect(surface) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(StudioPalette.raised)
                CaliMascotVideoView(
                    exerciseId: render,
                    isPlaying: selected,
                    glow: surface == .floor ? nil : StudioPalette.keyLight,
                    accessibilityLabel: Text("CALI demonstrating \(surface.title)")
                )
                .frame(width: 170, height: 170)
                .frame(maxWidth: .infinity)
                .offset(y: -62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(surface.title).posterStyle(28)
                    Text(plan.map { plan in
                        let mat = surface == .floor
                            ? Set(plan.stations.map(\.exerciseId).filter { catalog.exercise(withID: $0)?.requiresFloorMat == true })
                            : []
                        return SessionPlanVariants.summary(of: plan, leadingWith: mat)
                    } ?? "")
                        .font(StudioType.ui(13, weight: .regular))
                        .foregroundStyle(StudioPalette.boneSecondary)
                        .lineLimit(2, reservesSpace: true)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .frame(height: 256)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .strokeBorder(StudioPalette.volt, lineWidth: 2)
                        .padding(-3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func heroExercise(for surface: SessionSurface, plan: WorkoutPlan?) -> String {
        let stations = plan?.stations ?? []
        let pick: WorkoutStation?
        switch surface {
        case .floor:
            pick = stations.first { catalog.exercise(withID: $0.exerciseId)?.requiresFloorMat == true }
        case .standing:
            pick = stations.first { $0.pattern == .hinge || $0.pattern == .squat }
        }
        for id in [pick?.exerciseId, stations.first?.exerciseId].compactMap({ $0 }) where CaliArt.hasRender(for: id) {
            return id
        }
        return CaliArt.waiting
    }
}
