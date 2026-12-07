import Foundation

public enum SegmentEnergyError: Error, Equatable {
    case missingTotal(segment: Int)
    case invalidTotal(segment: Int)
}

public struct SegmentEnergySummary {
    public let originalID: UUID
    public let interval: DateInterval
    public let kilocalories: Double

    public static func make(_ parts: [TimelinePart]) throws -> [SegmentEnergySummary] {
        try parts.enumerated().map { index, part in
            guard let total = part.original.energyKcal else {
                throw SegmentEnergyError.missingTotal(segment: index + 1)
            }
            guard total.isFinite && total >= 0 else {
                throw SegmentEnergyError.invalidTotal(segment: index + 1)
            }
            // This is one exact segment total, not an inferred rate or split.
            return SegmentEnergySummary(originalID: part.original.id,
                interval: DateInterval(start: part.start, end: part.end), kilocalories: total)
        }
    }
}
