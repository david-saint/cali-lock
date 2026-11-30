import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Brief column (work brief ↔ rest card)

struct LockBriefColumn: View {
    let coordinator: AppSessionCoordinator
    let rail: StationRailModel
    let motion: ResolvedStudioMotion

    var body: some View {
        let isWork = coordinator.stationPhase == .work
        ZStack(alignment: .topLeading) {
            if isWork {
                LockWorkBrief(coordinator: coordinator, motion: motion)
                    .transition(workTransition)
            } else {
                LockRestCard(coordinator: coordinator, rail: rail, motion: motion)
                    .transition(restTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var insertion: AnyTransition {
        let curve = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.8).delay(0.35)
        if motion.allowsMovement {
            return AnyTransition.opacity.combined(with: .offset(y: 12)).animation(curve)
        }
        return AnyTransition.opacity.animation(motion.animates ? .easeInOut(duration: 0.5).delay(0.2) : nil)
    }

    private var removal: AnyTransition {
        if motion.allowsMovement {
            return AnyTransition.opacity.combined(with: .offset(y: -10)).animation(.easeOut(duration: 0.45))
        }
        return AnyTransition.opacity.animation(motion.animates ? .easeOut(duration: 0.35) : nil)
    }

    private var workTransition: AnyTransition { .asymmetric(insertion: insertion, removal: removal) }
    private var restTransition: AnyTransition { .asymmetric(insertion: insertion, removal: removal) }
}

struct LockPhaseTag: View {
    let tag: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(tag)
                .font(DirectionCTheme.displayHeavy(13))
                .tracking(2.1)
                .foregroundStyle(color)
            Text(detail)
                .font(DirectionCTheme.body(12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

struct LockWorkBrief: View {
    let coordinator: AppSessionCoordinator
    let motion: ResolvedStudioMotion

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k

    var body: some View {
        // A short column drops the rep pips whole; the headline never gives up height below its ink.
        ViewThatFits(in: .vertical) {
            brief(showsPips: true)
            brief(showsPips: false)
        }
    }

    private func brief(showsPips: Bool) -> some View {
        let station = coordinator.currentStation
        let index = coordinator.currentStationIndex
        let total = max(1, coordinator.totalStationsCount)

        return VStack(alignment: .leading, spacing: 0) {
            LockPhaseTag(
                tag: "WORK",
                detail: station.map {
                    let lead = "\(RestCopy.sentenceCase($0.pattern.displayName)) · Tier \($0.tier)"
                    return total > 1 ? "\(lead) · Station \(min(total, index + 1)) of \(total)" : lead
                } ?? "Movement reset",
                color: tint
            )
            .padding(.bottom, 14)

            // A three-line block's height is reserved (the concept's fixed name box), so the counter and pips sit at
            // the same height for every station instead of jumping with the name's line count.
            LockPosterHeadline(
                key: "\(index)-\(station?.exerciseId ?? "none")",
                text: (station?.exerciseName ?? "Movement reset").uppercased(),
                motion: motion
            )
            .frame(minHeight: k < LockStageLayout.compactScale ? 0 : 220 * k, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)

            LockHeroCounter(coordinator: coordinator, motion: motion, showsPips: showsPips)
                .padding(.top, 18)

            Spacer(minLength: 0)
        }
    }
}

/// Uppercase condensed poster headline with the tight ~0.84 line height; each line rises in on station changes.
/// Every line is set at one shared size (`posterLayout`). Round first glyphs (P, D) carry a side bearing of several
/// points at this size, so each line is trimmed to its ink to start on the column edge with the eyebrow and counter.
struct LockPosterHeadline: View {
    let key: String
    let text: String
    let motion: ResolvedStudioMotion

    @Environment(\.lockLayoutScale) private var k

    var body: some View {
        let layout = Self.posterLayout(text)
        let size = layout.size * k
        VStack(alignment: .leading, spacing: -0.27 * size) {
            ForEach(0..<max(1, layout.lines.count), id: \.self) { slot in
                ZStack(alignment: .leading) {
                    if slot < layout.lines.count {
                        let line = layout.lines[slot]
                        Text(line)
                            .font(DirectionCTheme.displayHeavy(size))
                            .foregroundStyle(DirectionCTheme.bone)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.leading, -DirectionCTheme.inkBounds(line, font: DirectionCTheme.displayHeavyNSFont(size)).minX)
                            .id("\(key)-\(slot)")
                            .transition(lineTransition(slot))
                    }
                }
                .clipped()
            }
        }
        .padding(.vertical, -8 * k)
        .animation(motion.animates ? DirectionCTheme.Motion.cueIn : nil, value: key)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.capitalized)
        .accessibilityAddTraits(.isHeader)
    }

    private func lineTransition(_ slot: Int) -> AnyTransition {
        guard motion.allowsMovement else {
            return .opacity.animation(motion.animates ? .easeInOut(duration: 0.45) : nil)
        }
        let insertion = AnyTransition.move(edge: .bottom).combined(with: .opacity)
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.75).delay(0.26 + Double(slot) * DirectionCTheme.Motion.lineRiseStagger))
        let removal = AnyTransition.move(edge: .top).combined(with: .opacity)
            .animation(.timingCurve(0.7, 0, 0.84, 0, duration: 0.45))
        return .asymmetric(insertion: insertion, removal: removal)
    }

    /// Lines and one shared size for the brief column (at layout scale 1). Words pack by measured width at 80 pt for
    /// one or two lines, then at 74, 66, 58 and 54 pt for three; never more than three lines, so the name always fits
    /// the headline's reserved height. A word of 12+ letters may break after its first hyphen, "+" / "&" always start
    /// a line with the next word, and a parenthetical never splits. Only a name that fits at the full 80 pt stays on
    /// one line, so short names are never set smaller than two-line ones.
    static func posterLayout(_ input: String, width: CGFloat = LockStageLayout.briefWidth) -> (lines: [String], size: CGFloat) {
        func measure(_ line: String, _ size: CGFloat) -> CGFloat {
            NSAttributedString(string: line, attributes: [.font: DirectionCTheme.displayHeavyNSFont(size)]).size().width
        }
        func fitted(_ lines: [String], _ base: CGFloat) -> (lines: [String], size: CGFloat) {
            let widest = lines.map { measure($0, base) }.max() ?? 0
            return (lines, floor(min(base, base * width / max(1, widest))))
        }
        guard measure(input, 80) > width else { return fitted([input], 80) }

        // (text, continues the previous token without a space: the tail of a hyphen break)
        var tokens: [(text: String, joins: Bool)] = []
        var pendingPrefix = ""
        // Words, with a parenthetical kept as one word.
        var words: [String] = []
        var depth = 0
        for word in input.split(separator: " ").map(String.init) {
            if depth > 0, let last = words.popLast() { words.append(last + " " + word) } else { words.append(word) }
            depth += word.filter { $0 == "(" }.count - word.filter { $0 == ")" }.count
        }
        for word in words {
            if word == "+" || word == "&" {
                pendingPrefix += word + " "
                continue
            }
            if word.count >= 12, let dash = word.firstIndex(of: "-"), word.index(after: dash) < word.endIndex {
                tokens.append((pendingPrefix + String(word[...dash]), false))
                tokens.append((String(word[word.index(after: dash)...]), true))
            } else {
                tokens.append((pendingPrefix + word, false))
            }
            pendingPrefix = ""
        }
        if !pendingPrefix.isEmpty { tokens.append((pendingPrefix.trimmingCharacters(in: .whitespaces), false)) }
        guard !tokens.isEmpty else { return fitted([input], 80) }

        let attempts: [(base: CGFloat, maxLines: Int)] = [(80, 2), (74, 3), (66, 3), (58, 3), (54, 3)]
        for (base, maxLines) in attempts {
            var lines: [String] = []
            for token in tokens {
                let joined = (lines.last ?? "") + (token.joins ? "" : " ") + token.text
                if let last = lines.last, !last.isEmpty, measure(joined, base) <= width {
                    lines[lines.count - 1] = joined
                } else {
                    lines.append(token.text)
                }
            }
            if lines.count <= maxLines || base == attempts.last?.base {
                // Last resort, unreached by the catalogue: merge the overflow into the third line.
                if lines.count > 3 { lines = Array(lines.prefix(2)) + [lines.dropFirst(2).joined(separator: " ")] }
                return fitted(lines, base)
            }
        }
        return fitted([input], 80)
    }
}

/// Rep counter (isotonic) with the roll, 7 % bump and flare; numeric rolls for holds and cadence.
struct LockHeroCounter: View {
    let coordinator: AppSessionCoordinator
    let motion: ResolvedStudioMotion
    var showsPips = true

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k
    @State private var pulseCount = 0

    /// The counter stays in the phase tint through a form fault: only the angle numeral turns coral.
    var body: some View {
        let mode = coordinator.currentExercise?.visionSpec.trackingMode ?? .isotonicRep
        let workSeconds = coordinator.currentStation?.workSeconds ?? 30
        // Reps, holds and rhythm are counted only from camera frames: with the camera off the slot says so.
        let uncounted = coordinator.cameraErrorMessage != nil

        VStack(alignment: .leading, spacing: 0) {
            if uncounted {
                // Re-read every tick: the property's Watch staleness reads the monotonic clock, which is not observed.
                let _ = coordinator.sessionElapsedSeconds
                uncountedStack(
                    note: UncountedCopy.note(
                        mode: mode,
                        targetReps: StationHeroMetrics.targetRepCount(for: workSeconds),
                        // The same property gates the coordinator's timer, so the copy and the clock never disagree.
                        watchTimesSet: !coordinator.cameraOffTimerRunsSet
                    )
                )
            } else {
                switch mode {
                case .isotonicRep:
                    let reps = coordinator.currentRepCount
                    let target = StationHeroMetrics.targetRepCount(for: workSeconds)
                    HStack(alignment: .bottom, spacing: 22) {
                        repNumeral(reps: reps)
                        ofColumn(
                            target: "/\(target)",
                            unit: "reps",
                            note: coordinator.usedActiveRecoverySwapInCurrentSession
                                ? "Gentle mobility, easy pace."
                                : "Leave two or three in the tank."
                        )
                    }
                    .onChange(of: reps) { old, new in
                        if new > old && motion.allowsMovement {
                            pulseCount += 1
                        }
                    }

                    if showsPips {
                        LockRepPips(count: reps, target: target, pulseCount: pulseCount, motion: motion)
                            .padding(.top, 26 * k)
                    }

                case .isometricHold:
                    // Floored and capped at the elapsed work, so the held count never runs ahead of the clock.
                    let rawHeld = coordinator.latestVisionFrame?.poseResult.validHoldSeconds ?? 0
                    let held = min(Int(rawHeld.rounded(.down)), max(0, workSeconds - coordinator.phaseRemainingSeconds))
                    HStack(alignment: .bottom, spacing: 22) {
                        numeralText(held)
                        ofColumn(target: "/\(workSeconds)", unit: "s", note: "Smooth nasal breathing.")
                    }

                case .rhythmicCadence:
                    // A live rate, not a score: no "/60" fraction and no "cpm"; the unit is said once, the note gives the target.
                    let cadence = Int((coordinator.latestVisionFrame?.poseResult.cadenceCyclesPerMinute ?? 0).rounded())
                    let targetCPM = Int((coordinator.currentExercise?.visionSpec.targetCadenceCyclesPerMin ?? 60).rounded())
                    HStack(alignment: .bottom, spacing: 22) {
                        numeralText(cadence)
                        ofColumn(target: nil, unit: "a minute", note: "Aim for \(targetCPM). Quiet feet.")
                    }
                }
            }
        }
    }

    /// Camera off: a quiet "Not counted" with the coach's note under it, both on the column edge (no numeral slot
    /// and no fraction, so nothing hangs beside an empty space).
    private func uncountedStack(note: String) -> some View {
        let size = 28 * k
        return VStack(alignment: .leading, spacing: 10 * k) {
            Text(UncountedCopy.label)
                .font(DirectionCTheme.body(size, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneTertiary)
                .lineLimit(1)
                .fixedSize()
            Text(DirectionCTheme.keepingLastWords(note))
                .font(DirectionCTheme.coach(15.5 * LockStageLayout.textScale(k)))
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .lineSpacing(2)
                .frame(maxWidth: 300 * k, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 22 * k)
    }

    private func repNumeral(reps: Int) -> some View {
        KeyframeAnimator(initialValue: LockRepPulse(), trigger: pulseCount) { pulse in
            // The flare is a background, so it never widens the numeral's slot on small screens.
            numeralText(reps)
                .scaleEffect(pulse.scale, anchor: UnitPoint(x: 0.28, y: 0.82))
                .background(alignment: .bottomLeading) {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [tint.opacity(0.55), tint.opacity(0)],
                                center: .center,
                                startRadius: 0,
                                endRadius: 85 * k * 0.65 / 0.5
                            )
                        )
                        .frame(width: 170 * k, height: 170 * k)
                        .scaleEffect(pulse.flareScale)
                        .opacity(pulse.flare)
                        .offset(x: 30 * k, y: -10 * k)
                        .allowsHitTesting(false)
                }
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                MoveKeyframe(1)
                CubicKeyframe(DirectionCTheme.Motion.repBump, duration: 0.217)
                SpringKeyframe(1, duration: 0.403, spring: Spring(response: 0.55, dampingRatio: 0.72))
            }
            KeyframeTrack(\.flare) {
                MoveKeyframe(0)
                LinearKeyframe(0.85, duration: 0.162)
                CubicKeyframe(0, duration: 0.738)
            }
            KeyframeTrack(\.flareScale) {
                MoveKeyframe(0.5)
                CubicKeyframe(1.6, duration: 0.9)
            }
        }
    }

    /// 180 pt counter numeral (scaled with the layout). Its side bearings are several points wide at this size, so
    /// its box is trimmed to its ink: the digits start on the column edge and the fraction keeps an even gap.
    private func numeralText(_ value: Int) -> some View {
        let text = StationHeroMetrics.formattedTwoDigitCount(value)
        let size = 180 * k
        let ink = DirectionCTheme.inkBounds(text, font: DirectionCTheme.displayHeavyNSFont(size))
        return Text(text)
            .font(DirectionCTheme.displayHeavy(size).monospacedDigit())
            .foregroundStyle(tint)
            .lineLimit(1)
            // Never shrunk to fit: the same numeral is the same size at every station.
            .fixedSize()
            .contentTransition(motion.allowsMovement ? .numericText(value: Double(value)) : .identity)
            .animation(motion.animates ? DirectionCTheme.Motion.repRoll : nil, value: value)
            .padding(.vertical, -26 * k)
            .padding(.leading, -ink.minX)
            .frame(width: ink.width, alignment: .leading)
    }

    private func ofColumn(target: String?, unit: String?, note: String) -> some View {
        let t = LockStageLayout.textScale(k)
        return VStack(alignment: .leading, spacing: 0) {
            if target != nil || unit != nil {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let target {
                        Text(target)
                            .font(DirectionCTheme.displayHeavy(30 * t).monospacedDigit())
                            .foregroundStyle(DirectionCTheme.bone)
                    }
                    if let unit {
                        Text(unit)
                            .font(DirectionCTheme.displayHeavy(22 * t))
                            .tracking(2.2)
                            .foregroundStyle(DirectionCTheme.boneSecondary)
                    }
                }
                .fixedSize()
                .padding(.bottom, 10)
            }
            Text(DirectionCTheme.keepingLastWords(note))
                .font(DirectionCTheme.coach(15.5 * t))
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .lineSpacing(2)
                .frame(maxWidth: max(150 * k, 118), alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 22 * k)
    }
}

struct LockRepPulse {
    var scale: CGFloat = 1
    var flare: Double = 0
    var flareScale: CGFloat = 0.5
}

struct LockRepPips: View {
    let count: Int
    let target: Int
    let pulseCount: Int
    let motion: ResolvedStudioMotion

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k

