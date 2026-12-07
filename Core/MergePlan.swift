import Foundation

public struct WorkoutPart: Equatable {
    public let id: UUID
    public let sport: String
    public let indoor: Bool?
    public let start: Date
    public let end: Date
    public let activeDuration: TimeInterval
    public let distanceMeters: Double?
    public let energyKcal: Double?
    public let ascentMeters: Double?
    public let descentMeters: Double?

    public init(id: UUID, sport: String, indoor: Bool?, start: Date, end: Date,
                activeDuration: TimeInterval, distanceMeters: Double?, energyKcal: Double?,
                ascentMeters: Double? = nil, descentMeters: Double? = nil) {
        self.id = id; self.sport = sport; self.indoor = indoor
        self.start = start; self.end = end; self.activeDuration = activeDuration
        self.distanceMeters = distanceMeters; self.energyKcal = energyKcal
        self.ascentMeters = ascentMeters; self.descentMeters = descentMeters
    }
}

public enum MergeError: Error, Equatable {
    case tooFew, duplicate, unsupportedSport, mixedSport, unknownEnvironment
    case mixedEnvironment, invalidTime, overlapping, invalidQuantity
}

public struct MergePlan {
    public let parts: [WorkoutPart]
    public let elapsed: TimeInterval
    public let active: TimeInterval
    public var paused: TimeInterval { elapsed - active }
    public var gaps: [DateInterval] {
        zip(parts, parts.dropFirst()).compactMap { previous, next in
            next.start > previous.end ? DateInterval(start: previous.end, end: next.start) : nil
        }
    }
    public let distanceMeters: Double?
    public let energyKcal: Double?
    public let ascentMeters: Double?
    public let descentMeters: Double?

    public init(_ input: [WorkoutPart]) throws {
        guard input.count >= 2 else { throw MergeError.tooFew }
        guard Set(input.map(\.id)).count == input.count else { throw MergeError.duplicate }
        let sorted = input.sorted { $0.start < $1.start }
        let first = sorted[0]
        for (index, part) in sorted.enumerated() {
            guard ["cycling", "walking"].contains(part.sport) else { throw MergeError.unsupportedSport }
            guard part.sport == first.sport else { throw MergeError.mixedSport }
            guard part.indoor != nil else { throw MergeError.unknownEnvironment }
            guard part.indoor == first.indoor else { throw MergeError.mixedEnvironment }
            let span = part.end.timeIntervalSince(part.start)
            guard part.start.timeIntervalSinceReferenceDate.isFinite,
                  part.end.timeIntervalSinceReferenceDate.isFinite, span > 0,
                  part.activeDuration.isFinite, part.activeDuration >= 0,
                  part.activeDuration <= span else { throw MergeError.invalidTime }
            if index > 0 && sorted[index - 1].end > part.start { throw MergeError.overlapping }
            for quantity in [part.distanceMeters, part.energyKcal, part.ascentMeters, part.descentMeters].compactMap({ $0 }) {
                guard quantity.isFinite && quantity >= 0 else { throw MergeError.invalidQuantity }
            }
        }
        self.parts = sorted
        self.elapsed = sorted.last!.end.timeIntervalSince(first.start)
        self.active = sorted.reduce(0) { $0 + $1.activeDuration }
        guard elapsed.isFinite, active.isFinite else { throw MergeError.invalidTime }
        func total(_ values: [Double?]) throws -> Double? {
            guard values.allSatisfy({ $0 != nil }) else { return nil }
            let sum = values.compactMap { $0 }.reduce(0, +)
            guard sum.isFinite else { throw MergeError.invalidQuantity }
            return sum
        }
        self.distanceMeters = try total(sorted.map(\.distanceMeters))
        self.energyKcal = try total(sorted.map(\.energyKcal))
        self.ascentMeters = try total(sorted.map(\.ascentMeters))
        self.descentMeters = try total(sorted.map(\.descentMeters))
    }
}
