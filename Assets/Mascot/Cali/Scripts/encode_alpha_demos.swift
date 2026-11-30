// encode_alpha_demos.swift — re-encodes CALI's demo clips as HEVC-with-alpha `.mov` + alpha PNG posters.
//
// Input:  the preserved raw Cycles RGBA frames (transparent film + shadow catcher) written by
//         generate_32_exercise_demos.py into Assets/Mascot/Cali/Renders/frames/raw_rgba_demos/<id>/raw_NN.png
//         (gitignored, one folder per clip: the 32 catalog exercises + victory_celebrate). Read only.
// Output: <Demos>/<id>.mov  HEVC with alpha (hvc1, premultiplied), 600x600, 16 fps, BT.709 primaries/matrix,
//                           sRGB transfer, exact 1.125 / 1.25 / 1.5 s loop.
//         <Demos>/<id>.png  poster = playback frame 0 from the same buffer, straight-alpha sRGB RGBA, so the
//                           poster and the first decoded video frame are the same pixels (no ghosting under alpha).
//
// Pipeline: ImageIO read -> premultiplied BGRA (sRGB, premultipliedFirst | byteOrder32Little, copy blend, so junk RGB
// under alpha 0 is zeroed) -> alpha-aware edge feather (shadows fade before the frame edge, the opaque figure is
// protected except in the top band) -> the clip's playback loop from demo_clips.json (shared with
// generate_32_exercise_demos.py) -> AVAssetWriter .mov hevcWithAlpha -> self-check of every output (fails loudly)
// -> lossless PIL recompression of the posters (generate_32_exercise_demos.py --mode optimize_posters).
//
// Do NOT use ffmpeg for these clips: its colour tags either break HEVC-alpha decode or shift colours (verified).
//
// Usage (from the repo root; build the binary outside the repo):
//   mkdir -p "$TMPDIR/cali_encode" && \
//   swiftc -O -parse-as-library -o "$TMPDIR/cali_encode/encode_alpha_demos" Assets/Mascot/Cali/Scripts/encode_alpha_demos.swift && \
//   "$TMPDIR/cali_encode/encode_alpha_demos" Assets/Mascot/Cali/Renders/frames/raw_rgba_demos \
//       Apps/CaliLockMac/Resources/Mascot/Demos 0.55 0.75 [id,id,...]
//
//   arg 1  raw_rgba_demos directory (one sub-folder of raw_NN.png per clip id)
//   arg 2  output Demos directory (overwrites <id>.mov and <id>.png)
//   arg 3  AVVideoQualityKey for colour (default 0.55)
//   arg 4  kVTCompressionPropertyKey_TargetQualityForAlpha (default 0.75)
//   arg 5  optional comma-separated clip ids to restrict the run
//
// Takes about 10 s for all 33 clips. Deprecation warnings from newer SDKs are expected and harmless.
// Afterwards re-measure the stage metadata the app reads (see measure_demo_metadata.swift).
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

let side = 600
let fps: Int32 = 16
let featherPx: Float = 30

/// `demo_clips.json` (next to this script, shared with generate_32_exercise_demos.py): each clip's loop, and each
/// loop's playback order over the raw frames. Every loop starts at raw_00, so the poster is the first decoded frame.
struct DemoClips: Decodable {
    struct Clip: Decodable { let loop: String }
    let loops: [String: [Int]]
    let clips: [String: Clip]

    func playback(for id: String) -> [Int] {
        guard let loop = clips[id]?.loop, let seq = loops[loop] else { fatalError("\(id): not in demo_clips.json") }
        precondition(seq.first == 0, "\(loop): playback must start at raw_00")
        return seq
    }
}

func smoothstep(_ t: Float) -> Float { let c = min(max(t, 0), 1); return c * c * (3 - 2 * c) }

let edgeRamp: [Float] = (0..<side).map { i in
    smoothstep(min(Float(i), Float(side - 1 - i)) / featherPx)
}

/// Loads a raw RGBA PNG into premultiplied BGRA (sRGB) and applies an alpha-aware edge feather:
/// fully opaque figure/prop pixels (a >= 250) are protected, shadow-catcher pixels fade out at the frame edge.
func loadFeatheredPremultipliedBGRA(_ url: URL) throws -> [UInt8] {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw NSError(domain: "load", code: 1) }
    precondition(image.width == side && image.height == side, "unexpected size \(image.width)x\(image.height)")
    var buf = [UInt8](repeating: 0, count: side * side * 4)
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    buf.withUnsafeMutableBytes { raw in
        let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    for y in 0..<side {
        let ey = edgeRamp[y]
        for x in 0..<side {
            let o = (y * side + x) * 4
            let a = Float(buf[o + 3]) / 255
            let edge = ey * edgeRamp[x]
            if edge >= 1 { continue }
            // Opaque figure/prop pixels keep full alpha on the left/right/bottom bands; the top band fades
            // everything (heads that touch the top edge in squat_bodyweight_t2 etc. dissolve, as today).
            let protect = y < Int(featherPx) ? 0 : smoothstep((a - 200.0 / 255.0) / (50.0 / 255.0))
            let f = edge + (1 - edge) * protect
            for c in 0..<4 { buf[o + c] = UInt8((Float(buf[o + c]) * f).rounded()) }
        }
    }
    return buf
}

func writePosterPNG(_ bgra: [UInt8], to url: URL) throws {
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    let provider = CGDataProvider(data: Data(bgra) as CFData)!
    let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "poster", code: 1)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "poster", code: 2) }
}

