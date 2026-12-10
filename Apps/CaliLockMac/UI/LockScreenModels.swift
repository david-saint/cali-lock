import CaliLockCore
import CoreGraphics
import Foundation

// MARK: - Victory Presentation

/// Which celebration the lock screen shows.
public enum VictoryPresentation {
    /// The live celebration, or the finished one while the kiosk window fades out after the animated unlock.
    /// `current ?? (isLocked ? nil : last)`.
    public static func celebration(
        current: SessionCelebration?,
        last: SessionCelebration?,
        isLocked: Bool
    ) -> SessionCelebration? {
        current ?? (isLocked ? nil : last)
    }
}

// MARK: - Station Rail (grouped by move)

/// The lock screen's left rail: each distinct move listed once with a dot per set (round),
/// the lit marker on the current set.
public struct StationRailModel: Sendable, Equatable {
    public enum SetState: String, Sendable, Equatable {
        case done
        case current
        case upcoming
    }

    public struct Move: Sendable, Equatable, Identifiable {
        /// The move's exercise id (stable across plan rebuilds).
        public let id: String
        /// 1-based position of the move in the circuit ("01").
        public let ordinal: Int
        public let exerciseName: String
        public let pattern: MovementPattern
        /// Station indices of the move's sets, in order.
        public let stationIndices: [Int]
        /// One state per set (round).
        public let sets: [SetState]
        public let isCurrent: Bool
        /// Every set of the move is done.
        public let isComplete: Bool
        /// "Now · k of n" ("Now" for a single station) / "Done" / "Station k".
        public let subtitle: String

        public init(
            id: String,
            ordinal: Int,
            exerciseName: String,
            pattern: MovementPattern,
            stationIndices: [Int],
            sets: [SetState],
            isCurrent: Bool,
            isComplete: Bool,
            subtitle: String
        ) {
            self.id = id
            self.ordinal = ordinal
            self.exerciseName = exerciseName
            self.pattern = pattern
            self.stationIndices = stationIndices
            self.sets = sets
            self.isCurrent = isCurrent
            self.isComplete = isComplete
            self.subtitle = subtitle
        }
    }

    public let moves: [Move]
    public let currentMoveIndex: Int?
    public let currentRound: Int
    public let totalRounds: Int
    /// "Round 1 of 2" ("" for an empty plan).
    public let roundTitle: String
    /// "3 moves · 5 stations" with singular forms ("" for an empty plan or a single station).
    public let summary: String
    /// The rail's bold title when there is only one round ("Exercise snack"); the round title wins otherwise.
    public let title: String

    /// Per-station 1-based occurrence of the station's move (its round number).
    private let stationRounds: [Int]
    /// The plan's station count.
    public var stationCount: Int { stationRounds.count }

    /// - Parameters:
    ///   - stations: the plan's stations (`[]` → no moves).
    ///   - currentIndex: the current station index.
    ///   - isComplete: every station is done (the celebration); no move is current.
    ///   - title: the session's name, shown when the circuit has a single round.
    public init(stations: [WorkoutStation], currentIndex: Int, isComplete: Bool = false, title: String = "") {
        self.title = title
        let circuit = stations.moves
        var rounds = Array(repeating: 1, count: stations.count)
        for move in circuit {
            for (round, index) in move.stationIndices.enumerated() { rounds[index] = round + 1 }
        }
        stationRounds = rounds

        let total = stations.count
        func state(of index: Int) -> SetState {
            if isComplete || index < currentIndex { return .done }
            if index == currentIndex { return .current }
            return .upcoming
        }

        var built: [Move] = []
        var currentMove: Int?
        for (moveIndex, move) in circuit.enumerated() {
            let indices = move.stationIndices
            let sets = indices.map(state(of:))
            let isCurrent = sets.contains(.current)
            let isDone = !sets.isEmpty && sets.allSatisfy { $0 == .done }
            let subtitle: String
            if isCurrent {
                subtitle = total == 1 ? "Now" : "Now · \(currentIndex + 1) of \(total)"
            } else if isDone {
                subtitle = "Done"
            } else {
                let next = zip(indices, sets).first { $0.1 == .upcoming }?.0 ?? indices[0]
                subtitle = "Station \(next + 1)"
            }
            if isCurrent { currentMove = moveIndex }
            built.append(
                Move(
                    id: move.id,
                    ordinal: moveIndex + 1,
                    exerciseName: move.exerciseName,
                    pattern: move.pattern,
                    stationIndices: indices,
                    sets: sets,
                    isCurrent: isCurrent,
                    isComplete: isDone,
                    subtitle: subtitle
                )
            )
        }

        moves = built
        currentMoveIndex = currentMove
        let roundCount = built.map(\.sets.count).max() ?? 0
        totalRounds = roundCount
        if roundCount == 0 {
            currentRound = 0
        } else if !isComplete, rounds.indices.contains(currentIndex) {
            currentRound = rounds[currentIndex]
        } else if currentIndex < 0 && !isComplete {
            currentRound = 1
        } else {
            currentRound = roundCount
        }
        roundTitle = roundCount > 0 ? "Round \(currentRound) of \(roundCount)" : ""
        if built.isEmpty || total == 1 {
            summary = ""
        } else {
            let moveWord = built.count == 1 ? "move" : "moves"
            let stationWord = total == 1 ? "station" : "stations"
            summary = "\(built.count) \(moveWord) · \(total) \(stationWord)"
        }
    }

