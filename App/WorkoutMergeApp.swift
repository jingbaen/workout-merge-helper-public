import SwiftUI

@main
struct WorkoutMergeApp: App {
    init() { NativeHeartZones.configureFromLaunchArguments() }
    var body: some Scene { WindowGroup { ProbeView() } }
}
