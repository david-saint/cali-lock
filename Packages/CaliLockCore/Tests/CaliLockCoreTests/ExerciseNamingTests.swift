@testable import CaliLockCore
import Testing

@Suite("Short exercise names")
struct ExerciseNamingTests {
    @Test("Overrides, parentheticals and second moves are trimmed")
    func shortNames() {
        #expect(ExerciseNaming.shortName(id: "squat_box_t1", name: "Chair-Assisted Box Squat") == "Box Squat")
        #expect(ExerciseNaming.shortName(id: nil, name: "Split Squat (Static)") == "Split Squat")
        #expect(ExerciseNaming.shortName(id: "x", name: "March-in-Place + Shoulder Rolls") == "March-in-Place")
        #expect(ExerciseNaming.shortName(id: "x", name: "Pull-Up") == "Pull-Up")
    }

    @Test("Every catalogue exercise gets a short name of at most 21 characters")
    func catalogueFits() throws {
        for exercise in try CalisthenicsCatalog.loadBundled().exercises {
            let short = ExerciseNaming.shortName(id: exercise.id, name: exercise.name)
            #expect(!short.isEmpty)
            #expect(short.count <= 21, "\(exercise.id): \(short)")
        }
    }
}
