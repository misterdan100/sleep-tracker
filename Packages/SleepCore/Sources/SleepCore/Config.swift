import Foundation

/// Settings read from `config.json` in the app's Documents folder, so they
/// can be changed without recompiling. Every key is optional in the file;
/// missing keys keep their defaults.
public struct Config: Codable, Equatable, Sendable {
    public var capture: CaptureConfig
    public var nightMode: NightModeConfig

    public init(capture: CaptureConfig = CaptureConfig(), nightMode: NightModeConfig = NightModeConfig()) {
        self.capture = capture
        self.nightMode = nightMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capture = try container.decodeIfPresent(CaptureConfig.self, forKey: .capture) ?? CaptureConfig()
        nightMode = try container.decodeIfPresent(NightModeConfig.self, forKey: .nightMode) ?? NightModeConfig()
    }

    public static func decode(_ data: Data) throws -> Config {
        try JSONDecoder().decode(Config.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// How a night is captured. Event thresholds arrive with the event engine.
public struct CaptureConfig: Codable, Equatable, Sendable {
    /// Length of the audio each classification looks at.
    public var windowSeconds: Double = 1.0
    /// Overlap between successive windows, 0..<1. With 0.5 every sound sits
    /// near the centre of at least one window.
    public var overlapFactor: Double = 0.5
    /// How many of the best classes each row keeps.
    public var topClassCount: Int = 5
    /// Classes whose confidence is written on every row, even when they are
    /// not among the best. Labels are the engine's own.
    public var watchClasses: [String] = [
        "snoring", "breathing", "gasp", "cough", "speech", "whispering", "sneeze", "sigh", "silence",
    ]
    /// The full-night audio is cut into files of this length, so a crash
    /// loses one piece at most.
    public var audioSegmentMinutes: Double = 10
    /// AAC bit rates to try, in order; the encoder default is the last resort.
    public var audioBitRates: [Int] = [32_000, 48_000, 64_000]
    /// How often battery, temperature and counters go to the session log.
    public var statusLogMinutes: Double = 10
    /// Built-in microphone to use: "auto", "bottom", "front" or "back".
    public var micDataSource: String = "auto"
    /// Rows without classes are written when the classifier is this late.
    public var classifierMaxLatencySeconds: Double = 10
    /// After an interruption (call, alarm) capture resumes when the system
    /// says it ended or the app comes back to the front. If neither happens,
    /// the microphone is retried after this long. Kept above the 15 minutes
    /// an alarm can ring, so a retry never competes with it.
    public var interruptionRetryMinutes: Double = 20

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CaptureConfig()
        windowSeconds = try c.decodeIfPresent(Double.self, forKey: .windowSeconds) ?? d.windowSeconds
        overlapFactor = try c.decodeIfPresent(Double.self, forKey: .overlapFactor) ?? d.overlapFactor
        topClassCount = try c.decodeIfPresent(Int.self, forKey: .topClassCount) ?? d.topClassCount
        watchClasses = try c.decodeIfPresent([String].self, forKey: .watchClasses) ?? d.watchClasses
        audioSegmentMinutes = try c.decodeIfPresent(Double.self, forKey: .audioSegmentMinutes) ?? d.audioSegmentMinutes
        audioBitRates = try c.decodeIfPresent([Int].self, forKey: .audioBitRates) ?? d.audioBitRates
        statusLogMinutes = try c.decodeIfPresent(Double.self, forKey: .statusLogMinutes) ?? d.statusLogMinutes
        micDataSource = try c.decodeIfPresent(String.self, forKey: .micDataSource) ?? d.micDataSource
        classifierMaxLatencySeconds = try c.decodeIfPresent(Double.self, forKey: .classifierMaxLatencySeconds)
            ?? d.classifierMaxLatencySeconds
        interruptionRetryMinutes = try c.decodeIfPresent(Double.self, forKey: .interruptionRetryMinutes)
            ?? d.interruptionRetryMinutes
    }

    /// Step between successive windows.
    public var hopSeconds: Double { windowSeconds * (1 - overlapFactor) }

    /// A copy with every value forced into a range the capture code can
    /// handle, so a typo in the file cannot stall or crash a night.
    public func sanitized() -> CaptureConfig {
        var c = self
        c.windowSeconds = Self.clamp(windowSeconds, 0.5, 15, fallback: 1.0)
        c.overlapFactor = Self.clamp(overlapFactor, 0, 0.9, fallback: 0.5)
        c.topClassCount = min(max(topClassCount, 0), 20)
        c.watchClasses = Array(watchClasses.filter { !$0.isEmpty }.prefix(40))
        c.audioSegmentMinutes = Self.clamp(audioSegmentMinutes, 1, 120, fallback: 10)
        c.audioBitRates = audioBitRates.filter { $0 >= 8_000 && $0 <= 320_000 }
        c.statusLogMinutes = Self.clamp(statusLogMinutes, 1, 120, fallback: 10)
        let source = micDataSource.trimmingCharacters(in: .whitespaces).lowercased()
        c.micDataSource = source.isEmpty ? "auto" : source
        c.classifierMaxLatencySeconds = Self.clamp(classifierMaxLatencySeconds, 2, 120, fallback: 10)
        c.interruptionRetryMinutes = Self.clamp(interruptionRetryMinutes, 1, 240, fallback: 20)
        return c
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, low), high)
    }
}
