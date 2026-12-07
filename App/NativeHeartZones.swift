import Foundation
import SwiftUI
import HealthKit

enum NativeHeartZones {
    private static let key = "WorkoutMerge.nativeHeartZones.v1"
    static var boundaries: [Double] { UserDefaults.standard.array(forKey: key) as? [Double] ?? [] }
    static func refresh(store: HKHealthStore) async {
        #if HAS_WORKOUT_ZONES
        if #available(iOS 27.0, *) {
            do {
                if let configuration = try await store.preferredWorkoutZoneConfiguration(for: HKQuantityType(.heartRate)) {
                    let unit = HKUnit.count().unitDivided(by: .minute())
                    let values = configuration.zones.dropFirst().compactMap { $0.minimum?.doubleValue(for: unit) }
                    if values.count == 4 { UserDefaults.standard.set(values, forKey: key) }
                }
            } catch {
                // A verified UI calibration remains a fallback on older SDKs or
                // when HealthKit cannot return this optional configuration.
            }
        }
        #endif
    }
    static func configureFromLaunchArguments() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--native-heart-zones"), index + 1 < arguments.count else { return }
        let values = arguments[index + 1].split(separator: ",").compactMap { Double($0) }
        guard values.count == 4, values.allSatisfy({ $0.isFinite && $0 > 0 && $0 < 300 }),
              zip(values, values.dropFirst()).allSatisfy({ $0 < $1 }) else { return }
        // Calibrated against the permitted native Fitness page, never inferred
        // from unrelated age/resting-heart-rate records or generic population zones.
        UserDefaults.standard.set(values, forKey: key)
    }
    static func zone(_ value: Double) -> Int { boundaries.firstIndex(where: { value < $0 }) ?? boundaries.count }
    static func color(_ zone: Int) -> Color {
        [Color.blue, .mint, Color(red: 0.73, green: 0.96, blue: 0), .orange, .pink][min(4, max(0, zone))]
    }
    static func color(for value: Double) -> Color { boundaries.count == 4 ? color(zone(value)) : .cyan }
}
