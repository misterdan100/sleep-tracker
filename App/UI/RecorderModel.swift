import SleepCore
import SwiftUI

/// `UserDefaults` keys shared by the screens and the Shortcuts actions.
enum NightSettings {
    /// "auto", "bottom", "front" or "back".
    static let micKey = "micDataSource"
    /// Turn the black screen on when a night starts from the app.
    static let nightScreenOnStartKey = "nightScreenOnStart"
    /// Face-down mode: proximity sensor on during the black screen.
    static let proximityKey = "nightProximity"
    /// Optional indicator on the black screen: "none", "dot" or "clock".
    static let indicatorKey = "nightIndicator"
}

/// Main-actor face of the recorder for the interface and the Shortcuts
/// actions. One instance for the whole app, so an action that arrives
/// before any screen exists finds the same state.
@MainActor
@Observable
final class RecorderModel {
    static let shared = RecorderModel()

    private(set) var status = RecorderStatus()
    private(set) var permissionDenied = false
    /// The black night screen is up.
    private(set) var nightMode = false
    private(set) var nightConfig = NightModeConfig()

    @ObservationIgnored private let recorder = NightRecorder.shared
    @ObservationIgnored private let log = SessionLog.shared
    @ObservationIgnored private var activated = false
    @ObservationIgnored private var appActive = true
    /// Brightness to put back when the night screen goes away.
    @ObservationIgnored private var savedBrightness: Double?
    @ObservationIgnored private var proximityWanted = false
    @ObservationIgnored private var proximityOn = false
    @ObservationIgnored private var coveredSince: Date?
    @ObservationIgnored private var coveredSeconds = 0.0
    @ObservationIgnored private var coverCount = 0
    @ObservationIgnored private var controlsShown = 0

    private init() {}

    /// Connects to the recorder. Safe to call more than once.
    func activate() {
        guard !activated else { return }
        activated = true
        DeviceProbe.enableBatteryMonitoring()
        NightStore.writeExampleConfig()
        recorder.setStatusHandler { [weak self] status in
            Task { @MainActor [weak self] in
                self?.apply(status)
            }
        }
    }

    var isNightOpen: Bool {
        status.phase == .recording || status.phase == .interrupted
    }

    var isBusy: Bool {
        status.phase == .starting || status.phase == .stopping
    }

    var snapshot: SessionSnapshot {
        SessionSnapshot(
            phase: SessionSnapshot.Phase(rawValue: status.phase.rawValue) ?? .idle,
            audioSeconds: status.audioSeconds, windows: status.windows,
            unclassifiedWindows: status.unclassifiedWindows, interruptions: status.interruptions)
    }

    private func apply(_ new: RecorderStatus) {
        let old = status.phase
        status = new
        guard new.phase != old else { return }
        if new.phase == .recording, old == .starting, nightMode {
            // Now the night's session.log is open: record how the screen is set.
            logScreen("night screen is up")
        }
        if new.phase == .idle, nightMode {
            exitNightMode(reason: old == .starting ? "the night did not start" : "the night ended")
        }
    }

    // MARK: Starting and stopping

    /// `micSource` is "auto" (use `config.json`), "bottom", "front" or "back".
    func start(micSource: String, nightScreen: Bool) {
        Task {
            let granted = await AudioSession.requestPermission()
            permissionDenied = !granted
            guard granted else { return }
            if nightScreen {
                enterNightMode()
            }
            recorder.start(micDataSource: micSource == "auto" ? nil : micSource)
        }
    }

    func stop() {
        recorder.stop(reason: "user")
    }

    /// "Iniciar noche". Runs with the app in the foreground.
    func startFromShortcut() async -> String {
        activate()
        if isNightOpen {
            enterNightMode()
            return "Ya había una noche en curso. " + SessionText.status(snapshot)
        }
        let granted = await AudioSession.requestPermission()
        permissionDenied = !granted
        guard granted else {
            return "Sleep Tracker no tiene permiso para usar el micrófono."
        }
        log.add("shortcut", "start night")
        enterNightMode()
        let mic = UserDefaults.standard.string(forKey: NightSettings.micKey) ?? "auto"
        recorder.start(micDataSource: mic == "auto" ? nil : mic)
        if await waitForStart(timeout: 8) {
            return "Noche iniciada."
        }
        return status.lastError ?? "La noche no empezó a tiempo. Abre Sleep Tracker para ver el registro."
    }

