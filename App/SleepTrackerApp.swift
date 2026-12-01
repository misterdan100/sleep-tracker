import SwiftUI

@main
struct SleepTrackerApp: App {
    private let model = RecorderModel.shared

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}
