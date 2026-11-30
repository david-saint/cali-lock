import AppKit
import CaliLockCore
import SwiftUI

/// Studio Black menu bar popover: always black, whatever the system appearance.
/// Header (CALI avatar, CALILOCK, stage, program day) → hero ("Next reset in" + big condensed countdown with a
/// numeric roll, a thin progress line and a Seravek coach sentence) → Start now → Snack / Recovery / Pause →
/// This week strip + tendon prep → meta line → footer. All time comes from the coordinator's 1 Hz
/// `currentTime` and `displayCalendar`; every clock string uses the environment locale.
public struct MenuBarView: View {
    private let coordinator: AppSessionCoordinator
    @State private var isChoosingPauseDuration: Bool
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioMotionPolicy) private var motionPolicy
    @Environment(\.displayScale) private var displayScale

    public init(coordinator: AppSessionCoordinator, showsPauseDurationChoices: Bool = false) {
        self.coordinator = coordinator
        self._isChoosingPauseDuration = State(initialValue: showsPauseDurationChoices)
    }

    private var motion: ResolvedStudioMotion {
        motionPolicy.resolved(systemReduceMotion: reduceMotion)
    }

    public var body: some View {
        let hero = MenuBarHeroModel(coordinator: coordinator, locale: locale)
        let start = MenuBarStartNowModel(coordinator: coordinator)
        let pause = PauseControlModel(
            eligibility: coordinator.pauseEligibility,
            pausedUntil: coordinator.pausedUntil,
            now: coordinator.currentTime,
            calendar: coordinator.displayCalendar,
            locale: locale,
            deferralReason: coordinator.scheduleDecision.deferralReason
        )
        let showsChooser = isChoosingPauseDuration && pause.action == .chooseDuration

        VStack(alignment: .leading, spacing: 0) {
            header

            heroSection(hero)
                .padding(.top, 18)

            startNowButton(start)
                .padding(.top, 16)

            HStack(spacing: 6) {
                snackTile(start)
                recoveryTile
                pauseTile(pause)
            }
            .padding(.top, 6)

            if showsChooser {
                pauseChooser
                    .padding(.top, 12)
                    .transition(motion.allowsMovement ? .opacity.combined(with: .move(edge: .top)) : .opacity)
            }

            progressGrid
                .padding(.top, 18)

            metaLine
                .padding(.top, 14)

            footer
                .padding(.top, 14)
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16))
        .frame(width: 320, alignment: .leading)
        .background(DirectionCTheme.ground)
        .foregroundStyle(DirectionCTheme.bone)
        .animation(modeAnimation, value: hero.mode)
        .animation(modeAnimation, value: showsChooser)
        // Once the pause tile stops offering the chooser (the heads-up starts, a lock engages, today's pause is
        // used), forget that it was open so it never reopens by itself later.
        .onChange(of: pause.action == .chooseDuration, initial: true) { _, offersChooser in
            if !offersChooser && isChoosingPauseDuration {
                isChoosingPauseDuration = false
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var header: some View {
        let stage = coordinator.profile.currentStage
        let day = String(format: "%02d", coordinator.programDayNumber)
        // The avatar centres on the CALILOCK / stage block; "day" shares the stage line's baseline.
        return HStack(alignment: .lastTextBaseline, spacing: 0) {
            HStack(alignment: .center, spacing: 11) {
                MenuBarAvatar()
                VStack(alignment: .leading, spacing: 4) {
                    Text("CALILOCK")
                        .font(DirectionCTheme.displayHeavy(15))
                        .tracking(1.5)
                        .foregroundStyle(DirectionCTheme.bone)
                    Text("Stage \(stage.rawValue) · \(stage.displayName)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                Text(day)
                    .font(DirectionCTheme.displayHeavy(22))
                    .foregroundStyle(DirectionCTheme.bone)
                Text("day")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneTertiary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Day \(coordinator.programDayNumber)")
        }
    }

    // MARK: - Hero

    private func heroSection(_ hero: MenuBarHeroModel) -> some View {
        // At 64 pt the side bearings show ("D" sits 3 pt in, and the numeral-to-unit gap would vary with the last
        // digit), so the value's ink, not its box, sits on the column and 5 pt from the unit. The condensed line box
        // is far taller than the numerals: trim it to their caps and baseline, keeping room for a word's ascenders
        // ("Off", "call", the "i" dot) and descenders ("Meeting").
        let font = DirectionCTheme.displayHeavyNSFont(64)
        let ink = DirectionCTheme.inkBounds(hero.value, font: font)
        let capTop = DirectionCTheme.inkBounds("0", font: font).maxY
        // Whole pixels; the outline may cross the edge by a third of a pixel, which its antialiasing reads as on it.
        let pixels = { (bearing: CGFloat) in (bearing * displayScale + 1.0 / 3).rounded(.down) / displayScale }
        // How far the value's ink ends inside its advance box, the box rounded up to whole pixels as text frames are.
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: hero.value, attributes: [.font: font]))
        let box = (CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * displayScale).rounded(.up) / displayScale
        let valueTrail = ink.isEmpty ? 0 : pixels(box - ink.maxX)
        let unitLead = pixels(DirectionCTheme.inkBounds(hero.unit, font: DirectionCTheme.displayHeavyNSFont(20)).minX)
        return VStack(alignment: .leading, spacing: 0) {
            Text(hero.label)
                .font(DirectionCTheme.coach(16))
                .foregroundStyle(DirectionCTheme.boneSecondary)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(hero.value)
                    .font(DirectionCTheme.displayHeavy(64).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.bone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(motion.allowsMovement ? .numericText(value: hero.numericValue) : .opacity)
                    .animation(motion.animates ? DirectionCTheme.Motion.base : nil, value: hero.value)
                    .padding(.trailing, -valueTrail)

                if !hero.unit.isEmpty {
                    Text(hero.unit)
                        .font(DirectionCTheme.displayHeavy(20))
                        .tracking(2)
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                        .padding(.leading, -unitLead)
                }
            }
            .padding(.leading, -pixels(ink.minX))
            .padding(.top, -11 + max(0, ink.maxY - capTop).rounded())
            .padding(.bottom, -14 + max(0, -ink.minY - 1).rounded())
            .accessibilityElement(children: .combine)

            MenuBarHeroProgressLine(progress: hero.progress, tone: hero.tone, animates: motion.animates)
                .padding(.top, 12)

            Text(MenuBarTypography.keepingCompoundsTogether(hero.sentence))
                .font(DirectionCTheme.coach(13.5))
                .foregroundStyle(DirectionCTheme.boneSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(hero.mode)
        .transition(heroTransition)
    }

    private var heroTransition: AnyTransition {
        guard motion.allowsMovement else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)),
            removal: .opacity.combined(with: .offset(y: -10))
        )
    }

    private var modeAnimation: Animation? {
        switch motion {
        case .frozen: nil
        case .reduced: .easeInOut(duration: 0.2)
        case .full: DirectionCTheme.Motion.base
        }
    }

    // MARK: - Actions

    private func startNowButton(_ start: MenuBarStartNowModel) -> some View {
        Button {
            dismiss()
            coordinator.startSession(kind: start.kind)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Start now")
                    .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 8)
                Text(start.durationLabel)
                    .font(DirectionCTheme.displayHeavy(14))
                    .tracking(1.3)
                    .padding(.trailing, -1.3) // tracking also trails the last letter; keep the insets even
                    .opacity(0.65)
            }
            .foregroundStyle(coordinator.isLocked ? DirectionCTheme.boneTertiary : DirectionCTheme.ground)
            // Baseline-aligned, the two faces' line boxes sit the label's caps high; 11 / 10 centres them in the fill.
            .padding(.top, 11)
            .padding(.bottom, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuBarPrimaryButtonStyle())
        .disabled(coordinator.isLocked)
        .help(start.help)
    }

    /// Snack, or the anchor when Start now already starts the snack, so the row keeps three different choices.
    private func snackTile(_ start: MenuBarStartNowModel) -> some View {
        Button {
            dismiss()
            coordinator.startSession(kind: start.alternateKind)
        } label: {
            MenuBarTileLabel(title: start.alternateTitle, detail: start.alternateDetail, isActive: false)
        }
        .buttonStyle(MenuBarTileButtonStyle(isActive: false))
        .disabled(coordinator.isLocked)
        .help(start.alternateHelp)
    }

    private var recoveryTile: some View {
        Button {
            dismiss()
            coordinator.startSession(kind: .activeRecovery)
        } label: {
            MenuBarTileLabel(title: "Recovery", detail: "\(ProgressionEngine.activeRecoveryDurationSeconds / 60) min", isActive: false)
        }
        .buttonStyle(MenuBarTileButtonStyle(isActive: false))
        .disabled(coordinator.isLocked)
        .help(MenuBarCopy.startHelp(kind: .activeRecovery, stage: coordinator.profile.currentStage))
    }

    private func pauseTile(_ pause: PauseControlModel) -> some View {
        let isOpen = isChoosingPauseDuration && pause.action == .chooseDuration
        return Button {
            switch pause.action {
            case .pauseDefault:
                coordinator.pauseScheduling()
            case .chooseDuration:
                isChoosingPauseDuration.toggle()
            case .resume:
                coordinator.resumeScheduling()
            case .none:
                break
            }
        } label: {
            MenuBarTileLabel(title: pause.title, detail: pause.detail, isActive: pause.isActive || isOpen)
        }
        .buttonStyle(MenuBarTileButtonStyle(isActive: pause.isActive || isOpen))
        .disabled(!pause.isEnabled)
        .help(pause.help)
        .accessibilityLabel("\(pause.title), \(pause.spokenDetail ?? pause.detail)")
    }

    private var pauseChooser: some View {
        let options = PauseDurationOption.options(
            eligibility: coordinator.pauseEligibility,
            now: coordinator.currentTime,
            calendar: coordinator.displayCalendar,
            locale: locale
        )
        return VStack(alignment: .leading, spacing: 4) {
            Text("Pause for")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DirectionCTheme.boneTertiary)

            HStack(spacing: 6) {
                ForEach(options) { option in
                    let button = Button {
                        coordinator.pauseScheduling(minutes: option.minutes)
                        isChoosingPauseDuration = false
                    } label: {
                        MenuBarTileLabel(title: option.title, detail: "until \(option.until)", isActive: option.isDefault)
                    }
                    .buttonStyle(MenuBarTileButtonStyle(isActive: option.isDefault))
                    .help("Hold locks until \(option.until).")

                    if option.isDefault {
                        button.keyboardShortcut(.defaultAction)
                    } else {
                        button
                    }
                }
            }
        }
    }

    // MARK: - Progress grid (This week + Tendon prep)

    private var progressGrid: some View {
        let week = WeekStripModel.make(
            history: coordinator.profile.history,
            startedAt: coordinator.profile.startedAt,
            activeHours: coordinator.profile.activeHours,
            now: coordinator.currentTime,
            calendar: coordinator.displayCalendar
        )
        let tendon = TendonPrepProgressModel(
            progressFraction: coordinator.tendonPrepProgressFraction,
            weeksElapsed: coordinator.weeksTendonPrepElapsed,
            isUnlocked: coordinator.isTier4GearUnlocked
        )
        // One Grid so the week's marks and the tendon segments start on the same middle column; both use the week's
        // 17 pt pitch, so the bar runs from Sunday's dot edge to Saturday's. The week row aligns its label and count
        // on the dots' centre line, not on the column's middle (the initials hang below the dots).
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow(alignment: .weekDotCentre) {
                MenuBarRowLabel(text: "This week")
                    .accessibilityHidden(true)
                MenuBarWeekStrip(model: week)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(week.summary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .gridColumnAlignment(.trailing)
                    .accessibilityHidden(true)
            }
            GridRow {
                MenuBarRowLabel(text: "Tendon prep")
                TendonPrepSegments(model: tendon)
                    // The week strip's columns, from Sunday's dot edge to Saturday's.
                    .padding(.horizontal, (MenuBarWeekStrip.pitch - MenuBarWeekDayMark.dotDiameter) / 2)
                    .frame(width: 7 * MenuBarWeekStrip.pitch, height: 22)
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(tendon.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
            }
        }
    }

    // MARK: - Meta line

    private var metaLine: some View {
        let debt = coordinator.profile.exerciseDebtMinutes
        let stage = coordinator.profile.currentStage
        let snoozes = coordinator.freeSnoozesRemainingToday
        return MenuBarMetaFlow(hSpacing: 14, vSpacing: 6) {
            MenuBarMetaItem(
                value: "\(debt) min",
                valueColor: debt > 0 ? DirectionCTheme.coral : DirectionCTheme.bone,
                text: "exercise debt"
            )
            if stage.dailyFreeSnoozes > 0 {
                MenuBarMetaItem(
                    value: "\(snoozes)",
                    valueColor: DirectionCTheme.bone,
                    text: snoozes == 1 ? "free snooze left" : "free snoozes left"
                )
            }
            MenuBarWatchStatus(state: coordinator.watchConnectionState)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(DirectionCTheme.boneSecondary)
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(DirectionCTheme.hairline)
                .frame(height: 1)

            HStack {
                Button("Preferences…") {
                    NSApplication.shared.activate()
                    openSettings()
                }
                .buttonStyle(MenuBarFooterButtonStyle(color: DirectionCTheme.boneSecondary))
                .keyboardShortcut(",", modifiers: .command)

                Spacer()

                Button("Quit CaliLock") {
                    coordinator.shutdownForTermination()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(MenuBarFooterButtonStyle(color: DirectionCTheme.boneTertiary))
                .disabled(coordinator.isLocked)
                .help(
                    coordinator.isLocked
                        ? "Complete your session or use the emergency escape valve before quitting."
                        : "Quit CaliLock"
                )
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.top, 10)
        }
    }
}

// MARK: - Typography

private enum MenuBarTypography {
    /// Joins hyphenated compounds ("five-minute", "heads-up") with U+2060 WORD JOINER and binds a number to the
    /// word after it ("3:57 PM"), a quoted title's words and the last two words with a no-break space, so the coach
    /// sentence never wraps inside any of them or leaves one word alone on a line. The visible copy is unchanged.
    static func keepingCompoundsTogether(_ sentence: String) -> String {
        DirectionCTheme.keepingLastWords(sentence)
            .replacingOccurrences(of: "-", with: "-\u{2060}")
            .replacingOccurrences(of: #"(\d) (?=\p{L})"#, with: "$1\u{00A0}", options: .regularExpression)
            .replacingOccurrences(of: #" (?=[^\u201C\u201D]*\u201D)"#, with: "\u{00A0}", options: .regularExpression)
    }
}

// MARK: - Avatar

/// CALI's head from the victory poster, cropped into a 40 pt circle on `raised` with a hairline ring.
private struct MenuBarAvatar: View {
    var body: some View {
        ZStack {
            Circle().fill(DirectionCTheme.raised)
            if let image = MenuBarAvatarCache.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Circle()
                    .strokeBorder(DirectionCTheme.volt, lineWidth: 2)
                    .padding(11)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(DirectionCTheme.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

@MainActor
private enum MenuBarAvatarCache {
    static let image: NSImage? = {
        guard let poster = CaliMascotAssetLocator.demoPosterImage(for: CaliMascotAssetLocator.victoryAssetId),
              let cgImage = poster.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            return nil
        }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let crop = CGRect(x: 0.355 * w, y: 0.19 * h, width: 0.29 * w, height: 0.29 * h).integral
        guard let cropped = cgImage.cropping(to: crop) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: 80, height: 80))
    }()
}

// MARK: - Hero progress line

private extension MenuBarTone {
    var color: Color {
        switch self {
        case .volt: DirectionCTheme.volt
        case .ember: DirectionCTheme.ember
        case .coral: DirectionCTheme.coral
        case .held: DirectionCTheme.bone.opacity(0.40)
        case .muted: DirectionCTheme.bone.opacity(0.16)
        }
    }
}

private struct MenuBarHeroProgressLine: View {
    let progress: Double
    let tone: MenuBarTone
    let animates: Bool

    var body: some View {
        let fill = tone.color
        GeometryReader { geo in
            // A capsule fill, clipped by the track's capsule so a short sliver never pokes out past the rounded end.
            ZStack(alignment: .leading) {
                DirectionCTheme.hairline
                Capsule().fill(fill).frame(width: max(0, geo.size.width * min(1, max(0, progress))))
            }
            .clipShape(Capsule())
        }
        .frame(height: 3)
        .animation(animates ? DirectionCTheme.Motion.settle : nil, value: progress)
        .animation(animates ? .easeInOut(duration: 0.4) : nil, value: tone)
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons

private struct MenuBarPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuBarPrimaryButtonBody(configuration: configuration)
    }
}

private struct MenuBarPrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: hovering)
    }

    /// Bone (white on hover); while a session runs it recedes to a bone wash instead of a grey slab.
    private var fill: Color {
        guard isEnabled else { return DirectionCTheme.bone.opacity(0.07) }
        return hovering ? Color.white : DirectionCTheme.bone
    }
}

private struct MenuBarTileButtonStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        MenuBarTileBody(configuration: configuration, isActive: isActive)
    }
}

