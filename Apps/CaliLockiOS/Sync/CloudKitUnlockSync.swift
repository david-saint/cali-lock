import CaliLockCore
import Foundation

// MARK: - Applying incoming tokens

/// Applies completion tokens (from this phone or the Mac) to the local lock.
///
/// Every token goes through `UnlockClearingPolicy`; a token that clears is remembered in the App Group so a
/// replay never lifts a later lock, and the shared state records `clearedUntil` so the DeviceActivity monitor
/// does not raise a slot that the token already covers.
@MainActor
public final class UnlockSyncController {
    private let sync: any UnlockTokenSyncing
    private let store: SharedLockStore
    private let policy: UnlockClearingPolicy
    private let onClear: @MainActor (Date) -> Void
    private var listener: Task<Void, Never>?

    public init(
        sync: any UnlockTokenSyncing,
        store: SharedLockStore,
        policy: UnlockClearingPolicy = UnlockClearingPolicy(),
        onClear: @escaping @MainActor (Date) -> Void
    ) {
        self.sync = sync
        self.store = store
        self.policy = policy
        self.onClear = onClear
    }

    deinit {
        listener?.cancel()
    }

    /// Publishes a token earned on this phone and records its clearance horizon locally so pending
    /// DeviceActivity slots immediately respect it even before CloudKit acknowledges.
    public func publish(_ token: WorkoutCompletionToken) async {
        store.markApplied(token.id)
        store.updateState(now: token.completedAt) {
            $0.clearedUntil = max($0.clearedUntil ?? token.validUntil, token.validUntil)
            $0.lockEngagedAt = nil
            $0.snoozedUntil = nil
        }
        try? await sync.publish(token)
    }

    /// Starts listening for tokens from the other device.
    public func start() {
        listener?.cancel()
        let sync = self.sync
        listener = Task { [weak self] in
            let updates = await sync.tokenUpdates()
            for await token in updates {
                guard !Task.isCancelled else { return }
                self?.receive(token, now: Date())
            }
        }
    }

    /// Catches up on tokens missed while suspended.
    public func catchUp(now: Date) async {
        let since = now.addingTimeInterval(-6 * 3_600)
        guard let tokens = try? await sync.fetchTokens(completedSince: since) else { return }
        for token in tokens {
            receive(token, now: now)
        }
    }

    /// Applies one token; returns the decision for tests and diagnostics.
    @discardableResult
    public func receive(_ token: WorkoutCompletionToken, now: Date) -> UnlockClearDecision {
        let state = store.loadState()
        let decision = policy.decision(
            for: token,
            now: now,
            lockEngagedAt: state?.lockEngagedAt,
            appliedTokenIds: store.appliedTokenIds()
        )
        if case let .clear(until) = decision {
            store.markApplied(token.id)
            store.updateState(now: now) {
                $0.clearedUntil = max($0.clearedUntil ?? until, until)
                $0.lockEngagedAt = nil
            }
            onClear(until)
        }
        return decision
    }
}

