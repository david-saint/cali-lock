import AppKit
import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// Studio Black lock screen models. Every model the lock screen consumes is public; @testable
// reaches the poster headline's layout and internal helpers such as the film grain.

@Suite("Studio Black lock screen models")
struct StudioBlackLockTests {
    // MARK: Fixtures

    private static func station(
        _ exerciseId: String,
        _ name: String,
        _ pattern: MovementPattern,
        round: Int = 1,
        work: Int = 30,
        rest: Int = 30
    ) -> WorkoutStation {
        WorkoutStation(
            exerciseId: exerciseId,
            exerciseName: name,
            pattern: pattern,
            tier: 1,
            workSeconds: work,
            restSeconds: rest,
            roundIndex: round
        )
    }

    private static func push(_ round: Int = 1) -> WorkoutStation {
        station("pushup_wall_t1", "Wall Push-Up", .push, round: round)
    }

    private static func squat(_ round: Int = 1) -> WorkoutStation {
        station("squat_box_t1", "Chair-Assisted Box Squat", .squat, round: round)
    }

    private static func march(_ round: Int = 1) -> WorkoutStation {
        station("march_shoulder_rolls_t1", "March-in-Place + Shoulder Rolls", .cardioMobility, round: round)
    }

    /// Stage 1 Day A: three moves × two rounds (second round truncated).
    private static var stageOneDayA: [WorkoutStation] {
        [push(1), squat(1), march(1), push(2), squat(2)]
    }

    private static func celebration(
        completed: Int,
        total: Int,
        reps: Int = 46,
        moved: Int = 300,
        form: Double? = 0.91
    ) -> SessionCelebration {
        let start = Date(timeIntervalSince1970: 1_767_609_000)
        return SessionCelebration(
            startedAt: start,
            endsAt: start.addingTimeInterval(3.5),
            kind: .anchor,
            stationsCompleted: completed,
            totalStations: total,
            moveCount: 3,
            roundCount: 2,
            movedSeconds: moved,
            verifiedRepCount: reps,
            averageFormScore: form,
            heartRateBPM: 118,
            token: WorkoutCompletionToken(
                sessionId: UUID(),
                kind: .anchor,
                stage: .ignition,
                completedAt: start,
                validUntil: start.addingTimeInterval(3600),
                sourceDeviceName: "Test",
                verifiedDurationSeconds: moved,
                averageFusedScore: 0.9,
                sensorMode: .bothActive,
                signature: "sig"
            )
        )
    }

    private static func set(
        mode: TrackingMode,
        reps: Int = 0,
        hold: Int = 0,
        cadence: Int = 0,
        form: Double? = nil
    ) -> CompletedSetSummary {
        CompletedSetSummary(
            stationIndex: 1,
            exerciseId: "squat_box_t1",
            trackingMode: mode,
            repCount: reps,
            holdSeconds: hold,
            cadenceCPM: cadence,
            averageFormScore: form
        )
    }

    // MARK: Victory presentation

    @Test("Victory holds through the unlock fade")
    func victoryPresentationHoldsThroughFade() {
        let live = Self.celebration(completed: 5, total: 5)
        let last = Self.celebration(completed: 4, total: 5)
        #expect(VictoryPresentation.celebration(current: live, last: last, isLocked: true) == live)
        #expect(VictoryPresentation.celebration(current: live, last: last, isLocked: false) == live)
        #expect(VictoryPresentation.celebration(current: nil, last: last, isLocked: false) == last)
        #expect(VictoryPresentation.celebration(current: nil, last: last, isLocked: true) == nil)
        #expect(VictoryPresentation.celebration(current: nil, last: nil, isLocked: false) == nil)
        #expect(VictoryPresentation.celebration(current: nil, last: nil, isLocked: true) == nil)
    }

    // MARK: Station rail

    @Test("Rail groups the Stage 1 circuit by move")
    func railGroupsStageOneCircuit() {
        let rail = StationRailModel(stations: Self.stageOneDayA, currentIndex: 1)
        #expect(rail.moves.count == 3)
        #expect(rail.moves.map(\.sets.count) == [2, 2, 1])
        #expect(rail.moves.map(\.id) == ["pushup_wall_t1", "squat_box_t1", "march_shoulder_rolls_t1"])
        #expect(rail.moves.map(\.ordinal) == [1, 2, 3])
        #expect(rail.moves.map(\.stationIndices) == [[0, 3], [1, 4], [2]])
        #expect(rail.currentMoveIndex == 1)
        #expect(rail.moves[1].isCurrent)
        #expect(rail.moves[1].sets == [.current, .upcoming])
        #expect(rail.moves[0].sets == [.done, .upcoming])
        #expect(rail.moves[2].sets == [.upcoming])
        #expect(rail.moves.map(\.isComplete) == [false, false, false])
        #expect(rail.currentRound == 1)
        #expect(rail.totalRounds == 2)
        #expect(rail.roundTitle == "Round 1 of 2")
        #expect(rail.summary == "3 moves · 5 stations")
        #expect(rail.moves.map(\.subtitle) == ["Station 4", "Now · 2 of 5", "Station 3"])
    }

