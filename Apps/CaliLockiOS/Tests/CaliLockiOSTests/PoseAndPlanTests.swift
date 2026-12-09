import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("Pose pipeline governor, demo source and plan variants")
struct PoseAndPlanTests {
    @Test("The governor admits 12 FPS nominally and steps down to 8 FPS when hot")
    func governorRates() {
        var governor = PoseFrameGovernor(thermalState: .nominal)
        let admitted30 = stride(from: 0.0, to: 2.0, by: 1.0 / 30).filter { governor.shouldProcessFrame(at: $0) }.count
        #expect((23...25).contains(admitted30))
        #expect(abs(governor.currentFPS - 12) < 0.6)

        governor.reset()
        let hotMode = governor.updateThermalState(.serious)
        #expect(hotMode == .throttled8FPS)
        let admittedHot = stride(from: 0.0, to: 2.0, by: 1.0 / 30).filter { governor.shouldProcessFrame(at: $0) }.count
        #expect((15...17).contains(admittedHot))
        let admitsNaN = governor.shouldProcessFrame(at: .nan)
        #expect(!admitsNaN)
        #expect(CameraThermalMode.mode(for: .fair) == .nominal12FPS)
        #expect(CameraThermalMode.mode(for: .critical) == .throttled8FPS)
    }