    /// 26 × 6 pt pips with 6 pt gaps; Stage 3/4 targets (13+ pips) narrow the pips and gaps to stay in the column.
    private var gap: CGFloat { target > 12 ? 4 : 6 }
    private var pipWidth: CGFloat {
        let available = LockStageLayout.briefWidth * k
        return min(26, floor((available - CGFloat(max(0, target - 1)) * gap) / CGFloat(max(1, target))))
    }

    var body: some View {
        HStack(spacing: gap) {
            ForEach(0..<max(0, target), id: \.self) { index in
                let isOn = index < count
                if index == count - 1 && motion.allowsMovement {
                    // Only the newest pip pops (scaleY 1 → 2.1 → 1) when a rep is counted.
                    KeyframeAnimator(initialValue: CGFloat(1), trigger: pulseCount) { scaleY in
                        pip(isOn: true)
                            .scaleEffect(x: 1, y: scaleY)
                            .shadow(color: tint.opacity(scaleY > 1.05 ? 0.8 : 0), radius: 5)
                    } keyframes: { _ in
                        KeyframeTrack {
                            MoveKeyframe(CGFloat(1))
                            SpringKeyframe(CGFloat(2.1), duration: 0.2)
                            SpringKeyframe(CGFloat(1), duration: 0.3)
                        }
                    }
                } else {
                    pip(isOn: isOn)
                }
            }
        }
        .animation(motion.animates ? .easeOut(duration: 0.3) : nil, value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of \(target) reps")
    }

    private func pip(isOn: Bool) -> some View {
        Capsule()
            .fill(isOn ? tint : DirectionCTheme.bone.opacity(0.14))
            .frame(width: pipWidth, height: 6)
    }
}

struct LockRestCard: View {
    let coordinator: AppSessionCoordinator
    let rail: StationRailModel
    let motion: ResolvedStudioMotion

