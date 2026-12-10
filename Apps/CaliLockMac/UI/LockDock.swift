import CaliLockCore
import SwiftUI

// MARK: - Dock controls

struct LockDockButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LockDockButtonBody(configuration: configuration)
    }

    private struct LockDockButtonBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    DirectionCTheme.bone.opacity(isHovering || configuration.isPressed ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.2), value: isHovering)
        }
    }
}

struct EnvironmentModeToggle: View {
    let selectedMode: WorkoutEnvironmentMode
    let motion: ResolvedStudioMotion
    let onSelect: (WorkoutEnvironmentMode) -> Void

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkoutEnvironmentMode.allCases, id: \.self) { mode in
                let isSelected = mode == selectedMode
                Button {
                    onSelect(mode)
                } label: {
                    Text(mode.displayName)
                        .font(DirectionCTheme.body(13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? DirectionCTheme.ground : DirectionCTheme.boneSecondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background {
                            if isSelected {
                                if motion.allowsMovement {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(DirectionCTheme.bone)
                                        .matchedGeometryEffect(id: "mode.thumb", in: namespace)
                                } else {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(DirectionCTheme.bone)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(DirectionCTheme.controlFill, in: RoundedRectangle(cornerRadius: 10))
        .animation(motion.allowsMovement ? DirectionCTheme.Motion.base : (motion.animates ? .easeInOut(duration: 0.2) : nil), value: selectedMode)
    }
}

struct ActiveRecoverySwapButton: View {
    let isAlreadyActive: Bool
    /// The action alone, without the lead-in ("Swap to Active Recovery", "Active Recovery on").
    let short: Bool
    let onSwap: () -> Void

    var body: some View {
        Button(action: onSwap) {
            if isAlreadyActive {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(short ? "Active Recovery on" : "Active Recovery on · gentle mobility unlocks your screen")
                        .font(DirectionCTheme.body(13.5, weight: .semibold))
                }
                .foregroundStyle(DirectionCTheme.volt.opacity(0.85))
                .fixedSize()
            } else {
                (
                    Text(short ? "" : "Sore or low on energy? ")
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                    + Text("Swap to Active Recovery")
                        .fontWeight(.semibold)
                        .foregroundStyle(DirectionCTheme.bone)
                )
                .font(DirectionCTheme.body(13.5, weight: .medium))
                .fixedSize()
            }
        }
        .buttonStyle(LockDockButtonStyle())
        .disabled(isAlreadyActive)
    }
}

struct CameraSessionToggleButton: View {
    let isCameraDisabled: Bool
    let short: Bool
    let onToggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 7) {
                Image(systemName: isCameraDisabled ? "video.slash.fill" : "video.slash")
                    .font(.system(size: 12.5, weight: .semibold))
                if isCameraDisabled {
                    (
                        Text(short ? "Camera off" : "Camera off · ")
                            .fontWeight(.semibold)
                            .foregroundStyle(DirectionCTheme.ember)
                        + Text(short ? "" : "Turn on")
                            .fontWeight(.medium)
                            .foregroundStyle(DirectionCTheme.bone)
                    )
                    .font(DirectionCTheme.body(13.5, weight: .medium))
                } else {
                    Text(short ? "No camera" : "Disable camera")
                        .font(DirectionCTheme.body(13.5, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.bone)
                }
            }
            .foregroundStyle(isCameraDisabled ? DirectionCTheme.ember : DirectionCTheme.bone)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                isCameraDisabled
                    ? DirectionCTheme.ember.opacity(isHovering ? 0.22 : 0.14)
                    : DirectionCTheme.controlFill.opacity(isHovering ? 1.0 : 0.85),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isCameraDisabled ? DirectionCTheme.ember.opacity(0.45) : DirectionCTheme.hairline,
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isCameraDisabled ? "Re-enable camera tracking for this session" : "Disable camera for this session and run on the timer")
    }
}

struct EmergencySafetyCluster: View {
    let escapeProgress: EmergencyEscapeProgress
    let isPhraseDrawerOpen: Bool
    let onTogglePhraseDrawer: () -> Void

    var body: some View {
        let isHolding = escapeProgress.isHolding || escapeProgress.elapsedSeconds > 0

        HStack(alignment: .center, spacing: 9) {
            EmergencyTickRing(progress: escapeProgress)
                .frame(width: 20, height: 20)

            if isHolding {
                Text(
                    "Holding \(escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1))) s / \(Int(escapeProgress.requiredSeconds)) s"
                )
                .font(DirectionCTheme.body(12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(DirectionCTheme.coral)
            } else {
                (
                    Text("Hold ")
                        .foregroundStyle(DirectionCTheme.boneTertiary)
                    + Text("⌃⌥⌘⎋")
                        .tracking(1.5)
                        .foregroundStyle(DirectionCTheme.bone.opacity(0.7))
                    + Text(" 15 s")
                        .foregroundStyle(DirectionCTheme.boneTertiary)
                )
                .font(DirectionCTheme.body(12.5, weight: .medium))
            }

            Button(action: onTogglePhraseDrawer) {
                // As wide as the wider label in both states, so opening the drawer never reflows the dock.
                ZStack(alignment: .trailing) {
                    Text("Recovery phrase").hidden()
                    Text(isPhraseDrawerOpen ? "Hide phrase" : "Recovery phrase")
                        .underline(true, color: DirectionCTheme.bone.opacity(0.25))
                }
                .font(DirectionCTheme.body(12.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .padding(.vertical, 6)
                .padding(.leading, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// 15-tick circular hold ring (coral ticks fill as the emergency hold progresses).
struct EmergencyTickRing: View {
    let progress: EmergencyEscapeProgress

    var body: some View {
        let litCount = EmergencyHoldRingMetrics.litTickCount(for: progress)
        let total = EmergencyHoldRingMetrics.totalTicks

        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let outerR = min(size.width, size.height) * 0.48
            let innerR = outerR * 0.56

            for index in 0..<total {
                // Start at 12 o'clock (-pi/2) and advance clockwise.
                let theta = -CGFloat.pi * 0.5 + (CGFloat(index) / CGFloat(total)) * 2.0 * .pi
                let p1 = CGPoint(x: center.x + cos(theta) * innerR, y: center.y + sin(theta) * innerR)
                let p2 = CGPoint(x: center.x + cos(theta) * outerR, y: center.y + sin(theta) * outerR)

                var tick = Path()
                tick.move(to: p1)
                tick.addLine(to: p2)

                let isLit = index < litCount
                let color: Color = isLit
                    ? DirectionCTheme.coral
                    : DirectionCTheme.bone.opacity(litCount > 0 ? 0.2 : 0.35)
                context.stroke(
                    tick,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: isLit ? 1.8 : 1.3, lineCap: .round)
                )
            }
        }
    }
}

// MARK: - Inline drawers (strict override & recovery phrase)

struct StrictDebtOverrideDrawer: View {
    @Binding var reason: String
    let isHolding: Bool
    let elapsedSeconds: Double
    let requiredSeconds: Double
    let onBeginHold: (Double) -> Void
    let onCancelHold: () -> Void
    let onClose: () -> Void

    var body: some View {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Strict debt override · +2 min debt, reason and \(Int(requiredSeconds)) s hold required")
                    .font(DirectionCTheme.body(12.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.coral)
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(.plain)
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
            }

            HStack(spacing: 12) {
                TextField("Brief reason (for example, an urgent production incident)", text: $reason)
                    .textFieldStyle(.plain)
                    .font(DirectionCTheme.body(13))
                    .foregroundStyle(DirectionCTheme.bone)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(DirectionCTheme.controlFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                    }

                Text(
                    isHolding
                        ? "Holding \(elapsedSeconds, format: .number.precision(.fractionLength(1))) s / \(Int(requiredSeconds)) s"
                        : "Press and hold \(Int(requiredSeconds)) s to borrow 15 min"
                )
                .font(DirectionCTheme.body(12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(trimmedReason.isEmpty ? DirectionCTheme.boneTertiary : DirectionCTheme.coral)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(DirectionCTheme.controlFill, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            trimmedReason.isEmpty ? DirectionCTheme.hairline : DirectionCTheme.coral.opacity(0.55),
                            lineWidth: 1
                        )
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !trimmedReason.isEmpty, !isHolding else { return }
                            onBeginHold(requiredSeconds)
                        }
                        .onEnded { _ in
                            onCancelHold()
                        }
                )
            }

            if isHolding {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(DirectionCTheme.boneQuaternary)
                        Capsule()
                            .fill(DirectionCTheme.coral)
                            .frame(width: geo.size.width * min(1.0, max(0.0, elapsedSeconds / max(1.0, requiredSeconds))))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(14)
        .background(DirectionCTheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(DirectionCTheme.coral.opacity(0.3), lineWidth: 1)
        }
    }
}

struct RecoveryPhraseDrawer: View {
    @Binding var phraseInput: String
    let errorMessage: String?
    let onSubmit: () -> Void
    let onClose: () -> Void

    /// The field and the Unlock button share one height, so their edges meet on both rows.
    private static let controlHeight: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Emergency recovery phrase")
                    .font(DirectionCTheme.body(12.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.bone)
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(.plain)
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
            }

            HStack(spacing: 10) {
                TextField("Enter the 32-character recovery phrase", text: $phraseInput)
                    .textFieldStyle(.plain)
                    .font(DirectionCTheme.body(12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.bone)
                    .padding(.horizontal, 10)
                    .frame(height: Self.controlHeight)
                    .background(DirectionCTheme.controlFill, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                    }
                    .onSubmit(onSubmit)

                Button(action: onSubmit) {
                    Text("Unlock")
                        .font(DirectionCTheme.body(13, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.ground)
                        .padding(.horizontal, 16)
                        .frame(height: Self.controlHeight)
                        .background(DirectionCTheme.bone, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.coral)
            }
        }
        .padding(14)
        .background(DirectionCTheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}
