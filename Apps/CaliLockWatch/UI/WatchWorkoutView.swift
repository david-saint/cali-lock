import CaliLockCore
import CaliLockStudio
import SwiftUI

// MARK: - Root (Coach + Pulse)

/// The CaliLock watch app: one full-bleed Studio Black screen at a time, chosen by ``WatchScreenResolver``.
/// The screen edge is the clock (bone heads-up, Volt work, Ember rest), CALI demonstrates on every
/// screen, and the session closes on the verified score.
public struct WatchWorkoutView: View {
    @Bindable private var viewModel: WatchSessionViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingExercisePicker = false
    @State private var isShowingPairingSheet = false

    public init(viewModel: WatchSessionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let screen = viewModel.screen(at: timeline.date)
                WatchScreenView(
                    screen: screen,
                    context: context,
                    now: timeline.date,
                    actions: actions
                )
                .id(screen.kind)
                .transition(.opacity)
                .animation(StudioMotion.resolved(StudioMotion.base, reduceMotion: reduceMotion), value: screen.kind)
            }
        }
        .sheet(isPresented: $isShowingExercisePicker) {
            WatchExercisePickerSheet(
                exercises: viewModel.catalogExercises,
                selectedExerciseID: viewModel.activeExercise?.id,
                onSelect: { viewModel.selectExercise($0) }
            )
        }
        .sheet(isPresented: $isShowingPairingSheet) {
            WatchPairingSheet(
                isPaired: viewModel.isLANPaired,
                errorMessage: viewModel.pairingErrorMessage,
                onSave: { viewModel.savePairingPasscode($0) },
                onClear: { viewModel.clearPairingPasscode() }
            )
        }
        .onAppear { viewModel.appBecameActive() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: viewModel.appBecameActive()
            case .background: viewModel.appResignedActive()
            default: break
            }
        }
    }

    private var context: WatchScreenContext {
        WatchScreenContext(
            cueReceivedAt: viewModel.sessionCueReceivedAt,
            heartRateBPM: viewModel.filteredHeartRateBPM,
            deltaOverResting: viewModel.heartRateDeltaOverResting,
            averageHeartRateBPM: viewModel.averageHeartRateBPM,
            activeKcal: viewModel.activeKcal,
            wristCadenceCount: viewModel.wristCadenceCount,
            watchOnlyTarget: WatchSessionViewModel.watchOnlyTargetBeats,
            exercise: viewModel.activeExercise,
            catalog: viewModel.catalogExercises,
            pendingChoice: viewModel.pendingChoice,
            isPaused: viewModel.phase == .paused,
            isTransitioning: viewModel.isTransitioning,
            errorMessage: viewModel.errorMessage
        )
    }

    private var actions: WatchScreenActions {
        WatchScreenActions(
            choose: { choice in Task { await viewModel.choose(choice) } },
            snooze: { viewModel.snooze() },
            dismissProof: { viewModel.dismissProof() },
            dismissReminder: { viewModel.dismissReminder() },
            startWatchOnly: { Task { await viewModel.startWatchOnly() } },
            togglePause: { Task { await viewModel.togglePause() } },
            end: { Task { await viewModel.endWorkout() } },
            openPairing: { isShowingPairingSheet = true },
            openExercisePicker: { isShowingExercisePicker = true }
        )
    }
}

// MARK: - Screen Inputs

/// Readouts the screens need besides the resolved ``WatchScreen``.
struct WatchScreenContext {
    var cueReceivedAt: TimeInterval?
    var heartRateBPM: Double?
    var deltaOverResting: Int?
    var averageHeartRateBPM: Double?
    var activeKcal: Double
    var wristCadenceCount: Int
    var watchOnlyTarget: Int
    var exercise: ExerciseSpec?
    var catalog: [ExerciseSpec]
    var pendingChoice: WatchSessionChoice?
    var isPaused: Bool
    var isTransitioning: Bool
    var errorMessage: String?

    func spec(for id: String?) -> ExerciseSpec? {
        guard let id else { return nil }
        return catalog.first { $0.id == id }
    }
}

struct WatchScreenActions {
    var choose: (WatchSessionChoice) -> Void
    var snooze: () -> Void
    var dismissProof: () -> Void
    var dismissReminder: () -> Void
    var startWatchOnly: () -> Void
    var togglePause: () -> Void
    var end: () -> Void
    var openPairing: () -> Void
    var openExercisePicker: () -> Void

