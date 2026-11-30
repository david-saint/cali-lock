import AppKit
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// MARK: - Helpers

/// sRGB components of a colour, compared with a small tolerance.
private struct RGBA: Equatable, CustomStringConvertible {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 8-bit sRGB channel values with an alpha fraction.
    static func hex(_ red: Int, _ green: Int, _ blue: Int, alpha: Double = 1) -> RGBA {
        RGBA(Double(red) / 255.0, Double(green) / 255.0, Double(blue) / 255.0, alpha)
    }

    static func == (lhs: RGBA, rhs: RGBA) -> Bool {
        let tolerance = 1e-4
        return abs(lhs.red - rhs.red) < tolerance
            && abs(lhs.green - rhs.green) < tolerance
            && abs(lhs.blue - rhs.blue) < tolerance
            && abs(lhs.alpha - rhs.alpha) < tolerance
    }

    var description: String {
        String(format: "rgba(%.2f, %.2f, %.2f, %.3f)", red * 255, green * 255, blue * 255, alpha)
    }
}

private func rgba(_ color: NSColor) -> RGBA? {
    guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
    return RGBA(
        Double(srgb.redComponent),
        Double(srgb.greenComponent),
        Double(srgb.blueComponent),
        Double(srgb.alphaComponent)
    )
}

private func rgba(_ color: Color) -> RGBA? {
    rgba(NSColor(color))
}

// MARK: - Studio Black Theme Tests

@Suite("Studio Black theme tokens and motion policy")
@MainActor
struct StudioBlackThemeTests {
    @Test("The AppKit ground is sRGB black and no neutral carries a blue cast")
    func neutralsStayWarm() throws {
        #expect(DirectionCTheme.groundNSColor.colorSpace == .sRGB)
        #expect(rgba(DirectionCTheme.groundNSColor) == RGBA.hex(0, 0, 0))
        for neutral in [DirectionCTheme.raised, DirectionCTheme.controlFill, DirectionCTheme.bone] {
            let components = try #require(rgba(neutral))
            #expect(components.blue <= components.red)
        }
    }

    @Test("Motion policy resolves automatic against Reduce Motion; frozen pins its reference date")
    func motionPolicyResolution() {
        #expect(StudioMotionPolicy.automatic.resolved(systemReduceMotion: true) == .reduced)
        #expect(StudioMotionPolicy.automatic.resolved(systemReduceMotion: false) == .full)
        #expect(StudioMotionPolicy.full.resolved(systemReduceMotion: true) == .full)
        #expect(StudioMotionPolicy.reduced.resolved(systemReduceMotion: false) == .reduced)

        let reference = Date(timeIntervalSince1970: 1_767_340_800)
        let frozen = StudioMotionPolicy.frozen(referenceDate: reference).resolved(systemReduceMotion: true)
        #expect(frozen == .frozen(referenceDate: reference))
        #expect(frozen.animates == false)
        #expect(frozen.allowsMovement == false)
        #expect(frozen.frozenDate == reference)

        let reduced = ResolvedStudioMotion.reduced
        #expect(reduced.animates == true)
        #expect(reduced.allowsMovement == false)
        #expect(reduced.frozenDate == nil)

        let full = ResolvedStudioMotion.full
        #expect(full.animates == true)
        #expect(full.allowsMovement == true)
        #expect(full.frozenDate == nil)

        var environment = EnvironmentValues()
        #expect(environment.studioMotionPolicy == .automatic)
        environment.studioMotionPolicy = .frozen(referenceDate: reference)
        #expect(environment.studioMotionPolicy == .frozen(referenceDate: reference))
    }

    @Test("Light phase resolution lets the celebration win; tints follow the phase")
    func lightPhaseResolve() {
        #expect(LockLightPhase.resolve(stationPhase: .rest, isCelebrating: true) == .celebrating)
        #expect(LockLightPhase.resolve(stationPhase: .work, isCelebrating: true) == .celebrating)
        #expect(LockLightPhase.resolve(stationPhase: .rest, isCelebrating: false) == .rest)
        #expect(LockLightPhase.resolve(stationPhase: .work, isCelebrating: false) == .work)
        #expect(LockLightPhase.allCases == [.work, .rest, .celebrating])
        #expect(LockLightPhase.allCases.map(\.rawValue) == ["work", "rest", "celebrating"])

        #expect(rgba(DirectionCTheme.tint(for: .rest)) == rgba(DirectionCTheme.ember))
        #expect(rgba(DirectionCTheme.tint(for: .work)) == rgba(DirectionCTheme.volt))
        #expect(rgba(DirectionCTheme.tint(for: .celebrating)) == rgba(DirectionCTheme.volt))
    }

    @Test("The celebration outlasts the 3.84 s sound; film grain stays under the near-black limit")
    func beatAndGrainLimits() {
        #expect(DirectionCTheme.Motion.celebrationSeconds > 3.84)
        let light = DirectionCTheme.StudioLight.self
        #expect(255.0 * light.grainOpacity * light.grainMaxTileAlpha <= 8.0)
    }

    @Test("JointAngleTargetRange.isAngleInTarget returns false whenever hasZone is false (cadence contract)")
    func jointAngleTargetRangeRespectsHasZoneContract() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let march = try #require(catalog.exercise(withID: "march_shoulder_rolls_t1"))
        let cadence = JointAngleTargetRange.from(spec: march.visionSpec)
        #expect(!cadence.hasZone)
        #expect(!cadence.isAngleInTarget(cadence.targetMinDeg))
        #expect(!cadence.isAngleInTarget((cadence.targetMinDeg + cadence.targetMaxDeg) / 2))
        #expect(!cadence.isAngleInTarget(cadence.targetMaxDeg))

        // Direct construction with hasZone: false must honor the same contract.
        let zoneless = JointAngleTargetRange(
            jointLabel: "HIP ANGLE",
            scaleMinDeg: 40,
            scaleMaxDeg: 170,
            targetMinDeg: 65,
            targetMaxDeg: 100,
            targetSubtitle: "SWING AT LEAST 35°",
            hasZone: false
        )
        #expect(!zoneless.isAngleInTarget(80))
        #expect(!zoneless.isAngleInTarget(.nan))

        // Zoned specs (hasZone == true) still report in-target angles accurately.
        let plank = try #require(catalog.exercise(withID: "forearm_plank_t3"))
        let holdRange = JointAngleTargetRange.from(spec: plank.visionSpec)
        #expect(holdRange.hasZone)
        #expect(holdRange.isAngleInTarget((holdRange.targetMinDeg + holdRange.targetMaxDeg) / 2))
        #expect(!holdRange.isAngleInTarget(holdRange.targetMinDeg - 10))
        #expect(!holdRange.isAngleInTarget(.nan))
    }
}