    var body: some View {
        let index = coordinator.currentStationIndex
        let total = max(1, coordinator.totalStationsCount)

        VStack(alignment: .leading, spacing: 0) {
            LockPhaseTag(
                tag: "REST",
                detail: "Station \(min(total, index + 1)) of \(total) complete",
                color: DirectionCTheme.ember
            )
            .padding(.bottom, 14)

            Text(RestCopy.headline)
                .font(DirectionCTheme.coach(60, weight: .medium))
                .foregroundStyle(DirectionCTheme.bone)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, -Self.headlineBearing)

            if let finished = coordinator.currentStation {
                Text(RestCopy.coachLine(finished: finished, set: coordinator.lastCompletedSet))
                    .font(DirectionCTheme.coach(22))
                    .foregroundStyle(DirectionCTheme.bone.opacity(0.7))
                    .lineSpacing(4)
                    .frame(maxWidth: 330, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 22)
            }

            if let next = coordinator.nextStation {
                let nextRound = rail.roundNumber(forStation: index + 1)
                LockUpNextCard(
                    coordinator: coordinator,
                    next: next,
                    detail: RestCopy.upNextDetail(
                        next: next,
                        startsNewRound: nextRound > rail.roundNumber(forStation: index),
                        roundNumber: nextRound
                    ),
                    motion: motion
                )
                .padding(.top, 42)
            }

            Spacer(minLength: 0)
        }
    }

