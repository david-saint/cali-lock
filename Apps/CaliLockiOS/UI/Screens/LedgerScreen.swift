import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Exercise debt: what is carried, the week's movement, and the entries behind the number.
struct LedgerScreen: View {
    let model: LedgerModel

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

                Text("This week · minutes moved").studioLabel(11.5)
                    .padding(.top, 44)
                WeekColumns(days: model.week)
                    .frame(height: 150)
                    .padding(.top, 16)

                if !model.entries.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(model.entries) { entry in
                            LedgerEntryRow(entry: entry)
                            if entry.id != model.entries.last?.id { Hairline() }
                        }
                    }
                    .padding(.top, 30)
                }
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
    }

    private var headline: String {
        switch model.anchorsToClear {
        case 0: "Nothing carried. Every lock is just the reset."
        case 1: "Lands on your next anchor, two minutes on top."
        case 2: "Lands on your next two anchors, two minutes each."
        default: "Lands on your next \(model.anchorsToClear) anchors, two minutes each."
        }
    }
}

private struct WeekColumns: View {
    let days: [LedgerDay]

    var body: some View {
        let peak = max(1, days.map(\.minutesMoved).max() ?? 1)
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(days) { day in
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if day.isFuture {
                        Circle().fill(StudioPalette.bone.opacity(0.16)).frame(width: 6, height: 6)
                    } else {
                        Text("\(day.minutesMoved)")
                            .font(StudioType.ui(12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(day.isToday ? StudioPalette.volt : StudioPalette.boneSecondary)
                        Capsule()
                            .fill(day.isToday ? StudioPalette.volt : StudioPalette.bone.opacity(day.minutesMoved == 0 ? 0.16 : 0.85))
                            .frame(width: 8, height: max(6, 92 * CGFloat(day.minutesMoved) / CGFloat(peak)))
                    }
                    Text(day.letter)
                        .studioLabel(10, color: day.isToday ? StudioPalette.volt : StudioPalette.boneTertiary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(day.minutesMoved) minutes"))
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
        }
        .padding(.vertical, 15)
        .accessibilityElement(children: .combine)
    }
}