    /// 1-based occurrence of that station's move (its round number); `0` outside the plan.
    public func roundNumber(forStation index: Int) -> Int {
        stationRounds.indices.contains(index) ? stationRounds[index] : 0
    }
}

// MARK: - Rest Copy (coach voice)

/// What the coach says during a rest: "Nice set." plus a line about the set that just finished.
public enum RestCopy {
    public static let headline = "Nice set."

    /// e.g. "Ten clean reps. Shake out your legs and let your breathing settle." ("clean" only when the set's
    /// average form is at least 0.70). Holds: "30 seconds held."; cadence: "Steady rhythm at 58 a minute.".
    /// Without a set summary only the pattern sentence is returned.
    public static func coachLine(finished: WorkoutStation, set: CompletedSetSummary?) -> String {
        let closing = patternSentence(for: finished.pattern)
        guard let lead = setSentence(set) else { return closing }
        return "\(lead) \(closing)"
    }

    /// e.g. "Cardio & mobility · 30 s work · round 2" (the round only when the next station starts a new round).
    public static func upNextDetail(next: WorkoutStation, startsNewRound: Bool, roundNumber: Int) -> String {
        var parts = [sentenceCase(next.pattern.displayName), "\(next.workSeconds) s work"]
        if startsNewRound, roundNumber > 0 {
            parts.append("round \(roundNumber)")
        }
        return parts.joined(separator: " · ")
    }

    /// "zero" … "twenty"; digits above twenty (and below zero). Core's `SpokenNumbers` rule plus "zero".
    public static func numberWord(_ n: Int) -> String {
        n == 0 ? "zero" : SpokenNumbers.word(n)
    }

    static let cleanFormThreshold = 0.70

    private static func setSentence(_ set: CompletedSetSummary?) -> String? {
        guard let set else { return nil }
        switch set.trackingMode {
        case .isotonicRep:
            guard set.repCount > 0 else { return nil }
            let clean = (set.averageFormScore ?? 0) >= cleanFormThreshold
            let noun = set.repCount == 1 ? "rep" : "reps"
            let count = capitalizedFirst(numberWord(set.repCount))
            return clean ? "\(count) clean \(noun)." : "\(count) \(noun)."
        case .isometricHold:
            guard set.holdSeconds > 0 else { return nil }
            return set.holdSeconds == 1 ? "1 second held." : "\(set.holdSeconds) seconds held."
        case .rhythmicCadence:
            guard set.cadenceCPM > 0 else { return nil }
            return "Steady rhythm at \(set.cadenceCPM) a minute."
        }
    }

    private static func patternSentence(for pattern: MovementPattern) -> String {
        switch pattern {
        case .squat, .hinge:
            "Shake out your legs and let your breathing settle."
        case .push, .pull:
            "Roll your shoulders loose and let your breathing settle."
        case .core:
            "Let your middle soften and your breathing settle."
        case .cardioMobility:
            "Slow your breathing down and let your heart rate settle."
        }
    }

    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst().lowercased()
    }

    static func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst()
    }
}

// MARK: - Victory Copy and Stats

/// One counted stat on the victory frame.
public struct VictoryStat: Sendable, Equatable, Identifiable {
    public enum Format: Sendable, Equatable {
        /// Two-digit zero padded ("05").
        case padded2
        /// Plain integer ("46").
        case plain
        /// Minutes and seconds ("5:00").
        case clock
        /// Percentage ("91%").
        case percent
    }

    public let id: String
    public let value: Int
    public let format: Format
    public let label: String
    public let isAccent: Bool

