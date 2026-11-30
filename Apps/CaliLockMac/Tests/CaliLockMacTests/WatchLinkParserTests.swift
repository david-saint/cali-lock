import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

@Suite("Mac side of the watch session link")
struct WatchLinkParserTests {
    @Test("Samples and commands interleave in stream order; cues from the watch are dropped")
    func mixedStream() throws {
        var parser = WatchPacketLineParser()
        let sample = WatchTelemetrySample(timestamp: 1, heartRateBPM: 120, restingHeartRateBPM: 60, wristAccelRMS: 0.3, activeKcal: 2)
        let command = WatchSessionCommand.choose(.floor, at: 2)
        let cue = WatchSessionCue(stage: .work, sessionTitle: "Reset", sentAt: 3)

        var stream = try JSONEncoder().encode(sample)
        stream.append(0x0A)
        stream.append(try WatchLinkCodec.encodeLine(command))
        stream.append(try WatchLinkCodec.encodeLine(cue))
        stream.append(Data(#"{"kind":"reboot"}"#.utf8 + [0x0A]))

        let cut = stream.count / 3
        var messages = parser.appendMessages(stream.prefix(cut))
        messages += parser.appendMessages(stream.dropFirst(cut))

        #expect(messages == [.sample(sample), .command(command)])
        #expect(parser.decodedPacketCount == 1)
        #expect(parser.decodedCommandCount == 1)
        #expect(parser.droppedPacketCount == 2)
    }

    @Test("The sample-only API still returns just samples when commands arrive")
    func sampleAPIUnchanged() throws {
        var parser = WatchPacketLineParser()
        let sample = WatchTelemetrySample(timestamp: 5, heartRateBPM: 99, restingHeartRateBPM: nil, wristAccelRMS: 0.1, activeKcal: 1)
        var stream = try WatchLinkCodec.encodeLine(WatchSessionCommand.snooze(at: 4))
        stream.append(try JSONEncoder().encode(sample))
        stream.append(0x0A)
        #expect(parser.append(stream) == [sample])
        #expect(parser.decodedCommandCount == 1)
    }

    @Test("A receiver without a connected watch drops cues instead of queueing them")
    func sendWithoutWatch() {
        let receiver = WatchLANReceiver()
        receiver.send(cue: WatchSessionCue(stage: .headsUp, sessionTitle: "Reset", secondsRemaining: 120, phaseDurationSeconds: 120, sentAt: 1))
        receiver.setCommandHandler { _ in }
        #expect(receiver.sentCueCount == 0)
        receiver.stop()
    }
}