    @MainActor static let none = WatchScreenActions(
        choose: { _ in }, snooze: {}, dismissProof: {}, dismissReminder: {}, startWatchOnly: {},
        togglePause: {}, end: {}, openPairing: {}, openExercisePicker: {}
    )
}

extension EnvironmentValues {
    /// Set by the render harness: `ImageRenderer` can't draw scroll views, so screens lay out flat.
    @Entry var watchStaticRender: Bool = false
}

/// A vertical scroll view on the wrist, a plain stack in static renders.
private struct WatchScroll<Content: View>: View {
    @Environment(\.watchStaticRender) private var isStatic
    @ViewBuilder var content: Content

    var body: some View {
        if isStatic {
            VStack(spacing: 0) { content; Spacer(minLength: 0) }
        } else {
            ScrollView { content }.scrollIndicators(.hidden)
        }
    }
}

/// Sizes shared by every screen, tuned for the 41–49 mm screens (design board ÷ 1.5).
enum WatchMetrics {
    static let edgeLineWidth: CGFloat = 4
    static let edgeCornerRadius: CGFloat = 46
    static let labelSize: CGFloat = 11
    /// Inset for rows that sit near the rounded bottom corners.
    static let cornerInset: CGFloat = 16
}

// MARK: - Screen Switch

struct WatchScreenView: View {
    let screen: WatchScreen
    let context: WatchScreenContext
    let now: Date
    let actions: WatchScreenActions
    /// Extra content insets; the render harness passes the 46 mm safe area here.
    var simulatedSafeArea = EdgeInsets()

    var body: some View {
        ZStack {
            StudioPalette.ground.ignoresSafeArea()
            content
                .safeAreaPadding(simulatedSafeArea)
        }
    }

    @ViewBuilder private var content: some View {
        let nowSeconds = now.timeIntervalSince1970
        switch screen {
        case .linked(let status):
            LinkedScreen(status: status, actions: actions)
        case .headsUp(let cue):
            HeadsUpScreen(
                cue: cue,
                remaining: WatchScreenResolver.secondsRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds),
                edge: WatchScreenResolver.edgeRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds),
                pendingChoice: context.pendingChoice,
                actions: actions
            )
        case .work(let cue):
            WorkScreen(
                cue: cue,
                spec: context.spec(for: cue.exerciseID),
                edge: WatchScreenResolver.edgeRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds),
                remaining: WatchScreenResolver.secondsRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds),
                context: context
            )
        case .rest(let cue):
            RestScreen(
                cue: cue,
                remaining: WatchScreenResolver.secondsRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds),
                edge: WatchScreenResolver.edgeRemaining(for: cue, receivedAt: context.cueReceivedAt, now: nowSeconds)
            )
        case .watchOnly:
            WatchOnlyScreen(context: context, actions: actions)
        case .fitCheck(let reminder):
            FitCheckScreen(reminder: reminder, actions: actions)
        case .proof(let cue):
            ProofScreen(cue: cue, context: context, actions: actions)
        }
    }
}

// MARK: - Shared Pieces

/// The full-bleed edge clock, drawn under the content and outside the safe area.
private struct ScreenEdge: View {
    var progress: Double
    var color: Color
    var style: EdgeClockStyle = .progress

    var body: some View {
        EdgeClock(
            progress: progress,
            color: color,
            style: style,
            cornerRadius: WatchMetrics.edgeCornerRadius,
            lineWidth: WatchMetrics.edgeLineWidth
        )
        .ignoresSafeArea()
    }
}

private struct Eyebrow: View {
    var text: String
    var color: Color = StudioPalette.boneLabel