    public init(id: String, value: Int, format: Format, label: String, isAccent: Bool) {
        self.id = id
        self.value = value
        self.format = format
        self.label = label
        self.isAccent = isAccent
    }

    /// Formats any value (the count-up draws intermediate values) in this stat's format.
    public func formatted(_ v: Int) -> String {
        let value = max(0, v)
        switch format {
        case .padded2:
            return value < 10 ? "0\(value)" : "\(value)"
        case .plain:
            return "\(value)"
        case .clock:
            let seconds = value % 60
            return "\(value / 60):\(seconds < 10 ? "0" : "")\(seconds)"
        case .percent:
            return "\(value)%"
        }
    }
}

/// Words on the victory frame (only data the app actually has).
public enum VictoryCopy {
    public static let subline = "Your screen unlocks in a moment."

    /// "Five for five." when every station was completed, else "Four of five done.".
    public static func headline(_ c: SessionCelebration) -> String {
        guard c.totalStations > 0 else { return "Session complete." }
        let done = RestCopy.numberWord(c.stationsCompleted)
        let total = RestCopy.numberWord(c.totalStations)
        if c.stationsCompleted >= c.totalStations {
            return "\(RestCopy.capitalizedFirst(done)) for \(total)."
        }
        return "\(RestCopy.capitalizedFirst(done)) of \(total) done."
    }

    /// At most four stats: stations (accent), reps verified and moved (each omitted when 0), average form (omitted
    /// when unknown).
    public static func stats(_ c: SessionCelebration) -> [VictoryStat] {
        var stats = [
            VictoryStat(id: "stations", value: max(0, c.stationsCompleted), format: .padded2, label: "stations", isAccent: true)
        ]
        if c.verifiedRepCount > 0 {
            stats.append(VictoryStat(id: "reps", value: c.verifiedRepCount, format: .plain, label: "reps verified", isAccent: false))
        }
        if c.movedSeconds > 0 {
            stats.append(VictoryStat(id: "moved", value: c.movedSeconds, format: .clock, label: "moved", isAccent: false))
        }
        if let form = c.averageFormScore, form.isFinite {
            let percent = Int((min(1, max(0, form)) * 100).rounded())
            stats.append(VictoryStat(id: "form", value: percent, format: .percent, label: "average form", isAccent: false))
        }
        return Array(stats.prefix(4))
    }
}

// MARK: - Confetti (closed-form physics, deterministic)

/// The victory confetti burst from CALI's floor light: per-frame physics
/// (gravity 0.34 pt/frame², drag 0.985/frame at 60 fps) in closed form, seeded with SplitMix64.
public struct ConfettiField: Sendable, Equatable {
    public struct Particle: Sendable, Equatable {
        /// Horizontal launch offset from the burst origin (±70 pt).
        public let originOffsetX: Double
        /// Launch velocity in points per frame.
        public let velocity: CGVector
        /// Initial rotation (radians).
        public let rotation: Double
        /// Rotation per frame (radians).
        public let spin: Double
        /// Rectangle size before the flip.
        public let size: CGSize
        /// Index into the palette [volt, volt, bone, ember].
        public let colorIndex: Int

        public init(originOffsetX: Double, velocity: CGVector, rotation: Double, spin: Double, size: CGSize, colorIndex: Int) {
            self.originOffsetX = originOffsetX
            self.velocity = velocity
            self.rotation = rotation
            self.spin = spin
            self.size = size
            self.colorIndex = colorIndex
        }
    }

    public static let defaultSeed: UInt64 = 0xCA11_10C4_2026_0105
    public static let particleCount = 150
    public static let lifetimeFrames = 170.0
    public static let gravityPerFrame = 0.34
    public static let dragPerFrame = 0.985
    static let framesPerSecond = 60.0
    static let paletteCount = 4

    public let particles: [Particle]

    public init(seed: UInt64 = defaultSeed, count: Int = particleCount) {
        var rng = LockSplitMix64(seed: seed)
        var built: [Particle] = []
        built.reserveCapacity(max(0, count))
        for index in 0..<max(0, count) {
            let angle = -Double.pi / 2 + (rng.nextUnit() - 0.5) * 1.9
            let speed = 9 + rng.nextUnit() * 13
            let offsetX = (rng.nextUnit() - 0.5) * 140
            let rotation = rng.nextUnit() * Double.pi
            let spin = (rng.nextUnit() - 0.5) * 0.3
            let width = 4 + rng.nextUnit() * 7
            let height = 2 + rng.nextUnit() * 4
            built.append(
                Particle(
                    originOffsetX: offsetX,
                    velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
                    rotation: rotation,
                    spin: spin,
                    size: CGSize(width: width, height: height),
                    colorIndex: index % Self.paletteCount
                )
            )
        }
        particles = built
    }

