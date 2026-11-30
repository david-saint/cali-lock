import Foundation

// MARK: - Mac → Watch: session cue

/// What the Mac's lock session is doing right now, pushed to the watch over the paired TLS-PSK LAN link so the
/// watch can show the same session: the heads-up, the current station and rep count, rest, and the verified finish.
///
/// Sent on every state change, then re-sent at least every 5 seconds (at most once a second) while a phase
/// runs; the watch counts down locally between cues and treats a cue older than 15 seconds as stale. Every
/// field the watch needs to draw a screen is in one cue, so a dropped cue is repaired by the next one.
public struct WatchSessionCue: Codable, Sendable, Equatable {
    /// The lock session stage.
    public enum Stage: String, Codable, Sendable, Equatable, CaseIterable {
        /// No lock pending or running.
        case idle
        /// The two-minute warning before a lock; `secondsRemaining` counts down to the lock.
        case headsUp
        /// A work interval.
        case work
        /// A rest interval; `nextExercise*` names the station that follows.
        case rest
        /// The verified finish; the summary fields are filled.
        case finish
    }

    public var stage: Stage
    /// Short session title, e.g. "Ignition · 5 min".
    public var sessionTitle: String
    /// Seconds left in the running phase (heads-up, work or rest).
    public var secondsRemaining: Double
    /// Planned length of the running phase, for the edge clock.
    public var phaseDurationSeconds: Double
    /// Catalogue ID of the current exercise (`ExerciseSpec.id`).
    public var exerciseID: String?
    public var exerciseName: String?
    /// 1-based station number and station count.
    public var stationIndex: Int
    public var stationCount: Int
    /// Reps counted by the Mac's camera so far, and the target, for rep stations.
    public var repCount: Int?
    public var repTarget: Int?
    /// Valid hold seconds so far, for isometric stations.
    public var holdSeconds: Double?
    /// The station after this one (rest screens preview it).
    public var nextExerciseID: String?
    public var nextExerciseName: String?
    /// One coach line, already chosen by the Mac.
    public var coachLine: String?
    /// Whether the Mac's camera is verifying. When `false`, the watch counts cadence itself.
    public var isCameraActive: Bool
    /// Finish summary.
    public var verifiedPercent: Int?
    public var totalReps: Int?
    public var sessionSeconds: Double?
    public var dayNumber: Int?
    /// When the next reset is due, as seconds since 1970.
    public var nextResetAt: TimeInterval?
    /// When the Mac sent the cue, as seconds since 1970.
    public var sentAt: TimeInterval

    public init(
        stage: Stage,
        sessionTitle: String,
        secondsRemaining: Double = 0,
        phaseDurationSeconds: Double = 0,
        exerciseID: String? = nil,
        exerciseName: String? = nil,
        stationIndex: Int = 0,
        stationCount: Int = 0,
        repCount: Int? = nil,
        repTarget: Int? = nil,
        holdSeconds: Double? = nil,
        nextExerciseID: String? = nil,
        nextExerciseName: String? = nil,
        coachLine: String? = nil,
        isCameraActive: Bool = true,
        verifiedPercent: Int? = nil,
        totalReps: Int? = nil,
        sessionSeconds: Double? = nil,
        dayNumber: Int? = nil,
        nextResetAt: TimeInterval? = nil,
        sentAt: TimeInterval
    ) {
        self.stage = stage
        self.sessionTitle = sessionTitle
        self.secondsRemaining = secondsRemaining
        self.phaseDurationSeconds = phaseDurationSeconds
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.stationIndex = stationIndex
        self.stationCount = stationCount
        self.repCount = repCount
        self.repTarget = repTarget
        self.holdSeconds = holdSeconds
        self.nextExerciseID = nextExerciseID
        self.nextExerciseName = nextExerciseName
        self.coachLine = coachLine
        self.isCameraActive = isCameraActive
        self.verifiedPercent = verifiedPercent
        self.totalReps = totalReps
        self.sessionSeconds = sessionSeconds
        self.dayNumber = dayNumber
        self.nextResetAt = nextResetAt
        self.sentAt = sentAt
    }

    /// Fraction of the running phase already elapsed (`0...1`), for the edge clock.
    public var phaseProgress: Double {
        guard phaseDurationSeconds > 0, phaseDurationSeconds.isFinite, secondsRemaining.isFinite else { return 0 }
        return min(1, max(0, 1 - secondsRemaining / phaseDurationSeconds))
    }