    @Test("Round two lights the repeated move and checks the finished one")
    func railRoundTwoAndChecks() {
        let rail = StationRailModel(stations: Self.stageOneDayA, currentIndex: 3)
        #expect(rail.currentMoveIndex == 0)
        #expect(rail.currentRound == 2)
        #expect(rail.roundTitle == "Round 2 of 2")
        #expect(rail.moves[0].sets == [.done, .current])
        #expect(rail.moves[0].subtitle == "Now · 4 of 5")
        #expect(rail.moves[1].sets == [.done, .upcoming])
        #expect(rail.moves[1].subtitle == "Station 5")
        #expect(rail.moves[2].isComplete)
        #expect(rail.moves[2].sets == [.done])
        #expect(rail.moves[2].subtitle == "Done")
    }

    @Test("A completed circuit marks every set done with no current move")
    func railCompleteMarksAllDone() {
        let rail = StationRailModel(stations: Self.stageOneDayA, currentIndex: 4, isComplete: true)
        #expect(rail.currentMoveIndex == nil)
        #expect(rail.moves.allSatisfy { !$0.isCurrent && $0.isComplete })
        #expect(rail.moves.flatMap(\.sets).allSatisfy { $0 == .done })
        #expect(rail.moves.map(\.subtitle) == ["Done", "Done", "Done"])
        #expect(rail.roundTitle == "Round 2 of 2")
    }

    @Test("Singular forms; a single move repeated is one row with a dot per set")
    func railSingleStationAndSingleMove() {
        // A single station never counts "1 of 1": no summary, "Now" alone, and the session's name as the title.
        let single = StationRailModel(stations: [Self.march()], currentIndex: 0, title: "Exercise snack")
        #expect(single.summary == "")
        #expect(single.title == "Exercise snack")
        #expect(single.moves.count == 1)
        #expect(single.totalRounds == 1)
        #expect(single.roundTitle == "Round 1 of 1")
        #expect(single.moves[0].subtitle == "Now")

        let repeated = StationRailModel(stations: [Self.squat(1), Self.squat(2), Self.squat(3)], currentIndex: 1)
        #expect(repeated.moves.count == 1)
        #expect(repeated.moves[0].sets == [.done, .current, .upcoming])
        #expect(repeated.summary == "1 move · 3 stations")
        #expect(repeated.roundTitle == "Round 2 of 3")
    }

    @Test("An empty plan has no moves and no copy")
    func railEmptyPlan() {
        let rail = StationRailModel(stations: [], currentIndex: 0)
        #expect(rail.moves.isEmpty)
        #expect(rail.currentMoveIndex == nil)
        #expect(rail.currentRound == 0)
        #expect(rail.totalRounds == 0)
        #expect(rail.roundTitle == "")
        #expect(rail.summary == "")
        #expect(rail.roundNumber(forStation: 0) == 0)
    }

    @Test("Rebuilt plans (new station UUIDs) produce the same rail")
    func railStableAcrossPlanRebuild() {
        let first = StationRailModel(stations: Self.stageOneDayA, currentIndex: 2)
        let rebuilt = StationRailModel(stations: Self.stageOneDayA, currentIndex: 2)
        #expect(first == rebuilt)
        #expect(first.moves.map(\.id) == rebuilt.moves.map(\.id))
    }

    @Test("Round number is the 1-based occurrence of the station's move")
    func railRoundNumberForStation() {
        let rail = StationRailModel(stations: Self.stageOneDayA, currentIndex: 0)
        #expect((0..<5).map(rail.roundNumber(forStation:)) == [1, 1, 1, 2, 2])
        #expect(rail.roundNumber(forStation: 5) == 0)
        #expect(rail.roundNumber(forStation: -1) == 0)
    }

    // MARK: Rest copy

    private static func restLine(_ station: WorkoutStation, reps: Int, form: Double?) -> String {
        RestCopy.coachLine(finished: station, set: set(mode: .isotonicRep, reps: reps, form: form))
    }