    @Test("Demo squat frames hit the requested knee angle")
    func demoGeometry() throws {
        for angle in [172.0, 120, 92, 80] {
            let frame = DemoPoseSource.squatFrame(kneeAngleDeg: angle, timestamp: 0)
            let hip = try #require(frame.joints[.rightHip])
            let knee = try #require(frame.joints[.rightKnee])
            let ankle = try #require(frame.joints[.rightAnkle])
            #expect(abs(PoseAngleEvaluator.calculateAngle(a: hip, b: knee, c: ankle) - angle) < 0.5)
            #expect(frame.joints.values.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        }
        #expect(DemoPoseSource.kneeAngle(at: 0) == DemoPoseSource.standingKneeDeg)
        #expect(abs(DemoPoseSource.kneeAngle(at: DemoPoseSource.cycleSeconds / 2) - DemoPoseSource.depthKneeDeg) < 0.01)
    }

    @Test("The evaluator counts demo squats at the governed frame rate")
    @MainActor
    func demoRepsCounted() throws {
        let driver = PoseSessionDriver(mode: .demo, catalog: Fixture.catalog)
        var reps: [Double] = []
        driver.onRep = { reps.append($0) }
        driver.start(exerciseId: "squat_bodyweight_t2")
        driver.stop()
        // Feed 10 seconds of 30 FPS frames by hand; the governor keeps 12 FPS of them.
        var processed = 0
        for t in stride(from: 0.0, to: 10.0, by: 1.0 / 30) where driver.ingest(DemoPoseSource.frame(at: t)) != nil {
            processed += 1
        }
        #expect((118...122).contains(processed))
        #expect(reps.count == 3)
        let overlay = try #require(driver.overlay)
        #expect(overlay.tripletPoints.count == 3)
        #expect(overlay.result.isPoseVisible)
    }

    @Test("Still mode renders one frame at 92° for screenshots")
    @MainActor
    func stillFrame() throws {
        let driver = PoseSessionDriver(mode: .still, catalog: Fixture.catalog)
        driver.start(exerciseId: "squat_bodyweight_t2")
        let angle = try #require(driver.overlay?.result.primaryAngleDeg)
        #expect(abs(angle - 92) < 0.5)
    }

    @Test("Standing swaps out floor work within pattern and tier; floor favours the mat")
    func variants() throws {
        let station = { (id: String, tier: Int, pattern: MovementPattern) in
            WorkoutStation(exerciseId: id, exerciseName: id, pattern: pattern, tier: tier, workSeconds: 30, restSeconds: 30)
        }
        let base = WorkoutPlan(kind: .anchor, stage: .ignition, stations: [
            station("dead_bug_t1", 1, .core),
            station("glute_bridge_t2", 2, .hinge),
            station("squat_box_t1", 1, .squat)
        ], totalDurationSeconds: 300)

        let standing = SessionPlanVariants.plan(base, for: .standing, catalog: Fixture.catalog)
        let ids = standing.stations.map(\.exerciseId)
        #expect(ids == ["standing_overhead_knee_raise_t1", "hinge_kickstand_t2", "squat_box_t1"])
        #expect(standing.stations.map(\.workSeconds) == base.stations.map(\.workSeconds))
        #expect(standing.totalDurationSeconds == base.totalDurationSeconds)
        for (old, new) in zip(base.stations, standing.stations) {
            #expect(new.id == old.id)
            #expect(new.tier <= old.tier)
            #expect(Fixture.catalog.exercise(withID: new.exerciseId)?.requiresFloorMat == false)
        }

        let standingBase = WorkoutPlan(kind: .anchor, stage: .momentum, stations: [
            station("hinge_standing_t1", 2, .hinge),
            station("march_shoulder_rolls_t1", 1, .cardioMobility)
        ], totalDurationSeconds: 600)
        let floor = SessionPlanVariants.plan(standingBase, for: .floor, catalog: Fixture.catalog)
        #expect(floor.stations.map(\.exerciseId) == ["glute_bridge_t2", "march_shoulder_rolls_t1"])
        #expect(SessionPlanVariants.summary(of: base).replacingOccurrences(of: "\u{00A0}", with: " ") == "Dead bug · bridge · box squat")
        #expect(SessionPlanVariants.summary(of: standing).replacingOccurrences(of: "\u{00A0}", with: " ") == "Overhead knee raise · kickstand hinge · box squat")
        #expect(SessionPlanVariants.summary(of: base, leadingWith: ["squat_box_t1"]).hasPrefix("Box\u{00A0}squat"))
    }

    @Test("Ignition's round stays all different moves on either surface, and logs only its split")
    func ignitionVariantsStayVaried() throws {
        for floorMat in [true, false] {
            var profile = Fixture.profile()
            profile.equipment.hasFloorMat = floorMat
            let base = ProgressionEngine().generateWorkoutPlan(
                kind: .anchor, for: profile, catalog: Fixture.catalog,
                asOf: Fixture.date(hour: 10), calendar: Fixture.calendar
            )
            #expect(base.stations.count == 5)
            for surface in SessionSurface.allCases {
                let plan = SessionPlanVariants.plan(base, for: surface, catalog: Fixture.catalog)
                let ids = plan.stations.map(\.exerciseId)
                #expect(Set(ids).count == ids.count, "mat \(floorMat) \(surface): \(ids)")
                let logged = SessionFlowMachine.patternsWorked(by: plan)
                #expect(Set(logged).isSubset(of: base.scheduledPatterns), "mat \(floorMat) \(surface): \(logged)")
                #expect(!logged.isEmpty)
            }
        }
    }

    @Test("Short names and cues")
    func copy() {
        #expect(ExerciseCopy.shortName(for: "squat_bodyweight_t2", fallback: "x") == "Bodyweight squat")
        #expect(ExerciseCopy.shortName(for: "unknown", fallback: "Dead Bug (Slow)") == "Dead Bug")
        #expect(ExerciseCopy.cue(for: .squat) == "Sit back, chest proud.")
    }

    @Test("Every catalog exercise and victory celebration has an iOS demo .mov clip (1:1 parity)")
    func everyCatalogExerciseHasIOSDemoClip() throws {
        let demosDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CaliLockiOSTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CaliLockiOS
            .appendingPathComponent("Resources/Mascot/Demos", isDirectory: true)

        let expectedIDs = Fixture.catalog.exercises.map(\.id) + ["victory_celebrate"]
        for id in expectedIDs {
            let movURL = demosDir.appendingPathComponent("\(id).mov")
            #expect(FileManager.default.fileExists(atPath: movURL.path), "Missing iOS demo clip: \(id).mov")
        }
    }
}
