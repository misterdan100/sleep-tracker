import SwiftUI

@main
struct SleepTrackerApp: App {
    @State private var model = RecorderModel()

    var body: some Scene {
        WindowGroup {
            TonightView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}
