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
