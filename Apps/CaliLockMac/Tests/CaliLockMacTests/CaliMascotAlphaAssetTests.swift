import AVFoundation
import CaliLockCore
@testable import CaliLockMacKit
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import Testing

@Suite("CALI clips — HEVC with alpha, frame-0 alpha posters and poster policy")
struct CaliMascotAlphaAssetTests {
    /// Every catalog exercise plus the victory celebration.
    private static func clipIDs() throws -> [String] {
        try CalisthenicsCatalog.loadBundled().exercises.map(\.id) + [CaliMascotAssetLocator.victoryAssetId]
    }

    @Test("Every catalog exercise and the victory resolve an HEVC-with-alpha (premultiplied) 16 fps .mov loop")
    func everyCatalogExerciseAndVictoryHasAlphaClip() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let ids = try Self.clipIDs()
        #expect(ids.count == catalog.exercises.count + 1)
        #expect(Set(ids).count == ids.count)
        let loopDurations: [Double] = [1.125, 1.25, 1.5]

        for id in ids {
            let url = try #require(CaliMascotAssetLocator.demoVideoURL(for: id), "missing clip for \(id)")
            #expect(url.lastPathComponent == "\(id).mov")

            let asset = AVURLAsset(url: url)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first, "\(id): no video track")
            let format = try #require(try await track.load(.formatDescriptions).first, "\(id): no format")
            let extensions = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]

            #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC, "\(id): not hvc1")
            #expect(
                (extensions[kCMFormatDescriptionExtension_ContainsAlphaChannel as String] as? Bool) == true,
                "\(id): no alpha channel"
            )
            #expect(
                (extensions[kCMFormatDescriptionExtension_AlphaChannelMode as String] as? String)
                    == (kCMFormatDescriptionAlphaChannelMode_PremultipliedAlpha as String),
                "\(id): alpha not premultiplied"
            )

            let frameRate = try await track.load(.nominalFrameRate)
            #expect(abs(Double(frameRate) - 16) < 0.01, "\(id): \(frameRate) fps")

            let seconds = try await asset.load(.duration).seconds
            #expect(loopDurations.contains { abs($0 - seconds) < 1e-6 }, "\(id): duration \(seconds) s")
        }
    }

    @Test("Posters are 600x600 transparent stills (clear ground, solid figure)")
    func postersAreTransparentFrameZeroStills() throws {
        let side = 600
        for id in try Self.clipIDs() {
            let url = try #require(CaliMascotAssetLocator.demoPosterImageURL(for: id), "missing poster for \(id)")
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))

            let opaqueInfos: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
            #expect(!opaqueInfos.contains(image.alphaInfo), "\(id): poster has no alpha")
            #expect(image.width == side && image.height == side, "\(id): \(image.width)x\(image.height)")

            // Row 0 of the bitmap is the top of the image, so byte 3 is the alpha of pixel (0, 0).
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(
                    data: raw.baseAddress,
                    width: side,
                    height: side,
                    bitsPerComponent: 8,
                    bytesPerRow: side * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.setBlendMode(.copy)
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            #expect(drew)
            #expect(pixels[3] == 0, "\(id): corner is not transparent")

            var opaque = 0
            for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] >= 250 {
                opaque += 1
            }
            #expect(Double(opaque) / Double(side * side) >= 0.10, "\(id): only \(opaque) opaque pixels")
        }
    }

    @Test("No legacy opaque .mp4 clip is bundled anywhere under Mascot/")
    func noLegacyOpaqueMP4sBundled() throws {
        let ids = try Self.clipIDs()
        for id in ids {
            #expect(CaliMascotAssetLocator.demoVideoURL(for: id)?.pathExtension == "mov", "\(id)")
        }

        let posterURL = try #require(CaliMascotAssetLocator.demoPosterImageURL(for: ids[0]))
        let mascotRoot = posterURL.deletingLastPathComponent().deletingLastPathComponent()
        let enumerator = try #require(FileManager.default.enumerator(at: mascotRoot, includingPropertiesForKeys: nil))
        var movCount = 0
        var mp4Files: [String] = []
        for case let file as URL in enumerator {
            switch file.pathExtension.lowercased() {
            case "mp4": mp4Files.append(file.lastPathComponent)
            case "mov": movCount += 1
            default: break
            }
        }
        #expect(mp4Files.isEmpty, "legacy clips still bundled: \(mp4Files)")
        #expect(movCount == ids.count)
    }

    @Test("Every clip has stage metrics measured from its shipped assets (demo_metadata.json)")
    func everyClipHasStageMetrics() throws {
        for id in try Self.clipIDs() {
            let metrics = try #require(CaliMascotAssetLocator.stageMetrics[id], "\(id)")
            #expect(metrics.topInk < (metrics.ground ?? CaliMascotAssetLocator.standingGroundLine), "\(id)")
            #expect((0.3...0.7).contains(metrics.inkCentre), "\(id)")
        }
    }

    @Test("Poster stays up until its own clip is on screen")
    func posterPolicy() throws {
        let clipA = URL(fileURLWithPath: "/tmp/squat_box_t1.mov")
        let clipB = URL(fileURLWithPath: "/tmp/victory_celebrate.mov")

        #expect(CaliMascotPosterPolicy.showsPoster(revealedVideoURL: nil, currentVideoURL: nil))
        #expect(CaliMascotPosterPolicy.showsPoster(revealedVideoURL: nil, currentVideoURL: clipA))
        #expect(!CaliMascotPosterPolicy.showsPoster(revealedVideoURL: clipA, currentVideoURL: clipA))
        #expect(CaliMascotPosterPolicy.showsPoster(revealedVideoURL: clipA, currentVideoURL: clipB))
        #expect(CaliMascotPosterPolicy.showsPoster(revealedVideoURL: clipA, currentVideoURL: nil))
    }
}
