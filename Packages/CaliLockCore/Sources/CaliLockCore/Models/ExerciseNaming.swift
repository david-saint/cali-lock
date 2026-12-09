import Foundation

/// Short exercise names for small screens (the watch, poster headings). The catalogue's full names carry
/// setup detail ("Standing Hip Hinge (Hands on Hips)") that the coach line already says.
public enum ExerciseNaming {
    /// Hand-picked where dropping qualifiers alone would read oddly.
    static let overrides: [String: String] = [
        "squat_box_t1": "Box Squat",
        "squat_bodyweight_t2": "Bodyweight Squat",
        "hinge_standing_t1": "Hip Hinge",
        "march_shoulder_rolls_t1": "March",
        "pushup_incline_t2": "Incline Push-Up",
        "wall_angels_t1": "Wall Angels",
        "scapular_retractions_t2": "Scapular Retractions",
        "prone_ytw_t3": "Y-T-W Raises",
        "glute_bridge_t2": "Glute Bridge",
        "glute_bridge_single_leg_t4": "Single-Leg Bridge",
        "mountain_climbers_quiet_t4": "Mountain Climbers",
        "pushup_box_t1": "Box Push-Up",
        "dip_bench_t2": "Bench Dip",
        "dip_bench_straight_t3": "Straight Bench Dip",
        "standing_wy_reach_t1": "Overhead W-Y",
        "prone_snow_angels_t1": "Floor Angels",
        "prone_lat_pull_t2": "Floor Lat Pull",
        "doorway_row_incline_t3": "Incline Door Row",
        "squat_sumo_t1": "Sumo Squat",
        "squat_hold_t1": "Half-Squat Hold",
        "glute_bridge_hold_t1": "Bridge Hold",
        "good_morning_t1": "Good Morning",
        "hinge_kickstand_t2": "Kickstand Hinge",
        "quadruped_hip_ext_t2": "Donkey Kick",
        "hinge_single_leg_reach_t3": "Assisted S-L RDL",
        "rdl_single_leg_t4": "Single-Leg RDL",
        "standing_overhead_knee_raise_t1": "Overhead Knee Raise",
        "plank_knee_t1": "Knee Plank",
        "plank_incline_t2": "Incline Plank",
        "incline_knee_drive_t3": "Desk Knee Drive",
        "standing_arm_swings_t1": "Arm Swings",
        "standing_heel_kicks_t1": "Hamstring Curls",
        "plank_to_pike_t3": "Plank-to-Pike",
        "squat_to_knee_drive_t4": "Squat to Knee",
    ]

    /// The override for `id`, else `name` cut at its first " (" or " + ".
    public static func shortName(id: String?, name: String) -> String {
        if let id, let override = overrides[id] { return override }
        var short = name
        for separator in [" (", " + "] {
            if let range = short.range(of: separator) { short = String(short[..<range.lowerBound]) }
        }
        let trimmed = short.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }
}
