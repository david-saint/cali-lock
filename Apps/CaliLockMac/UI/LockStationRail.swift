import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Station rail (grouped by move)

struct LockStationRail: View {
    let model: StationRailModel
    let isResting: Bool
    let motion: ResolvedStudioMotion

    @Namespace private var railNamespace
    @Environment(\.lockPhaseTint) private var tint

    var body: some View {
        // Regular rows when they fit, then compact rows, then dense rows; names never truncate. Dense rows show only
        // whole rows that fit (the current move always among them) and a quiet "+N more" above and under them.
        ViewThatFits(in: .vertical) {
            stack(.regular, shown: model.moves.indices)
            stack(.compact, shown: model.moves.indices)
            ForEach(denseWindows, id: \.self) { shown in
                stack(.dense, shown: shown)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(motion.animates ? DirectionCTheme.Motion.base : nil, value: model.currentMoveIndex)
        .padding(.trailing, 14)
        .overlay(alignment: .trailing) {
            LinearGradient(
                stops: [
                    .init(color: DirectionCTheme.hairline.opacity(0), location: 0),
                    .init(color: DirectionCTheme.hairline, location: 0.12),
                    .init(color: DirectionCTheme.hairline, location: 0.88),
                    .init(color: DirectionCTheme.hairline.opacity(0), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: 1)
        }
    }

    /// Dense windows, roomiest first: every move, then the first rows down to the current move, then windows that
    /// end on the current move and drop rows above it, down to the current move alone.
    private var denseWindows: [Range<Int>] {
        let count = model.moves.count
        let focus = min(model.currentMoveIndex ?? 0, max(0, count - 1))
        let fromTop = stride(from: count, to: focus, by: -1).map { 0..<$0 }
        let onFocus = (0..<focus).map { ($0 + 1)..<(focus + 1) }
        return fromTop + onFocus
    }

    /// Rows hug their content and every gap between rows is equal: up to 86 pt in regular rows (about the
    /// concept's 150 pt cells), shared out evenly in compact and dense rows.
    private func stack(_ density: LockRailDensity, shown: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, density == .regular ? 20 : density == .compact ? 14 : 10)
            LockRailRows(
                minGap: density == .regular ? 14 : density == .compact ? 10 : 8,
                maxGap: density == .regular ? 86 : .infinity,
                topShare: density == .regular ? 36.0 / 86 : 0,
                bottomShare: density == .dense ? 0 : 1
            ) {
                if shown.lowerBound > 0 { moreLabel(shown.lowerBound) }
                ForEach(model.moves[shown]) { move in
                    LockRailMoveRow(
                        move: move,
                        maxSets: model.totalRounds,
                        isResting: isResting,
                        density: density,
                        motion: motion,
                        namespace: railNamespace,
                        tint: tint
                    )
                }
                if shown.upperBound < model.moves.count { moreLabel(model.moves.count - shown.upperBound) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.bottom, LockStageLayout.railClockClearance)
    }

    /// Every move row keeps its own VoiceOver label, so the count is visual only.
    private func moreLabel(_ hidden: Int) -> some View {
        Text("+\(hidden) more")
            .font(DirectionCTheme.body(12, weight: .medium))
            .foregroundStyle(DirectionCTheme.boneTertiary)
            .padding(.leading, LockRailMoveRow.textInset)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var header: some View {
        if !model.moves.isEmpty {
            let title = model.totalRounds > 1 ? model.roundTitle : model.title
            VStack(alignment: .leading, spacing: 4) {
                if !title.isEmpty {
                    Text(title)
                        .font(DirectionCTheme.displayHeavy(15))
                        .foregroundStyle(DirectionCTheme.bone.opacity(0.85))
                        .contentTransition(.identity)
                }
                if !model.summary.isEmpty {
                    Text(model.summary)
                        .font(DirectionCTheme.body(12, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneTertiary)
                }
            }
        }
    }
}

enum LockRailDensity {
    /// 38 pt numerals, 64 pt bars.
    case regular
    /// 28 pt numerals, 52 pt bars.
    case compact
    /// Numeral and name on one line, set dots under them, no status line (the current move stays compact).
    case dense
}

/// Rail rows at their own height with one equal gap between them, a whole number of pixels so identical rows land
/// on identical pixels; `topShare` of a gap goes above the first row and `bottomShare` below the last, and once
/// `maxGap` is reached the leftover stays below the last row.
struct LockRailRows: Layout {
    let minGap: CGFloat
    let maxGap: CGFloat
    let topShare: CGFloat
    let bottomShare: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height }.reduce(0, +)
            + minGap * CGFloat(max(0, subviews.count - 1))
        let proposed = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: proposal.width ?? 0, height: max(ideal, proposed))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(width).height }
        let slots = CGFloat(max(0, subviews.count - 1)) + topShare + bottomShare
        let share = slots > 0 ? (bounds.height - heights.reduce(0, +)) / slots : 0
        let gap = min(maxGap, max(minGap, share.rounded(.down)))
        var y = bounds.minY + (gap * topShare).rounded(.down)
        for (subview, height) in zip(subviews, heights) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: width)
            y += height + gap
        }
    }
}

