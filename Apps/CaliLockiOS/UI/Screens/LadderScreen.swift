import CaliLockCore
import CaliLockStudio
import SwiftUI

/// The four-stage ladder and the gate to the next stage.
struct LadderScreen: View {
    let model: LadderModel

    private let steps: [(stage: ProgressionStage, height: CGFloat, caption: String)] = [
        (.ignition, 90, "5 min"),
        (.momentum, 128, "10"),
        (.resilience, 172, "15"),
        (.mastery, 220, "15 + gear")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("The ladder").studioLabel(11.5)
                    .padding(.top, 18)
                Text("Stage \(model.stage.rawValue) of 4")
                    .posterStyle(58)
                    .padding(.top, 8)
                Text(subtitle)
                    .coachStyle(19, color: StudioPalette.boneLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                stairs
                    .padding(.top, 34)

                if let next = model.nextStage, !model.gates.isEmpty {
                    Text("Gate to \(next.displayName)").studioLabel(11.5)
                        .padding(.top, 44)
                    VStack(spacing: 0) {
                        ForEach(model.gates) { gate in
                            GateRow(gate: gate)
                            if gate.id != model.gates.last?.id { Hairline() }
                        }
                    }
                    .padding(.top, 10)
                }
            }
            .padding(.horizontal, PhoneLayout.side)
            .padding(.bottom, PhoneLayout.tabBarClearance)
        }
        .scrollIndicators(.hidden)
    }

    private var subtitle: String {
        guard let next = model.nextStage else { return "Top of the ladder. Keep the streak honest." }
        return "\(next.displayName) opens when you're ready — not on a date."
    }

    private var stairs: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(steps, id: \.stage) { step in
                    let current = step.stage == model.stage
                    let done = step.stage < model.stage
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(current || done ? StudioPalette.volt.opacity(done ? 0.45 : 1) : StudioPalette.wristWell)
                            .frame(height: step.height)
                            .overlay(alignment: .topLeading) {
                                Text(step.caption)
                                    .posterStyle(step.caption.count > 4 ? 18 : 22,
                                                 color: current ? StudioPalette.ground : StudioPalette.boneTertiary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 10)
                            }
                        if current {
                            CaliFigure(CaliArt.waiting, glow: nil, accessibilityLabel: Text("CALI on your current step"))
                                .frame(width: 112, height: 112)
                                .caliComposite()
                                .offset(y: -step.height + 12)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 96)
            HStack(spacing: 8) {
                ForEach(steps, id: \.stage) { step in
                    Text(step.stage.displayName)
                        .studioLabel(9.5, color: step.stage == model.stage ? StudioPalette.volt : StudioPalette.boneTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Stage \(model.stage.rawValue) of 4, \(model.stage.displayName)"))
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