    /// "Terminar noche". May run with the app in the background.
    func stopFromShortcut() async -> String {
        activate()
        guard isNightOpen else {
            return SessionText.status(snapshot)
        }
        log.add("shortcut", "stop night")
        let last = snapshot
        recorder.stop(reason: "shortcut")
        let closed = await waitFor(timeout: 10) { $0 == .idle }
        if closed {
            return SessionText.ended(last)
        }
        return "La noche se está cerrando."
    }

    /// "Estado de la sesión".
    func statusFromShortcut() -> String {
        activate()
        return SessionText.status(snapshot)
    }

    private func waitForStart(timeout: Double) async -> Bool {
        var sawStart = false
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            switch status.phase {
            case .recording, .interrupted: return true
            case .starting: sawStart = true
            case .idle where sawStart: return false
            case .stopping: return false
            case .idle: break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func waitFor(timeout: Double, _ done: (RecorderStatus.Phase) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done(status.phase) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return done(status.phase)
    }

    // MARK: Night screen

    func enterNightMode() {
        guard !nightMode else { return }
        nightConfig = NightStore.loadConfig().config.nightMode.sanitized()
        nightMode = true
        controlsShown = 0
        coverCount = 0
        coveredSeconds = 0
        coveredSince = nil
        NightScreen.keepAwake(true)
        if appActive {
            dimScreen()
        }
        proximityWanted = UserDefaults.standard.bool(forKey: NightSettings.proximityKey)
        if proximityWanted {
            proximityOn = NightScreen.monitorProximity(true)
        }
        logScreen("night screen on")
    }

    func exitNightMode(reason: String) {
        guard nightMode else { return }
        nightMode = false
        NightScreen.keepAwake(false)
        if proximityOn {
            noteUncovered()
            _ = NightScreen.monitorProximity(false)
            proximityOn = false
        }
        restoreScreen()
        var line = "night screen off (\(reason)): controls shown \(controlsShown) times"
        if proximityWanted {
            line += String(format: ", sensor covered %d times for %.0f s in all", coverCount, coveredSeconds)
        }
        log.add("nightmode", line)
    }

    func noteControlsShown() {
        controlsShown += 1
        log.add("nightmode", "controls shown")
    }

    /// Called by the night screen when the proximity sensor changes.
    func proximityChanged() {
        guard proximityOn else { return }
        if NightScreen.proximityCovered {
            guard coveredSince == nil else { return }
            coveredSince = Date()
            coverCount += 1
            log.add("nightmode", "proximity sensor covered: the panel is off")
        } else {
            noteUncovered()
        }
    }

    private func noteUncovered() {
        guard let since = coveredSince else { return }
        let seconds = Date().timeIntervalSince(since)
        coveredSince = nil
        coveredSeconds += seconds
        log.add("nightmode", String(format: "proximity sensor uncovered after %.0f s", seconds))
    }

    private func dimScreen() {
        if savedBrightness == nil {
            savedBrightness = NightScreen.brightness
        }
        NightScreen.setBrightness(nightConfig.brightness)
    }

    private func restoreScreen() {
        guard let saved = savedBrightness else { return }
        NightScreen.setBrightness(saved)
        savedBrightness = nil
    }

    private func logScreen(_ what: String) {
        let now = NightScreen.brightness.map { String(format: "%.2f", $0) } ?? "unknown"
        let before = savedBrightness.map { String(format: "%.2f", $0) } ?? "-"
        let proximity = proximityWanted ? (proximityOn ? "on" : "unavailable") : "off"
        let indicator = UserDefaults.standard.string(forKey: NightSettings.indicatorKey) ?? "none"
        log.add(
            "nightmode",
            "\(what): brightness \(now) (was \(before)), auto-lock off, proximity \(proximity), indicator \(indicator), "
                + "app \(appActive ? "active" : "not active")")
    }

    // MARK: App phase

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            appActive = true
            if nightMode {
                NightScreen.keepAwake(true)
                dimScreen()
            }
            recorder.noteAppPhase("active")
        case .inactive:
            recorder.noteAppPhase("inactive")
        case .background:
            appActive = false
            // The brightness the app sets stays until the phone locks, even
            // with the app closed: give the user theirs back.
            if nightMode {
                restoreScreen()
            }
            recorder.noteAppPhase("background")
        @unknown default:
            recorder.noteAppPhase("unknown")
        }
    }
}
