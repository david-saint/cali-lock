@testable import CaliLockStudio
import Foundation
import SwiftUI
import Testing

@Suite("Studio Black design system")
struct CaliLockStudioTests {
    @Test("Timing strip splits bars by the work/rest ratio and lights done bars while working")
    func timingStripWork() {
        let model = TimingStripModel(barCount: 30, workSeconds: 30, restSeconds: 30, isResting: false, phaseProgress: 0.5)
        #expect(model.workBars == 15)
        #expect(model.states.count == 30)
        #expect(model.states.prefix(7).allSatisfy { $0 == .done })
        #expect(model.states[7] == .current)
        #expect(model.states[8..<15].allSatisfy { $0 == .workRemaining })
        #expect(model.states[15...].allSatisfy { $0 == .restRemaining })
    }

    @Test("Timing strip keeps work bars dimmed and fills rest bars while resting")
    func timingStripRest() {
        let model = TimingStripModel(barCount: 40, workSeconds: 30, restSeconds: 30, isResting: true, phaseProgress: 0.4)
        #expect(model.workBars == 20)
        #expect(model.states.prefix(20).allSatisfy { $0 == .workDoneDuringRest })
        #expect(model.states[20..<28].allSatisfy { $0 == .restDone })
        #expect(model.states[28] == .current)
        #expect(model.states[29...].allSatisfy { $0 == .restRemaining })
    }

    @Test("Timing strip handles work-only stations, bad progress and tiny bar counts")
    func timingStripEdges() {
        let workOnly = TimingStripModel(barCount: 30, workSeconds: 60, restSeconds: 0, isResting: false, phaseProgress: 1)
        #expect(workOnly.workBars == 30)
        #expect(workOnly.states.allSatisfy { $0 == .done })

        let nan = TimingStripModel(barCount: 1, workSeconds: 30, restSeconds: 30, isResting: false, phaseProgress: .nan)
        #expect(nan.barCount == 2)
        #expect(nan.states.first == .current)
    }

    @Test("Edge perimeter starts at the top centre and stays inside the inset bounds")
    func edgePerimeter() {
        let rect = CGRect(x: 0, y: 0, width: 208, height: 248)
        let path = EdgePerimeterShape(cornerRadius: 48, inset: 3).path(in: rect)
        let bounds = path.boundingRect
        #expect(abs(bounds.minX - 3) < 0.5)
        #expect(abs(bounds.maxY - 245) < 0.5)
        let start = path.trimmedPath(from: 0, to: 0.0001).boundingRect
        #expect(abs(start.midX - 104) < 1)
        #expect(abs(start.minY - 3) < 0.5)
    }

    @Test("Edge clock clamps non-finite and out-of-range progress")
    func edgeClockClamp() {
        #expect(EdgeClock(progress: .infinity, color: .white, cornerRadius: 40).progress == 0)
        #expect(EdgeClock(progress: 1.7, color: .white, cornerRadius: 40).progress == 1)
        #expect(EdgeClock(progress: -1, color: .white, cornerRadius: 40).progress == 0)
    }

    @Test("Every catalogue exercise and the victory pose has a CALI render (1:1 parity)")
    func renders() throws {
        struct CatalogStub: Decodable {
            struct Entry: Decodable { let id: String }
            let exercises: [Entry]
        }
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CaliLockStudioTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CaliLockStudio
            .deletingLastPathComponent() // Packages
            .appendingPathComponent("CaliLockCore/Sources/CaliLockCore/Resources/CalisthenicsCatalog.json")
        let catalog = try JSONDecoder().decode(CatalogStub.self, from: Data(contentsOf: catalogURL))
        let expected = Set(catalog.exercises.map(\.id) + [CaliArt.victory])

        let names = Set(CaliArt.availableNames)
        #expect(names == expected, "Missing: \(expected.subtracting(names).sorted()), Extra: \(names.subtracting(expected).sorted())")
        #expect(names.contains(CaliArt.victory))
        #expect(names.contains(CaliArt.waiting))
        for id in catalog.exercises.map(\.id) {
            #expect(CaliArt.hasRender(for: id), "Missing CALI render for \(id)")
        }
        #expect(!CaliArt.hasRender(for: "not_an_exercise"))
    }

    @Test("Phase tints follow Volt for work, Ember for rest and Coral for faults")
    func tints() {
        #expect(StudioPalette.tint(for: .work) == StudioPalette.volt)
        #expect(StudioPalette.tint(for: .finish) == StudioPalette.volt)
        #expect(StudioPalette.tint(for: .rest) == StudioPalette.ember)
        #expect(StudioPalette.tint(for: .gentle) == StudioPalette.ember)
        #expect(StudioPalette.tint(for: .fault) == StudioPalette.coral)
        #expect(StudioPalette.tint(for: .headsUp) == StudioPalette.bone)
    }

    @Test("Seravek faces map to the weights Seravek actually ships")
    func coachFaces() {
        #expect(StudioType.coachFaceName(for: .regular) == "Seravek")
        #expect(StudioType.coachFaceName(for: .semibold) == "Seravek-Medium")
        #expect(StudioType.coachFaceName(for: .heavy) == "Seravek-Bold")
    }
}
