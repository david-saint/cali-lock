import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Ledger by default, Mirror when the lock begins: tabs while unlocked, a full-screen session while locked.
public struct CaliLockRootView: View {
    @Bindable var model: CaliLockAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: CaliLockAppModel) {
        self.model = model
    }

    public var body: some View {
        ZStack {
            StudioPalette.ground.ignoresSafeArea()
            content
                .transition(.opacity)
                .id(stateKey)

            if let banner = model.banner {
                Text(banner)
                    .font(StudioType.ui(14, weight: .medium))
                    .foregroundStyle(StudioPalette.bone)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, PhoneLayout.side)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(StudioMotion.resolved(StudioMotion.base, reduceMotion: reduceMotion), value: stateKey)
        .animation(StudioMotion.resolved(StudioMotion.base, reduceMotion: reduceMotion), value: model.banner)
        .preferredColorScheme(.dark)
        #if os(iOS)
        .statusBarHidden(isSession)
        #endif
    }

    private var isSession: Bool {
        switch model.machine.state {
        case .working, .resting: true
        default: false
        }
    }

    /// Changes when the screen (not just its numbers) changes, so transitions fire once per screen.
    private var stateKey: String {
        switch model.machine.state {
        case .today: "today"
        case .headsUp: "headsUp"
        case .shielded: "shield"
        case .choosing: "choose"
        case let .working(session): "work-\(session.stationIndex)-\(session.path.isGentle)"
        case let .resting(session): "rest-\(session.stationIndex)"
        case .finished: "finish"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.machine.state {
        case .today:
            tabs
        case let .headsUp(lockAt, kind):
            shield(.headsUp(lockAt: lockAt), kind: kind)
        case let .shielded(_, kind):
            shield(.locked, kind: kind)
        case let .choosing(context):
            ChooseScreen(
                context: context,
                catalog: model.catalog,
                stage: model.machine.profile.currentStage,
                freeSnoozes: model.freeSnoozesRemaining,
                debtMinutes: model.machine.profile.exerciseDebtMinutes,
                maxDebtMinutes: model.machine.profile.maxExerciseDebtMinutes,
                onSelect: { model.send(.select($0)) },
                onBegin: { model.send(.begin) },
                onGentle: { model.send(.goGentle) },
                onCancel: { model.send(.cancelChoose) },
                onSnooze: { model.send(.snooze) },
                onDebtOverride: { model.send(.debtOverride(reasonTag: $0)) }
            )
        case let .working(session):
            WorkScreen(
                session: session,
                overlay: model.pose.overlay,
                exercise: model.catalog.exercise(withID: session.station.exerciseId),
                now: model.now,
                onSwap: { model.send(.swapToActiveRecovery) }
            )
        case let .resting(session):
            RestScreen(session: session, now: model.now)
        case let .finished(summary):
            FinishScreen(summary: summary) { model.send(.finishAcknowledged) }
        }
    }

    private func shield(_ mode: ShieldScreen.Mode, kind: SessionKind) -> some View {
        ShieldScreen(
            mode: mode,
            kind: kind,
            stage: model.machine.profile.currentStage,
            dayNumber: model.dayNumber,
            freeSnoozes: model.freeSnoozesRemaining,
            debtMinutes: model.machine.profile.exerciseDebtMinutes,
            maxDebtMinutes: model.machine.profile.maxExerciseDebtMinutes,
            now: model.now,
            onStart: { model.send(.startReset) },
            onSnooze: { model.send(.snooze) },
            onDebtOverride: { model.send(.debtOverride(reasonTag: $0)) }
        )
    }

    private var tabs: some View {
        ZStack(alignment: .bottom) {
            StudioBackdrop()
            Group {
                switch model.tab {
                case .today:
                    TodayScreen(model: model.todayModel, onStart: { model.send(.startNow) }, onGentle: { model.send(.goGentle) })
                case .ladder:
                    LadderScreen(model: model.ladderModel)
                case .ledger:
                    LedgerScreen(model: model.ledgerModel)
                case .settings:
                    SettingsScreen(model: model)
                }
            }
            .transition(.opacity)
            // Content scrolls under the floating bar; fade it out so text never collides with the tabs.
            LinearGradient(stops: [
                .init(color: StudioPalette.ground.opacity(0), location: 0),
                .init(color: StudioPalette.ground.opacity(0.9), location: 0.4),
                .init(color: StudioPalette.ground, location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
            FloatingTabBar(selection: $model.tab)
                .padding(.bottom, 4)
        }
    }
}
