import CaliLockCore
import Foundation

/// The two ways into a reset on the Choose screen.
public enum SessionSurface: String, Sendable, CaseIterable, Codable {
    /// On the mat: dead bugs, bridges, floor core.
    case floor
    /// On your feet and quiet: hinges, squats, marching. No mat, no noise.
    case standing

    public var title: String {
        switch self {
        case .floor: "Floor"
        case .standing: "Standing"
        }
    }
}

/// Re-shapes a generated `WorkoutPlan` for a surface without changing its timing or stage.
///
/// Only exercises are swapped, never work/rest seconds, so debt and stage accounting stay exactly as
/// `ProgressionEngine` planned them. A swap stays within the movement pattern and never goes above the station's
/// tier; bodyweight-only exercises are preferred so the variant never asks for gear.
public enum SessionPlanVariants {
    public static func plan(_ base: WorkoutPlan, for surface: SessionSurface, catalog: CalisthenicsCatalog) -> WorkoutPlan {
        // Ignition runs one round of different moves; a swap mustn't bring a move back that's already in the plan.
        var used = Set(base.stations.map(\.exerciseId))
        let stations = base.stations.map { station -> WorkoutStation in
            guard let current = catalog.exercise(withID: station.exerciseId) else { return station }
            let needsSwap: Bool
            switch surface {
            case .standing: needsSwap = current.requiresFloorMat
            case .floor: needsSwap = !current.requiresFloorMat && (current.pattern == .core || current.pattern == .hinge)
            }
            guard needsSwap,
                  let replacement = replacement(for: current, tier: station.tier, surface: surface, avoiding: used, catalog: catalog)
            else {
                return station
            }
            used.insert(replacement.id)
            return WorkoutStation(
                id: station.id,
                exerciseId: replacement.id,
                exerciseName: replacement.name,
                pattern: replacement.pattern,
                tier: replacement.tier,
                workSeconds: station.workSeconds,
                restSeconds: station.restSeconds,
                roundIndex: station.roundIndex
            )
        }
        return WorkoutPlan(
            id: base.id,
            kind: base.kind,
            stage: base.stage,
            stations: stations,
            totalDurationSeconds: base.totalDurationSeconds,
            debtMinutesIncluded: base.debtMinutesIncluded,
            isDeloadAdjusted: base.isDeloadAdjusted,
            isRegressionAdjusted: base.isRegressionAdjusted,
            scheduledPatterns: base.scheduledPatterns,
            framingMessage: base.framingMessage
        )
    }

    /// "Dead bug · bridge" style summary of a plan's distinct moves (at most three). `leadingWith` names moves to
    /// list first, so a surface's tile leads with what makes it different (Floor: its mat moves).
    public static func summary(of plan: WorkoutPlan, leadingWith leading: Set<String> = []) -> String {
        var seen: [String] = []
        let ordered = plan.stations.filter { leading.contains($0.exerciseId) } + plan.stations.filter { !leading.contains($0.exerciseId) }
        for station in ordered {
            let name = ExerciseCopy.shortName(for: station.exerciseId, fallback: station.exerciseName).lowercased()
            if !seen.contains(name) { seen.append(name) }
        }
        guard let first = seen.first else { return "" }
        let rest = seen.dropFirst().prefix(2)
        // Lines wrap only between moves: names keep their spaces, and each dot stays with the move before it.
        return ([first.prefix(1).uppercased() + first.dropFirst()] + rest)
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
            .joined(separator: "\u{00A0}· ")
    }

    private static func replacement(
        for exercise: ExerciseSpec,
        tier: Int,
        surface: SessionSurface,
        avoiding used: Set<String>,
        catalog: CalisthenicsCatalog
    ) -> ExerciseSpec? {
        let wantsFloor = surface == .floor
        let pool = catalog.exercises.filter {
            $0.requiresFloorMat == wantsFloor && $0.equipment == [.none] && $0.quietApartmentSafe && $0.tier <= max(1, tier)
        }
        /// The highest tier, preferring a move the plan doesn't already have.
        func best(_ candidates: [ExerciseSpec]) -> ExerciseSpec? {
            let fresh = candidates.filter { !used.contains($0.id) }
            return (fresh.isEmpty ? candidates : fresh).max { lhs, rhs in
                lhs.tier != rhs.tier ? lhs.tier < rhs.tier : lhs.id > rhs.id
            }
        }
        if let samePattern = best(pool.filter { $0.pattern == exercise.pattern }) {
            return samePattern
        }
        // Fallback to standing cardio/mobility when no same-pattern standing move exists at this tier.
        return wantsFloor ? nil : best(pool.filter { $0.pattern == .cardioMobility })
    }
}