private struct MenuBarTileBody: View {
    let configuration: ButtonStyleConfiguration
    let isActive: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: hovering)
    }

    /// Disabled tiles recede to a fainter wash instead of fading as a whole, so their reason stays readable.
    private var fill: Color {
        if !isEnabled { return DirectionCTheme.bone.opacity(0.04) }
        if isActive { return DirectionCTheme.volt.opacity(0.12) }
        return DirectionCTheme.bone.opacity(hovering ? 0.12 : 0.07)
    }
}

private struct MenuBarTileLabel: View {
    let title: String
    let detail: String
    let isActive: Bool
    @Environment(\.isEnabled) private var isEnabled

    /// A disabled tile dims its title and lifts its reason ("used today") to secondary, so the reason reads.
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isActive ? DirectionCTheme.volt
                    : isEnabled ? DirectionCTheme.bone : DirectionCTheme.boneTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(detail)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isActive ? DirectionCTheme.volt.opacity(0.7)
                    : isEnabled ? DirectionCTheme.boneTertiary : DirectionCTheme.boneSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MenuBarFooterButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        MenuBarFooterButtonBody(configuration: configuration, color: color)
    }
}

private struct MenuBarFooterButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let color: Color
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(hovering && isEnabled ? DirectionCTheme.bone : color)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.6)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

