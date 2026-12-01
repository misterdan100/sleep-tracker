import SwiftUI

/// Main-actor face of the recorder for the interface.
@MainActor
@Observable
final class RecorderModel {
    private(set) var status = RecorderStatus()
    private(set) var permissionDenied = false

    @ObservationIgnored private let recorder = NightRecorder.shared
    @ObservationIgnored private var activated = false

    /// Connects to the recorder. Kept out of `init` because SwiftUI may build
    /// and discard several instances; call it once from the view's `task`.
    func activate() {
        guard !activated else { return }
        activated = true
        DeviceProbe.enableBatteryMonitoring()
        NightStore.writeExampleConfig()
        recorder.setStatusHandler { [weak self] status in
            Task { @MainActor [weak self] in
                self?.status = status
            }
        }
    }

    var isNightOpen: Bool {
        status.phase == .recording || status.phase == .interrupted
    }

    var isBusy: Bool {
        status.phase == .starting || status.phase == .stopping
    }

    /// `micSource` is "auto" (use `config.json`), "bottom", "front" or "back".
    func start(micSource: String) {
        Task {
            let granted = await AudioSession.requestPermission()
            permissionDenied = !granted
            guard granted else { return }
            recorder.start(micDataSource: micSource == "auto" ? nil : micSource)
        }
    }

    func stop() {
        recorder.stop(reason: "user")
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active: recorder.noteAppPhase("active")
        case .inactive: recorder.noteAppPhase("inactive")
        case .background: recorder.noteAppPhase("background")
        @unknown default: recorder.noteAppPhase("unknown")
        }
    }
}
