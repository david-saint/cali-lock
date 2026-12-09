import CaliLockStudio
import SwiftUI

/// Pure state machine enforcing Stage 3/4's strict debt-override gate:
/// a non-empty reason tag plus a continuous 30-second press-and-hold (releasing early resets progress).
public struct StrictOverrideHoldTracker: Equatable, Sendable {
    public static let defaultRequiredSeconds: TimeInterval = 30

    public let requiredSeconds: TimeInterval
    public var reason: String
    public private(set) var isHolding: Bool = false
    public private(set) var holdStartedAt: Date?
    public private(set) var elapsedSeconds: TimeInterval = 0

    public init(requiredSeconds: TimeInterval = defaultRequiredSeconds, reason: String = "") {
        self.requiredSeconds = max(1, requiredSeconds)
        self.reason = reason
    }

    public var trimmedReason: String {
        reason.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var canBeginHold: Bool {
        !trimmedReason.isEmpty
    }

    public var progress: Double {
        min(1, max(0, elapsedSeconds / requiredSeconds))
    }

    @discardableResult
    public mutating func beginHold(at now: Date) -> Bool {
        guard canBeginHold, !isHolding else { return false }
        isHolding = true
        holdStartedAt = now
        elapsedSeconds = 0
        return true
    }

    /// Advances the active hold and returns the trimmed reason tag once the full duration has elapsed.
    @discardableResult
    public mutating func tick(at now: Date) -> String? {
        guard isHolding, let start = holdStartedAt else { return nil }
        guard canBeginHold else {
            cancelHold()
            return nil
        }
        elapsedSeconds = max(0, now.timeIntervalSince(start))
        guard elapsedSeconds >= requiredSeconds else { return nil }
        let completedReason = trimmedReason
        isHolding = false
        holdStartedAt = nil
        elapsedSeconds = 0
        return completedReason
    }

    public mutating func cancelHold() {
        isHolding = false
        holdStartedAt = nil
        elapsedSeconds = 0
    }
}

/// Interactive drawer for Stage 3/4 strict debt overrides on iOS: pick or enter a reason tag,
/// then press and hold continuously for 30 seconds to borrow 15 minutes (+2 min debt, max 1/day).
struct StrictOverrideHoldDrawer: View {
    let requiredSeconds: TimeInterval
    var onComplete: (String) -> Void
    var onCancel: () -> Void

    @State private var tracker: StrictOverrideHoldTracker
    @State private var holdTask: Task<Void, Never>?

    private static let presetTags = ["Call", "Meeting", "Deploy"]

    init(
        requiredSeconds: TimeInterval = StrictOverrideHoldTracker.defaultRequiredSeconds,
        onComplete: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.requiredSeconds = requiredSeconds
        self.onComplete = onComplete
        self.onCancel = onCancel
        self._tracker = State(initialValue: StrictOverrideHoldTracker(requiredSeconds: requiredSeconds))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Strict debt override · +2 min debt")
                    .font(StudioType.ui(12.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.coral)
                Spacer()
                Button("Close") {
                    cancelHold()
                    onCancel()
                }
                .buttonStyle(.plain)
                .font(StudioType.ui(12.5, weight: .medium))
                .foregroundStyle(StudioPalette.boneSecondary)
            }

            HStack(spacing: 8) {
                ForEach(Self.presetTags, id: \.self) { tag in
                    let isSelected = tracker.trimmedReason.caseInsensitiveCompare(tag) == .orderedSame
                    Button(tag) {
                        tracker.reason = tag.lowercased()
                    }
                    .font(StudioType.ui(13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StudioPalette.ground : StudioPalette.bone)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(
                        isSelected ? StudioPalette.coral : StudioPalette.wristWell,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .buttonStyle(.plain)
                }
            }

            TextField("Or type a brief reason…", text: $tracker.reason)
                .font(StudioType.ui(13.5))
                .foregroundStyle(StudioPalette.bone)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                )

            holdControl
        }
        .padding(14)
        .background(StudioPalette.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(StudioPalette.coral.opacity(0.35), lineWidth: 1)
        )
        .onDisappear {
            cancelHold()
        }
    }

    private var holdControl: some View {
        VStack(spacing: 8) {
            Text(
                tracker.isHolding
                    ? String(format: "Holding %.1f s / %d s — keep holding", tracker.elapsedSeconds, Int(requiredSeconds))
                    : "Press and hold \(Int(requiredSeconds)) s to borrow 15 min"
            )
            .font(StudioType.ui(13.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(tracker.canBeginHold ? StudioPalette.coral : StudioPalette.boneTertiary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        tracker.canBeginHold ? StudioPalette.coral.opacity(0.6) : StudioPalette.hairline,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard tracker.canBeginHold, !tracker.isHolding else { return }
                        startHold()
                    }
                    .onEnded { _ in
                        cancelHold()
                    }
            )
            .accessibilityLabel(Text("Press and hold \(Int(requiredSeconds)) seconds to borrow 15 minutes"))

            if tracker.isHolding {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(StudioPalette.bone.opacity(0.14))
                        Capsule()
                            .fill(StudioPalette.coral)
                            .frame(width: geo.size.width * tracker.progress)
                    }
                }
                .frame(height: 4)
            }
        }
    }

    private func startHold() {
        guard tracker.beginHold(at: Date()) else { return }
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { break }
                if let completedReason = tracker.tick(at: Date()) {
                    holdTask = nil
                    onComplete(completedReason)
                    break
                }
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        tracker.cancelHold()
    }
}
