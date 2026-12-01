import Foundation

/// A sound class and the confidence a classifier gave it, in 0...1.
/// Labels are whatever the engine reports; event types are derived later
/// and do not depend on them.
public struct ClassScore: Equatable, Sendable, Codable {
    public var label: String
    public var confidence: Double

    public init(label: String, confidence: Double) {
        self.label = label
        self.confidence = confidence
    }
}

/// One analysis window: a row of `windows.csv`.
public struct Window: Equatable, Sendable {
    /// Wall-clock time of the first sample.
    public var time: Date
    /// Seconds since the night started.
    public var offset: Double
    public var duration: Double
    /// RMS level in dBFS over the window; nil when no samples covered it.
    public var rmsDb: Double?
    public var peakDb: Double?
    /// Classifier that was responsible for this window (e.g. "apple-sn-v1").
    public var engine: String
    /// Highest-confidence classes, best first. Empty when the classifier
    /// produced nothing for this window.
    public var top: [ClassScore]
    /// Confidences of the watched classes, aligned with
    /// `WindowCSV.watchLabels`; nil when the engine did not report the class.
    public var watched: [Double?]

    public init(
        time: Date,
        offset: Double,
        duration: Double,
        rmsDb: Double?,
        peakDb: Double?,
        engine: String,
        top: [ClassScore] = [],
        watched: [Double?] = []
    ) {
        self.time = time
        self.offset = offset
        self.duration = duration
        self.rmsDb = rmsDb
        self.peakDb = peakDb
        self.engine = engine
        self.top = top
        self.watched = watched
    }

    /// False for filler rows written when the classifier was silent.
    public var isClassified: Bool {
        !top.isEmpty || watched.contains { $0 != nil }
    }
}