    /// Checks the cue is safe to display: finite numbers, sane counts, bounded strings.
    public func validated() throws -> WatchSessionCue {
        let numbers: [(String, Double?)] = [
            ("secondsRemaining", secondsRemaining),
            ("phaseDurationSeconds", phaseDurationSeconds),
            ("holdSeconds", holdSeconds),
            ("sessionSeconds", sessionSeconds),
            ("nextResetAt", nextResetAt),
            ("sentAt", sentAt)
        ]
        for (name, value) in numbers {
            if let value, !value.isFinite || value < 0 {
                throw WatchLinkError.invalidField(name)
            }
        }
        let counts: [(String, Int?)] = [
            ("stationIndex", stationIndex), ("stationCount", stationCount), ("repCount", repCount),
            ("repTarget", repTarget), ("totalReps", totalReps), ("dayNumber", dayNumber)
        ]
        for (name, value) in counts {
            if let value, value < 0 || value > 10_000 {
                throw WatchLinkError.invalidField(name)
            }
        }
        if let verifiedPercent, !(0...100).contains(verifiedPercent) {
            throw WatchLinkError.invalidField("verifiedPercent")
        }
        if stationCount > 0, stationIndex > stationCount {
            throw WatchLinkError.invalidField("stationIndex")
        }
        let strings: [(String, String?)] = [
            ("sessionTitle", sessionTitle), ("exerciseID", exerciseID), ("exerciseName", exerciseName),
            ("nextExerciseID", nextExerciseID), ("nextExerciseName", nextExerciseName), ("coachLine", coachLine)
        ]
        for (name, value) in strings {
            if let value, value.count > WatchLinkCodec.maxStringLength {
                throw WatchLinkError.invalidField(name)
            }
        }
        return self
    }
}

// MARK: - Watch → Mac: session command

/// How the user chose to move for this reset.
public enum WatchSessionChoice: String, Codable, Sendable, Equatable, CaseIterable {
    /// Floor circuit (dead bug, bridge, bird-dog…).
    case floor
    /// Quiet standing circuit (hinge, squat, march…).
    case standingQuiet
    /// Active recovery: gentle mobility that still unlocks.
    case gentle
}

/// An action the user took on the watch, sent to the Mac over the same paired link.
public struct WatchSessionCommand: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable, Equatable {
        /// Start the reset now with `choice`.
        case choose
        /// Use one of the day's snoozes.
        case snooze
    }

    public var action: Action
    public var choice: WatchSessionChoice?
    /// When the user acted, as seconds since 1970.
    public var issuedAt: TimeInterval

    public init(action: Action, choice: WatchSessionChoice? = nil, issuedAt: TimeInterval) {
        self.action = action
        self.choice = choice
        self.issuedAt = issuedAt
    }

    public static func choose(_ choice: WatchSessionChoice, at time: TimeInterval) -> WatchSessionCommand {
        WatchSessionCommand(action: .choose, choice: choice, issuedAt: time)
    }

    public static func snooze(at time: TimeInterval) -> WatchSessionCommand {
        WatchSessionCommand(action: .snooze, issuedAt: time)
    }
}

// MARK: - Framing

/// Errors from encoding or decoding link messages.
public enum WatchLinkError: Error, Sendable, Equatable, LocalizedError {
    case invalidField(String)
    case lineTooLong(Int)
    case unknownKind(String)

    public var errorDescription: String? {
        switch self {
        case .invalidField(let field): "Link message field \(field) is out of range."
        case .lineTooLong(let bytes): "Link message is \(bytes) bytes, over the line limit."
        case .unknownKind(let kind): "Unknown link message kind \(kind)."
        }
    }
}

/// One decoded line on the link.
public enum WatchLinkMessage: Sendable, Equatable {
    /// Watch → Mac biometrics (legacy lines without a `kind` key).
    case sample(WatchTelemetrySample)
    /// Watch → Mac user action.
    case command(WatchSessionCommand)
    /// Mac → watch session state.
    case cue(WatchSessionCue)
}

