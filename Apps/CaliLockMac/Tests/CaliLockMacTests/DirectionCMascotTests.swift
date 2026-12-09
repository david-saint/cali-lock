import AppKit
import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

@Suite("Studio Black Theme, Timeline, Gauge, Blend & CALI Mascot Asset Tests")
struct DirectionCMascotTests {
    // MARK: - CALI Mascot Asset Locator

    @Test("CaliMascotAssetLocator resolves bundled CaliMascot.usdz from Bundle.module")
    func resolvesBundledMascotUSDZ() throws {
        let url = try #require(CaliMascotAssetLocator.mascotUSDZURL())
        #expect(FileManager.default.fileExists(atPath: url.path))

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        #expect(size > 1_000)
    }

    @Test("CaliMascotAssetLocator resolves exercise and victory MOV/PNG assets cleanly from a resource bundle")
    func resolvesExerciseAndVictoryDemoAssetsFromCustomBundle() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaliMascotBundleTest-\(UUID().uuidString)", isDirectory: true)
        let bundleURL = tempRoot.appendingPathComponent("TestMascot.bundle", isDirectory: true)
        let demosURL = bundleURL
            .appendingPathComponent("Contents/Resources/Resources/Mascot/Demos", isDirectory: true)
        try FileManager.default.createDirectory(at: demosURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Minimal Info.plist so Bundle(url:) loads cleanly on macOS.
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleIdentifier</key>
            <string>com.saint.calilock.testbundle</string>
            <key>CFBundleName</key>
            <string>TestMascot</string>
            <key>CFBundlePackageType</key>
            <string>BNDL</string>
        </dict>
        </plist>
        """
        try Data(infoPlist.utf8).write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))

        // Minimal valid 1x1 PNG bytes for NSImage poster test.
        let tinyImage = NSImage(size: NSSize(width: 4, height: 4))
        tinyImage.lockFocus()
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        tinyImage.unlockFocus()
        let tiffData = try #require(tinyImage.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiffData))
        let pngData = try #require(bitmap.representation(using: .png, properties: [:]))

        let sampleIDs = ["squat_box_t1", CaliMascotAssetLocator.victoryAssetId]
        for id in sampleIDs {
            try Data("mock-mov-\(id)".utf8).write(to: demosURL.appendingPathComponent("\(id).mov"))
            try pngData.write(to: demosURL.appendingPathComponent("\(id).png"))
        }

        // A stray legacy opaque `.mp4` alone must never resolve (no fallback that would bring back the plate).
        let strayLegacyID = "pushup_wall_t1"
        try Data("mock-mp4-\(strayLegacyID)".utf8).write(to: demosURL.appendingPathComponent("\(strayLegacyID).mp4"))

        let customBundle = try #require(Bundle(url: bundleURL))
        CaliMascotAssetLocator.clearPosterImageCache()

        for id in sampleIDs {
            let mov = try #require(CaliMascotAssetLocator.demoVideoURL(for: id, in: customBundle))
            let png = try #require(CaliMascotAssetLocator.demoPosterImageURL(for: id, in: customBundle))
            let image = try #require(CaliMascotAssetLocator.demoPosterImage(for: id, in: customBundle))

            #expect(mov.lastPathComponent == "\(id).mov")
            #expect(png.lastPathComponent == "\(id).png")
            #expect(image.size.width > 0)
            #expect(image.size.height > 0)
        }

        #expect(CaliMascotAssetLocator.demoVideoURL(for: strayLegacyID, in: customBundle) == nil)
        #expect(CaliMascotAssetLocator.demoVideoURL(for: "nonexistent_exercise_xyz", in: customBundle) == nil)
        #expect(CaliMascotAssetLocator.demoPosterImageURL(for: "   ", in: customBundle) == nil)
    }

    // MARK: - 60-Bar Work/Rest Timeline Math

    @Test("SixtyBarTimelineModel matches the Stage 1 30s/30s bar geometry at 13s elapsed")
    func sixtyBarStage1WorkProgress() {
        let model = SixtyBarTimelineModel(
            workSeconds: 30,
            restSeconds: 30,
            phase: .work,
            phaseProgress: 13.0 / 30.0
        )

        #expect(model.states.count == 60)
        #expect(model.workBarCount == 30)
        #expect(model.restBarCount == 30)
        #expect(model.activeBarIndex == 13)

        #expect(model.states.prefix(13).allSatisfy { $0 == .done })
        #expect(model.states[13] == .current)
        #expect(model.states[14..<30].allSatisfy { $0 == .workRemaining })
        #expect(model.states[30..<60].allSatisfy { $0 == .restRemaining })
    }

    @Test("SixtyBarTimelineModel partitions Stages 2–4 work/rest ratios and handles rest phase accurately")
    func sixtyBarAllStagesAndRestPhase() {
        let stage2 = SixtyBarTimelineModel(workSeconds: 35, restSeconds: 25, phase: .work, phaseProgress: 0.0)
        #expect(stage2.workBarCount == 35)
        #expect(stage2.restBarCount == 25)
        #expect(stage2.activeBarIndex == 0)
        #expect(stage2.states[0] == .current)

        let stage3 = SixtyBarTimelineModel(workSeconds: 40, restSeconds: 20, phase: .rest, phaseProgress: 0.5)
        #expect(stage3.workBarCount == 40)
        #expect(stage3.restBarCount == 20)
        #expect(stage3.activeBarIndex == 50)
        #expect(stage3.states[0..<50].allSatisfy { $0 == .done })
        #expect(stage3.states[50] == .current)
        #expect(stage3.states[51..<60].allSatisfy { $0 == .restRemaining })

        let stage4 = SixtyBarTimelineModel(workSeconds: 45, restSeconds: 15, phase: .rest, phaseProgress: 1.0)
        #expect(stage4.workBarCount == 45)
        #expect(stage4.restBarCount == 15)
        #expect(stage4.activeBarIndex == nil)
        #expect(stage4.states.allSatisfy { $0 == .done })

        // Zero-rest exercise snack and non-finite clamping.
        let snack = SixtyBarTimelineModel(workSeconds: 60, restSeconds: 0, phase: .work, phaseProgress: .nan)
        #expect(snack.workBarCount == 60)
        #expect(snack.restBarCount == 0)
        #expect(snack.activeBarIndex == 0)
        #expect(snack.states[0] == .current)
    }

    // MARK: - Target-Range Bar Normalization Math

    @Test("JointAngleTargetRange produces valid ranges across all catalog exercises")
    func targetRangeValidAcrossFullCatalog() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        #expect(!catalog.exercises.isEmpty)
        #expect(Set(catalog.exercises.map(\.id)).count == catalog.exercises.count)

        for exercise in catalog.exercises {
            let range = JointAngleTargetRange.from(spec: exercise.visionSpec)
            #expect(range.scaleMinDeg < range.scaleMaxDeg)
            #expect(range.targetMinDeg <= range.targetMaxDeg)
        }

        // Spot-check isotonic Box Squat (`hip`, `knee`, `ankle`, down=105).
        let boxSquat = try #require(catalog.exercise(withID: "squat_box_t1"))
        let squatRange = JointAngleTargetRange.from(spec: boxSquat.visionSpec)
        #expect(squatRange.jointLabel == "KNEE ANGLE")
        #expect(squatRange.targetMaxDeg == 105)
        #expect(squatRange.isAngleInTarget(95))
        #expect(!squatRange.isAngleInTarget(150))

        // Spot-check isometric Forearm Plank (`shoulder`, `hip`, `ankle`, hold=165...185).
        let plank = try #require(catalog.exercise(withID: "forearm_plank_t3"))
        let plankRange = JointAngleTargetRange.from(spec: plank.visionSpec)
        #expect(plankRange.jointLabel == "HIP ANGLE")
        #expect(plankRange.targetMinDeg == 165)
        #expect(plankRange.targetMaxDeg == 185)
        #expect(plankRange.isAngleInTarget(175))
        #expect(!plankRange.isAngleInTarget(140))

        // Spot-check rhythmic cadence (`march_shoulder_rolls_t1`).
        let march = try #require(catalog.exercise(withID: "march_shoulder_rolls_t1"))
        let marchRange = JointAngleTargetRange.from(spec: march.visionSpec)
        #expect(marchRange.targetSubtitle.contains("25°"))
    }

    // MARK: - Sensor Blend Percentage Math

    @Test("SensorBlendRatio normalizes live FusionSnapshot and WatchBiometricSpec weights to 100%")
    func sensorBlendRatioCalculations() throws {
        let bothActive = FusionSnapshot(
            timestamp: 10,
            sensorMode: .bothActive,
            effectivePoseWeight: 0.62,
            effectiveWatchWeight: 0.38,
            poseQualityScore: 0.9,
            biometricEffortScore: 0.85,
            fusedScore: 0.88,
            rollingAverageScore: 0.91,
            elapsedValidSeconds: 13,
            targetDurationSeconds: 30,
            isUnlockThresholdMet: false
        )
        let bothRatio = SensorBlendRatio.compute(snapshot: bothActive, exercise: nil)
        #expect(bothRatio.watchPercent == 38)
        #expect(bothRatio.posePercent == 62)
        #expect(bothRatio.watchPercent + bothRatio.posePercent == 100)
        #expect(!bothRatio.isDegradedOffline)

        let poseOnly = FusionSnapshot(
            timestamp: 11,
            sensorMode: .poseOnly,
            effectivePoseWeight: 1.0,
            effectiveWatchWeight: 0.0,
            poseQualityScore: 0.9,
            biometricEffortScore: 0.0,
            fusedScore: 0.9,
            rollingAverageScore: 0.9,
            elapsedValidSeconds: 14,
            targetDurationSeconds: 30,
            isUnlockThresholdMet: false
        )
        let poseOnlyRatio = SensorBlendRatio.compute(snapshot: poseOnly, exercise: nil)
        #expect(poseOnlyRatio.watchPercent == 0)
        #expect(poseOnlyRatio.posePercent == 100)

        let watchOnly = FusionSnapshot(
            timestamp: 12,
            sensorMode: .watchOnly,
            effectivePoseWeight: 0.0,
            effectiveWatchWeight: 1.0,
            poseQualityScore: 0.0,
            biometricEffortScore: 0.85,
            fusedScore: 0.85,
            rollingAverageScore: 0.85,
            elapsedValidSeconds: 15,
            targetDurationSeconds: 30,
            isUnlockThresholdMet: false
        )
        let watchOnlyRatio = SensorBlendRatio.compute(snapshot: watchOnly, exercise: nil)
        #expect(watchOnlyRatio.watchPercent == 100)
        #expect(watchOnlyRatio.posePercent == 0)

        let degraded = FusionSnapshot(
            timestamp: 13,
            sensorMode: .degradedUnavailable,
            effectivePoseWeight: 0.0,
            effectiveWatchWeight: 0.0,
            poseQualityScore: 0.0,
            biometricEffortScore: 0.0,
            fusedScore: 0.0,
            rollingAverageScore: 0.0,
            elapsedValidSeconds: 15,
            targetDurationSeconds: 30,
            isUnlockThresholdMet: false
        )
        let degradedRatio = SensorBlendRatio.compute(snapshot: degraded, exercise: nil)
        #expect(degradedRatio.isDegradedOffline)

        // Fallback to calibrated exercise spec before first live snapshot.
        let catalog = try CalisthenicsCatalog.loadBundled()
        for exercise in catalog.exercises {
            let ratio = SensorBlendRatio.compute(snapshot: nil, exercise: exercise)
            #expect(!ratio.isDegradedOffline)
            #expect(ratio.watchPercent + ratio.posePercent == 100)
        }
    }

    // MARK: - 15-Tick Emergency Hold Ring & Hero Counter Formatting

    @Test("EmergencyHoldRingMetrics maps 15-second hold progress cleanly onto 15 radial ticks")
    func emergencyHoldTickMapping() {
        #expect(EmergencyHoldRingMetrics.litTickCount(for: .idle) == 0)

        let oneSecond = EmergencyEscapeProgress(isHolding: true, elapsedSeconds: 1.0, requiredSeconds: 15.0)
        #expect(EmergencyHoldRingMetrics.litTickCount(for: oneSecond) == 1)

        let halfWay = EmergencyEscapeProgress(isHolding: true, elapsedSeconds: 7.5, requiredSeconds: 15.0)
        #expect(EmergencyHoldRingMetrics.litTickCount(for: halfWay) == 8)

        let triggered = EmergencyEscapeProgress(isHolding: false, elapsedSeconds: 15.0, requiredSeconds: 15.0, triggered: true)
        #expect(EmergencyHoldRingMetrics.litTickCount(for: triggered) == 15)

        #expect(StationHeroMetrics.formattedTwoDigitCount(0) == "00")
        #expect(StationHeroMetrics.formattedTwoDigitCount(7) == "07")
        #expect(StationHeroMetrics.formattedTwoDigitCount(12) == "12")
        #expect(StationHeroMetrics.targetRepCount(for: 30) == 10)
        #expect(StationHeroMetrics.targetRepCount(for: 45) == 15)
    }
}
