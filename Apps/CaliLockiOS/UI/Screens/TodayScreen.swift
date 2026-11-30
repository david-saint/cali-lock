import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Ledger-first home: the countdown to the next reset, the day's timeline and what happened so far.
struct TodayScreen: View {
    let model: TodayModel
    var onStart: () -> Void
    var onGentle: () -> Void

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

                Text("Today · \(timeString(model.windowStart))–\(timeString(model.windowEnd))")
                    .studioLabel(11.5)
                    .padding(.top, 44)

                TodayTimelineView(model: model)
                    .frame(height: 74)
                    .padding(.top, 18)

                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        TimelineRowView(row: row)
                        if row.id != model.rows.last?.id { Hairline() }
                    }
                }
                .padding(.top, 26)
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
    }

    private var hero: some View {
        ZStack(alignment: .topTrailing) {
            CaliFigure(CaliArt.waiting, glow: StudioPalette.volt, accessibilityLabel: Text("CALI, marching in place"))
                .frame(width: 164, height: 164)
                .caliComposite()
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
        switch model.nextKind {
        case .exerciseSnack?: "until your next posture snack"
        case .morningWarmup?: "until your morning warm-up"
        default: "until your next \(model.stage.displayName) reset"
        }
    }
}

/// The day as a line: done, snoozed, next and later slots, and where you are now.
struct TodayTimelineView: View {
    let model: TodayModel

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
                    markView(mark)
                        .position(x: x(mark.position, width), y: axisY - markHeight(mark.style) / 2)
                }

                if let now = model.nowPosition {
                    let nx = x(now, width)
                    Rectangle()
                        .fill(StudioPalette.bone.opacity(0.7))
                        .frame(width: 1.5, height: axisY - 2)
                        .position(x: nx, y: axisY / 2 + 1)
                    Circle()
                        .fill(StudioPalette.bone)
                        .frame(width: 7, height: 7)
                        .position(x: nx, y: 3)
                }

                ForEach(hourTicks, id: \.self) { hour in
                    Text(String(format: "%02d", hour.hour))
                        .font(StudioType.ui(11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(StudioPalette.boneTertiary)
                        .position(x: x(hour.position, width), y: axisY + 14)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Today's timeline"))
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
        let inset: CGFloat = 8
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
    private func markView(_ mark: TimelineMark) -> some View {
        let h = markHeight(mark.style)
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        switch mark.style {
        case .anchorDone:
            shape.fill(StudioPalette.volt).frame(width: 7, height: h)
        case .snackDone:
            shape.fill(StudioPalette.bone).frame(width: 7, height: h)
        case .snoozed:
            shape.strokeBorder(StudioPalette.bone.opacity(0.6), lineWidth: 1.5).frame(width: 7, height: h)
        case .next:
            shape.strokeBorder(StudioPalette.volt, lineWidth: 1.5).frame(width: 7, height: h)
        case .future:
            shape.fill(StudioPalette.bone.opacity(0.24)).frame(width: 7, height: h)
        }
    }
}

/// One row under the timeline.
struct TimelineRowView: View {
    let row: TimelineRow

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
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
        }
        .padding(.vertical, 15)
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
