import CaliLockStudio
import SwiftUI

/// The floating tab bar: a 66 pt capsule in the wrist-well tone, the selected tab in Volt on a faint pill.
struct FloatingTabBar: View {
    @Binding var selection: AppTab
    var onSelect: () -> Void = {}

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button {
                    if selection != tab {
                        onSelect()
                        withAnimation(StudioMotion.base) { selection = tab }
                    }
                } label: {
                    item(tab)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 7)
        .frame(height: PhoneLayout.tabBarHeight)
        .background(
            Capsule()
                .fill(StudioPalette.wristWell.opacity(0.96))
                .overlay(Capsule().strokeBorder(StudioPalette.bone.opacity(0.06), lineWidth: 1))
                .shadow(color: .black.opacity(0.6), radius: 24, y: 10)
        )
        .padding(.horizontal, PhoneLayout.side)
    }

    private func item(_ tab: AppTab) -> some View {
        let selected = selection == tab
        return VStack(spacing: 4) {
            TabGlyph(tab: tab)
                .stroke(selected ? StudioPalette.volt : StudioPalette.boneTertiary,
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .frame(width: 22, height: 22)
            Text(tab.title)
                .font(StudioType.ui(10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? StudioPalette.volt : StudioPalette.boneTertiary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background {
            if selected {
                Capsule().fill(StudioPalette.bone.opacity(0.08))
            }
        }
        .contentShape(Capsule())
    }
}

/// Stroke icons drawn to match the board (thin, round caps), not filled symbols.
struct TabGlyph: Shape {
    var tab: AppTab

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        switch tab {
        case .today:
            // A ring with a tick at twelve: the day's clock.
            p.addEllipse(in: rect.insetBy(dx: w * 0.1, dy: h * 0.1))
            p.move(to: CGPoint(x: w * 0.5, y: h * 0.28))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.5))
            p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.6))
        case .ladder:
            // Three rising steps.
            p.move(to: CGPoint(x: w * 0.08, y: h * 0.86))
            p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.64))
            p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.64))
            p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.4))
            p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.4))
            p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.16))
            p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.16))
            p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.86))
            p.closeSubpath()
        case .ledger:
            // A page with balance lines, one short.
            p.addRoundedRect(in: CGRect(x: w * 0.16, y: h * 0.08, width: w * 0.68, height: h * 0.84), cornerSize: CGSize(width: 3, height: 3))
            for (i, y) in [0.32, 0.5, 0.68].enumerated() {
                p.move(to: CGPoint(x: w * 0.32, y: h * y))
                p.addLine(to: CGPoint(x: w * (i == 2 ? 0.52 : 0.68), y: h * y))
            }
        case .settings:
            // Two sliders.
            for (y, knob) in [(0.32, 0.36), (0.68, 0.64)] {
                p.move(to: CGPoint(x: w * 0.08, y: h * y))
                p.addLine(to: CGPoint(x: w * 0.92, y: h * y))
                p.addEllipse(in: CGRect(x: w * knob - w * 0.1, y: h * y - h * 0.1, width: w * 0.2, height: h * 0.2))
            }
        }
        return p
    }
}
