import Foundation

public enum WorkoutEffort {
    // A missing segment is unknown, never a zero or an invented rating.
    public static func mean(_ scores: [Double?]) -> Double? {
        guard !scores.isEmpty, scores.allSatisfy({ score in
            guard let score else { return false }
            return score.isFinite && (1...10).contains(score)
        }) else { return nil }
        return scores.compactMap { $0 }.reduce(0, +) / Double(scores.count)
    }
}
