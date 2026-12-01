import Foundation

/// What the Shortcuts actions report about the recorder.
public struct SessionSnapshot: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case idle, starting, recording, interrupted, stopping
    }

    public var phase: Phase
    public var audioSeconds: Double
    public var windows: Int
    public var unclassifiedWindows: Int
    public var interruptions: Int

    public init(
        phase: Phase, audioSeconds: Double = 0, windows: Int = 0, unclassifiedWindows: Int = 0, interruptions: Int = 0
    ) {
        self.phase = phase
        self.audioSeconds = audioSeconds
        self.windows = windows
        self.unclassifiedWindows = unclassifiedWindows
        self.interruptions = interruptions
    }
}

/// Spanish sentences for the Shortcuts actions. Numbers are written without
/// locale formatting so the text is the same everywhere.
public enum SessionText {
    public static func status(_ s: SessionSnapshot) -> String {
        switch s.phase {
        case .idle:
            return "No hay ninguna noche en curso."
        case .starting:
            return "La noche se está iniciando."
        case .stopping:
            return "La noche se está cerrando."
        case .recording:
            return "Grabando. \(details(s))"
        case .interrupted:
            return "Captura interrumpida; se reanudará sola. \(details(s))"
        }
    }

    /// Report of a night that has just been closed, from its last snapshot.
    public static func ended(_ s: SessionSnapshot) -> String {
        "Noche terminada. \(details(s))"
    }

    /// e.g. `1 h 05 min de audio, 7800 ventanas (12 sin clases, 0,2 %), 1 interrupción.`
    public static func details(_ s: SessionSnapshot) -> String {
        var text = "\(duration(s.audioSeconds)) de audio, \(s.windows) ventanas"
        if s.windows > 0 {
            text += " (\(s.unclassifiedWindows) sin clases, \(percent(s.unclassifiedWindows, of: s.windows)))"
        }
        switch s.interruptions {
        case 0: text += ", sin interrupciones."
        case 1: text += ", 1 interrupción."
        default: text += ", \(s.interruptions) interrupciones."
        }
        return text
    }

    /// `45 s`, `12 min 05 s`, `7 h 42 min`.
    public static func duration(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(Int(seconds.rounded()), 0) : 0
        let h = total / 3600
        let m = (total % 3600) / 60
        let sec = total % 60
        if h > 0 { return "\(h) h " + twoDigits(m) + " min" }
        if m > 0 { return "\(m) min " + twoDigits(sec) + " s" }
        return "\(sec) s"
    }

    /// One decimal with a comma, e.g. `0,2 %`.
    static func percent(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "0 %" }
        let tenths = Int((Double(part) * 1000 / Double(whole)).rounded())
        return "\(tenths / 10),\(tenths % 10) %"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