// MARK: - Week strip, tendon segments, meta

private struct MenuBarRowLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DirectionCTheme.boneTertiary)
            .lineLimit(1)
            .fixedSize()
    }
}

extension VerticalAlignment {
    private enum WeekDotCentre: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// The centre line of the "This week" dots; the row label and the "N of M" count centre on it.
    fileprivate static let weekDotCentre = VerticalAlignment(WeekDotCentre.self)
}

/// "This week" as seven quiet marks over day initials, one fixed 17 pt (34 px) column per day. No chips, no fills or
/// outlines behind letters: done is a volt dot, today a bone ring, missed a faint ring, upcoming a small faint dot,
/// not counted a faint dash.
struct MenuBarWeekStrip: View {
    let model: WeekStripModel

    /// Column pitch, shared with the tendon bar: an even pixel count at 2x, so every mark centre has the same phase.
    static let pitch: CGFloat = 17
    /// The square every mark is centred in (room for today's 16 pt halo); the initials sit `initialGap` below it.
    private static let markSide: CGFloat = MenuBarWeekDayMark.haloDiameter
    private static let initialGap: CGFloat = 5

    var body: some View {
        let dotCentre = Self.markSide / 2
        HStack(spacing: 0) {
            ForEach(model.days) { day in
                VStack(spacing: Self.initialGap) {
                    MenuBarWeekDayMark(day: day)
                        .frame(width: Self.markSide, height: Self.markSide)
                    Text(day.letter)
                        .font(.system(size: 11.5, weight: day.isToday ? .semibold : .medium))
                        .foregroundStyle(initialColor(day))
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(width: Self.pitch)
            }
        }
        .alignmentGuide(.weekDotCentre) { _ in dotCentre }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
    }

    private func initialColor(_ day: WeekStripDay) -> Color {
        if day.isToday { return DirectionCTheme.bone }
        return day.state == .off ? DirectionCTheme.boneTertiary : DirectionCTheme.boneSecondary
    }
}

struct MenuBarWeekDayMark: View {
    let day: WeekStripDay
    @Environment(\.displayScale) private var displayScale

