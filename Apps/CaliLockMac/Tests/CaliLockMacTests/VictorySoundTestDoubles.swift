import CaliLockMacKit
import Foundation

/// Silent `VictorySoundPlaying` double that records every call (shared by the coordinator fixtures).
@MainActor
final class MockVictorySoundPlayer: VictorySoundPlaying {
    private(set) var prepareCount = 0
    private(set) var playedVolumes: [Float] = []
    private(set) var stopCount = 0

    init() {}

    @discardableResult
    func prepare() -> Bool {
        prepareCount += 1
        return true
    }

    @discardableResult
    func play(volume: Float) -> Bool {
        playedVolumes.append(volume)
        return true
    }

    func stop() {
        stopCount += 1
    }
}