func encodeMovie(frames: [[UInt8]], to url: URL, quality: Float, alphaQuality: Float) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha,
        AVVideoWidthKey: side,
        AVVideoHeightKey: side,
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoQualityKey: quality,
            kVTCompressionPropertyKey_TargetQualityForAlpha as String: alphaQuality,
            kVTCompressionPropertyKey_AlphaChannelMode as String: kVTAlphaChannelMode_PremultipliedAlpha as String,
            AVVideoExpectedSourceFrameRateKey: Int(fps),
        ] as [String: Any],
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    input.mediaTimeScale = 1600
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: side,
        kCVPixelBufferHeightKey as String: side,
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? NSError(domain: "writer", code: 1) }
    writer.startSession(atSourceTime: .zero)
    for (i, bytes) in frames.enumerated() {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let pb else { throw NSError(domain: "pool", code: 1) }
        CVPixelBufferLockBaseAddress(pb, [])
        let dst = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        bytes.withUnsafeBytes { src in
            for y in 0..<side { memcpy(dst + y * bpr, src.baseAddress! + y * side * 4, side * 4) }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        CVBufferSetAttachment(pb, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)) else {
            throw writer.error ?? NSError(domain: "append", code: i)
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: fps))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? NSError(domain: "finish", code: 1) }
}

/// Fails loudly unless AVFoundation sees an hvc1 track with alpha, premultiplied, BT.709/sRGB tags and the exact frame count.
func verifyMovie(_ url: URL, expectedFrames: Int) async throws {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first,
          let fd = try await track.load(.formatDescriptions).first else { fatalError("\(url.lastPathComponent): no video track") }
    let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
    precondition(CMFormatDescriptionGetMediaSubType(fd) == kCMVideoCodecType_HEVC, "not hvc1")
    precondition((ext[kCMFormatDescriptionExtension_ContainsAlphaChannel as String] as? Bool) == true, "no alpha")
    precondition((ext[kCMFormatDescriptionExtension_AlphaChannelMode as String] as? String)
                 == (kCMFormatDescriptionAlphaChannelMode_PremultipliedAlpha as String), "not premultiplied")
    precondition((ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String)
                 == (kCMFormatDescriptionTransferFunction_sRGB as String), "transfer not sRGB")
    let duration = try await asset.load(.duration)
    precondition(duration == CMTime(value: CMTimeValue(expectedFrames), timescale: fps), "duration \(duration.seconds)")
}

@main
struct EncodeAlphaDemos {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            fatalError("usage: encode_alpha_demos <raw_rgba_demos dir> <output Demos dir> [quality=0.55] [alphaQuality=0.75] [id,id,...]")
        }
        let rawRoot = URL(fileURLWithPath: args[1], isDirectory: true)
        let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
        let quality = args.count > 3 ? Float(args[3])! : 0.55
        let alphaQuality = args.count > 4 ? Float(args[4])! : 0.75
        let only: Set<String>? = args.count > 5 ? Set(args[5].split(separator: ",").map(String.init)) : nil
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let ids = try FileManager.default.contentsOfDirectory(atPath: rawRoot.path)
            .filter { (try? rawRoot.appendingPathComponent($0).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { only == nil || only!.contains($0) }
            .sorted()
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let manifest = try JSONDecoder().decode(DemoClips.self, from: Data(contentsOf: scripts.appendingPathComponent("demo_clips.json")))
        precondition(!ids.isEmpty, "no clip folders under \(rawRoot.path)")
        var posters: [String] = []
        for id in ids {
            let dir = rawRoot.appendingPathComponent(id, isDirectory: true)
            let rawNames = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.hasPrefix("raw_") && $0.hasSuffix(".png") }.sorted()
            let seq = manifest.playback(for: id)
            // The loop indexes raw_00..raw_(n-1); a gap, stray or missing frame would silently shift it.
            let last = seq.max() ?? 0
            let expectedNames = (0...last).map { String(format: "raw_%02d.png", $0) }
            precondition(rawNames == expectedNames, "\(id): expected contiguous raw_00..raw_\(last)")
            let unique = try rawNames.map { try loadFeatheredPremultipliedBGRA(dir.appendingPathComponent($0)) }
            let movURL = outDir.appendingPathComponent("\(id).mov")
            try await encodeMovie(frames: seq.map { unique[$0] }, to: movURL, quality: quality, alphaQuality: alphaQuality)
            try await verifyMovie(movURL, expectedFrames: seq.count)
            let posterURL = outDir.appendingPathComponent("\(id).png")
            try writePosterPNG(unique[seq[0]], to: posterURL)
            posters.append(posterURL.path)
            let movBytes = (try FileManager.default.attributesOfItem(atPath: movURL.path)[.size] as? Int) ?? 0
            print("\(id): \(rawNames.count) unique -> \(seq.count)f @ \(fps)fps  mov \(movBytes / 1024) KB")
        }
        // ImageIO cannot write a tightly deflated PNG: recompress the posters losslessly (pixel-checked) with PIL.
        let optimizer = Process()
        optimizer.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        optimizer.arguments = ["python3", scripts.appendingPathComponent("generate_32_exercise_demos.py").path,
                               "--mode", "optimize_posters"] + posters
        try optimizer.run()
        optimizer.waitUntilExit()
        precondition(optimizer.terminationStatus == 0, "poster optimizer failed")
    }
}
