import CaliLockCore
@testable import CaliLockWatchKit
import Foundation
import Testing

@Suite("Watch screen resolver (Coach + Pulse)")
struct WatchScreenResolverTests {
    private let linked = WatchTransportRoute.directLAN(peerCount: 1)

    private func cue(_ stage: WatchSessionCue.Stage, remaining: Double = 20, duration: Double = 30) -> WatchSessionCue {
        WatchSessionCue(stage: stage, sessionTitle: "Reset", secondsRemaining: remaining, phaseDurationSeconds: duration, sentAt: 1)
    }

    private func input(
        phase: WatchWorkoutPhase = .idle,
        route: WatchTransportRoute = .directLAN(peerCount: 1),
        isPaired: Bool = true,
        cue: WatchSessionCue? = nil,
        age: TimeInterval = 0,
        reminder: WristPlacementReminder? = nil
    ) -> WatchScreenInput {
        WatchScreenInput(phase: phase, route: route, isPaired: isPaired, cue: cue, cueReceivedAt: cue == nil ? nil : 1000, reminder: reminder, now: 1000 + age)
    }

    @Test("Home shows the link state: linked, listening, unpaired or unavailable")
    func home() {
        #expect(WatchScreenResolver.resolve(input()) == .linked(.linked))
        #expect(WatchScreenResolver.resolve(input(route: .advertisingLAN)) == .linked(.searching))
        #expect(WatchScreenResolver.resolve(input(route: .advertisingLAN, isPaired: false)) == .linked(.unpaired))
        #expect(WatchScreenResolver.resolve(input(route: .failed("No Wi-Fi"))) == .linked(.unavailable("No Wi-Fi")))
        // A live link beats a missing code (the Mac may have been paired another way).
        #expect(WatchScreenResolver.resolve(input(isPaired: false)) == .linked(.linked))
    }

    @Test("Live cues map to heads-up, work, rest and proof")
    func cueStages() {
        #expect(WatchScreenResolver.resolve(input(cue: cue(.headsUp))) == .headsUp(cue(.headsUp)))
        #expect(WatchScreenResolver.resolve(input(phase: .running, cue: cue(.work))) == .work(cue(.work)))
        #expect(WatchScreenResolver.resolve(input(phase: .running, cue: cue(.rest))) == .rest(cue(.rest)))
        #expect(WatchScreenResolver.resolve(input(cue: cue(.finish))) == .proof(cue(.finish)))
        #expect(WatchScreenResolver.resolve(input(cue: cue(.idle))) == .linked(.linked))
    }

    @Test("Stale cues or a dropped link fall back to watch-only during a workout")
    func staleness() {
        #expect(WatchScreenResolver.resolve(input(phase: .running, cue: cue(.work), age: 16)) == .watchOnly)
        #expect(WatchScreenResolver.resolve(input(phase: .running, route: .advertisingLAN, cue: cue(.work))) == .watchOnly)
        #expect(WatchScreenResolver.resolve(input(phase: .running)) == .watchOnly)
        #expect(WatchScreenResolver.resolve(input(cue: cue(.headsUp), age: 30)) == .linked(.linked))
    }

    @Test("Proof outlives the link for ten minutes")
    func proofPersistence() {
        let finish = cue(.finish)
        #expect(WatchScreenResolver.resolve(input(route: .advertisingLAN, cue: finish, age: 300)) == .proof(finish))
        #expect(WatchScreenResolver.resolve(input(route: .advertisingLAN, cue: finish, age: 601)) == .linked(.searching))
    }

    @Test("A fit check during a workout wins over every cue")
    func fitCheck() {
        let reminder = WristPlacementReminder(
            id: "r", exerciseID: "pushup_wall_t1", exerciseName: "Wall push-up",
            reason: .highRiskExercise, headline: "Slide watch up", message: "One finger above the wrist bone."
        )
        #expect(WatchScreenResolver.resolve(input(phase: .running, cue: cue(.work), reminder: reminder)) == .fitCheck(reminder))
        // An idle preview reminder doesn't take over the home screen.
        #expect(WatchScreenResolver.resolve(input(reminder: reminder)) == .linked(.linked))
    }

    @Test("Countdown runs locally between cues and the edge drains to zero")
    func countdown() {
        let c = cue(.rest, remaining: 20, duration: 40)
        #expect(WatchScreenResolver.secondsRemaining(for: c, receivedAt: 1000, now: 1005) == 15)
        #expect(WatchScreenResolver.secondsRemaining(for: c, receivedAt: 1000, now: 1100) == 0)
        #expect(WatchScreenResolver.edgeRemaining(for: c, receivedAt: 1000, now: 1000) == 0.5)
        #expect(WatchScreenResolver.edgeRemaining(for: cue(.rest, duration: 0), receivedAt: 1000, now: 1000) == 0)
        #expect(WatchScreenResolver.clockText(108) == "1:48")
        #expect(WatchScreenResolver.clockText(21.2) == "0:22")
    }
}