    var body: some View {
        Text(text)
            .studioLabel(WatchMetrics.labelSize, color: color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

private func caliName(for exerciseID: String?) -> String {
    guard let exerciseID, CaliArt.hasRender(for: exerciseID) else { return CaliArt.waiting }
    return exerciseID
}

// MARK: - 01 Linked (Pulse)

private struct LinkedScreen: View {
    let status: WatchLinkStatus
    let actions: WatchScreenActions

    var body: some View {
        ZStack {
            ScreenEdge(progress: 0, color: StudioPalette.bone)
            VStack(spacing: 0) {
                LinkIllustration(state: illustrationState)
                    .frame(width: 132, height: 54)
                    .padding(.top, 2)
                Eyebrow(text: eyebrow, color: eyebrowColor)
                    .padding(.top, 10)
                Text(title)
                    .coachStyle(16, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 4)
                Text(detail)
                    .font(StudioType.ui(12.5, weight: .regular))
                    .foregroundStyle(StudioPalette.boneLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                Spacer(minLength: 6)
                footer
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
        #if os(watchOS)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(action: actions.openPairing) {
                    Image(systemName: "key.horizontal")
                }
                .accessibilityLabel("Mac pairing code")
                Spacer()
                Button(action: actions.startWatchOnly) {
                    Image(systemName: "figure.walk")
                }
                .accessibilityLabel("Move on the watch only")
            }
        }
        #endif
    }

    /// Sits in the bottom centre, between the toolbar's corner buttons (about 100 pt free on a 41 mm watch).
    @ViewBuilder private var footer: some View {
        if status == .unpaired {
            Button("Enter code", action: actions.openPairing)
                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.bone, height: 32))
                .frame(width: 100)
        } else {
            Text(footerText)
                .studioLabel(10, color: StudioPalette.boneSecondary)
                .lineLimit(1)
                .frame(maxWidth: 100)
        }
    }

    private var illustrationState: LinkIllustration.State {
        switch status {
        case .linked: return .linked
        case .searching: return .searching
        case .unpaired, .unavailable: return .off
        }
    }

    private var eyebrow: String {
        switch status {
        case .linked: return "Linked"
        case .searching: return "Listening"
        case .unpaired: return "Not paired"
        case .unavailable: return "Link off"
        }
    }

    private var eyebrowColor: Color {
        switch status {
        case .linked: return StudioPalette.volt
        case .searching, .unpaired: return StudioPalette.boneLabel
        case .unavailable: return StudioPalette.coral
        }
    }

    private var title: String {
        switch status {
        case .linked: return "Streaming to your Mac"
        case .searching: return "Waiting for your Mac"
        case .unpaired: return "Pair with your Mac"
        case .unavailable: return "Can’t reach your Mac"
        }
    }

    private var detail: String {
        switch status {
        case .linked:
            return "Heart rate and wrist motion, once a second, only while you’re locked."
        case .searching:
            return "Keep CaliLock open on the Mac. It finds this watch on the same Wi-Fi."
        case .unpaired:
            return "Create a code in CaliLock’s Preferences on the Mac."
        case .unavailable(let message):
            return message
        }
    }

    private var footerText: String {
        switch status {
        case .linked: return "Encrypted"
        case .searching: return "Same Wi-Fi"
        case .unpaired, .unavailable: return "Watch only"
        }
    }
}

/// Laptop ↔ watch line drawing from the Pulse board. Dots are Volt when linked, pulse when listening.
private struct LinkIllustration: View {
    enum State { case linked, searching, off }
    let state: State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.State private var pulse = false

    var body: some View {
        Canvas { context, size in
            let s = min(size.width / 236, size.height / 96)
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
            }
            let bone = GraphicsContext.Shading.color(StudioPalette.bone)
            let stroke = StrokeStyle(lineWidth: 2.5 * s, lineCap: .round, lineJoin: .round)

            // Laptop: screen, base, and a small mountain chart.
            context.stroke(Path(roundedRect: r(8, 22, 88, 56), cornerRadius: 6 * s), with: bone, style: stroke)
            var base = Path()
            base.move(to: CGPoint(x: 0, y: 84 * s))
            base.addLine(to: CGPoint(x: 104 * s, y: 84 * s))
            context.stroke(base, with: bone, style: stroke)
            var chart = Path()
            chart.move(to: CGPoint(x: 30 * s, y: 60 * s))
            for (x, y) in [(40, 46), (50, 55), (62, 37), (74, 60)] as [(CGFloat, CGFloat)] {
                chart.addLine(to: CGPoint(x: x * s, y: y * s))
            }
            context.stroke(chart, with: .color(StudioPalette.boneSecondary), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round))