    /// "Nice set." keeps a 4 pt side bearing at 60 pt: its ink, not its advance box, starts on the column edge.
    private static let headlineBearing = DirectionCTheme.inkBounds(RestCopy.headline, font: DirectionCTheme.coachNSFont(60, weight: .medium)).minX
}

struct LockUpNextCard: View {
    let coordinator: AppSessionCoordinator
    let next: WorkoutStation
    let detail: String
    let motion: ResolvedStudioMotion

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k

    var body: some View {
        let restTotal = max(1, coordinator.currentStation?.restSeconds ?? 30)
        let remaining = min(1, max(0, Double(coordinator.phaseRemainingSeconds) / Double(restTotal)))

        HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle()
                    .fill(DirectionCTheme.raised)
                    .frame(width: 112, height: 112)
                if let poster = CaliMascotAssetLocator.demoPosterImage(for: next.exerciseId) {
                    Image(nsImage: poster)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 92, height: 92)
                        .frame(width: 112, height: 112)
                        .clipShape(Circle())
                }
                Circle()
                    .stroke(DirectionCTheme.bone.opacity(0.12), lineWidth: 2)
                    .frame(width: 124, height: 124)
                Circle()
                    .trim(from: 0, to: remaining)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 124, height: 124)
                    .animation(motion.animates ? .linear(duration: 1) : nil, value: coordinator.phaseRemainingSeconds)
            }
            .frame(width: 124, height: 124)
            .accessibilityHidden(true)

            let name = Self.nameLines(next.exerciseName.uppercased(), width: LockStageLayout.briefWidth * k - 142)
            VStack(alignment: .leading, spacing: 0) {
                Text("UP NEXT")
                    .font(DirectionCTheme.displayHeavy(12.5))
                    .tracking(2.25)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: -6) {
                    ForEach(Array(name.lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(DirectionCTheme.displayHeavy(name.size))
                            .foregroundStyle(DirectionCTheme.bone)
                            .lineLimit(1)
                            // At the 75 % floor a name still too wide truncates at its tail instead of leaving the card.
                            .fixedSize(horizontal: name.size > 34 * 0.75, vertical: false)
                    }
                }
                .padding(.top, 6)
                Text(detail)
                    .font(DirectionCTheme.body(13, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.top, 6)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The name on one line when it fits at 34 pt, otherwise the two-line split with the narrowest widest line, set
    /// smaller (never under 75 %) so that line fits. A "+" and a parenthetical stay with the words after them.
    static func nameLines(_ name: String, width: CGFloat) -> (lines: [String], size: CGFloat) {
        let font = DirectionCTheme.displayHeavyNSFont(34)
        func measure(_ line: String) -> CGFloat { NSAttributedString(string: line, attributes: [.font: font]).size().width }
        var words: [String] = []
        for word in name.split(separator: " ").map(String.init) {
            if let last = words.last, last == "+" || (last.hasPrefix("(") && !last.hasSuffix(")")) {
                words[words.count - 1] = last + " " + word
            } else {
                words.append(word)
            }
        }
        let whole = words.joined(separator: " ")
        let wholeWidth = measure(whole)
        var best = (lines: [whole], widest: wholeWidth)
        for i in 1..<max(1, words.count) where wholeWidth > width {
            let lines = [words[..<i].joined(separator: " "), words[i...].joined(separator: " ")]
            if let widest = lines.map(measure).max(), widest < best.widest { best = (lines, widest) }
        }
        return (best.lines, 34 * min(1, max(0.75, width / max(1, best.widest))))
    }
}
