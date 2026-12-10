import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Form column (angle, gauge, coach cue)

struct LockFormColumn: View {
    let coordinator: AppSessionCoordinator
    let motion: ResolvedStudioMotion

    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var k

    var body: some View {
        let spec = coordinator.currentExercise?.visionSpec
        let range = JointAngleTargetRange.from(spec: spec)
        let readout = JointAngleReadout(
            angleDeg: coordinator.latestVisionFrame?.primaryAngleDeg,
            range: range,
            isFault: coordinator.presentedFormFault != nil
        )
        let measured = readout.angleDeg
        let isFault = readout.isFault
        let inTarget = readout.isInTarget
        // Cadence has no angle zone (the evaluator checks swing and rate): its needle tip reads in bone.
        let zoneColor = !range.hasZone ? DirectionCTheme.bone : readout.hasReading ? tint : DirectionCTheme.boneQuaternary
        let angleColor: Color = {
            guard measured != nil else { return DirectionCTheme.boneTertiary }
            if isFault { return DirectionCTheme.coral }
            return inTarget ? tint : DirectionCTheme.bone.opacity(0.86)
        }()
        let cue = CueContent.resolve(
            fault: coordinator.presentedFormFault,
            spoofSuspected: coordinator.latestFusionSnapshot?.isStationaryHRSpoofSuspected ?? false,
            exercise: coordinator.currentExercise
        )

        VStack(alignment: .leading, spacing: 0) {
            // The numeral's slot keeps its height without a reading (the hidden numeral sizes it), so nothing
            // below moves; a quiet "No reading" sits on the numeral's baseline instead of a grey dash.
            let numeral = readout.numeral ?? "—"
            ZStack(alignment: Alignment(horizontal: .leading, vertical: .lastTextBaseline)) {
                (
                    Text(numeral)
                    + Text(readout.hasReading ? "°" : "")
                        .font(DirectionCTheme.displayHeavy(64 * k))
                        .baselineOffset(46 * k)
                )
                .font(DirectionCTheme.displayHeavy(124 * k).monospacedDigit())
                .foregroundStyle(angleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // Never shrink to fit a short column: the degree's baseline offset does not follow the scale factor.
                .fixedSize(horizontal: false, vertical: true)
                // A 3 pt side bearing at this size: the digits' ink, not their box, starts on the column edge.
                .padding(.leading, -DirectionCTheme.inkBounds(numeral, font: DirectionCTheme.displayHeavyNSFont(124 * k)).minX)
                .opacity(readout.hasReading ? 1 : 0)
                .accessibilityHidden(!readout.hasReading)

                if !readout.hasReading {
                    Text(JointAngleReadout.noReadingText)
                        .font(DirectionCTheme.body(28, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneTertiary)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .padding(.vertical, -18 * k)
            .animation(motion.animates ? .easeInOut(duration: 0.35) : nil, value: readout.hasReading)
            .animation(motion.animates ? (isFault ? DirectionCTheme.Motion.faultIn : DirectionCTheme.Motion.faultOut) : nil, value: isFault)
            .animation(motion.animates ? .easeInOut(duration: 0.35) : nil, value: inTarget)

            GeometryReader { geo in
                let giveWay = giveWayStep(fitting: geo.size, range: range)
                lower(giveWay: giveWay, range: range, measured: measured, readout: readout, zoneColor: zoneColor, cue: cue)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func lower(
        giveWay: Int,
        range: JointAngleTargetRange,
        measured: Double?,
        readout: JointAngleReadout,
        zoneColor: Color,
        cue: (key: String, tag: String, text: String, isFault: Bool)
    ) -> some View {
        let inTarget = readout.isInTarget
        let gaugeHeight = JointAngleArcGauge.height(width: LockStageLayout.formWidth * k)
        let slot = cueSlot(giveWay: giveWay)
        VStack(alignment: .leading, spacing: 0) {
            if giveWay < 2 {
                // One line when it fits; otherwise the lead and the target on their own lines, no dangling separator.
                ViewThatFits(in: .horizontal) {
                    (Text(range.captionLead + " · ") + Text(range.captionTarget).fontWeight(.semibold).foregroundColor(DirectionCTheme.bone.opacity(0.86)))
                        .lineLimit(1)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(range.captionLead)
                        Text(range.captionTarget).fontWeight(.semibold).foregroundStyle(DirectionCTheme.bone.opacity(0.86))
                    }
                }
                .font(DirectionCTheme.body(13, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .padding(.top, 16 * k)
            }

            JointAngleArcGauge(
                range: range,
                needle: LockGaugeScale(range: range).fraction(for: measured ?? range.targetMinDeg),
                glow: readout.glows ? 1 : 0,
                hasReading: readout.hasReading,
                showsZone: range.hasZone,
                zoneColor: zoneColor
            )
            // As tall as its width-fitted arc needs; as the last resort, whatever the cue leaves (at least 60 pt).
            .frame(minHeight: giveWay < 5 ? gaugeHeight : 60, maxHeight: gaugeHeight)
            .layoutPriority(1)
            .padding(.top, 14 * k)
            .animation(motion.animates ? DirectionCTheme.Motion.needle : nil, value: measured ?? 0)
            .animation(motion.animates ? .easeInOut(duration: 0.35) : nil, value: inTarget)
            .accessibilityValue(
                measured.map { "\(Int($0.rounded())) degrees" + (range.hasZone ? (inTarget ? ", in target" : ", outside target") : "") }
                    ?? JointAngleReadout.noReadingText
            )

            // The slot is as tall as the tallest cue the exercise can show, so a fault starting or clearing swaps
            // only the cue: the caption and gauge above it stay put. Corrections (a form fault, the stationary-wrist
            // caution) replace the framing line.
            ZStack(alignment: .topLeading) {
                LockCoachCueBlock(
                    tag: cue.tag,
                    tagColor: (cue.isFault || cue.tag == "Movement needed") ? DirectionCTheme.coral : tint,
                    text: giveWay < 4 ? cue.text : CueContent.firstSentence(cue.text),
                    framing: cue.key == slot.baseKey ? slot.framing : nil
                )
                .id(cue.key)
                .transition(cueTransition)
            }
            .frame(minHeight: slot.height, alignment: .topLeading)
            .animation(motion.animates ? DirectionCTheme.Motion.base : nil, value: cue.key)
            .padding(.top, 22 * k)

            let banner = sensorNotice
            Spacer(minLength: banner == nil ? 0 : 14 * k)
            if let banner {
                let canToggleCamera = coordinator.cameraErrorMessage == nil || coordinator.isCameraDisabledForSession
                LockSensorNotice(
                    title: banner.title,
                    detail: giveWay < 1 ? banner.detail : nil,
                    isDegraded: banner.isDegraded,
                    actionTitle: canToggleCamera
                        ? (coordinator.isCameraDisabledForSession ? "Turn camera back on" : "Disable camera for this session")
                        : nil,
                    onAction: canToggleCamera ? { coordinator.toggleCameraForCurrentSession() } : nil
                )
            }
        }
    }

    private var sensorNotice: (title: String, detail: String, isDegraded: Bool)? {
        SensorNoticeCopy.resolve(
            cameraError: coordinator.cameraErrorMessage,
            sensorMode: coordinator.latestFusionSnapshot?.sensorMode,
            cameraDisabledForSession: coordinator.isCameraDisabledForSession
        )
    }

    /// How far the column under the numeral gives way, a whole block at a time, so no sentence is ever cut: 0 shows
    /// everything; 1 drops the sensor notice's detail, 2 the gauge caption, 3 the cue's framing line; 4 keeps only
    /// the cue's first sentence; 5 lets the gauge draw smaller in the height left. The cue's tag and first sentence
    /// always stay. Mirrors `lower(giveWay:...)`, with text heights measured once (`LockTextHeight`).
    private func giveWayStep(fitting size: CGSize, range: JointAngleTargetRange) -> Int {
        let width = size.width
        // Measured all in semibold (a touch wider than the medium lead), so a borderline caption counts as two lines.
        let captionFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let oneLine = LockTextHeight.of("", font: captionFont, width: width)
        let joined = LockTextHeight.of(range.captionLead + " · " + range.captionTarget, font: captionFont, width: width)
        let caption = 16 * k + (joined <= oneLine ? oneLine
            : LockTextHeight.of(range.captionLead, font: captionFont, width: width)
                + LockTextHeight.of(range.captionTarget, font: captionFont, width: width))
        let gauge = JointAngleArcGauge.height(width: width)
        let notice: (Bool) -> CGFloat = { withDetail in
            guard let banner = sensorNotice else { return 0 }
            let title = LockTextHeight.of(banner.title, font: .systemFont(ofSize: 12.5, weight: .semibold), width: width - 24 - 13)
            let detail = LockTextHeight.of(banner.detail, font: .systemFont(ofSize: 12), lineSpacing: 2, width: width - 24)
            let hasAction = coordinator.cameraErrorMessage == nil || coordinator.isCameraDisabledForSession
            return 14 * k + 20 + max(6, title) + (withDetail ? 4 + detail : 0) + (hasAction ? 36 : 0)
        }
        func needed(_ step: Int) -> CGFloat {
            (step < 2 ? caption : 0) + 14 * k + (step < 5 ? gauge : 60) + 22 * k
                + cueSlot(giveWay: step).height + notice(step < 1)
        }
        return (0..<5).first { needed($0) <= size.height } ?? 5
    }

    /// The cue slot at a give-way step: as tall as the tallest of the exercise's own cue (with its framing line),
    /// the stationary-wrist caution and each fault cue.
    private func cueSlot(giveWay: Int) -> (baseKey: String, framing: String?, height: CGFloat) {
        let exercise = coordinator.currentExercise
        let base = CueContent.resolve(fault: nil, spoofSuspected: false, exercise: exercise)
        // No framing cue with the camera off (nothing to frame).
        let framing = giveWay < 3 && !coordinator.isCameraOff ? exercise?.coaching.framingCue : nil
        let texts = [base.text, CueContent.spoofText] + (exercise?.visionSpec.formChecks ?? []).map(\.faultCue)
        let height = texts.enumerated().map { index, text in
            LockCoachCueBlock.height(
                tag: base.tag,
                text: giveWay < 4 ? text : CueContent.firstSentence(text),
                framing: index == 0 ? framing : nil,
                width: LockStageLayout.formWidth * k,
                k: k
            )
        }.max() ?? 0
        return (base.key, framing, height)
    }

    private var cueTransition: AnyTransition {
        let insertion: AnyTransition = motion.allowsMovement
            ? AnyTransition.opacity.combined(with: .offset(y: 10)).animation(DirectionCTheme.Motion.cueIn.delay(0.16))
            : AnyTransition.opacity.animation(motion.animates ? .easeInOut(duration: 0.4).delay(0.16) : nil)
        let removal = AnyTransition.opacity.animation(motion.animates ? .easeOut(duration: 0.45) : nil)
        return .asymmetric(insertion: insertion, removal: removal)
    }

}

/// Maps angles onto the half-circle protractor (at least 40°–180°, wider if the target range needs it).
struct LockGaugeScale {
    let minDeg: Double
    let maxDeg: Double

    init(range: JointAngleTargetRange) {
        minDeg = min(40, (range.scaleMinDeg / 10).rounded(.down) * 10)
        maxDeg = max(180, (range.scaleMaxDeg / 10).rounded(.up) * 10)
    }

    func fraction(for angle: Double) -> Double {
        guard angle.isFinite else { return 0.5 }
        return min(1, max(0, (angle - minDeg) / max(1, maxDeg - minDeg)))
    }
}

/// Half-circle protractor: track, target zone (glows while inside; none for cadence), 5° ticks, needle and hub.
struct JointAngleArcGauge: View, Animatable {
    let range: JointAngleTargetRange
    var needle: Double
    var glow: Double
    let hasReading: Bool
    let showsZone: Bool
    let zoneColor: Color

    /// The end labels sit 1 pt beyond the ticks, which reach radius + 4; their boxes span the column.
    private static let labelReach: CGFloat = 5

    private static func radius(width: CGFloat) -> CGFloat {
        width / 2 - labelReach
    }

    /// The height that arc needs: the tick tops above it, 15 pt for the end labels under the centre.
    static func height(width: CGFloat) -> CGFloat {
        (radius(width: width) + 4 + 15).rounded(.up)
    }

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(needle, glow) }
        set {
            needle = newValue.first
            glow = newValue.second
        }
    }

    var body: some View {
        let scale = LockGaugeScale(range: range)
        Canvas { context, size in
            guard size.width > 40, size.height > 40 else { return }
            let radius = min(Self.radius(width: size.width), size.height - 15 - 4)
            let center = CGPoint(x: Self.labelReach + radius, y: size.height - 15)

            func point(_ fraction: Double, _ r: CGFloat) -> CGPoint {
                let theta = Double.pi - fraction * Double.pi
                return CGPoint(x: center.x + CGFloat(cos(theta)) * r, y: center.y - CGFloat(sin(theta)) * r)
            }
            func arc(_ from: Double, _ to: Double, _ r: CGFloat) -> Path {
                var path = Path()
                let steps = max(2, Int(abs(to - from) * 90))
                for step in 0...steps {
                    let f = from + (to - from) * Double(step) / Double(steps)
                    let p = point(f, r)
                    if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                return path
            }

            let trackRadius = radius - 22
            context.stroke(
                arc(0, 1, trackRadius),
                with: .color(DirectionCTheme.bone.opacity(0.08)),
                style: StrokeStyle(lineWidth: 10, lineCap: .round)
            )

            if showsZone {
                let zoneStart = scale.fraction(for: range.targetMinDeg)
                let zoneEnd = max(zoneStart + 0.01, scale.fraction(for: range.targetMaxDeg))
                let zone = arc(zoneStart, zoneEnd, trackRadius)
                if glow > 0.001 {
                    context.stroke(
                        zone,
                        with: .color(zoneColor.opacity(0.25 * glow)),
                        style: StrokeStyle(lineWidth: 18, lineCap: .round)
                    )
                }
                context.stroke(zone, with: .color(zoneColor), style: StrokeStyle(lineWidth: 10, lineCap: .round))
            }

            var degree = scale.minDeg
            while degree <= scale.maxDeg + 0.001 {
                let isMajor = Int(degree - scale.minDeg) % 30 == 0 || abs(degree - scale.maxDeg) < 0.001
                let f = scale.fraction(for: degree)
                var tick = Path()
                tick.move(to: point(f, radius + 4))
                tick.addLine(to: point(f, radius - (isMajor ? 12 : 6)))
                context.stroke(
                    tick,
                    with: .color(DirectionCTheme.bone.opacity(isMajor ? 0.5 : 0.22)),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
                )
                degree += 5
            }

            // No reading: no needle (and no hub), so the gauge never points at an angle nobody measured.
            if hasReading {
                let tip = point(needle, radius - 30)
                var needlePath = Path()
                needlePath.move(to: center)
                needlePath.addLine(to: tip)
                context.stroke(
                    needlePath,
                    with: .color(DirectionCTheme.bone),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: tip.x - 4.5, y: tip.y - 4.5, width: 9, height: 9)),
                    with: .color(zoneColor)
                )
                let hub = CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: hub), with: .color(DirectionCTheme.ground))
                context.stroke(Path(ellipseIn: hub), with: .color(DirectionCTheme.bone), lineWidth: 2)
            }

            let left = point(0, radius + 4)
            let right = point(1, radius + 4)
            let minLabel = context.resolve(
                Text("\(Int(scale.minDeg))°").font(DirectionCTheme.body(11, weight: .medium).monospacedDigit()).foregroundStyle(DirectionCTheme.bone.opacity(0.5))
            )
            let maxLabel = context.resolve(
                Text("\(Int(scale.maxDeg))°").font(DirectionCTheme.body(11, weight: .medium).monospacedDigit()).foregroundStyle(DirectionCTheme.bone.opacity(0.5))
            )
            context.draw(minLabel, at: CGPoint(x: left.x - 1, y: left.y + 1), anchor: .topLeading)
            context.draw(maxLabel, at: CGPoint(x: right.x + 1, y: right.y + 1), anchor: .topTrailing)
        }
        .accessibilityElement()
        .accessibilityLabel("\(range.captionLead), \(range.captionTarget)")
    }
}

struct LockCoachCueBlock: View {
    let tag: String
    let tagColor: Color
    let text: String
    let framing: String?

    @Environment(\.lockLayoutScale) private var k

    /// The block's height at `width`, as `body` sets it.
    static func height(tag: String, text: String, framing: String?, width: CGFloat, k: CGFloat) -> CGFloat {
        let t = LockStageLayout.textScale(k)
        var height = LockTextHeight.of(tag, font: .systemFont(ofSize: 12.5, weight: .semibold), width: width)
        if !text.isEmpty {
            height += 8 + LockTextHeight.of(
                DirectionCTheme.keepingLastWords(text), font: DirectionCTheme.coachNSFont(20 * t), lineSpacing: 7 * t, width: width
            )
        }
        if let framing, !framing.isEmpty {
            height += 14 + LockTextHeight.of(
                DirectionCTheme.keepingLastWords(framing), font: DirectionCTheme.coachNSFont(15 * t), lineSpacing: 3, width: width
            )
        }
        return height
    }

    var body: some View {
        let t = LockStageLayout.textScale(k)
        VStack(alignment: .leading, spacing: 0) {
            Text(tag)
                .font(DirectionCTheme.body(12.5, weight: .semibold))
                .foregroundStyle(tagColor)

            if !text.isEmpty {
                Text(DirectionCTheme.keepingLastWords(text))
                    .font(DirectionCTheme.coach(20 * t))
                    .foregroundStyle(DirectionCTheme.bone)
                    .lineSpacing(7 * t)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            if let framing, !framing.isEmpty {
                Text(DirectionCTheme.keepingLastWords(framing))
                    .font(DirectionCTheme.coach(15 * t))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Text heights as SwiftUI sets wrapped text (every line the font's default line height, `lineSpacing` between
/// lines), measured once per string, font and width: the form column asks on every 12 Hz update.
@MainActor
enum LockTextHeight {
    private static var cache: [String: CGFloat] = [:]
    private static let layoutManager = NSLayoutManager()

    static func of(_ text: String, font: NSFont, lineSpacing: CGFloat = 0, width: CGFloat) -> CGFloat {
        let key = "\(font.fontName) \(font.pointSize) \(lineSpacing) \(width) \(text)"
        if let height = cache[key] { return height }
        if cache.count > 512 { cache.removeAll() }  // live window resizing adds a key per width
        let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 100_000), transform: nil)
        let lines = CGFloat(max(1, CFArrayGetCount(CTFrameGetLines(CTFramesetterCreateFrame(setter, CFRange(), path, nil)))))
        let height = lines * layoutManager.defaultLineHeight(for: font) + (lines - 1) * lineSpacing
        cache[key] = height
        return height
    }
}

struct LockSensorNotice: View {
    let title: String
    let detail: String?
    let isDegraded: Bool
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Circle()
                    .fill(isDegraded ? DirectionCTheme.coral : DirectionCTheme.boneSecondary)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(DirectionCTheme.body(12.5, weight: .semibold))
                    .foregroundStyle(isDegraded ? DirectionCTheme.coral : DirectionCTheme.bone)
            }
            if let detail {
                Text(detail)
                    .font(DirectionCTheme.body(12, weight: .regular))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(DirectionCTheme.body(12, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.bone)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(DirectionCTheme.controlFill, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DirectionCTheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}
