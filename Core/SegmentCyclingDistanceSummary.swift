import Foundation

public enum SegmentCyclingDistanceError: Error, Equatable {
    case missingTotal(segment: Int)
    case invalidTotal(segment: Int)
}

public struct SegmentCyclingDistanceSummary {
    public let originalID: UUID
    public let interval: DateInterval
    public let meters: Double

    public static func make(_ parts: [TimelinePart]) throws -> [SegmentCyclingDistanceSummary] {
        try parts.enumerated().compactMap { index, part -> SegmentCyclingDistanceSummary? in
            guard part.original.sport == "cycling" else { return nil }
            guard let total = part.original.distanceMeters else {
                throw SegmentCyclingDistanceError.missingTotal(segment: index + 1)
            }
            guard total.isFinite && total >= 0 else {
                throw SegmentCyclingDistanceError.invalidTotal(segment: index + 1)
            }
            return SegmentCyclingDistanceSummary(originalID: part.original.id,
                interval: DateInterval(start: part.start, end: part.end), meters: total)
        }
    }
}
