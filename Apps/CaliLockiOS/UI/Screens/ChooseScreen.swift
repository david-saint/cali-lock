import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Pick the surface: Floor or Standing, or take the gentle path.
struct ChooseScreen: View {
    let context: ChooseContext
    let catalog: CalisthenicsCatalog
    let freeSnoozes: Int
    var onSelect: (SessionSurface) -> Void
    var onBegin: () -> Void
    var onGentle: () -> Void
    var onSnooze: () -> Void

    private var minutes: Int {
        max(1, Int((Double(context.selectedPlan?.totalDurationSeconds ?? 300) / 60).rounded()))
    }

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
                    .font(StudioType.coach(30, weight: .regular))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)

                HStack(spacing: 12) {
                    ForEach(SessionSurface.allCases, id: \.self) { surface in
                        tile(surface)
                    }
                }
                .padding(.top, 28)

                Spacer(minLength: 20)

                Button("Start with \(context.selected.title)", action: onBegin)
                    .buttonStyle(StudioPrimaryButtonStyle(height: 56))

                Button(action: onGentle) {
                    HStack(spacing: 8) {
                        Image(systemName: "leaf")
                            .font(.system(size: 15, weight: .medium))
                        Text("Sore or low energy? Go gentle")
                    }
                }
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.ember, size: 16))
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

                Button(snoozeLine, action: onSnooze)
                    .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneTertiary, size: 13))
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, 6)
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
                // The floor render's mat sits above the figure's glow line, so its pool would float under the mat.
                CaliFigure(render, glow: surface == .floor ? nil : StudioPalette.keyLight,
                           accessibilityLabel: Text("CALI demonstrating \(surface.title)"))
                    .frame(width: 176, height: 176)
                    .caliComposite()
                    .frame(maxWidth: .infinity)
                    .offset(y: -66)
                VStack(alignment: .leading, spacing: 4) {
                    Text(surface.title).posterStyle(28)
                    Text(plan.map { plan in
                        // Floor leads with its mat moves, so the two tiles show what actually differs.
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
            .frame(height: 270)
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

    /// The render on each tile: the plan's most characteristic move for that surface.
    private func heroExercise(for surface: SessionSurface, plan: WorkoutPlan?) -> String {
        let stations = plan?.stations ?? []
        let pick: WorkoutStation?
        switch surface {
        case .floor:
            pick = stations.first { catalog.exercise(withID: $0.exerciseId)?.requiresFloorMat == true }
        case .standing:
            pick = stations.first { $0.pattern == .hinge || $0.pattern == .squat }
        }
        // Never show a move the plan does not contain: fall back to the plan's first station.
        for id in [pick?.exerciseId, stations.first?.exerciseId].compactMap({ $0 }) where CaliArt.hasRender(for: id) {
            return id
        }
        return CaliArt.waiting
    }
}