    static func frames(_ elapsed: TimeInterval) -> Double {
        max(0, elapsed) * framesPerSecond
    }

    /// x = x0 + vx·S, y = y0 + vy·S + (g·k/(1−k))·(n−S) with S = k(1−kⁿ)/(1−k), n = elapsed × 60.
    public static func position(of p: Particle, origin: CGPoint, elapsed: TimeInterval) -> CGPoint {
        let n = frames(elapsed)
        let k = dragPerFrame
        let s = k * (1 - pow(k, n)) / (1 - k)
        let x = Double(origin.x) + p.originOffsetX + Double(p.velocity.dx) * s
        let y = Double(origin.y) + Double(p.velocity.dy) * s + (gravityPerFrame * k / (1 - k)) * (n - s)
        return CGPoint(x: x, y: y)
    }

    /// r + vr·n.
    public static func rotation(of p: Particle, elapsed: TimeInterval) -> Double {
        p.rotation + p.spin * frames(elapsed)
    }

    /// |cos(n/8 + r)|: the height multiplier that makes each piece tumble.
    public static func flip(of p: Particle, elapsed: TimeInterval) -> Double {
        abs(cos(frames(elapsed) / 8 + p.rotation))
    }

    /// max(0, 1 − n/170).
    public static func opacity(elapsed: TimeInterval) -> Double {
        max(0, 1 - frames(elapsed) / lifetimeFrames)
    }

    /// Seconds until every particle has faded out.
    public static var lifetimeSeconds: TimeInterval { lifetimeFrames / framesPerSecond }
}

/// SplitMix64 (constant seed → identical confetti on every run and in every snapshot).
struct LockSplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func nextUnit() -> Double {
        Double(next() >> 11) * 0x1.0p-53
    }
}

// MARK: - Studio Light Geometry

/// Where the key light and the floor light sit, derived from the stage frame CALI is laid out in.
public struct StudioLightGeometry: Sendable, Equatable {
    public var keyCenter: CGPoint
    public var keyRadii: CGSize
    public var floorCenter: CGPoint
    public var floorRadii: CGSize

    public init(keyCenter: CGPoint, keyRadii: CGSize, floorCenter: CGPoint, floorRadii: CGSize) {
        self.keyCenter = keyCenter
        self.keyRadii = keyRadii
        self.floorCenter = floorCenter
        self.floorRadii = floorRadii
    }

    static let fallbackKeyFraction = CGPoint(x: 0.61, y: 0.50)
    static let fallbackFloorFraction = CGPoint(x: 0.61, y: 0.76)
    static let fallbackSideFraction: CGFloat = 0.42
    /// CALI's stage pads the poster 6 pt top and bottom.
    static let stageVerticalInset: CGFloat = 12

    /// The aspect-fit square CALI's poster occupies: side `min(w, h − 12)` centred in the stage frame.
    public static func stageSquare(in stageFrame: CGRect) -> CGRect {
        let side = max(0, min(stageFrame.width, stageFrame.height - stageVerticalInset))
        return CGRect(
            x: stageFrame.midX - side / 2,
            y: stageFrame.midY - side / 2,
            width: side,
            height: side
        )
    }

