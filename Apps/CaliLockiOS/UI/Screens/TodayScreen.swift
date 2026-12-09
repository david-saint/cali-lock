import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Ledger-first home: live countdown, proactive Pause, tappable timeline & session drill-downs, and workout preview.
struct TodayScreen: View {
    let model: TodayModel
    let catalog: CalisthenicsCatalog
    var upcomingPlan: () -> WorkoutPlan
    var onStart: () -> Void
    var onGentle: () -> Void
    var onPause: (Int) -> Void
    var onResumePause: () -> Void
    var onLogRPE: (UUID, Int) -> Void
    var onSelectHaptic: () -> Void

    @State private var selectedMarkID: String?
    @State private var inspectedRow: TimelineRow?
    @State private var showingPauseDurations = false

    private var selectedMark: TimelineMark? {
        guard let id = selectedMarkID else { return nil }
        return model.marks.first { $0.id == id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                    .padding(.top, 18)

                StudioMeter(progress: model.intervalProgress)
                    .padding(.top, 26)
                    .accessibilityLabel(Text("\(Int(model.intervalProgress * 100)) percent of the way to the next reset"))

                HStack(spacing: 12) {
                    Button("Start now", action: onStart)
                        .buttonStyle(StudioPrimaryButtonStyle(height: 50))
                    Button(action: onGentle) {
                        Label("Go gentle", systemImage: "leaf")
                            .labelStyle(.titleOnly)
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 50))
                }
                .padding(.top, 24)

                pauseBar
                    .padding(.top, 12)

                HStack(alignment: .firstTextBaseline) {
                    Text("Today · \(timeString(model.windowStart))–\(timeString(model.windowEnd))")
                        .studioLabel(11.5)
                    Spacer()
                    if let mark = selectedMark {
                        Text("\(timeString(mark.date)) · \(mark.label)")
                            .font(StudioType.ui(12, weight: .medium))
                            .foregroundStyle(StudioPalette.volt)
                            .lineLimit(1)
                            .transition(.opacity)
                    }
                }
                .padding(.top, 34)

                TodayTimelineView(
                    model: model,
                    selectedMarkID: $selectedMarkID,
                    onSelect: onSelectHaptic
                )
                .frame(height: 78)
                .padding(.top, 14)

                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        Button {
                            onSelectHaptic()
                            inspectedRow = row
                        } label: {
                            TimelineRowView(row: row)
                        }
                        .buttonStyle(.plain)
                        if row.id != model.rows.last?.id { Hairline() }
                    }
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $inspectedRow) { row in
            if row.status == .next {
                UpcomingWorkoutSheet(
                    row: row,
                    plan: upcomingPlan(),
                    catalog: catalog,
                    onStartNow: {
                        inspectedRow = nil
                        onStart()
                    }
                )
            } else if let entry = row.entry {
                SessionLogDetailSheet(
                    title: row.title,
                    entry: entry,
                    catalog: catalog,
                    onLogRPE: { rpe in onLogRPE(entry.id, rpe) }
                )
            }
        }
        .confirmationDialog("Pause locks for how long?", isPresented: $showingPauseDurations, titleVisibility: .visible) {
            ForEach(model.pauseEligibility?.allowedDurationsMinutes ?? [60], id: \.self) { mins in
                Button(durationLabel(mins)) { onPause(mins) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One proactive pause per day. Never counts as a snooze or adds debt.")
        }
    }

    // MARK: - Proactive Pause Bar

    @ViewBuilder
    private var pauseBar: some View {
        if let active = model.activePause {
            HStack(spacing: 12) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(StudioPalette.ember)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paused until \(timeString(active.scheduledEnd))")
                        .font(StudioType.ui(14, weight: .semibold))
                        .foregroundStyle(StudioPalette.bone)
                    Text("No locks until then · doesn't count as a snooze")
                        .font(StudioType.ui(12))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                Spacer()
                Button("Resume", action: onResumePause)
                    .font(StudioType.ui(13.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.ember)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(StudioPalette.ember.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if let eligibility = model.pauseEligibility, eligibility.isAvailable {
            Button {
                onSelectHaptic()
                if eligibility.requiresResumeTimeChoice {
                    showingPauseDurations = true
                } else {
                    onPause(eligibility.defaultDurationMinutes)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 14, weight: .medium))
                    Text(
                        eligibility.requiresResumeTimeChoice
                            ? "Pause locks (1/day · doesn't add debt)"
                            : "Pause \(durationLabel(eligibility.defaultDurationMinutes)) · 1 free pause today"
                    )
                    .font(StudioType.ui(13.5, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                .foregroundStyle(StudioPalette.boneSecondary)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
        }
    }

    private func durationLabel(_ minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m"
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack(alignment: .topTrailing) {
            CaliMascotVideoView(
                exerciseId: CaliArt.waiting,
                isPlaying: true,
                glow: StudioPalette.volt,
                accessibilityLabel: Text("CALI, marching in place")
            )
            .frame(width: 164, height: 164)
            .offset(x: 18, y: -6)

            VStack(alignment: .leading, spacing: 0) {
                Text("Day \(model.dayNumber) · \(model.stage.displayName)")
                    .studioLabel(11.5)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.minutesUntilNext.map(String.init) ?? "—")
                        .posterStyle(150)
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    Text("min")
                        .posterStyle(38, color: StudioPalette.boneSecondary)
                }
                .padding(.top, 2)
                .frame(height: 150, alignment: .bottom)
                Text(subtitle)
                    .coachStyle(21, color: StudioPalette.boneLabel)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if model.activePause != nil {
            return "schedule paused · next reset deferred"
        }
        switch model.nextKind {
        case .exerciseSnack?: return "until your next posture snack"
        case .morningWarmup?: return "until your morning warm-up"
        default: return "until your next \(model.stage.displayName) reset"
        }
    }
}

/// The day as an interactive line: tap any mark to inspect its time and label.
struct TodayTimelineView: View {
    let model: TodayModel
    @Binding var selectedMarkID: String?
    var onSelect: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let axisY = proxy.size.height - 22
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(StudioPalette.bone.opacity(0.20))
                    .frame(width: width, height: 1)
                    .offset(y: axisY)

                ForEach(model.marks) { mark in
                    let isSelected = selectedMarkID == mark.id
                    Button {
                        withAnimation(StudioMotion.base) {
                            selectedMarkID = isSelected ? nil : mark.id
                        }
                        onSelect()
                    } label: {
                        markView(mark, selected: isSelected)
                            .frame(width: 24, height: markHeight(mark.style) + 12, alignment: .bottom)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: x(mark.position, width), y: axisY - (markHeight(mark.style) + 12) / 2)
                    .accessibilityLabel(Text("\(timeString(mark.date)), \(mark.label)"))
                }

                if let now = model.nowPosition {
                    let nx = x(now, width)
                    Rectangle()
                        .fill(StudioPalette.bone.opacity(0.7))
                        .frame(width: 1.5, height: axisY - 2)
                        .position(x: nx, y: axisY / 2 + 1)
                        .allowsHitTesting(false)
                    Circle()
                        .fill(StudioPalette.bone)
                        .frame(width: 7, height: 7)
                        .position(x: nx, y: 3)
                        .allowsHitTesting(false)
                }

                ForEach(hourTicks, id: \.self) { hour in
                    Text(String(format: "%02d", hour.hour))
                        .font(StudioType.ui(11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(StudioPalette.boneTertiary)
                        .position(x: x(hour.position, width), y: axisY + 14)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private struct HourTick: Hashable { let hour: Int; let position: Double }

    private var hourTicks: [HourTick] {
        let calendar = Calendar.current
        let span = model.windowEnd.timeIntervalSince(model.windowStart)
        guard span > 0 else { return [] }
        var ticks: [HourTick] = []
        var cursor = model.windowStart
        while cursor <= model.windowEnd {
            let hour = calendar.component(.hour, from: cursor)
            if hour % 3 == 0 {
                ticks.append(HourTick(hour: hour, position: cursor.timeIntervalSince(model.windowStart) / span))
            }
            cursor = cursor.addingTimeInterval(3_600)
        }
        return ticks
    }

    private func x(_ position: Double, _ width: CGFloat) -> CGFloat {
        let inset: CGFloat = 10
        return inset + (width - inset * 2) * position
    }

    private func markHeight(_ style: TimelineMark.Style) -> CGFloat {
        switch style {
        case .anchorDone: 34
        case .snackDone, .snoozed: 20
        case .next: 26
        case .future: 14
        }
    }

    @ViewBuilder
    private func markView(_ mark: TimelineMark, selected: Bool) -> some View {
        let h = markHeight(mark.style) + (selected ? 6 : 0)
        let w: CGFloat = selected ? 9 : 7
        let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
        switch mark.style {
        case .anchorDone:
            shape.fill(StudioPalette.volt).frame(width: w, height: h)
        case .snackDone:
            shape.fill(selected ? StudioPalette.volt : StudioPalette.bone).frame(width: w, height: h)
        case .snoozed:
            shape.strokeBorder(selected ? StudioPalette.ember : StudioPalette.bone.opacity(0.6), lineWidth: selected ? 2 : 1.5).frame(width: w, height: h)
        case .next:
            shape.strokeBorder(StudioPalette.volt, lineWidth: selected ? 2.2 : 1.5).frame(width: w, height: h)
        case .future:
            shape.fill(selected ? StudioPalette.bone.opacity(0.65) : StudioPalette.bone.opacity(0.24)).frame(width: w, height: h)
        }
    }
}

/// One tappable row under the timeline.
struct TimelineRowView: View {
    let row: TimelineRow

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(timeString(row.date))
                .font(StudioType.ui(15, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(StudioPalette.boneTertiary)
                .frame(width: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .coachStyle(17, weight: .medium)
                Text(row.detail)
                    .font(StudioType.ui(13, weight: .regular))
                    .foregroundStyle(StudioPalette.boneTertiary)
            }
            Spacer(minLength: 8)
            status
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StudioPalette.boneTertiary.opacity(0.7))
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        switch row.status {
        case let .done(form):
            Text(form.map { "\($0)%" } ?? "Done")
                .posterStyle(24, color: StudioPalette.volt)
                .monospacedDigit()
        case .snoozed:
            Text("Snoozed").studioLabel(10.5, color: StudioPalette.boneTertiary)
        case .next:
            Text("Next").studioLabel(10.5, color: StudioPalette.volt)
        }
    }
}

// MARK: - Interactive Detail Sheets

/// Detail sheet for any completed or snoozed session entry (also used by Ledger).
struct SessionLogDetailSheet: View {
    let title: String
    let entry: SessionLogEntry
    let catalog: CalisthenicsCatalog
    var onLogRPE: ((Int) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedExercise: ExerciseSpec?
    @State private var currentRPE: Int?

    init(title: String, entry: SessionLogEntry, catalog: CalisthenicsCatalog, onLogRPE: ((Int) -> Void)? = nil) {
        self.title = title
        self.entry = entry
        self.catalog = catalog
        self.onLogRPE = onLogRPE
        self._currentRPE = State(initialValue: entry.reportedRPE)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute()))
                        .studioLabel(11, color: StudioPalette.volt)
                        .padding(.top, 8)
                    Text(title)
                        .posterStyle(44)
                        .padding(.top, 4)

                    if entry.completed {
                        HStack(spacing: 0) {
                            metric(TodayModel.duration(entry.durationSeconds), "Duration")
                            Rectangle().fill(StudioPalette.hairline).frame(width: 1, height: 36)
                            metric(
                                entry.formMeasured == false ? "—" : "\(Int((entry.averageFormScore * 100).rounded()))%",
                                "Form",
                                tint: StudioPalette.volt
                            )
                            Rectangle().fill(StudioPalette.hairline).frame(width: 1, height: 36)
                            metric(currentRPE.map { "\($0)/10" } ?? "—", "RPE")
                        }
                        .padding(.top, 22)

                        if let onLogRPE {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Effort rating (RPE)").studioLabel(11)
                                HStack(spacing: 5) {
                                    ForEach(1...10, id: \.self) { value in
                                        let selected = currentRPE == value
                                        Button {
                                            currentRPE = value
                                            onLogRPE(value)
                                        } label: {
                                            Text("\(value)")
                                                .font(StudioType.ui(13, weight: selected ? .bold : .medium))
                                                .monospacedDigit()
                                                .foregroundStyle(selected ? StudioPalette.ground : StudioPalette.bone)
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 34)
                                                .background(
                                                    selected ? StudioPalette.volt : StudioPalette.wristWell,
                                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.top, 26)
                        }

                        if !entry.exerciseIds.isEmpty {
                            Text("Moves performed · tap for form guide")
                                .studioLabel(11)
                                .padding(.top, 28)

                            VStack(spacing: 0) {
                                ForEach(Array(entry.exerciseIds.enumerated()), id: \.offset) { index, exId in
                                    let spec = catalog.exercise(withID: exId)
                                    Button {
                                        if let spec { selectedExercise = spec }
                                    } label: {
                                        HStack {
                                            Text("\(index + 1).")
                                                .font(StudioType.ui(13, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(StudioPalette.boneTertiary)
                                                .frame(width: 24, alignment: .leading)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(ExerciseCopy.shortName(for: exId, fallback: spec?.name ?? exId))
                                                    .coachStyle(16, weight: .medium)
                                                if let spec {
                                                    Text("\(spec.pattern.displayName) · Tier \(spec.tier)")
                                                        .font(StudioType.ui(12.5))
                                                        .foregroundStyle(StudioPalette.boneTertiary)
                                                }
                                            }
                                            Spacer()
                                            if spec != nil {
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(StudioPalette.boneTertiary)
                                            }
                                        }
                                        .padding(.vertical, 12)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    if index < entry.exerciseIds.count - 1 { Hairline() }
                                }
                            }
                            .padding(.top, 6)
                        }
                    } else {
                        Text("This slot was deferred (\(entry.overrideReason ?? "snooze")). Borrowed minutes roll onto your next anchor.")
                            .coachStyle(16, color: StudioPalette.boneLabel)
                            .padding(.top, 16)
                    }
                }
                .padding(.horizontal, PhoneLayout.side)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(StudioPalette.ground.ignoresSafeArea())
            .inlineNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(StudioPalette.volt)
                }
            }
            .sheet(item: $selectedExercise) { spec in
                ExerciseGuideSheet(exercise: spec)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func metric(_ value: String, _ label: String, tint: Color = StudioPalette.bone) -> some View {
        VStack(spacing: 4) {
            Text(value).posterStyle(30, color: tint).monospacedDigit()
            Text(label).studioLabel(9.5, color: StudioPalette.boneTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Preview sheet for the next scheduled reset on Today.
struct UpcomingWorkoutSheet: View {
    let row: TimelineRow
    let plan: WorkoutPlan
    let catalog: CalisthenicsCatalog
    var onStartNow: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedExercise: ExerciseSpec?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Scheduled at \(timeString(row.date)) · \(plan.stage.displayName)")
                        .studioLabel(11, color: StudioPalette.volt)
                        .padding(.top, 8)
                    Text(row.title)
                        .posterStyle(44)
                        .padding(.top, 4)
                    Text("\(TodayModel.duration(plan.totalDurationSeconds)) · \(plan.stations.count) stations. Tap any move to inspect its form guide.")
                        .coachStyle(16, color: StudioPalette.boneLabel)
                        .padding(.top, 6)

                    VStack(spacing: 0) {
                        ForEach(Array(plan.stations.enumerated()), id: \.offset) { index, station in
                            let spec = catalog.exercise(withID: station.exerciseId)
                            Button {
                                if let spec { selectedExercise = spec }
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
                                        Text("\(station.pattern.displayName) · \(station.workSeconds)s work / \(station.restSeconds)s rest")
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
                    .padding(.top, 20)

                    Button("Start this reset now", action: onStartNow)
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
                    Button("Close") { dismiss() }
                        .foregroundStyle(StudioPalette.boneSecondary)
                }
            }
            .sheet(item: $selectedExercise) { spec in
                ExerciseGuideSheet(exercise: spec)
            }
        }
        .preferredColorScheme(.dark)
    }
}
