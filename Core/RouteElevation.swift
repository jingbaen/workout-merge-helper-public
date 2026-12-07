import Foundation

/// Smoothed cumulative ascent/descent from route altitudes.
///
/// Raw GPS altitude is noisy; a short median filter plus a hysteresis threshold
/// keeps small wiggles from adding up into fake climbing, while real climbs and
/// descents still accumulate. Used only when a workout has no official
/// elevation metadata.
public enum RouteElevation {
    public static let defaultThreshold = 3.0
    public static let defaultWindow = 5

    public static func summary(altitudes: [Double], threshold: Double = 3, window: Int = 5) -> (ascent: Double, descent: Double)? {
        let usable = altitudes.filter { $0.isFinite && $0 > -500 && $0 < 9000 }
        guard usable.count > 2 else { return nil }
        let smooth = medianFilter(usable, window: max(3, window))
        var ascent = 0.0
        var descent = 0.0
        var reference = smooth[0]
        for value in smooth.dropFirst() {
            let delta = value - reference
            if delta > threshold {
                ascent += delta
                reference = value
            } else if delta < -threshold {
                descent += -delta
                reference = value
            }
        }
        guard ascent.isFinite, descent.isFinite else { return nil }
        return (ascent, descent)
    }

    private static func medianFilter(_ values: [Double], window: Int) -> [Double] {
        let radius = window / 2
        return values.enumerated().map { index, _ in
            let lower = max(0, index - radius)
            let upper = min(values.count - 1, index + radius)
            let slice = Array(values[lower...upper]).sorted()
            return slice[slice.count / 2]
        }
    }
}