struct LockRailMoveRow: View {
    let move: StationRailModel.Move
    /// The rail's largest set count: every row's dot group is that wide, so the status lines share one x.
    let maxSets: Int
    let isResting: Bool
    let density: LockRailDensity
    let motion: ResolvedStudioMotion
    let namespace: Namespace.ID
    let tint: Color

    /// The text column's inset from the row's leading edge (bar 3 + spacing 15).
    nonisolated static let textInset: CGFloat = 18

    /// The current move keeps the compact layout in a dense rail.
    private var style: LockRailDensity { density == .dense && move.isCurrent ? .compact : density }
    private var barHeight: CGFloat { style == .regular ? 64 : style == .compact ? 52 : 36 }
    private var numeralSize: CGFloat { style == .regular ? 38 : style == .compact ? 28 : 20 }

    /// The numeral's ascender band above the digits, less the subtitle's ~3 pt descent below its ink.
    private var numeralTopTrim: CGFloat {
        let font = DirectionCTheme.displayHeavyNSFont(numeralSize)
        return font.ascender - font.capHeight - 3
    }

    private var isDone: Bool { move.isComplete }

    var body: some View {
        HStack(alignment: .center, spacing: Self.textInset - 3) {
            bar
                .opacity(isResting ? 0.7 : 1)
                .animation(motion.animates ? .easeInOut(duration: 0.8) : nil, value: isResting)

            VStack(alignment: .leading, spacing: 0) {
                if style == .dense {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        numeral.frame(width: 24, alignment: .leading)
                        name
                    }
                    status.padding(.top, 5)
                } else {
                    numeral
                        // The empty band above the digits is trimmed to the subtitle's descent, so the bar centres on
                        // the row's ink; the descender band is trimmed too, so the numeral groups with its own name.
                        .padding(.top, -numeralTopTrim)
                        .padding(.bottom, -6)
                    name.padding(.top, style == .compact ? 2 : 3)
                    status.padding(.top, style == .compact ? 5 : 7)
                }
            }
        }
        .animation(motion.animates ? .easeInOut(duration: 0.5) : nil, value: move.isCurrent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var numeral: some View {
        let text = StationHeroMetrics.formattedTwoDigitCount(move.ordinal)
        return Text(text)
            .font(DirectionCTheme.displayHeavy(numeralSize).monospacedDigit())
            .foregroundStyle(numeralColor)
            .lineLimit(1)
    }

    /// No line limit: a long name wraps and never truncates. Hyphens render as U+2011 NON-BREAKING HYPHEN so
    /// "Y-T-W" or "Push-Up" never splits across lines.
    private var name: some View {
        Text(move.exerciseName.replacingOccurrences(of: "-", with: "\u{2011}"))
            .font(DirectionCTheme.body(13.5, weight: .semibold))
            .foregroundStyle(nameColor)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Set dots in a group as wide as the rail's longest, the check slot, then the status line ("Done",
    /// "Now · 3 of 5", "Station 4"); dense rows show only the check, and no status line.
    private var status: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array(move.sets.enumerated()), id: \.offset) { _, state in
                    Capsule()
                        .fill(dotColor(state))
                        .frame(width: 14, height: 4)
                        .shadow(color: state == .current ? tint.opacity(0.9) : .clear, radius: 3)
                }
            }
            .frame(width: CGFloat(max(1, maxSets)) * 18 - 4, alignment: .leading)