/// Short on-screen names and cues. The catalogue's names and cues are written for the Mac's long-form coach;
/// the phone shows a poster-sized name and one short line.
public enum ExerciseCopy {
    private static let names: [String: String] = [
        "pushup_wall_t1": "Wall push-up",
        "pushup_incline_t2": "Incline push-up",
        "pushup_standard_t3": "Push-up",
        "pushup_diamond_t4": "Diamond push-up",
        "pushup_pike_t4": "Pike push-up",
        "dip_parallette_t4": "Parallette dip",
        "tricep_wall_ext_t1": "Wall triceps press",
        "pushup_box_t1": "Box push-up",
        "pushup_knee_t2": "Knee push-up",
        "dip_bench_t2": "Bench dip",
        "dip_bench_straight_t3": "Straight bench dip",
        "wall_angels_t1": "Wall angels",
        "scapular_retractions_t2": "Scap squeeze",
        "prone_ytw_t3": "Y-T-W raise",
        "doorway_towel_row_t4": "Towel row",
        "pullup_negative_t4": "Negative pull-up",
        "pullup_strict_t4": "Pull-up",
        "standing_wy_reach_t1": "Overhead W-Y",
        "prone_snow_angels_t1": "Floor angels",
        "hinged_y_raise_t2": "Bent-over Y-raise",
        "prone_lat_pull_t2": "Floor lat pull",
        "doorway_row_incline_t3": "Incline door row",
        "squat_box_t1": "Box squat",
        "squat_bodyweight_t2": "Bodyweight squat",
        "squat_split_t3": "Split squat",
        "lunge_reverse_t4": "Reverse lunge",
        "squat_bulgarian_t4": "Bulgarian squat",
        "squat_sumo_t1": "Sumo squat",
        "squat_hold_t1": "Half-squat hold",
        "wall_sit_t2": "Wall sit",
        "step_up_chair_t3": "Chair step-up",
        "squat_skater_t4": "Skater squat",
        "hinge_standing_t1": "Hip hinge",
        "glute_bridge_t2": "Bridge",
        "glute_bridge_march_t3": "Bridge march",
        "glute_bridge_single_leg_t4": "One-leg bridge",
        "glute_bridge_hold_t1": "Bridge hold",
        "good_morning_t1": "Good morning",
        "hinge_kickstand_t2": "Kickstand hinge",
        "quadruped_hip_ext_t2": "Donkey kick",
        "hinge_single_leg_reach_t3": "Assisted S-L RDL",
        "rdl_single_leg_t4": "Single-leg RDL",
        "dead_bug_t1": "Dead bug",
        "bird_dog_t2": "Bird dog",
        "forearm_plank_t3": "Plank",
        "hollow_body_hold_t4": "Hollow hold",
        "side_plank_t4": "Side plank",
        "lsit_parallette_t4": "L-sit",
        "standing_overhead_knee_raise_t1": "Overhead knee raise",
        "plank_knee_t1": "Knee plank",
        "plank_incline_t2": "Incline plank",
        "side_plank_knee_t2": "Knee side plank",
        "incline_knee_drive_t3": "Desk knee drive",
        "leg_raise_supine_t3": "Lying leg raise",
        "march_shoulder_rolls_t1": "March",
        "quiet_step_jacks_t2": "Step jacks",
        "high_knee_march_t3": "High-knee march",
        "squat_to_reach_t3": "Squat to reach",
        "mountain_climbers_quiet_t4": "Mountain climber",
        "standing_arm_swings_t1": "Arm swings",
        "standing_heel_kicks_t1": "Hamstring curls",
        "shadow_boxing_t2": "Shadow boxing",
        "plank_to_pike_t3": "Plank-to-pike",
        "squat_to_knee_drive_t4": "Squat to knee"
    ]

    private static let cues: [MovementPattern: String] = [
        .push: "Long line, elbows at 45.",
        .pull: "Shoulders down, squeeze back.",
        .squat: "Sit back, chest proud.",
        .hinge: "Hips back, long spine.",
        .core: "Low back heavy, breathe out.",
        .cardioMobility: "Soft feet, loose shoulders."
    ]

    public static func shortName(for exerciseId: String, fallback: String) -> String {
        if let name = names[exerciseId] { return name }
        if let paren = fallback.firstIndex(of: "(") {
            return String(fallback[..<paren]).trimmingCharacters(in: .whitespaces)
        }
        return fallback
    }

    public static func cue(for pattern: MovementPattern) -> String {
        cues[pattern] ?? "Smooth and steady."
    }
}