    /// Every mark is drawn in one Canvas around a single centre snapped to the pixel grid, so today's halo and its
    /// dot are always concentric (two separately laid-out circles round to different pixels and drift apart).
    /// Diameters are whole points, so edges land on the same pixel rows at 1x and 2x.
    static let dotDiameter: CGFloat = 8
    static let haloDiameter: CGFloat = 16
    static let haloLineWidth: CGFloat = 1
    static let missedLineWidth: CGFloat = 1
    static let upcomingDiameter: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let scale = max(displayScale, 1)
            let centre = CGPoint(
                x: (size.width / 2 * scale).rounded() / scale,
                y: (size.height / 2 * scale).rounded() / scale
            )
            func disc(_ diameter: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: centre.x - diameter / 2, y: centre.y - diameter / 2, width: diameter, height: diameter))
            }
            /// A ring whose OUTER edge has the given diameter (the stroke sits fully inside it).
            func ring(_ outerDiameter: CGFloat, lineWidth: CGFloat) -> Path {
                disc(outerDiameter - lineWidth).strokedPath(StrokeStyle(lineWidth: lineWidth))
            }

            if day.isToday, day.state != .off {
                context.fill(ring(Self.haloDiameter, lineWidth: Self.haloLineWidth), with: .color(DirectionCTheme.bone.opacity(0.85)))
            }
            switch day.state {
            case .done:
                context.fill(disc(Self.dotDiameter), with: .color(DirectionCTheme.volt))
            case .today:
                break // the halo alone: today, still to do
            case .missed:
                context.fill(ring(Self.dotDiameter, lineWidth: Self.missedLineWidth), with: .color(DirectionCTheme.bone.opacity(0.22)))
            case .upcoming:
                context.fill(disc(Self.upcomingDiameter), with: .color(DirectionCTheme.bone.opacity(0.16)))
            case .off:
                // A 6 x 2 pt dash: whole pixels at 1x and 2x, and unlike the upcoming dot it reads "not counted".
                let dash = CGRect(x: centre.x - 3, y: centre.y - 1, width: 6, height: 2)
                context.fill(Path(roundedRect: dash, cornerRadius: 1), with: .color(DirectionCTheme.bone.opacity(0.16)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Six week segments of the 6-week tendon gate, in Preferences and the menu bar. One Canvas on a whole-pixel pitch: an HStack of flexible
/// segments rounds to alternating widths (93/94 pt), so every segment here is the same number of pixels.
struct TendonPrepSegments: View {
    let model: TendonPrepProgressModel
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Canvas { context, size in
            let px = max(displayScale, 1)
            let gap: CGFloat = 4
            let count = CGFloat(model.segmentFills.count)
            let width = ((size.width - gap * (count - 1)) / count * px).rounded(.down) / px
            let inset = ((size.width - width * count - gap * (count - 1)) / 2 * px).rounded(.down) / px
            for (index, fill) in model.segmentFills.enumerated() {
                let x = inset + CGFloat(index) * (width + gap)
                let track = Capsule().path(in: CGRect(x: x, y: 0, width: width, height: size.height))
                context.fill(track, with: .color(DirectionCTheme.hairline))
                guard fill > 0 else { continue }
                // A partial week fills from the left inside the track, cut square at its progress.
                var segment = context
                segment.clip(to: track)
                segment.fill(Path(CGRect(x: x, y: 0, width: width * fill, height: size.height)), with: .color(DirectionCTheme.boneSecondary))
            }
        }
        .frame(height: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tendon prep, \(model.label)")
    }
}

private struct MenuBarMetaItem: View {
    let value: String
    let valueColor: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(valueColor)
            Text(text)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct MenuBarWatchStatus: View {
    let state: WatchConnectionState

    var body: some View {
        HStack(spacing: 5) {
            dot
                .frame(width: 6, height: 6)
            Text(state.shortLabel)
        }
        .fixedSize()
        .help(state.statusLabel)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var dot: some View {
        switch state {
        case .connected:
            Circle().fill(DirectionCTheme.volt)
        case .searching:
            Circle().strokeBorder(DirectionCTheme.boneSecondary, lineWidth: 1)
        case .disconnected:
            Circle().strokeBorder(DirectionCTheme.boneTertiary, lineWidth: 1)
        case .failed:
            Circle().fill(DirectionCTheme.coral)
        }
    }

}

extension WatchConnectionState {
    /// Short status words for the popover's Watch item and Preferences; the tooltip is `statusLabel`.
    var shortLabel: String {
        switch self {
        case .connected: "Watch connected"
        case .searching: "Looking for Watch"
        case .disconnected: "No Watch"
        case .failed: "Watch error"
        }
    }
}

/// Small wrapping row for the meta line: items flow left to right and wrap with 14 pt / 6 pt gaps.
private struct MenuBarMetaFlow: Layout {
    var hSpacing: CGFloat = 14
    var vSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + hSpacing + size.width > maxWidth {
                y += rowHeight + vSpacing
                x = 0
                rowHeight = 0
            }
            x += (x > 0 ? hSpacing : 0) + size.width
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + hSpacing + size.width > bounds.maxX {
                y += rowHeight + vSpacing
                x = bounds.minX
                rowHeight = 0
            } else if x > bounds.minX {
                x += hSpacing
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}
