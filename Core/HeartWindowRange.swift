import Foundation

struct TimedHeartValue {
    let time: Date
    let bpm: Double
}

enum HeartWindowRange {
    // All offsets are considered, including pairs exactly one window apart.
    static func maximum(_ values: [TimedHeartValue], seconds: TimeInterval) -> Double? {
        let sorted = values.sorted { $0.time < $1.time }
        guard sorted.count > 1, seconds >= 0 else { return nil }
        var lowQueue: [Int] = [], highQueue: [Int] = []
        var lowHead = 0, highHead = 0, first = 0
        var maximum: Double?
        for (i, value) in sorted.enumerated() {
            while value.time.timeIntervalSince(sorted[first].time) > seconds { first += 1 }
            while lowHead < lowQueue.count && lowQueue[lowHead] < first { lowHead += 1 }
            while highHead < highQueue.count && highQueue[highHead] < first { highHead += 1 }
            while lowQueue.count > lowHead, let last = lowQueue.last, sorted[last].bpm >= value.bpm { lowQueue.removeLast() }
            while highQueue.count > highHead, let last = highQueue.last, sorted[last].bpm <= value.bpm { highQueue.removeLast() }
            lowQueue.append(i)
            highQueue.append(i)
            if first < i {
                let spread = sorted[highQueue[highHead]].bpm - sorted[lowQueue[lowHead]].bpm
                maximum = max(maximum ?? 0, spread)
            }
        }
        return maximum
    }
}
