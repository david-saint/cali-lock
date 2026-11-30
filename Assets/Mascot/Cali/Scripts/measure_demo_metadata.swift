// measure_demo_metadata.swift — measures the shipped demo clips + posters for the lock screen's stage layout and
// writes Apps/CaliLockMac/Resources/Mascot/demo_metadata.json (read once by CaliMascotAssetLocator).
//
// Per clip in demo_clips.json, in poster space (0 = left/top, 1 = right/bottom):
//   topInk     top of CALI's ink (alpha > 8) in the frame's right 68 % over the poster and every decoded frame,
//              rounded down to 0.01: the most of the square the stage-mode pill can cover.
//   inkCentre  horizontal centre of the visible ink (premultiplied brightest channel > 25, props included) over the
//              loop, to 0.001: the rest ring centres on it.
//   ground     mat clips only: the poster's mat front edge (lowest row with alpha > 128) minus 0.03, to 0.001, so the
//              floor light centres under the mat. Standing clips use the app's standing ground line.
//
// Usage (from the repo root; build the binary outside the repo):
//   mkdir -p "$TMPDIR/cali_measure" && \
//   swiftc -O -parse-as-library -o "$TMPDIR/cali_measure/measure_demo_metadata" Assets/Mascot/Cali/Scripts/measure_demo_metadata.swift && \
//   "$TMPDIR/cali_measure/measure_demo_metadata" Apps/CaliLockMac/Resources/Mascot/Demos Apps/CaliLockMac/Resources/Mascot/demo_metadata.json
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

struct DemoClips: Decodable {
    struct Clip: Decodable { let mat: Bool }
    let clips: [String: Clip]
}

/// Premultiplied RGBA bytes of `image` drawn into a square sRGB buffer.
func rgba(_ image: CGImage, side: Int) -> [UInt8] {
    var buf = [UInt8](repeating: 0, count: side * side * 4)
    buf.withUnsafeMutableBytes { raw in
        let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    return buf
}

func decodedFrames(_ url: URL) async throws -> [CGImage] {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let duration = try await asset.load(.duration)
    let count = Int((duration.seconds * 16).rounded())
    var frames: [CGImage] = []
    for index in 0..<count {
        frames.append(try await generator.image(at: CMTime(value: CMTimeValue(index), timescale: 16)).image)
    }
    return frames
}

@main
struct MeasureDemoMetadata {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { fatalError("usage: measure_demo_metadata <Demos dir> <output demo_metadata.json>") }
        let demos = URL(fileURLWithPath: args[1], isDirectory: true)
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let manifest = try JSONDecoder().decode(DemoClips.self, from: Data(contentsOf: scripts.appendingPathComponent("demo_clips.json")))
        var lines: [String] = []
        for (id, clip) in manifest.clips.sorted(by: { $0.key < $1.key }) {
            guard let source = CGImageSourceCreateWithURL(demos.appendingPathComponent("\(id).png") as CFURL, nil),
                  let posterImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("\(id): no poster") }
            let side = posterImage.width
            let poster = rgba(posterImage, side: side)
            let frames = [poster] + (try await decodedFrames(demos.appendingPathComponent("\(id).mov"))).map { rgba($0, side: side) }

            var top = side, minX = side, maxX = -1
            for frame in frames {
                for y in 0..<side {
                    for x in 0..<side {
                        let o = (y * side + x) * 4
                        if x >= side * 32 / 100, frame[o + 3] > 8 { top = min(top, y) }
                        if max(frame[o], frame[o + 1], frame[o + 2]) > 25 { minX = min(minX, x); maxX = max(maxX, x) }
                    }
                }
            }
            let s = Double(side)
            var fields = [
                String(format: "\"topInk\": %.2f", (Double(top) / s * 100).rounded(.down) / 100),
                String(format: "\"inkCentre\": %.3f", Double(minX + maxX + 1) / 2 / s),
            ]
            if clip.mat {
                let edge = (0..<side).last { y in (0..<side).contains { poster[(y * side + $0) * 4 + 3] > 128 } } ?? side
                fields.append(String(format: "\"ground\": %.3f", Double(edge) / s - 0.03))
            }
            lines.append("  \"\(id)\": {\(fields.joined(separator: ", "))}")
            print(lines[lines.count - 1])
        }
        try ("{\n" + lines.joined(separator: ",\n") + "\n}\n").write(toFile: args[2], atomically: true, encoding: .utf8)
    }
}