            // Watch: bands, case, pulse trace.
            for y in [CGFloat(10), 76] {
                context.fill(Path(roundedRect: r(176, y, 20, 14), cornerRadius: 4 * s), with: .color(StudioPalette.bone.opacity(0.2)))
            }
            context.stroke(Path(roundedRect: r(168, 24, 36, 52), cornerRadius: 11 * s), with: bone, style: stroke)
            var trace = Path()
            trace.move(to: CGPoint(x: 178 * s, y: 52 * s))
            for (x, y) in [(182, 52), (185, 45), (190, 58), (193, 52), (197, 52)] as [(CGFloat, CGFloat)] {
                trace.addLine(to: CGPoint(x: x * s, y: y * s))
            }
            let traceColor = state == .off ? StudioPalette.boneTertiary : StudioPalette.volt
            context.stroke(trace, with: .color(traceColor), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round))
        }
        .overlay {
            GeometryReader { proxy in
                let s = min(proxy.size.width / 236, proxy.size.height / 96)
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6 * s, height: 6 * s)
                        .opacity(dotOpacity(index))
                        .position(x: (122 + CGFloat(index) * 16) * s, y: 50 * s)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(state == .linked ? "Watch linked to a Mac" : "Watch not linked to a Mac yet")
        .onAppear {
            guard state == .searching, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private var dotColor: Color {
        state == .linked ? StudioPalette.volt : StudioPalette.bone
    }

    private func dotOpacity(_ index: Int) -> Double {
        switch state {
        case .linked: return [1.0, 0.7, 0.4][index]
        case .searching: return pulse ? [0.25, 0.5, 0.9][index] : [0.9, 0.5, 0.25][index]
        case .off: return 0.18
        }
    }
}

// MARK: - 02 Heads-up (Coach + Pulse)

private struct HeadsUpScreen: View {
    let cue: WatchSessionCue
    let remaining: Double
    let edge: Double
    let pendingChoice: WatchSessionChoice?
    let actions: WatchScreenActions

    var body: some View {
        ZStack {
            ScreenEdge(progress: edge, color: StudioPalette.bone)
            WatchScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Reset in \(WatchScreenResolver.clockText(remaining))")
                        .font(StudioType.ui(15))
                        .monospacedDigit()
                        .foregroundStyle(StudioPalette.bone)
                        .padding(.leading, 6)
                    Text(pendingChoice == nil ? "How do you want to move?" : "Got it. Starting soon.")
                        .coachStyle(14)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.horizontal, 4)
                    VStack(spacing: 4) {
                        ForEach(ChoiceRow.Option.all, id: \.choice) { option in
                            ChoiceRow(
                                option: option,
                                state: rowState(option.choice),
                                action: { actions.choose(option.choice) }
                            )
                        }
                    }
                    .padding(.top, 8)
                    Button("Snooze 15 min", action: actions.snooze)
                        .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                        .padding(.top, 10)
                        .padding(.horizontal, 6)
                }
                .padding(.horizontal, 10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reset in \(Int(remaining.rounded(.up))) seconds")
    }

    private func rowState(_ choice: WatchSessionChoice) -> ChoiceRow.RowState {
        guard let pendingChoice else { return .open }
        return pendingChoice == choice ? .chosen : .dimmed
    }
}

private struct ChoiceRow: View {
    struct Option {
        let choice: WatchSessionChoice
        let title: String
        let detail: String
        let cali: String?

        static let all: [Option] = [
            Option(choice: .floor, title: "Floor", detail: "Dead bug, bridge", cali: "dead_bug_t1"),
            Option(choice: .standingQuiet, title: "Standing quiet", detail: "Hinge, squat, march", cali: "hinge_standing_t1"),
            Option(choice: .gentle, title: "Go gentle", detail: "Active recovery", cali: nil),
        ]
    }

    enum RowState { case open, chosen, dimmed }

    let option: Option
    let state: RowState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                thumb
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.title)
                        .font(StudioType.ui(14))
                        .foregroundStyle(option.cali == nil ? StudioPalette.ember : StudioPalette.bone)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(option.detail)
                        .font(StudioType.ui(11, weight: .regular))
                        .foregroundStyle(StudioPalette.boneLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if state == .chosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(StudioPalette.volt)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .frame(height: 40)
            .background(StudioPalette.wristWell, in: .rect(cornerRadius: 20))
            .overlay {
                if state == .chosen {
                    RoundedRectangle(cornerRadius: 20).stroke(StudioPalette.volt, lineWidth: 1.5)
                }
            }
            .opacity(state == .dimmed ? 0.4 : 1)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(state != .open)
        .accessibilityLabel("\(option.title), \(option.detail)")
    }

    @ViewBuilder private var thumb: some View {
        ZStack {
            Circle().fill(option.cali == nil ? StudioPalette.ember.opacity(0.14) : StudioPalette.raised)
            if let cali = option.cali {
                CaliArt.image(named: cali)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 50, height: 50)
                    .blendMode(.lighten)
            } else {
                Image(systemName: "leaf")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StudioPalette.ember)
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - 03 Work (Coach + Pulse)

private struct WorkScreen: View {
    let cue: WatchSessionCue
    let spec: ExerciseSpec?
    let edge: Double
    let remaining: Double
    let context: WatchScreenContext

    var body: some View {
        ZStack {
            ScreenEdge(progress: edge, color: StudioPalette.volt)
            VStack(spacing: 0) {
                Eyebrow(text: eyebrow)
                CaliFigure(
                    caliName(for: cue.exerciseID),
                    glow: StudioPalette.volt,
                    accessibilityLabel: Text("CALI demonstrating \(cue.exerciseName ?? "the movement")")
                )
                .frame(height: 96)
                .padding(.top, 2)
                Text(cue.exerciseName ?? spec.map { ExerciseNaming.shortName(id: $0.id, name: $0.name) } ?? "Station")
                    .posterStyle(21)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)
                Spacer(minLength: 2)
                HStack(alignment: .lastTextBaseline) {
                    countReadout
                    Spacer(minLength: 4)
                    cornerProof
                }
                .padding(.horizontal, WatchMetrics.cornerInset - 8)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }
    }

    private var eyebrow: String {
        let pattern = spec?.pattern.displayName ?? cue.sessionTitle
        let station = cue.stationCount > 0 ? " · \(cue.stationIndex) of \(cue.stationCount)" : ""
        return pattern + station + (cue.isCameraActive ? "" : " · wrist")
    }

    @ViewBuilder private var countReadout: some View {
        if let hold = cue.holdSeconds {
            bigCount(Int(hold), suffix: "s held", spoken: "\(Int(hold)) seconds held")
        } else if cue.isCameraActive, let reps = cue.repCount {
            bigCount(reps, suffix: cue.repTarget.map { "/\($0)" } ?? "reps", spoken: "\(reps) reps")
        } else if !cue.isCameraActive {
            bigCount(context.wristCadenceCount, suffix: "on wrist", spoken: "\(context.wristCadenceCount) counted on the wrist")
        } else {
            Text(WatchScreenResolver.clockText(remaining))
                .posterStyle(50, color: StudioPalette.volt)
                .monospacedDigit()
        }
    }

    private func bigCount(_ value: Int, suffix: String, spoken: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 3) {
            Text(String(format: "%02d", min(max(value, 0), 99)))
                .posterStyle(58, color: StudioPalette.volt)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
            Text(suffix)
                .posterStyle(16, color: StudioPalette.boneSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private var cornerProof: some View {
        if let delta = context.deltaOverResting {
            VStack(alignment: .trailing, spacing: 3) {
                Text("Over rest").studioLabel(9.5)
                Text(delta >= 0 ? "+\(delta)" : "\(delta)").posterStyle(19)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate \(delta) over resting")
        } else if let bpm = context.heartRateBPM {
            VStack(alignment: .trailing, spacing: 3) {
                Text("BPM").studioLabel(9.5)
                Text("\(Int(bpm.rounded()))").posterStyle(19)
            }
        }
    }
}

// MARK: - 04 Rest (Coach + Pulse)

private struct RestScreen: View {
    let cue: WatchSessionCue
    let remaining: Double
    let edge: Double

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [StudioPalette.ember.opacity(0.16), .clear],
                center: UnitPoint(x: 0.5, y: 1.05),
                startRadius: 0,
                endRadius: 150
            )
            .ignoresSafeArea()
            ScreenEdge(progress: edge, color: StudioPalette.ember)
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Rest · next up", color: StudioPalette.ember)
                    .frame(maxWidth: .infinity)
                HStack(alignment: .center, spacing: 0) {
                    Text(WatchScreenResolver.clockText(remaining))
                        .posterStyle(50, color: StudioPalette.ember)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    CaliFigure(
                        caliName(for: cue.nextExerciseID ?? cue.exerciseID),
                        glow: nil,
                        accessibilityLabel: Text("CALI previewing \(cue.nextExerciseName ?? "the next station")")
                    )
                    .frame(width: 80, height: 80)
                    .padding(.trailing, -12)
                }
                .padding(.top, 4)
                Text(cue.nextExerciseName ?? "Last station done")
                    .posterStyle(20)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)
                Text(cue.coachLine ?? "Breathe in for four, out for six.")
                    .coachStyle(13, color: StudioPalette.bone.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - 05 Watch Only (Coach)

private struct WatchOnlyScreen: View {
    let context: WatchScreenContext
    let actions: WatchScreenActions

    var body: some View {
        let target = max(1, context.watchOnlyTarget)
        let count = context.wristCadenceCount
        ZStack {
            ScreenEdge(
                progress: Double(min(count, target)) / Double(target),
                color: context.isPaused ? StudioPalette.bone : StudioPalette.volt
            )
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(
                    text: context.isPaused ? "Paused" : "Watch only",
                    color: context.isPaused ? StudioPalette.boneLabel : StudioPalette.volt
                )
                .frame(maxWidth: .infinity)
                HStack(alignment: .center, spacing: 2) {
                    CaliFigure(
                        caliName(for: context.exercise?.id ?? CaliArt.waiting),
                        glow: nil,
                        accessibilityLabel: Text("CALI demonstrating \(context.exercise?.name ?? "a march")")
                    )
                    .frame(width: 84, height: 84)
                    .padding(.leading, -14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(count)")
                            .posterStyle(62, color: StudioPalette.volt)
                            .monospacedDigit()
                            .lineLimit(1)
                            .contentTransition(.numericText(value: Double(count)))
                        Text("/\(target) \(unit)")
                            .posterStyle(14, color: StudioPalette.boneSecondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(count) of \(target) \(unit)")
                }
                .padding(.top, 2)
                Button(action: actions.openExercisePicker) {
                    Text(context.exercise.map { ExerciseNaming.shortName(id: $0.id, name: $0.name) } ?? "March")
                        .font(StudioType.ui(13))
                        .foregroundStyle(StudioPalette.bone)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Choose another movement")
                Text("Knees soft, arms loose. Camera’s off, so your wrist keeps count.")
                    .coachStyle(13, color: StudioPalette.boneLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                Spacer(minLength: 4)
                // Centred between the toolbar's pause and end buttons.
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").font(.system(size: 10))
                    Text(context.heartRateBPM.map { "\(Int($0.rounded()))" } ?? "--")
                        .font(StudioType.ui(13))
                        .monospacedDigit()
                }
                .foregroundStyle(StudioPalette.bone)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(context.heartRateBPM.map { "Heart rate \(Int($0.rounded()))" } ?? "Heart rate not available")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        #if os(watchOS)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(action: actions.togglePause) {
                    Image(systemName: context.isPaused ? "play.fill" : "pause.fill")
                }
                .accessibilityLabel(context.isPaused ? "Resume" : "Pause")
                .disabled(context.isTransitioning)
                Spacer()
                Button(action: actions.end) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("End workout")
                .disabled(context.isTransitioning)
            }
        }
        #endif
    }

    private var unit: String {
        let id = context.exercise?.id ?? ""
        return id.contains("march") || id.contains("step") ? "steps" : "reps"
    }
}

// MARK: - Fit Check

private struct FitCheckScreen: View {
    let reminder: WristPlacementReminder
    let actions: WatchScreenActions

    var body: some View {
        ZStack {
            ScreenEdge(progress: 1, color: StudioPalette.coral, style: .dashed)
            WatchScroll {
                VStack(spacing: 0) {
                    ZStack {
                        Image(systemName: "applewatch")
                            .font(.system(size: 34, weight: .regular))
                            .foregroundStyle(StudioPalette.bone)
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(StudioPalette.coral)
                            .offset(x: 30, y: -12)
                    }
                    .frame(height: 44)
                    .accessibilityHidden(true)
                    Eyebrow(text: "Fit check", color: StudioPalette.coral)
                        .padding(.top, 6)
                    Text(reminder.headline)
                        .posterStyle(20)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                    Text(reminder.message)
                        .coachStyle(13, color: StudioPalette.boneLabel)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)
                    Button("Done", action: actions.dismissReminder)
                        .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.bone, height: 38))
                        .padding(.top, 10)
                }
                .padding(.horizontal, 10)
            }
        }
    }
}

// MARK: - 06 Proof (Pulse + Coach)

private struct ProofScreen: View {
    let cue: WatchSessionCue
    let context: WatchScreenContext
    let actions: WatchScreenActions

    var body: some View {
        ZStack {
            ScreenEdge(progress: 1, color: StudioPalette.volt, style: .closed)
            VStack(spacing: 0) {
                CaliFigure(
                    CaliArt.victory,
                    glow: StudioPalette.volt,
                    accessibilityLabel: Text("CALI celebrating with arms raised")
                )
                .frame(height: 72)
                Eyebrow(text: "Verified", color: StudioPalette.volt)
                    .padding(.top, 4)
                Text(cue.verifiedPercent.map { "\($0)%" } ?? "Done")
                    .posterStyle(48)
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 2)
                HStack(spacing: 0) {
                    stat(context.averageHeartRateBPM.map { "\(Int($0.rounded()))" } ?? "--", "Avg bpm")
                    stat(cue.totalReps.map(String.init) ?? "--", "Reps")
                    stat("\(Int(context.activeKcal.rounded()))", "Kcal")
                }
                .padding(.top, 6)
                .overlay(alignment: .top) {
                    Rectangle().fill(StudioPalette.hairline).frame(height: 1)
                }
                Spacer(minLength: 2)
                Label {
                    Text(footer)
                } icon: {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                }
                .font(StudioType.ui(12.5))
                .foregroundStyle(StudioPalette.volt)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .contentShape(.rect)
        .onTapGesture(perform: actions.dismissProof)
        .accessibilityAction(named: "Done", actions.dismissProof)
    }

    private var footer: String {
        guard let day = cue.dayNumber else { return "Mac unlocked" }
        return "Mac unlocked · day \(day)"
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).posterStyle(16).monospacedDigit().lineLimit(1)
            Text(label).studioLabel(9)
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sheets

private struct WatchExercisePickerSheet: View {
    let exercises: [ExerciseSpec]
    let selectedExerciseID: String?
    let onSelect: (ExerciseSpec) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(exercises) { exercise in
                    Button {
                        onSelect(exercise)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            CaliArt.image(named: caliName(for: exercise.id))
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                                .frame(width: 30, height: 30)
                                .clipShape(Circle())
                                .background(StudioPalette.raised, in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(exercise.name)
                                    .font(StudioType.ui(14))
                                    .foregroundStyle(StudioPalette.bone)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Text(exercise.pattern.displayName)
                                    .font(StudioType.ui(11, weight: .regular))
                                    .foregroundStyle(StudioPalette.boneLabel)
                            }
                            Spacer(minLength: 2)
                            if exercise.watchSpec.wristFlexionArtifactRisk == .high {
                                Image(systemName: "hand.raised")
                                    .font(.system(size: 11))
                                    .foregroundStyle(StudioPalette.ember)
                                    .accessibilityLabel("Bent wrist: heart rate may drop out")
                            }
                            if exercise.id == selectedExerciseID {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(StudioPalette.volt)
                            }
                        }
                    }
                    .listRowBackground(StudioPalette.wristWell.clipShape(.rect(cornerRadius: 16)))
                }
            }
            .navigationTitle("Movement")
        }
    }
}

private struct WatchPairingSheet: View {
    let isPaired: Bool
    let errorMessage: String?
    let onSave: (String) -> Bool
    let onClear: () -> Void

    @State private var passcode = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Eyebrow(text: isPaired ? "Paired" : "Pair", color: isPaired ? StudioPalette.volt : StudioPalette.boneLabel)
                    Text("On the Mac: CaliLock Preferences, Camera & Apple Watch, Create code. It encrypts the link on your Wi-Fi.")
                        .coachStyle(13, color: StudioPalette.boneLabel)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField("K7QF9-MX2HD", text: $passcode)
                        .autocorrectionDisabled()
                        #if os(watchOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                        .font(StudioType.ui(15, weight: .regular))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(StudioType.ui(12, weight: .regular))
                            .foregroundStyle(StudioPalette.coral)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button("Save code") {
                        if onSave(passcode) {
                            dismiss()
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioPalette.bone, height: 40))
                    .disabled(WatchPairingCode.normalize(passcode).count < WatchLANPairingCredential.minimumPasscodeLength)

                    if isPaired {
                        Button("Forget this Mac") {
                            onClear()
                            dismiss()
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(outlined: false, height: 36, tint: StudioPalette.coral))
                    }
                }
                .padding(.horizontal, 6)
            }
            .navigationTitle("Mac code")
        }
    }
}