/// Newline-delimited JSON framing for the link. Telemetry samples keep their original shape (no `kind` key) so
/// existing Mac builds still read them; cues and commands are wrapped as `{"kind": "cue", "cue": {...}}` and
/// `{"kind": "command", "command": {...}}`.
public enum WatchLinkCodec {
    public static let maxLineBytes = 16_384
    public static let maxStringLength = 160

    private struct CueEnvelope: Codable { let kind: String; let cue: WatchSessionCue }
    private struct CommandEnvelope: Codable { let kind: String; let command: WatchSessionCommand }
    private struct KindProbe: Decodable { let kind: String? }

    public static func encodeLine(_ cue: WatchSessionCue) throws -> Data {
        try line(for: CueEnvelope(kind: "cue", cue: try cue.validated()))
    }

    public static func encodeLine(_ command: WatchSessionCommand) throws -> Data {
        guard command.issuedAt.isFinite, command.issuedAt >= 0 else { throw WatchLinkError.invalidField("issuedAt") }
        if command.action == .choose, command.choice == nil { throw WatchLinkError.invalidField("choice") }
        return try line(for: CommandEnvelope(kind: "command", command: command))
    }

    /// Decodes one line (without its `\n`). Returns `nil` for blank lines.
    public static func decodeLine(_ data: Data) throws -> WatchLinkMessage? {
        guard data.contains(where: { !($0 == 0x20 || $0 == 0x09 || $0 == 0x0D || $0 == 0x0A) }) else { return nil }
        guard data.count <= maxLineBytes else { throw WatchLinkError.lineTooLong(data.count) }
        let decoder = JSONDecoder()
        let probe = try decoder.decode(KindProbe.self, from: data)
        switch probe.kind {
        case nil:
            let sample = try decoder.decode(WatchTelemetrySample.self, from: data)
            guard sample.timestamp.isFinite, sample.heartRateBPM.isFinite, sample.wristAccelRMS.isFinite,
                  sample.activeKcal.isFinite else { throw WatchLinkError.invalidField("sample") }
            return .sample(sample)
        case "cue":
            return .cue(try decoder.decode(CueEnvelope.self, from: data).cue.validated())
        case "command":
            let command = try decoder.decode(CommandEnvelope.self, from: data).command
            guard command.issuedAt.isFinite, command.issuedAt >= 0 else { throw WatchLinkError.invalidField("issuedAt") }
            if command.action == .choose, command.choice == nil { throw WatchLinkError.invalidField("choice") }
            return .command(command)
        case .some(let other):
            throw WatchLinkError.unknownKind(other)
        }
    }

    private static func line<T: Encodable>(for value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(value)
        data.append(0x0A)
        guard data.count <= maxLineBytes else { throw WatchLinkError.lineTooLong(data.count) }
        return data
    }
}

/// Splits a TCP byte stream into `\n`-terminated lines, tolerating arbitrary chunking, CRLF and runaway lines.
public struct WatchLinkLineBuffer: Sendable, Equatable {
    public let maxLineBytes: Int
    public private(set) var droppedLineCount = 0
    private var buffer = Data()
    private var discarding = false

    public init(maxLineBytes: Int = WatchLinkCodec.maxLineBytes) {
        self.maxLineBytes = max(64, maxLineBytes)
    }

    /// Appends a chunk and returns every complete line in it (without terminators).
    public mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = []
        var cursor = chunk.startIndex
        while cursor < chunk.endIndex {
            guard let newline = chunk[cursor...].firstIndex(of: 0x0A) else {
                let rest = chunk[cursor...]
                if discarding { return lines }
                if buffer.count + rest.count > maxLineBytes {
                    buffer.removeAll(keepingCapacity: true)
                    discarding = true
                    droppedLineCount += 1
                } else {
                    buffer.append(rest)
                }
                return lines
            }
            let segment = chunk[cursor..<newline]
            cursor = chunk.index(after: newline)
            if discarding {
                discarding = false
                continue
            }
            if buffer.count + segment.count > maxLineBytes {
                buffer.removeAll(keepingCapacity: true)
                droppedLineCount += 1
                continue
            }
            var line = buffer
            line.append(segment)
            buffer.removeAll(keepingCapacity: true)
            if line.last == 0x0D { line.removeLast() }
            lines.append(line)
        }
        return lines
    }

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
        discarding = false
        droppedLineCount = 0
    }
}
