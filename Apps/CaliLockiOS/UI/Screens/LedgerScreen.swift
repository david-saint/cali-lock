import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Interactive Exercise Debt Ledger: pay down debt directly, tap any day column to inspect sessions, tap entries for details.
struct LedgerScreen: View {
    let model: LedgerModel
    let catalog: CalisthenicsCatalog
    var onPayDownDebt: () -> Void
    var onLogRPE: (UUID, Int) -> Void
    var onSelectHaptic: () -> Void

    @State private var selectedDayIndex: Int?
    @State private var inspectedEntry: (title: String, entry: SessionLogEntry)?

    private var selectedDay: LedgerDay? {
        guard let idx = selectedDayIndex else { return nil }
        return model.week.first { $0.index == idx }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Exercise debt").studioLabel(11.5)
                    .padding(.top, 18)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.debtMinutes > 0 ? "+\(model.debtMinutes)" : "0")
                        .posterStyle(150, color: model.debtMinutes > 0 ? StudioPalette.ember : StudioPalette.bone)
                        .monospacedDigit()
                    Text("min")
                        .posterStyle(38, color: model.debtMinutes > 0 ? StudioPalette.ember.opacity(0.7) : StudioPalette.boneSecondary)
                }
                .frame(height: 150, alignment: .bottom)
                Text(headline)
                    .coachStyle(21)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                Text("Debt caps at \(model.maxDebtMinutes) minutes. Past that, snoozing stops and the reset is the only way through.")
                    .coachStyle(15, color: StudioPalette.boneTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                if model.debtMinutes > 0 {
                    Button("Pay down +\(model.nextAnchorDebtMinutes) min debt now", action: onPayDownDebt)
                        .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.ember, height: 50))
                        .padding(.top, 20)
                }

                HStack {
                    Text("This week · tap a day to inspect").studioLabel(11.5)
                    Spacer()
                    if let day = selectedDay {
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            .studioLabel(10.5, color: StudioPalette.volt)
                    }
                }
                .padding(.top, 40)

                WeekColumns(
                    days: model.week,
                    selectedIndex: $selectedDayIndex,
                    onSelect: onSelectHaptic
                )
                .frame(height: 156)
                .padding(.top, 14)

                if let day = selectedDay {
                    dayDetailPanel(day)
                        .padding(.top, 16)
                        .transition(.opacity)
                }

                if !model.entries.isEmpty {
                    Text("Debt log").studioLabel(11.5)
                        .padding(.top, 30)
                    VStack(spacing: 0) {
                        ForEach(model.entries) { entry in
                            Button {
                                onSelectHaptic()
                                if let log = entry.logEntry {
                                    inspectedEntry = (entry.title, log)
                                }
                            } label: {
                                LedgerEntryRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                            if entry.id != model.entries.last?.id { Hairline() }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: Binding(
            get: { inspectedEntry != nil },
            set: { if !$0 { inspectedEntry = nil } }
        )) {
            if let inspected = inspectedEntry {
                SessionLogDetailSheet(
                    title: inspected.title,
                    entry: inspected.entry,
                    catalog: catalog,
                    onLogRPE: { rpe in onLogRPE(inspected.entry.id, rpe) }
                )
            }
        }
    }

    @ViewBuilder
    private func dayDetailPanel(_ day: LedgerDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            if day.sessions.isEmpty {
                Text("No completed sessions logged on \(day.date.formatted(.dateTime.weekday(.wide))).")
                    .font(StudioType.ui(13.5))
                    .foregroundStyle(StudioPalette.boneTertiary)
                    .padding(.vertical, 14)
            } else {
                ForEach(day.sessions) { session in
                    let title = TodayModel.title(for: session.kind, stage: session.stageAtSession)
                    Button {
                        onSelectHaptic()
                        inspectedEntry = (title, session)
                    } label: {
                        HStack {
                            Text(timeString(session.date))
                                .font(StudioType.ui(13.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(StudioPalette.boneTertiary)
                                .frame(width: 46, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).coachStyle(15.5, weight: .medium)
                                Text(TodayModel.duration(session.durationSeconds))
                                    .font(StudioType.ui(12.5))
                                    .foregroundStyle(StudioPalette.boneTertiary)
                            }
                            Spacer()
                            if session.formMeasured != false {
                                Text("\(Int((session.averageFormScore * 100).rounded()))%")
                                    .font(StudioType.ui(14, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(StudioPalette.volt)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(StudioPalette.boneTertiary)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if session.id != day.sessions.last?.id { Hairline() }
                }
            }
            Hairline()
        }
    }

    private var headline: String {
        let owed = model.nextAnchorDebtMinutes
        guard owed > 0 else {
            return "Nothing carried. Every lock is just the reset."
        }
        return "Lands on your next anchor — \(owed) min added on top."
    }
}

private struct WeekColumns: View {
    let days: [LedgerDay]
    @Binding var selectedIndex: Int?
    var onSelect: () -> Void

    var body: some View {
        let peak = max(1, days.map(\.minutesMoved).max() ?? 1)
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(days) { day in
                let selected = selectedIndex == day.index
                Button {
                    guard !day.isFuture else { return }
                    withAnimation(StudioMotion.base) {
                        selectedIndex = selected ? nil : day.index
                    }
                    onSelect()
                } label: {
                    VStack(spacing: 8) {
                        Spacer(minLength: 0)
                        if day.isFuture {
                            Circle().fill(StudioPalette.bone.opacity(0.16)).frame(width: 6, height: 6)
                        } else {
                            Text("\(day.minutesMoved)")
                                .font(StudioType.ui(12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(selected || day.isToday ? StudioPalette.volt : StudioPalette.boneSecondary)
                            Capsule()
                                .fill(
                                    selected || day.isToday
                                        ? StudioPalette.volt
                                        : StudioPalette.bone.opacity(day.minutesMoved == 0 ? 0.16 : 0.85)
                                )
                                .frame(width: selected ? 12 : 8, height: max(6, 92 * CGFloat(day.minutesMoved) / CGFloat(peak)))
                        }
                        Text(day.letter)
                            .studioLabel(10, color: selected || day.isToday ? StudioPalette.volt : StudioPalette.boneTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        selected ? StudioPalette.wristWell.opacity(0.85) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(day.date.formatted(.dateTime.weekday(.wide))), \(day.minutesMoved) minutes"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct LedgerEntryRow: View {
    let entry: LedgerEntry

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).coachStyle(17, weight: .medium)
                Text(entry.date.formatted(.dateTime.weekday(.wide).hour().minute()))
                    .font(StudioType.ui(13, weight: .regular))
                    .foregroundStyle(StudioPalette.boneTertiary)
            }
            Spacer()
            Text(entry.minutes > 0 ? "+\(entry.minutes) min" : "−\(-entry.minutes) min")
                .font(StudioType.ui(16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(entry.minutes > 0 ? StudioPalette.ember : StudioPalette.volt)
            if entry.logEntry != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudioPalette.boneTertiary.opacity(0.7))
            }
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
