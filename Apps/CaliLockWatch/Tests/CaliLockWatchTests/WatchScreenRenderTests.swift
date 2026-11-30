#if os(macOS)
import AppKit
import CaliLockCore
@testable import CaliLockWatchKit
import Foundation
import SwiftUI
import Testing

/// Renders every Coach + Pulse screen at 46 mm size so they can be reviewed without a watchOS runtime.
/// Runs only when `CALI_WATCH_RENDER_DIR` is set: `CALI_WATCH_RENDER_DIR=/tmp/out swift test --filter Render`.
@Suite("Watch screen renders")
@MainActor
struct WatchScreenRenderTests {
    private static let size = CGSize(width: 208, height: 248)

    @Test("Render all screens", .enabled(if: ProcessInfo.processInfo.environment["CALI_WATCH_RENDER_DIR"] != nil))
    func renderAll() throws {
        let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CALI_WATCH_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let catalog = try CalisthenicsCatalog.loadBundled().exercises
        let now = Date(timeIntervalSince1970: 1_000_000)
        let t = now.timeIntervalSince1970

        let work = WatchSessionCue(
            stage: .work, sessionTitle: "Ignition", secondsRemaining: 17, phaseDurationSeconds: 30,
            exerciseID: "squat_box_t1", exerciseName: "Bulgarian Split Squat", stationIndex: 2, stationCount: 5,
            repCount: 7, repTarget: 10, nextExerciseID: "hinge_standing_t1", nextExerciseName: "Bulgarian Split Squat", sentAt: t
        )
        var rest = work
        rest.stage = .rest
        rest.secondsRemaining = 22
        rest.phaseDurationSeconds = 80
        rest.coachLine = "Hands on hips, push them back. Breathe in for four, out for six."
        let headsUp = WatchSessionCue(stage: .headsUp, sessionTitle: "Reset", secondsRemaining: 108, phaseDurationSeconds: 120, sentAt: t)
        let finish = WatchSessionCue(stage: .finish, sessionTitle: "Reset", verifiedPercent: 91, totalReps: 47, dayNumber: 9, sentAt: t)
        let reminder = WristPlacementReminder(
            id: "r", exerciseID: "pushup_wall_t1", exerciseName: "Wall push-up", reason: .highRiskExercise,
            headline: "Slide Watch Up 1 Inch", message: HeartRateArtifactFilter.wristPlacementGuidance
        )

        var context = WatchScreenContext(
            cueReceivedAt: t, heartRateBPM: 118, deltaOverResting: 24, averageHeartRateBPM: 112, activeKcal: 38,
            wristCadenceCount: 24, watchOnlyTarget: 40, exercise: catalog.first { $0.id == "march_shoulder_rolls_t1" },
            catalog: catalog, pendingChoice: nil, isPaused: false, isTransitioning: false, errorMessage: nil
        )

        var shots: [(String, WatchScreen, WatchScreenContext)] = [
            ("01-linked", .linked(.linked), context),
            ("01b-searching", .linked(.searching), context),
            ("01c-unpaired", .linked(.unpaired), context),
            ("02-headsup", .headsUp(headsUp), context),
            ("03-work", .work(work), context),
            ("04-rest", .rest(rest), context),
            ("05-watchonly", .watchOnly, context),
            ("06-proof", .proof(finish), context),
            ("07-fitcheck", .fitCheck(reminder), context),
        ]
        context.pendingChoice = .standingQuiet
        shots.append(("02b-headsup-chosen", .headsUp(headsUp), context))

        for (name, screen, ctx) in shots {
            let view = ZStack(alignment: .topTrailing) {
                WatchScreenView(
                    screen: screen, context: ctx, now: now, actions: .none,
                    // 46 mm: the status row (system clock) above, a little room at the bottom.
                    simulatedSafeArea: EdgeInsets(top: 30, leading: 0, bottom: 8, trailing: 0)
                )
                Text("10:09")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 8)
                    .padding(.trailing, 26)
            }
                .environment(\.watchStaticRender, true)
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(.rect(cornerRadius: 46))
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            let image = try #require(renderer.nsImage)
            let tiff = try #require(image.tiffRepresentation)
            let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }
}
#endif
