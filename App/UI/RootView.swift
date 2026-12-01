import SwiftUI

/// Shows the night screen while it is on and the "Esta noche" screen
/// otherwise, and reports the app's phase to the model.
struct RootView: View {
    private let model: RecorderModel

    @Environment(\.scenePhase) private var scenePhase

    init(model: RecorderModel) {
        self.model = model
    }

    var body: some View {
        Group {
            if model.nightMode {
                NightModeView(model: model)
            } else {
                TonightView(model: model)
            }
        }
        .task {
            model.activate()
        }
        .onChange(of: scenePhase) { _, newPhase in
            model.scenePhaseChanged(newPhase)
        }
    }
}
