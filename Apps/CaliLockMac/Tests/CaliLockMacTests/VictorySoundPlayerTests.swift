import CaliLockMacKit
import Foundation
import Testing

/// Never calls `play()` on a player with a real asset: no audio may come out of the test run.
@Suite("Victory sound — CALI Bleeps asset, player and volume policy")
@MainActor
struct VictorySoundPlayerTests {
    @Test("The CALI Bleeps sound resolves from the bundle")
    func soundResolvesFromBundle() throws {
        let url = try #require(CaliMascotAssetLocator.victorySoundURL())
        #expect(url.lastPathComponent == "cali_bleeps.m4a")
        #expect(CaliMascotAssetLocator.victorySoundAssetId == "cali_bleeps")
    }

    @Test("Prepare loads the 3.84 s sound lazily without playing it")
    func preparesWithExpectedDuration() throws {
        let player = VictorySoundPlayer()
        #expect(player.duration == nil)
        #expect(!player.isPlaying)

        #expect(player.prepare())
        let duration = try #require(player.duration)
        #expect(abs(duration - 3.84) <= 0.05)
        #expect(!player.isPlaying)

        player.stop()
        #expect(!player.isPlaying)
    }

    @Test("A missing asset is a silent no-op")
    func missingAssetIsSilentNoOp() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cali_bleeps_missing_\(UUID().uuidString).m4a")

        for player in [VictorySoundPlayer(url: nil), VictorySoundPlayer(url: missingURL)] {
            #expect(!player.prepare())
            #expect(!player.play(volume: 0.5))
            #expect(player.duration == nil)
            #expect(!player.isPlaying)
            player.stop()
        }
    }

    @Test("Policy follows the coach audio settings at half the coach volume")
    func policyHonoursCoachSettings() throws {
        #expect(VictorySoundPolicy.relativeGain == 0.5)

        #expect(VictorySoundPolicy.playbackVolume(for: AudioCoachConfiguration(isEnabled: false)) == nil)
        #expect(VictorySoundPolicy.playbackVolume(for: AudioCoachConfiguration(volume: 0)) == nil)
        #expect(VictorySoundPolicy.playbackVolume(for: AudioCoachConfiguration(volume: -1)) == nil)

        let atDefault = try #require(VictorySoundPolicy.playbackVolume(for: .default))
        #expect(abs(atDefault - 0.45) < 1e-6)

        let clamped = try #require(VictorySoundPolicy.playbackVolume(for: AudioCoachConfiguration(volume: 2.0)))
        #expect(abs(clamped - 0.5) < 1e-6)
    }
}
