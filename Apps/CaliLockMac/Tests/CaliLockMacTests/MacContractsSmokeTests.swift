import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

@Suite("CaliLockMacKit Contract & Settings Smoke Tests")
struct MacContractsSmokeTests {
    @Test("CaliLockCore bundled catalog loads from CaliLockMacTests")
    func bundledCatalogLoadsFromMacTarget() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        #expect(catalog.exercises.count == 64)
        #expect(Set(catalog.exercises.map(\.id)).count == catalog.exercises.count)
    }

    @Test("CaliLockSettingsStore round-trips profile and preferences via JSON file URL")
    func settingsStoreFileRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-store-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("state.json", isDirectory: false)
        let store = CaliLockSettingsStore(fileURL: fileURL)

        let defaultState = store.loadState()
        #expect(defaultState.profile.currentStage == .ignition)
        #expect(defaultState.profile.emergencyRecoveryPhrase.count == 32)
        #expect(defaultState.preferences.deferDuringActiveCalls == true)

        let phrase = CaliLockSettingsStore.generateRecoveryPhrase()
        #expect(phrase.count == 32)

        var updated = defaultState
        updated.profile.currentStage = .momentum
        updated.profile.startedAt = Date(timeIntervalSince1970: 1_767_571_200)
        updated.profile.exerciseDebtMinutes = 4
        updated.profile.emergencyRecoveryPhrase = phrase
        updated.preferences.preferContinuityCamera = true
        updated.preferences.audioCoach.formFaultDebounceSeconds = 5.5
        updated.lastSessionEndedAt = Date(timeIntervalSince1970: 1_767_600_000)

        try store.saveState(updated)
        let reloaded = store.loadState()
        #expect(reloaded == updated)
        #expect(store.validateRecoveryPhrase(phrase) == true)
        #expect(store.validateRecoveryPhrase("  \(phrase)\n") == true)
        #expect(store.validateRecoveryPhrase("WRONG-PHRASE") == false)
    }

    @Test("CaliLockSettingsStore round-trips via injected UserDefaults suite")
    func settingsStoreUserDefaultsRoundTrip() throws {
        let suiteName = "com.saint.calilock.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CaliLockSettingsStore(userDefaults: defaults)
        var prefs = store.loadPreferences()
        prefs.launchAtLoginEnabled = true
        prefs.showSkeletonOverlay = false
        try store.savePreferences(prefs)

        #expect(store.loadPreferences() == prefs)
        try store.reset()
        #expect(store.loadPreferences() == .default)
    }

    @Test("ActiveCallStatus defers during active call and 2-minute post-call cooldown")
    func activeCallStatusDeferralLogic() {
        let callEnd = Date(timeIntervalSince1970: 1_767_600_000)
        let duringCooldown = ActiveCallStatus(
            isMicrophoneActive: false,
            lastCallEndedAt: callEnd,
            postCallCooldownSeconds: 120
        )
        #expect(duringCooldown.shouldDeferLock(at: callEnd.addingTimeInterval(60)) == true)
        #expect(duringCooldown.shouldDeferLock(at: callEnd.addingTimeInterval(120)) == false)
        #expect(duringCooldown.deferralEndDate(from: callEnd.addingTimeInterval(60)) == callEnd.addingTimeInterval(120))
    }

    @Test("Shared value types round-trip Codable and thermal FPS defaults hold")
    func valueTypesCodableAndDefaults() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        #expect(CameraThermalMode.nominal12FPS.targetFPS == 12.0)
        #expect(CameraThermalMode.throttled8FPS.targetFPS == 8.0)

        let escape = EmergencyEscapeProgress(isHolding: true, elapsedSeconds: 7.5, requiredSeconds: 15.0, triggered: false)
        #expect(escape.fractionComplete == 0.5)
        #expect(try decoder.decode(EmergencyEscapeProgress.self, from: encoder.encode(escape)) == escape)

        let watchState = WatchConnectionState.connected(peerName: "Apple Watch Ultra")
        #expect(watchState.isConnected == true)
        #expect(try decoder.decode(WatchConnectionState.self, from: encoder.encode(watchState)) == watchState)

        let poseFrame = PoseFrame(timestamp: 1.0, joints: [.leftKnee: JointPoint(x: 0.5, y: 0.5)])
        let poseResult = PoseFrameResult(timestamp: 1.0, trackingMode: .isotonicRep, primaryAngleDeg: 110, phase: .descending)
        let overlay = VisionOverlayFrame(
            poseFrame: poseFrame,
            poseResult: poseResult,
            primaryTripletPoints: [JointPoint(x: 0.4, y: 0.7), JointPoint(x: 0.5, y: 0.5), JointPoint(x: 0.5, y: 0.2)],
            primaryAngleDeg: 110,
            activeFaults: [],
            currentFPS: 12.0,
            thermalMode: .nominal12FPS,
            activeCameraName: "FaceTime HD Camera"
        )
        #expect(try decoder.decode(VisionOverlayFrame.self, from: encoder.encode(overlay)) == overlay)
    }
}
