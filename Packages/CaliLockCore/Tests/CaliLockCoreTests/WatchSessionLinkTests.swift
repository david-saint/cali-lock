@testable import CaliLockCore
import Foundation
import Testing

@Suite("Watch session link: cues, commands and framing")
struct WatchSessionLinkTests {
    private func workCue() -> WatchSessionCue {
        WatchSessionCue(
            stage: .work,
            sessionTitle: "Ignition · 5 min",
            secondsRemaining: 13,
            phaseDurationSeconds: 30,
            exerciseID: "squat_box_t1",
            exerciseName: "Box squat",
            stationIndex: 2,
            stationCount: 5,
            repCount: 7,
            repTarget: 10,
            nextExerciseID: "hinge_standing_t1",
            nextExerciseName: "Hip hinge",
            coachLine: "Sit back until you tap the seat.",
            sentAt: 1_796_000_000
        )
    }

    @Test("A cue round-trips through a framed line and keeps every field")
    func cueRoundTrip() throws {
        let cue = workCue()
        let line = try WatchLinkCodec.encodeLine(cue)
        #expect(line.last == 0x0A)
        let decoded = try WatchLinkCodec.decodeLine(line.dropLast())
        #expect(decoded == .cue(cue))
        #expect(abs(cue.phaseProgress - 17.0 / 30.0) < 1e-9)
    }

    @Test("A choose command round-trips; a choose without a choice is rejected both ways")
    func commandRoundTrip() throws {
        let command = WatchSessionCommand.choose(.standingQuiet, at: 100)
        let decoded = try WatchLinkCodec.decodeLine(try WatchLinkCodec.encodeLine(command).dropLast())
        #expect(decoded == .command(command))

        let bad = WatchSessionCommand(action: .choose, choice: nil, issuedAt: 1)
        #expect(throws: WatchLinkError.invalidField("choice")) { try WatchLinkCodec.encodeLine(bad) }
        let raw = Data(#"{"kind":"command","command":{"action":"choose","issuedAt":1}}"#.utf8)
        #expect(throws: WatchLinkError.invalidField("choice")) { try WatchLinkCodec.decodeLine(raw) }
    }

    @Test("Legacy telemetry lines without a kind still decode as samples")
    func legacySample() throws {
        let sample = WatchTelemetrySample(timestamp: 5, heartRateBPM: 118, restingHeartRateBPM: 64, wristAccelRMS: 0.3, activeKcal: 12)
        let data = try JSONEncoder().encode(sample)
        #expect(try WatchLinkCodec.decodeLine(data) == .sample(sample))
    }

    @Test("Unknown kinds, blank lines and out-of-range cues are handled safely")
    func rejections() throws {
        #expect(throws: WatchLinkError.unknownKind("reboot")) {
            try WatchLinkCodec.decodeLine(Data(#"{"kind":"reboot"}"#.utf8))
        }
        #expect(try WatchLinkCodec.decodeLine(Data(" \r".utf8)) == nil)

        var cue = workCue()
        cue.verifiedPercent = 140
        #expect(throws: WatchLinkError.invalidField("verifiedPercent")) { try WatchLinkCodec.encodeLine(cue) }
        cue = workCue()
        cue.secondsRemaining = -.infinity
        #expect(throws: WatchLinkError.invalidField("secondsRemaining")) { try WatchLinkCodec.encodeLine(cue) }
        cue = workCue()
        cue.stationIndex = 9
        #expect(throws: WatchLinkError.invalidField("stationIndex")) { try WatchLinkCodec.encodeLine(cue) }
        cue = workCue()
        cue.coachLine = String(repeating: "a", count: 400)
        #expect(throws: WatchLinkError.invalidField("coachLine")) { try WatchLinkCodec.encodeLine(cue) }
    }

    @Test("Line buffer reassembles split chunks, strips CRLF and drops runaway lines")
    func lineBuffer() {
        var buffer = WatchLinkLineBuffer(maxLineBytes: 64)
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\r\nde\n".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(buffer.append(Data(repeating: 0x41, count: 100)).isEmpty)
        #expect(buffer.droppedLineCount == 1)
        #expect(buffer.append(Data("tail\nok\n".utf8)) == [Data("ok".utf8)])
    }

    @Test("Phase progress is 0 for missing or bad durations and clamps to 1")
    func progressEdges() {
        var cue = workCue()
        cue.phaseDurationSeconds = 0
        #expect(cue.phaseProgress == 0)
        cue.phaseDurationSeconds = 10
        cue.secondsRemaining = 0
        #expect(cue.phaseProgress == 1)
        cue.secondsRemaining = 20
        #expect(cue.phaseProgress == 0)
    }
}