    @Test("Rest copy counts reps in words and says clean only for good form")
    func restCopyReps() {
        #expect(Self.restLine(Self.squat(), reps: 10, form: 0.9).hasPrefix("Ten clean reps. "))
        #expect(Self.restLine(Self.squat(), reps: 10, form: 0.70).hasPrefix("Ten clean reps. "))
        #expect(Self.restLine(Self.squat(), reps: 10, form: 0.5).hasPrefix("Ten reps. "))
        #expect(Self.restLine(Self.squat(), reps: 1, form: 0.95).hasPrefix("One clean rep. "))
        #expect(Self.restLine(Self.push(), reps: 14, form: nil).hasPrefix("Fourteen reps. "))
        #expect(Self.restLine(Self.squat(), reps: 13, form: 0.9).hasPrefix("Thirteen clean reps. "))
        #expect(RestCopy.numberWord(0) == "zero")
        #expect(RestCopy.numberWord(12) == "twelve")
        #expect(RestCopy.numberWord(20) == "twenty")
        #expect(RestCopy.numberWord(21) == "21")
    }

    @Test("Rest copy for holds, cadence and a missing set")
    func restCopyHoldCadenceAndNil() {
        let hold = Self.station("bird_dog_t2", "Bird-Dog", .core)
        #expect(RestCopy.coachLine(finished: hold, set: Self.set(mode: .isometricHold, hold: 30)).hasPrefix("30 seconds held. "))
        #expect(RestCopy.coachLine(finished: Self.march(), set: Self.set(mode: .rhythmicCadence, cadence: 58)).hasPrefix("Steady rhythm at 58 a minute. "))
        // No set: the recovery tip alone, never a count.
        let squatTip = RestCopy.coachLine(finished: Self.squat(), set: nil)
        #expect(Self.restLine(Self.squat(), reps: 10, form: 0.5) == "Ten reps. " + squatTip)
        #expect(
            RestCopy.upNextDetail(next: Self.march(2), startsNewRound: true, roundNumber: 2)
                == RestCopy.upNextDetail(next: Self.march(), startsNewRound: false, roundNumber: 1) + " · round 2"
        )
    }

    // MARK: Victory copy

    @Test("Victory headline and at most four real stats")
    func victoryCopy() {
        #expect(VictoryCopy.headline(Self.celebration(completed: 5, total: 5)) == "Five for five.")
        #expect(VictoryCopy.headline(Self.celebration(completed: 4, total: 5)) == "Four of five done.")
        #expect(VictoryCopy.headline(Self.celebration(completed: 1, total: 1)) == "One for one.")
        #expect(VictoryCopy.headline(Self.celebration(completed: 14, total: 14)) == "Fourteen for fourteen.")
        #expect(VictoryCopy.headline(Self.celebration(completed: 0, total: 5)) == "Zero of five done.")
        #expect(VictoryCopy.headline(Self.celebration(completed: 21, total: 21)) == "21 for 21.")

        let full = VictoryCopy.stats(Self.celebration(completed: 5, total: 5, reps: 46, moved: 300, form: 0.91))
        #expect(full.count <= 4)
        #expect(full.map(\.id) == ["stations", "reps", "moved", "form"])
        #expect(full.map { $0.formatted($0.value) } == ["05", "46", "5:00", "91%"])
        #expect(full.map(\.label) == ["stations", "reps verified", "moved", "average form"])
        #expect(full.map(\.isAccent) == [true, false, false, false])

        let sparse = VictoryCopy.stats(Self.celebration(completed: 1, total: 1, reps: 0, moved: 65, form: nil))
        #expect(sparse.map(\.id) == ["stations", "moved"])
        #expect(sparse.map { $0.formatted($0.value) } == ["01", "1:05"])
        #expect(full[2].formatted(0) == "0:00")

        // No verified movement: no "0:00 moved" stat.
        let still = VictoryCopy.stats(Self.celebration(completed: 1, total: 1, reps: 0, moved: 0, form: 0.8))
        #expect(still.map(\.id) == ["stations", "form"])
    }

    // MARK: Confetti

    @Test("Confetti is deterministic and fades out")
    func confettiDeterministicAndPhysical() {
        let a = ConfettiField()
        let b = ConfettiField(seed: ConfettiField.defaultSeed)
        #expect(a == b)
        #expect(a.particles.count == 150)
        #expect(ConfettiField(seed: 7) != a)

        let origin = CGPoint(x: 756, y: 641.64)
        for particle in a.particles {
            let start = ConfettiField.position(of: particle, origin: origin, elapsed: 0)
            #expect(abs(start.x - origin.x) <= 70)
            #expect(start.y == origin.y)
            #expect(particle.velocity.dy < 0)
            #expect((0..<4).contains(particle.colorIndex))
        }

        #expect(ConfettiField.opacity(elapsed: 0) == 1)
        #expect(ConfettiField.opacity(elapsed: 170.0 / 60.0) == 0)
        #expect(abs(ConfettiField.opacity(elapsed: 1.0) - (1 - 60.0 / 170.0)) < 1e-12)
    }

    // MARK: Studio light geometry

    @Test("Studio light geometry follows the stage square")
    func studioLightGeometry() {
        let canvas = CGSize(width: 1512, height: 982)
        let stage = CGRect(x: 700, y: 136, width: 450, height: 634)
        #expect(StudioLightGeometry.stageSquare(in: stage) == CGRect(x: 700, y: 228, width: 450, height: 450))

        let work = StudioLightGeometry.make(canvas: canvas, stageFrame: stage, celebrating: false)
        #expect(work.keyCenter == CGPoint(x: 925, y: 453))
        #expect(work.floorCenter.x == 925)
        #expect(abs(work.floorCenter.y - 597) < 1e-9)
        #expect(abs(work.keyRadii.width - 1512 * 0.38) < 1e-9)
        #expect(abs(work.keyRadii.height - 982 * 0.46) < 1e-9)
        #expect(abs(work.floorRadii.width - 1512 * 0.22) < 1e-9)
        #expect(abs(work.floorRadii.height - 982 * 0.07) < 1e-9)

        let frame = StudioLightGeometry.celebrationStageFrame(canvas: canvas, stageFrame: stage)
        #expect(abs(frame.minX - 517.5) < 1e-9)
        #expect(abs(frame.minY - 250.5) < 1e-9)
        #expect(abs(frame.width - 477) < 1e-9)
        #expect(abs(frame.height - 477) < 1e-9)

        let victory = StudioLightGeometry.make(canvas: canvas, stageFrame: stage, celebrating: true)
        #expect(abs(victory.keyCenter.x - 756) < 1e-9)
        #expect(abs(victory.keyCenter.y - 489) < 1e-9)
        #expect(abs(victory.floorCenter.y - 641.64) < 1e-9)
        #expect(abs(victory.floorRadii.width - 1512 * 0.22 * 1.06) < 1e-9)

        let fallback = StudioLightGeometry.make(canvas: canvas, stageFrame: nil, celebrating: false)
        #expect(abs(fallback.keyCenter.x - 0.61 * 1512) < 1e-9)
        #expect(abs(fallback.keyCenter.y - 0.50 * 982) < 1e-9)
        #expect(abs(fallback.floorCenter.x - 0.61 * 1512) < 1e-9)
        #expect(abs(fallback.floorCenter.y - 0.76 * 982) < 1e-9)

        let fallbackVictory = StudioLightGeometry.celebrationStageFrame(canvas: canvas, stageFrame: nil)
        #expect(abs(fallbackVictory.midX - 756) < 1e-9)
        #expect(abs(fallbackVictory.width - 0.42 * 982 * 1.06) < 1e-9)
    }

    // MARK: Captions and cues

    @Test("Joint angle captions are sentence case; the uppercase model strings stay")
    func jointAngleCaptions() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let squat = try #require(catalog.exercise(withID: "squat_box_t1"))
        let range = JointAngleTargetRange.from(spec: squat.visionSpec)
        #expect(range.jointLabel == "KNEE ANGLE")
        #expect(range.captionLead == "Knee angle")
        #expect(range.captionTarget == "target 90–105°")

        // Cadence: the hip swing is captioned honestly (no rate target on a degree reading, no "cpm").
        let march = try #require(catalog.exercise(withID: "march_shoulder_rolls_t1"))
        let cadence = JointAngleTargetRange.from(spec: march.visionSpec)
        #expect(cadence.captionLead == "Hip angle")
        #expect(march.visionSpec.cadenceAmplitudeMinDeg == 25)
        #expect(cadence.captionTarget == "swing at least 25°")
        for exercise in catalog.exercises {
            let caption = JointAngleTargetRange.from(spec: exercise.visionSpec)
            #expect(!(caption.captionLead + caption.captionTarget).lowercased().contains("cpm"), "\(exercise.id)")
        }

        let fallback = JointAngleTargetRange.from(spec: nil)
        #expect(fallback.captionLead == "Joint angle")
        #expect(fallback.captionTarget == "target 85–105°")
    }

    @Test("Cue content: fault, then movement caution, then the coaching cue")
    func cueContentResolve() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let squat = try #require(catalog.exercise(withID: "squat_box_t1"))
        let fault = FormFault(id: "torso_upright", measuredAngleDeg: 41, faultCue: "Keep your chest lifted as you tap the chair.")

        let faulted = CueContent.resolve(fault: fault, spoofSuspected: true, exercise: squat)
        #expect(faulted.tag == "Form adjustment")
        #expect(faulted.text == fault.faultCue)
        #expect(faulted.isFault)

        let spoof = CueContent.resolve(fault: nil, spoofSuspected: true, exercise: squat)
        #expect(spoof.tag == "Movement needed")
        #expect(!spoof.isFault)
        #expect(spoof.key != faulted.key)

        let cue = CueContent.resolve(fault: nil, spoofSuspected: false, exercise: squat)
        #expect(cue.tag == "Cue")
        #expect(cue.text == squat.coaching.cues.first)
        #expect(!cue.isFault)
        #expect(Set([cue.key, spoof.key, faulted.key]).count == 3)

        let none = CueContent.resolve(fault: nil, spoofSuspected: false, exercise: nil)
        #expect(none.tag == "Cue")
        #expect(none.text.isEmpty)

        // A short column keeps the cue's first whole sentence, full stop included.
        #expect(CueContent.firstSentence("Hips in line. Don't let your lower back arch.") == "Hips in line.")
        #expect(CueContent.firstSentence("Palms flat on the wall, at shoulder height and width.") == "Palms flat on the wall, at shoulder height and width.")
    }

    /// The form column picks its give-way step from measured cue heights; if they ran short of what SwiftUI sets, a
    /// short column would cut a sentence instead of giving way.
    @Test("Cue heights are measured as SwiftUI sets them, at full and small layout scales")
    @MainActor
    func cueBlockHeightMatchesRendering() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        for k: CGFloat in [1, 0.68] {
            let width = LockStageLayout.formWidth * k
            for exercise in catalog.exercises {
                let cue = CueContent.resolve(fault: nil, spoofSuspected: false, exercise: exercise)
                // Every string the stable cue slot is sized from: the base cue with its framing line, the wrist
                // caution and each fault cue, in full and cut to their first sentence.
                var cases: [(text: String, framing: String?)] = [(cue.text, exercise.coaching.framingCue)]
                cases += ([CueContent.spoofText] + exercise.visionSpec.formChecks.map(\.faultCue)).map { ($0, nil) }
                cases += cases.map { (CueContent.firstSentence($0.text), nil) }
                for (text, framing) in cases {
                    let block = LockCoachCueBlock(tag: cue.tag, tagColor: .white, text: text, framing: framing)
                        .environment(\.lockLayoutScale, k)
                        .frame(width: width)
                        .fixedSize(horizontal: false, vertical: true)
                    let rendered = NSHostingView(rootView: block).fittingSize.height
                    let measured = LockCoachCueBlock.height(tag: cue.tag, text: text, framing: framing, width: width, k: k)
                    #expect(abs(measured - rendered) <= 1, "\(exercise.id) at k \(k) '\(text)': measured \(measured), rendered \(rendered)")
                }
            }
        }
    }

    // MARK: No-reading state and coach copy (polish)

    @Test("Without a reading the angle slot says No reading and the gauge stays quiet")
    func jointAngleReadoutNoReading() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let push = try #require(catalog.exercise(withID: "pushup_wall_t1"))
        let range = JointAngleTargetRange.from(spec: push.visionSpec)

        #expect(JointAngleReadout.noReadingText == "No reading")
        for missing in [nil, Double.nan, Double.infinity] as [Double?] {
            for fault in [false, true] {
                let readout = JointAngleReadout(angleDeg: missing, range: range, isFault: fault)
                #expect(!readout.hasReading)
                #expect(readout.numeral == nil)
                #expect(!readout.glows)
                #expect(!readout.isInTarget)
            }
        }

        let inside = JointAngleReadout(angleDeg: 91.6, range: range, isFault: false)
        #expect(inside.numeral == "92")
        #expect(inside.hasReading && inside.isInTarget && inside.glows)
        #expect(range.hasZone)

        let outside = JointAngleReadout(angleDeg: 140, range: range, isFault: false)
        #expect(outside.hasReading && !outside.isInTarget && !outside.glows)

        // A fault turns only the angle numeral coral: the zone keeps the tint with its glow off.
        let faulted = JointAngleReadout(angleDeg: 91.6, range: range, isFault: true)
        #expect(faulted.isInTarget && !faulted.glows)

        // Cadence has no zone: a hip angle inside the nominal placement is never "in target".
        let march = try #require(catalog.exercise(withID: "march_shoulder_rolls_t1"))
        let cadence = JointAngleTargetRange.from(spec: march.visionSpec)
        #expect(!cadence.hasZone)
        let swing = JointAngleReadout(angleDeg: 80, range: cadence, isFault: false)
        #expect(swing.hasReading && !swing.isInTarget && !swing.glows)
    }

    @Test("Camera off: the note says once who runs the set (the timer, or the Watch) and never that it waits")
    func uncountedCopy() {
        for mode in TrackingMode.allCases {
            let timer = UncountedCopy.note(mode: mode, targetReps: 10, watchTimesSet: false)
            #expect(timer.hasPrefix("No camera, so the timer runs this set."), "\(mode)")
            #expect(!timer.contains("Watch"))
            let watch = UncountedCopy.note(mode: mode, targetReps: 10, watchTimesSet: true)
            #expect(watch.hasPrefix("No camera, so your Watch times this set."), "\(mode)")
            #expect(!watch.lowercased().contains("timer"))
            for note in [timer, watch] {
                #expect(!note.contains("continue") && !note.contains("wait"), "\(note)")
                #expect(note.components(separatedBy: "this set").count == 2, "said once: \(note)")
            }
        }
        #expect(UncountedCopy.note(mode: .isotonicRep, targetReps: 10, watchTimesSet: true).hasSuffix("Aim for about ten."))
        #expect(UncountedCopy.note(mode: .isometricHold, targetReps: 10, watchTimesSet: false)
            == "No camera, so the timer runs this set. Breathe and hold.")
        #expect(UncountedCopy.note(mode: .rhythmicCadence, targetReps: 10, watchTimesSet: true)
            == "No camera, so your Watch times this set. Keep a steady pace.")
        #expect(UncountedCopy.label == "Not counted")
    }

    @Test("Floor light: on the clip's ground line less the figure lift; a mat clip's light is 1.15x wider")
    func floorLightFollowsGroundLine() {
        let (canvas, stage) = (CGSize(width: 1512, height: 982), CGRect(x: 900, y: 120, width: 560, height: 643))
        let square = StudioLightGeometry.stageSquare(in: stage)
        func floorLight(_ ground: CGFloat) -> StudioLightGeometry {
            StudioLightGeometry.make(canvas: canvas, stageFrame: stage, celebrating: false, groundFraction: ground)
        }
        let standing = CaliMascotAssetLocator.standingGroundLine
        let mat = CaliMascotAssetLocator.groundLineFraction(for: "bird_dog_t2")
        #expect(mat < standing)
        for ground in [standing, mat] {
            #expect(abs(floorLight(ground).floorCenter.y - (square.minY + (ground - LockStageLayout.figureLiftFraction) * square.height)) < 1e-9)
        }
        #expect(abs(floorLight(mat).floorRadii.width - 1.15 * floorLight(standing).floorRadii.width) < 1e-9)
        #expect(floorLight(mat).floorRadii.height == floorLight(standing).floorRadii.height)
    }

    @Test("Up next name: two lines at most, set smaller down to 75 %, where a longer name stops shrinking")
    @MainActor func upNextNameLines() {
        let fits = LockUpNextCard.nameLines("WALL PUSH-UP", width: 300)
        #expect(fits.lines == ["WALL PUSH-UP"] && fits.size == 34)
        let long = LockUpNextCard.nameLines("MARCH-IN-PLACE + SHOULDER ROLLS WITH OVERHEAD REACH AND TOE TAPS", width: 200)
        #expect(long.lines.count == 2)
        #expect(long.size == 34 * 0.75) // at the floor: the view truncates the second line's tail
        let scapular = LockUpNextCard.nameLines("STANDING SCAPULAR RETRACTIONS", width: 258)
        #expect(scapular.lines == ["STANDING SCAPULAR", "RETRACTIONS"])
    }

    @Test("Poster headline: at most three lines at 54 pt or more, one line only at the full 80, no split parentheses")
    @MainActor func posterHeadlineLayout() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        for name in Set(catalog.exercises.map { $0.name.uppercased() }) {
            let layout = LockPosterHeadline.posterLayout(name)
            #expect(layout.lines.count <= 3, "\(name): \(layout.lines)")
            #expect(layout.size >= 54, "\(name): \(layout.size)")
            #expect(layout.lines.count > 1 || layout.size == 80, "\(name) on one line at \(layout.size)")
            for line in layout.lines {
                #expect(line.filter { $0 == "(" }.count == line.filter { $0 == ")" }.count, "\(name): \(line)")
            }
        }
        #expect(LockPosterHeadline.posterLayout("WALL PUSH-UP") == (["WALL", "PUSH-UP"], 80))
        #expect(LockPosterHeadline.posterLayout("STANDING HIP HINGE (HANDS ON HIPS)").lines.last == "(HANDS ON HIPS)")
    }

    @Test("The last two words never break apart")
    func widowFreeLastWords() {
        #expect(DirectionCTheme.keepingLastWords("Palms flat on the wall") == "Palms flat on the\u{00A0}wall")
        #expect(DirectionCTheme.keepingLastWords("Done") == "Done")
    }

    @Test("A denied camera reads Camera off with the cause, never occluded; fusion modes map to plain copy")
    func sensorNoticeCopy() throws {
        let denied = VisionPipelineError.cameraPermissionDenied.errorDescription
        let missing = VisionPipelineError.noCameraAvailable.errorDescription

        let watchOnly = try #require(SensorNoticeCopy.resolve(cameraError: denied, sensorMode: .watchOnly))
        #expect(watchOnly.title == "Camera off")
        #expect(!watchOnly.detail.lowercased().contains("occluded"))
        #expect(watchOnly.detail.contains("System Settings"))
        #expect(!watchOnly.isDegraded)

        let alone = try #require(SensorNoticeCopy.resolve(cameraError: denied, sensorMode: .degradedUnavailable))
        #expect(alone.title == "Camera off")
        #expect(alone.isDegraded)
        #expect(try #require(SensorNoticeCopy.resolve(cameraError: missing, sensorMode: nil)).detail.hasPrefix("No camera found."))

        #expect(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .watchOnly)?.title == "Watch only")
        #expect(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .poseOnly)?.title == "Camera only")
        #expect(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .poseOnly)?.detail == "No Watch, so the camera is counting this set.")
        #expect(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .degradedUnavailable)?.title == "Sensors on standby")
        #expect(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .bothActive) == nil)
        #expect(SensorNoticeCopy.resolve(cameraError: "", sensorMode: nil) == nil)
        let sessionDisabled = try #require(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .degradedUnavailable, cameraDisabledForSession: true))
        #expect(sessionDisabled.title == "Camera off")
        #expect(!sessionDisabled.isDegraded)
        #expect(sessionDisabled.detail.contains("Disabled for this session"))
        let sessionDisabledWatch = try #require(SensorNoticeCopy.resolve(cameraError: nil, sensorMode: .watchOnly, cameraDisabledForSession: true))
        #expect(sessionDisabledWatch.title == "Camera off")
        #expect(!sessionDisabledWatch.isDegraded)
        #expect(sessionDisabledWatch.detail.contains("Watch is timing"))
        for mode in [nil] + SensorMode.allCases.map(Optional.some) {
            for error in [denied, missing, nil] {
                let detail = SensorNoticeCopy.resolve(cameraError: error, sensorMode: mode)?.detail ?? ""
                #expect(detail.firstIndex(of: "\u{2014}") == nil, "no em dashes in the notice")
                // One verb for the Watch across the lock ("times"), and the counter note alone says who runs the set.
                #expect(!detail.contains("verifying") && !detail.contains("Watch offline"), "\(detail)")
                if error != nil { #expect(!detail.contains("this set"), "\(detail)") }
            }
        }
    }

    @Test("Timeline: the final station draws no rest; bars sit on whole pixels at one width and one pitch")
    func timelineGeometry() {
        let final = SixtyBarTimelineModel(workSeconds: 45, restSeconds: 0, phase: .work, phaseProgress: 0.3)
        #expect(final.restBarCount == 0)
        #expect(final.workBarCount == 60)
        #expect(!final.states.contains(.restRemaining))

        for (width, scale) in [(1192.0, 2.0), (1192.0, 1.0), (813.5, 2.0), (640.0, 2.0)] as [(CGFloat, CGFloat)] {
            let bars = SixtyBarTimelineModel.barGeometry(width: width, scale: scale)
            #expect(bars.x.count == 60)
            #expect(bars.x.first == 0)
            let barPixels = bars.barWidth * scale
            #expect(barPixels == barPixels.rounded() && barPixels >= 1)
            #expect(bars.x.allSatisfy { ($0 * scale) == ($0 * scale).rounded() }, "every bar starts on a whole pixel")
            let pixels = (width * scale).rounded(.down)
            let lastEnd = (bars.x[59] + bars.barWidth) * scale
            let gaps = (1..<60).map { (bars.x[$0] - bars.x[$0 - 1]) * scale - barPixels }
            #expect(gaps.max() == gaps.min(), "one pitch for every bar")
            let pitch = barPixels + (gaps.first ?? 0)
            // No longer pitch fits: whatever is left after the last bar is under two pitches.
            #expect(lastEnd <= pixels && pixels - lastEnd < 2 * pitch, "the strip ends within two pitches of its width")
            #expect((0.6...0.75).contains(barPixels / pitch))
        }
        // The 1512 pt layout's 1192 pt strip: 24 px bars on a 40 px pitch end exactly on its last pixel.
        let retina = SixtyBarTimelineModel.barGeometry(width: 1192, scale: 2)
        #expect(retina.barWidth == 12)
        #expect((retina.x[59] + retina.barWidth) * 2 == 2384)
    }

    @Test("Framing line: spelled-out minutes, two sentences, lead in bone")
    func framingCopy() {
        #expect(SpokenNumbers.minuteAdjective(1) == "one-minute")
        #expect(SpokenNumbers.minuteAdjective(5) == "five-minute")
        #expect(SpokenNumbers.minuteAdjective(10) == "ten-minute")
        #expect(SpokenNumbers.minuteAdjective(15) == "fifteen-minute")
        #expect(SpokenNumbers.minuteAdjective(20) == "twenty-minute")
        #expect(SpokenNumbers.minuteAdjective(25) == "25-minute")
        #expect(SpokenNumbers.minuteAdjective(0) == "0-minute")
        // One helper: the lock header's forwarder spells exactly what Core spells.
        for minutes in -1...30 {
            #expect(FramingCopy.minuteAdjective(minutes) == SpokenNumbers.minuteAdjective(minutes))
        }

        #expect(FramingCopy.fallback(stage: .ignition) == "Your five-minute Ignition reset is ready. Move the way your body wants today.")
        #expect(FramingCopy.fallback(stage: .resilience).hasPrefix("Your fifteen-minute Resilience reset is ready. "))

        let plain = FramingCopy.split("Your five-minute Ignition reset is ready. Move the way your body wants today.")
        #expect(plain.lead == "Your five-minute Ignition reset is ready.")
        #expect(plain.tail == " Move the way your body wants today.")

        let debt = FramingCopy.split("Your eight-minute Ignition reset is ready. Three of those minutes are exercise debt.")
        #expect(debt.lead == "Your eight-minute Ignition reset is ready.")
        #expect(debt.tail == " Three of those minutes are exercise debt.")

        let deload = FramingCopy.split(
            "Your lighter seven-minute Momentum reset is ready. Deload week means 30% less volume while your joints recover."
        )
        #expect(deload.lead == "Your lighter seven-minute Momentum reset is ready.")
        #expect(deload.tail == " Deload week means 30% less volume while your joints recover.")

        let reentry = FramingCopy.split("Welcome back to a gentle five-minute Ignition re-entry session. Three re-entry days left.")
        #expect(reentry.lead == "Welcome back to a gentle five-minute Ignition re-entry session.")
        #expect(reentry.tail == " Three re-entry days left.")

        // Messages without a sentence break still fall back to an em dash split.
        let dash = FramingCopy.split("Quick reset — stand tall and breathe.")
        #expect(dash.lead == "Quick reset")
        #expect(dash.tail == " — stand tall and breathe.")
        #expect(FramingCopy.split("One line").lead == "One line")
        #expect(FramingCopy.split("One line").tail.isEmpty)
    }

    @Test("The dock and Preferences share one sentence-case Standing quiet label")
    func environmentModeLabels() {
        #expect(WorkoutEnvironmentMode.floor.displayName == "Floor")
        #expect(WorkoutEnvironmentMode.standingQuiet.displayName == "Standing quiet")
    }

    @MainActor
    @Test("Preferences history names sessions in sentence case; Active Recovery keeps its capitals")
    func sessionKindDisplayNames() {
        #expect(AppSessionCoordinator.sessionKindDisplayName(.anchor) == "Anchor session")
        #expect(AppSessionCoordinator.sessionKindDisplayName(.morningWarmup) == "Morning warm-up")
        #expect(AppSessionCoordinator.sessionKindDisplayName(.exerciseSnack) == "Exercise snack")
        #expect(AppSessionCoordinator.sessionKindDisplayName(.activeRecovery) == "Active Recovery")
    }

    // MARK: Grain

    @Test("Film grain stays below the near-black limit on bare ground")
    func filmGrainStaysBelowNearBlackLimit() throws {
        let tile = try #require(LockFilmGrain.makeTile())
        #expect(tile.width == LockFilmGrain.tileSize)
        #expect(tile.height == LockFilmGrain.tileSize)
        #expect(LockFilmGrain.tileSize == 512)

        let maxAlpha = DirectionCTheme.StudioLight.grainMaxTileAlpha
        let bytes = LockFilmGrain.alphaBytes()
        #expect(bytes.count == 512 * 512)
        let maxByte = try #require(bytes.max())
        #expect(Double(maxByte) / 255 <= maxAlpha)
        #expect(255 * DirectionCTheme.StudioLight.grainOpacity * Double(maxByte) / 255 <= 8)
        // Uniform-ish, so the grain is actually visible texture and not a flat tint.
        let mean = Double(bytes.reduce(0) { $0 + Int($1) }) / Double(bytes.count)
        #expect(mean > 50 && mean < 78)

        // The decoded image agrees with the byte table (white, premultiplied).
        let data = try #require(tile.dataProvider?.data as Data?)
        var decodedMax: UInt8 = 0
        for index in stride(from: 3, to: data.count, by: 4) {
            decodedMax = max(decodedMax, data[index])
            #expect(data[index - 3] == data[index])
        }
        #expect(Double(decodedMax) / 255 <= maxAlpha)
    }
}
