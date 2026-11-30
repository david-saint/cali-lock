import Foundation

/// One distinct move in a circuit, with the station index of each of its sets (one per round).
public struct CircuitMove: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { exerciseId }
    public let exerciseId: String
    public let exerciseName: String
    public let pattern: MovementPattern
    public let stationIndices: [Int]
}

public extension Array where Element == WorkoutStation {
    /// Distinct moves in first-appearance order, each with its station indices.
    var moves: [CircuitMove] {
        var order: [String] = []
        var indices: [String: [Int]] = [:]
        for (idx, station) in enumerated() {
            if indices[station.exerciseId] == nil { order.append(station.exerciseId) }
            indices[station.exerciseId, default: []].append(idx)
        }
        return order.compactMap { id in
            guard let list = indices[id], let first = list.first else { return nil }
            let s = self[first]
            return CircuitMove(exerciseId: id, exerciseName: s.exerciseName, pattern: s.pattern, stationIndices: list)
        }
    }
}

public extension WorkoutPlan {
    /// Distinct moves in first-appearance order, each with its station indices.
    var moves: [CircuitMove] { stations.moves }

    /// Number of rounds (highest `roundIndex`), `0` for an empty plan.
    var roundCount: Int { stations.map(\.roundIndex).max() ?? 0 }
}
