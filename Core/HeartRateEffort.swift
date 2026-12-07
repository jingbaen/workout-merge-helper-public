import Foundation

/// Rough 1–10 effort estimate from heart rate, used only when neither the
/// person's rating nor the system estimate exists for a segment.
public enum HeartRateEffort {
    /// Anchors the average heart rate onto the 1–10 effort scale: about 90 bpm
    /// maps to 1 and about 165 bpm maps to 10, rounded to half points.
    public static func estimate(averageBPM: Double?, maximumBPM: Double?) -> Double? {
        guard let average = averageBPM, average.isFinite, average > 0 else { return nil }
        let raw = 1 + (average - 90) / 8.0
        let clamped = min(10, max(1, raw))
        return (clamped * 2).rounded() / 2
    }
}