            // A fixed 12 pt check slot on every row, empty until the move is done, so "Done", "Now" and
            // "Station n" start on one x.
            if style != .dense || isDone {
                ZStack {
                    if isDone { LockRailCheck(motion: motion) }
                }
                .frame(width: 12, height: 12)
            }

            if style != .dense {
                Text(move.subtitle)
                    .font(DirectionCTheme.body(12, weight: .medium).monospacedDigit())
                    .foregroundStyle(move.isCurrent ? DirectionCTheme.bone.opacity(0.75) : DirectionCTheme.boneTertiary)
                    .lineLimit(1)
                    // Always the full 12 pt: the rail is sized for the longest status line (`railWidth`).
                    .fixedSize()
            }
        }
        .frame(height: style == .dense ? 12 : 15)
    }

    private var bar: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 2)
                .fill(DirectionCTheme.bone.opacity(0.12))
            RoundedRectangle(cornerRadius: 2)
                .fill(DirectionCTheme.bone.opacity(0.46))
                // Fills from the top; Reduce Motion crossfades it instead.
                .scaleEffect(x: 1, y: motion.allowsMovement ? (isDone ? 1 : 0) : 1, anchor: .top)
                .opacity(motion.allowsMovement || isDone ? 1 : 0)
                .animation(motion.animates ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.7) : nil, value: isDone)
            if move.isCurrent {
                litMarker
            }
        }
        .frame(width: 3, height: barHeight)
    }

    @ViewBuilder
    private var litMarker: some View {
        let marker = RoundedRectangle(cornerRadius: 2)
            .fill(tint)
            .frame(width: 3, height: barHeight)
            .shadow(color: tint.opacity(0.75), radius: 7)
        if motion.allowsMovement {
            marker.matchedGeometryEffect(id: "rail.lit", in: namespace)
        } else {
            marker.transition(.opacity)
        }
    }

    private var numeralColor: Color {
        if move.isCurrent { return tint }
        return isDone ? DirectionCTheme.bone.opacity(0.6) : DirectionCTheme.bone.opacity(0.26)
    }

    private var nameColor: Color {
        if move.isCurrent { return DirectionCTheme.bone }
        return isDone ? DirectionCTheme.bone.opacity(0.6) : DirectionCTheme.bone.opacity(0.38)
    }

    private func dotColor(_ state: StationRailModel.SetState) -> Color {
        switch state {
        case .done: DirectionCTheme.bone.opacity(0.6)
        case .current: tint
        case .upcoming: DirectionCTheme.boneQuaternary
        }
    }

    private var accessibilityText: String {
        let total = move.sets.count
        let done = move.sets.filter { $0 == .done }.count
        if move.isCurrent {
            return "\(move.exerciseName), set \((move.sets.firstIndex(of: .current) ?? done) + 1) of \(total), now"
        }
        if isDone { return "\(move.exerciseName), \(total) of \(total) sets done" }
        if done > 0 { return "\(move.exerciseName), \(done) of \(total) sets done, next set upcoming" }
        return "\(move.exerciseName), upcoming"
    }
}

/// The check that draws itself on a finished move (0.5 s, after 0.25 s).
struct LockRailCheck: View {
    let motion: ResolvedStudioMotion
    @State private var drawn = false

    var body: some View {
        LockCheckShape()
            .trim(from: 0, to: drawn || !motion.allowsMovement ? 1 : 0)
            .stroke(DirectionCTheme.bone.opacity(0.6), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .opacity(drawn ? 1 : 0)
            .onAppear {
                if motion.animates {
                    withAnimation(.timingCurve(0.6, 0, 0.2, 1, duration: 0.5).delay(0.25)) { drawn = true }
                } else {
                    withTransaction(Transaction(animation: nil)) { drawn = true }
                }
            }
    }
}

struct LockCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.82))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.90, y: rect.minY + rect.height * 0.22))
        return path
    }
}
