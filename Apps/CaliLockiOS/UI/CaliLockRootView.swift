import CaliLockCore
import CaliLockStudio
import SwiftUI

/// Ledger by default, Mirror when the lock begins: tabs while unlocked, a full-screen interactive session while active.
public struct CaliLockRootView: View {
    @Bindable var model: CaliLockAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingOverrideReason: String?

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
        .sheet(isPresented: Binding(
            get: { pendingOverrideReason != nil },
            set: { if !$0 { pendingOverrideReason = nil } }
        )) {
            if let reason = pendingOverrideReason {
                PartnerPINSheet(
                    mode: .verify(
                        title: "Confirm override",
                        detail: "Enter the Stage 4 Partner PIN to approve this +2 min debt override."
                    ),
                    onVerify: { model.verifyPartnerPIN($0) },
                    onSave: { _ in .success(()) },
                    onSuccess: {
                        pendingOverrideReason = nil
                        model.send(.debtOverride(reasonTag: reason))
                    },
                    onCancel: {
                        pendingOverrideReason = nil
                    }
                )
            }
        }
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
                onDebtOverride: { handleStrictOverride($0) }
            )
        case let .working(session):
            WorkScreen(
                session: session,
                pose: model.pose,
                exercise: model.catalog.exercise(withID: session.station.exerciseId),
                preferences: model.preferences,
                isMuted: model.isMutedForSession,
                now: model.now,
                onToggleMute: { model.toggleSessionMute() },
                onTogglePause: { model.send(.togglePause) },
                onManualRep: { model.send(.manualRep) },
                onSkipStation: { model.send(.skipPhase) },
                onSwap: { model.send(.swapToActiveRecovery) },
                onEndVoluntary: { model.send(.endVoluntarySession) }
            )
        case let .resting(session):
            RestScreen(
                session: session,
                nextExercise: session.nextStation.flatMap { model.catalog.exercise(withID: $0.exerciseId) },
                isMuted: model.isMutedForSession,
                now: model.now,
                onToggleMute: { model.toggleSessionMute() },
                onSkipRest: { model.send(.skipPhase) },
                onTogglePause: { model.send(.togglePause) },
                onSwap: { model.send(.swapToActiveRecovery) },
                onEndVoluntary: { model.send(.endVoluntarySession) }
            )
        case let .finished(summary):
            FinishScreen(
                summary: summary,
                onLogRPE: { model.send(.logRPE($0)) },
                onDone: { model.send(.finishAcknowledged) }
            )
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
            isPreview: model.machine.isPreviewLock,
            now: model.now,
            onStart: { model.send(.startReset) },
            onSnooze: { model.send(.snooze) },
            onDebtOverride: { handleStrictOverride($0) },
            onDismissPreview: { model.send(.dismissPreviewLock) }
        )
    }

    private func handleStrictOverride(_ reasonTag: String) {
        if model.isPartnerPINRequired && !model.machine.isPreviewLock {
            pendingOverrideReason = reasonTag
        } else {
            model.send(.debtOverride(reasonTag: reasonTag))
        }
    }

    private var tabs: some View {
        ZStack(alignment: .bottom) {
            StudioBackdrop()
            Group {
                switch model.tab {
                case .today:
                    TodayScreen(
                        model: model.todayModel,
                        catalog: model.catalog,
                        upcomingPlan: { model.upcomingPlanPreview() },
                        onStart: { model.send(.startNow) },
                        onGentle: { model.send(.goGentle) },
                        onPause: { model.send(.startPause(minutes: $0)) },
                        onResumePause: { model.send(.resumePauseEarly) },
                        onLogRPE: { id, rpe in model.logRPE(for: id, rpe: rpe) },
                        onSelectHaptic: { model.haptics.selection() }
                    )
                case .ladder:
                    LadderScreen(
                        model: model.ladderModel,
                        catalog: model.catalog,
                        onSelectHaptic: { model.haptics.selection() }
                    )
                case .ledger:
                    LedgerScreen(
                        model: model.ledgerModel,
                        catalog: model.catalog,
                        onPayDownDebt: { model.send(.startDebtPayback) },
                        onLogRPE: { id, rpe in model.logRPE(for: id, rpe: rpe) },
                        onSelectHaptic: { model.haptics.selection() }
                    )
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
            FloatingTabBar(selection: $model.tab, onSelect: { model.haptics.selection() })
                .padding(.bottom, 4)
        }
    }
}
