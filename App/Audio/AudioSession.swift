import AVFoundation

/// The app's audio session: record only, minimal system processing.
/// Activated only while the app is in the foreground; never `playAndRecord`.
enum AudioSession {
    static var hasRecordPermission: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    /// Shows the system prompt the first time; afterwards returns the stored answer.
    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    static func configure() throws {
        try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: [])
    }

    static func activate() throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }

    /// Returns a note for the log when deactivation fails.
    static func deactivate() -> String? {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            return nil
        } catch {
            return "could not deactivate the session: \(describe(error))"
        }
    }

    /// One line per available input and per data source (the built-in
    /// microphones), for the log.
    static func describeInputs() -> [String] {
        let inputs = AVAudioSession.sharedInstance().availableInputs ?? []
        guard !inputs.isEmpty else { return ["no inputs available"] }
        var lines: [String] = []
        for port in inputs {
            lines.append("input \"\(port.portName)\" type \(port.portType.rawValue)")
            for source in port.dataSources ?? [] {
                let patterns = (source.supportedPolarPatterns ?? []).map(\.rawValue).joined(separator: "/")
                let selected = source.dataSourceID == port.selectedDataSource?.dataSourceID ? " (selected)" : ""
                lines.append(
                    "  source \"\(source.dataSourceName)\" orientation \(source.orientation?.rawValue ?? "-")"
                        + " location \(source.location?.rawValue ?? "-") patterns \(patterns.isEmpty ? "-" : patterns)\(selected)")
            }
        }
        return lines
    }

    /// Selects one of the built-in microphones by orientation or name
    /// ("bottom", "front", "back"). The session must already be active.
    /// Returns a note for the log.
    static func selectBuiltInDataSource(_ wanted: String) -> String {
        let name = wanted.lowercased()
        guard name != "auto", !name.isEmpty else { return "microphone: automatic" }
        let session = AVAudioSession.sharedInstance()
        guard let port = (session.availableInputs ?? []).first(where: { $0.portType == .builtInMic }) else {
            return "microphone \"\(wanted)\": no built-in microphone among the inputs"
        }
        let sources = port.dataSources ?? []
        guard let source = sources.first(where: {
            $0.orientation?.rawValue.lowercased() == name || $0.dataSourceName.lowercased() == name
        }) else {
            return "microphone \"\(wanted)\" not found among: " + sources.map(\.dataSourceName).joined(separator: ", ")
        }
        do {
            try session.setPreferredInput(port)
            try port.setPreferredDataSource(source)
            return "microphone: asked for \"\(source.dataSourceName)\""
        } catch {
            return "microphone \"\(wanted)\" could not be selected: \(describe(error))"
        }
    }

    /// The input in use, e.g. `iPhone Microphone / Front`.
    static func currentInputDescription() -> String {
        guard let port = AVAudioSession.sharedInstance().currentRoute.inputs.first else { return "no input" }
        if let source = port.selectedDataSource {
            return "\(port.portName) / \(source.dataSourceName)"
        }
        return port.portName
    }

    static func interruptionReasonName(_ raw: UInt?) -> String {
        guard let raw else { return "none" }
        let names: [UInt: String] = [
            0: "default", 1: "appWasSuspended", 2: "builtInMicMuted",
            3: "sceneWasBackgrounded", 4: "routeDisconnected",
        ]
        return "\(raw) (\(names[raw] ?? "unknown"))"
    }

    static func routeChangeReasonName(_ raw: UInt?) -> String {
        guard let raw else { return "none" }
        let names: [UInt: String] = [
            0: "unknown", 1: "newDeviceAvailable", 2: "oldDeviceUnavailable", 3: "categoryChange",
            4: "override", 6: "wakeFromSleep", 7: "noSuitableRouteForCategory", 8: "routeConfigurationChange",
        ]
        return "\(raw) (\(names[raw] ?? "unknown"))"
    }
}
