import Foundation

/// Battery and temperature at one moment.
public struct DeviceReading: Codable, Equatable, Sendable {
    public var time: Date
    /// 0...1; nil when the system does not report it.
    public var batteryLevel: Double?
    /// "unplugged", "charging", "full" or "unknown".
    public var batteryState: String
    /// "nominal", "fair", "serious" or "critical".
    public var thermalState: String
    public var lowPowerMode: Bool

    public init(time: Date, batteryLevel: Double?, batteryState: String, thermalState: String, lowPowerMode: Bool) {
        self.time = time
        self.batteryLevel = batteryLevel
        self.batteryState = batteryState
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
    }

    public var summary: String {
        let level = batteryLevel.map { String(format: "%.0f%%", $0 * 100) } ?? "?"
        return "battery \(level) \(batteryState), thermal \(thermalState)" + (lowPowerMode ? ", low power mode" : "")
    }
}

/// Running totals of a night; anything other than rows and audio growing
/// points at a problem worth reading in the session log.
public struct NightCounters: Codable, Equatable, Sendable {
    public var windows = 0
    /// Rows written without classes because the classifier was silent.
    public var unclassifiedWindows = 0
    public var audioSeconds = 0.0
    public var audioSegments = 0
    public var audioWriteErrors = 0
    public var interruptions = 0
    /// Seconds without capture, summed over all interruptions.
    public var interruptedSeconds = 0.0
    public var captureRestarts = 0
    public var classifierFailures = 0
    /// Jumps in the capture clock: audio was dropped or repeated.
    public var discontinuities = 0
    public var backgroundTransitions = 0

    public init() {}
}

/// Contents of `night.json`. Rewritten as the night goes on; a night without
/// `endedAt` was cut short (crash, app closed, battery).
public struct NightInfo: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var id: String
    public var startedAt: Date
    public var endedAt: Date?
    public var endReason: String?
    public var updatedAt: Date
    public var timeZone: String
    public var appVersion: String
    public var appBuild: String
    public var coreVersion: String
    public var deviceModel: String
    public var systemVersion: String
    public var engine: String
    public var capture: CaptureConfig
    /// Window length the classifier actually used.
    public var windowSeconds: Double?
    public var input: String?
    public var sampleRate: Double?
    public var channels: Int?
    public var deviceAtStart: DeviceReading?
    public var deviceAtEnd: DeviceReading?
    public var counters = NightCounters()

    public init(
        id: String,
        startedAt: Date,
        timeZone: String,
        appVersion: String,
        appBuild: String,
        deviceModel: String,
        systemVersion: String,
        engine: String,
        capture: CaptureConfig
    ) {
        self.id = id
        self.startedAt = startedAt
        self.updatedAt = startedAt
        self.timeZone = timeZone
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.coreVersion = SleepCore.version
        self.deviceModel = deviceModel
        self.systemVersion = systemVersion
        self.engine = engine
        self.capture = capture
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> NightInfo {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NightInfo.self, from: data)
    }
}