    /// The victory CALI's frame: the work square scaled by `celebrationScale`, centred horizontally on the canvas
    /// and `celebrationDrop` below the work square's centre.
    public static func celebrationStageFrame(canvas: CGSize, stageFrame: CGRect?) -> CGRect {
        let square = workSquare(canvas: canvas, stageFrame: stageFrame)
        let side = square.width * DirectionCTheme.StudioLight.celebrationScale
        let center = CGPoint(x: canvas.width / 2, y: square.midY + DirectionCTheme.StudioLight.celebrationDrop)
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    /// `groundFraction` is where CALI's soles meet the floor in the current clip's square (lower on mat moves), so the
    /// floor light sits under the figure rather than under an imagined standing pose.
    public static func make(
        canvas: CGSize,
        stageFrame: CGRect?,
        celebrating: Bool,
        groundFraction: CGFloat = CaliMascotAssetLocator.standingGroundLine
    ) -> StudioLightGeometry {
        let light = DirectionCTheme.StudioLight.self
        let keyRadii = CGSize(
            width: canvas.width * light.keyRadiusFraction.width,
            height: canvas.height * light.keyRadiusFraction.height
        )
        var floorRadii = CGSize(
            width: canvas.width * light.floorRadiusFraction.width,
            height: canvas.height * light.floorRadiusFraction.height
        )

        if celebrating {
            let frame = celebrationStageFrame(canvas: canvas, stageFrame: stageFrame)
            floorRadii.width *= light.celebrationScale
            floorRadii.height *= light.celebrationScale
            return StudioLightGeometry(
                keyCenter: CGPoint(x: frame.midX, y: frame.midY),
                keyRadii: keyRadii,
                floorCenter: CGPoint(x: frame.midX, y: frame.minY + light.floorLineFraction * frame.height),
                floorRadii: floorRadii
            )
        }

        guard let stageFrame, stageFrame.width > 0, stageFrame.height > 0 else {
            return StudioLightGeometry(
                keyCenter: CGPoint(x: canvas.width * fallbackKeyFraction.x, y: canvas.height * fallbackKeyFraction.y),
                keyRadii: keyRadii,
                floorCenter: CGPoint(x: canvas.width * fallbackFloorFraction.x, y: canvas.height * fallbackFloorFraction.y),
                floorRadii: floorRadii
            )
        }
        let square = stageSquare(in: stageFrame)
        if groundFraction < CaliMascotAssetLocator.standingGroundLine { floorRadii.width *= 1.15 }
        return StudioLightGeometry(
            keyCenter: CGPoint(x: square.midX, y: square.midY),
            keyRadii: keyRadii,
            floorCenter: CGPoint(x: square.midX, y: square.minY + (groundFraction - LockStageLayout.figureLiftFraction) * square.height),
            floorRadii: floorRadii
        )
    }

    private static func workSquare(canvas: CGSize, stageFrame: CGRect?) -> CGRect {
        if let stageFrame, stageFrame.width > 0, stageFrame.height > 0 {
            return stageSquare(in: stageFrame)
        }
        let side = canvas.height * fallbackSideFraction
        let center = CGPoint(x: canvas.width * fallbackKeyFraction.x, y: canvas.height * fallbackKeyFraction.y)
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}

// MARK: - Sentence-case gauge captions

extension JointAngleTargetRange {
    /// "Knee angle" (sentence case of `jointLabel`, which stays uppercase for existing callers).
    public var captionLead: String {
        RestCopy.sentenceCase(jointLabel)
    }

    /// "target 90–105°"; cadence has no angle target and reads "swing at least 35°".
    public var captionTarget: String {
        var subtitle = targetSubtitle
        if let range = subtitle.range(of: "TARGET") {
            subtitle = String(subtitle[range.lowerBound...])
        }
        return subtitle.lowercased()
    }
}

// MARK: - Coach cue

/// What the cue block under the gauge says: a form fault wins, then the stationary-wrist caution, then the coaching cue.
public enum CueContent {
    public static let spoofText = "Your wrist looks still. Keep moving smoothly so the effort counts."

    public static func resolve(
        fault: FormFault?,
        spoofSuspected: Bool,
        exercise: ExerciseSpec?
    ) -> (key: String, tag: String, text: String, isFault: Bool) {
        if let fault {
            return (key: "fault.\(fault.id)", tag: "Form adjustment", text: fault.faultCue, isFault: true)
        }
        if spoofSuspected {
            return (key: "spoof", tag: "Movement needed", text: spoofText, isFault: false)
        }
        let cue = exercise?.coaching.cues.first(where: { !$0.isEmpty })
            ?? exercise?.coaching.framingCue
            ?? ""
        return (key: "cue.\(exercise?.id ?? "none")", tag: "Cue", text: cue, isFault: false)
    }

    /// The cue's first whole sentence, for a column too short for all of it.
    public static func firstSentence(_ text: String) -> String {
        text.range(of: ". ").map { String(text[..<$0.lowerBound]) + "." } ?? text
    }
}

// MARK: - Framing line (lock header)

/// The coach's lead line in the lock header: the plan's framing message, or a fallback when there is none.
public enum FramingCopy {
    /// Forwards to Core's `SpokenNumbers.minuteAdjective` (the one minute-word helper the engines share), kept
    /// so existing callers still compile.
    public static func minuteAdjective(_ minutes: Int) -> String {
        SpokenNumbers.minuteAdjective(minutes)
    }

    /// Shown when the active plan carries no framing message.
    public static func fallback(stage: ProgressionStage) -> String {
        "Your \(SpokenNumbers.minuteAdjective(stage.anchorDurationMinutes)) \(stage.displayName) reset is ready. "
            + "Move the way your body wants today."
    }

    /// Splits at the first ". ": the lead sentence renders in bone, the rest in secondary. Messages without a
    /// sentence break fall back to an em dash split, then to a lead-only line.
    public static func split(_ message: String) -> (lead: String, tail: String) {
        if let range = message.range(of: ". ") {
            let lead = String(message[..<range.upperBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(message[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (lead, tail.isEmpty ? "" : " \(tail)")
        }
        if let range = message.range(of: " — ") {
            let lead = String(message[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(message[range.lowerBound...])
            return (lead, tail)
        }
        return (message, "")
    }
}

// MARK: - Joint angle readout (form column)

/// What the form column shows for the latest joint-angle reading. Without a reading the numeral slot says
/// "No reading", the gauge hides its needle and draws the target zone quietly (never in the phase tint).
/// A fault turns only the angle numeral coral; the zone stays in the tint with its glow off.
public struct JointAngleReadout: Sendable, Equatable {
    public static let noReadingText = "No reading"

    /// The measured angle, or nil when there is no finite reading.
    public let angleDeg: Double?
    public let isInTarget: Bool
    public let isFault: Bool

    public init(angleDeg: Double?, range: JointAngleTargetRange, isFault: Bool) {
        let finite = angleDeg.flatMap { $0.isFinite ? $0 : nil }
        self.angleDeg = finite
        self.isInTarget = range.hasZone && (finite.map(range.isAngleInTarget) ?? false)
        self.isFault = isFault
    }

    public var hasReading: Bool { angleDeg != nil }

    /// "110"; nil without a reading.
    public var numeral: String? { angleDeg.map { "\(Int($0.rounded()))" } }

    /// The target arc glows only for a real reading inside the zone and no fault.
    public var glows: Bool { hasReading && isInTarget && !isFault }
}

// MARK: - Counter with the camera off

/// The hero counter with the camera off. Reps, holds and rhythm are counted only from camera frames; the set still
/// runs: the Watch times it when it is live, else the work timer does. The note says which, once, and what to do.
public enum UncountedCopy {
    public static let label = "Not counted"

    public static func note(mode: TrackingMode, targetReps: Int, watchTimesSet: Bool) -> String {
        let runs = watchTimesSet ? "No camera, so your Watch times this set." : "No camera, so the timer runs this set."
        switch mode {
        case .isotonicRep: return runs + " Aim for about \(SpokenNumbers.word(targetReps))."
        case .isometricHold: return runs + " Breathe and hold."
        case .rhythmicCadence: return runs + " Keep a steady pace."
        }
    }
}

// MARK: - Sensor notice (form column)

/// The form column's sensor notice. A camera error wins over the fusion mode, and the copy names the cause
/// (camera permission vs no camera) and the fix; who runs the set is the counter note's job (`UncountedCopy`).
/// Reps are counted only from the camera, so the Watch "times" a set and never "counts" it.
public enum SensorNoticeCopy {
    public static func resolve(
        cameraError: String?,
        sensorMode: SensorMode?,
        cameraDisabledForSession: Bool = false
    ) -> (title: String, detail: String, isDegraded: Bool)? {
        let watch = sensorMode == .watchOnly
        if cameraDisabledForSession {
            let detail = watch
                ? "Disabled for this session. Your Watch is timing for now."
                : "Disabled for this session. Turn it back on anytime below."
            return ("Camera off", detail, false)
        }
        if let cameraError, !cameraError.isEmpty {
            let denied = cameraError == VisionPipelineError.cameraPermissionDenied.errorDescription
            let detail = denied
                ? (watch ? "Turn the camera on in System Settings."
                    : "Turn the camera on in System Settings, or wear your Apple Watch.")
                : (watch ? "No camera found. Connect one to resume counting."
                    : "No camera found. Connect one, or wear your Apple Watch.")
            return ("Camera off", detail, !watch)
        }
        switch sensorMode {
        case .watchOnly?: return ("Watch only", "Can't see you. Your Watch is timing for now.", false)
        case .poseOnly?: return ("Camera only", "No Watch, so the camera is counting this set.", false)
        case .degradedUnavailable?: return ("Sensors on standby", "Step into view or wear your Apple Watch.", true)
        default: return nil
        }
    }
}
