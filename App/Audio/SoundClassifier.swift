import AVFoundation
import SleepCore
import SoundAnalysis

struct ClassifierOptions: Sendable {
    var windowSeconds: Double
    var overlapFactor: Double
    var topCount: Int
    var watchLabels: [String]
}

struct ClassifierStart: Sendable {
    /// Window length the engine actually uses.
    var windowSeconds: Double
    /// Lines for the log.
    var notes: [String]
}

enum ClassifierEvent: Sendable {
    case window(WindowClassification)
    case failed(String)
    case completed
}

/// A sound classification engine. There is one implementation today (Apple's
/// built-in classifier); YAMNet would be the second. Everything downstream
/// only sees labels and confidences.
///
/// All methods are called from one queue. Results are collected with
/// `drain()` rather than pushed, so an engine may produce them on any thread.
protocol SoundClassifier: AnyObject {
    /// Written to the `engine` column of `windows.csv`.
    var engineName: String { get }
    /// Every label the engine can report; filled in by `start`.
    var knownLabels: [String] { get }

    func start(format: AVAudioFormat, options: ClassifierOptions) throws -> ClassifierStart
    /// `framePosition` counts frames on the caller's stream timeline; times
    /// in the results use the same timeline.
    func analyze(_ buffer: AVAudioPCMBuffer, at framePosition: Int64)
    /// Returns what was produced since the last call.
    func drain() -> [ClassifierEvent]
    func stop()
}

/// `SNClassifySoundRequest` version 1 on a live stream.
final class AppleSoundClassifier: NSObject, SoundClassifier, SNResultsObserving, @unchecked Sendable {
    let engineName = "apple-sn-v1"
    private(set) var knownLabels: [String] = []

    // Caller's queue only.
    private var analyzer: SNAudioStreamAnalyzer?
    private var request: SNClassifySoundRequest?
    private var sampleRate = 48_000.0
    private var baseFrame: Int64?

    // Shared with the observer callbacks, which may arrive on another thread.
    private let lock = NSLock()
    private var pending: [ClassifierEvent] = []
    private var topCount = 5
    private var watchLabels: [String] = []
    private var baseSeconds = 0.0
    /// Callbacks of any other request are stale and ignored.
    private var activeRequest: ObjectIdentifier?

    func start(format: AVAudioFormat, options: ClassifierOptions) throws -> ClassifierStart {
        stop()

        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        var notes = [
            "defaults: window \(Self.text(request.windowDuration.seconds)) s, overlap \(request.overlapFactor); "
                + "allowed window \(Self.constraintText(request.windowDurationConstraint))",
        ]
        request.windowDuration = Self.allowedDuration(
            near: options.windowSeconds, constraint: request.windowDurationConstraint,
            fallback: request.windowDuration)
        request.overlapFactor = options.overlapFactor
        let windowSeconds = request.windowDuration.seconds
        notes.append(
            "using window \(Self.text(windowSeconds)) s, overlap \(request.overlapFactor), "
                + "\(request.knownClassifications.count) classes")

        let analyzer = SNAudioStreamAnalyzer(format: format)
        try analyzer.add(request, withObserver: self)

        knownLabels = request.knownClassifications
        sampleRate = format.sampleRate
        baseFrame = nil
        lock.withLock {
            pending.removeAll()
            topCount = options.topCount
            watchLabels = options.watchLabels
            baseSeconds = 0
            activeRequest = ObjectIdentifier(request)
        }
        self.analyzer = analyzer
        self.request = request
        return ClassifierStart(
            windowSeconds: windowSeconds.isFinite && windowSeconds > 0 ? windowSeconds : options.windowSeconds,
            notes: notes)
    }

    func analyze(_ buffer: AVAudioPCMBuffer, at framePosition: Int64) {
        guard let analyzer else { return }
        // Each analyzer sees positions starting at zero; the offset is added
        // back to its results.
        let base: Int64
        if let baseFrame {
            base = baseFrame
        } else {
            base = framePosition
            baseFrame = framePosition
            let seconds = sampleRate > 0 ? Double(framePosition) / sampleRate : 0
            lock.withLock { baseSeconds = seconds }
        }
        analyzer.analyze(buffer, atAudioFramePosition: framePosition - base)
    }

    func drain() -> [ClassifierEvent] {
        lock.withLock {
            let events = pending
            pending.removeAll(keepingCapacity: true)
            return events
        }
    }

    func stop() {
        guard let analyzer else { return }
        // Results that completing the analysis produces are still collected;
        // anything that arrives after this method returns is not.
        analyzer.completeAnalysis()
        lock.withLock { activeRequest = nil }
        analyzer.removeAllRequests()
        self.analyzer = nil
        request = nil
        baseFrame = nil
    }

    // MARK: SNResultsObserving

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let id = ObjectIdentifier(request)
        let (isActive, topCount, watchLabels, baseSeconds) = lock.withLock {
            (activeRequest == id, self.topCount, self.watchLabels, self.baseSeconds)
        }
        guard isActive else { return }
        let top = result.classifications.prefix(topCount).map {
            ClassScore(label: $0.identifier, confidence: $0.confidence)
        }
        let watched = watchLabels.map { result.classification(forIdentifier: $0)?.confidence }
        let window = WindowClassification(
            start: result.timeRange.start.seconds + baseSeconds,
            duration: result.timeRange.duration.seconds,
            top: top,
            watched: watched)
        lock.withLock { pending.append(.window(window)) }
    }

    func request(_ request: any SNRequest, didFailWithError error: any Error) {
        let id = ObjectIdentifier(request)
        let message = describe(error)
        lock.withLock {
            if activeRequest == id { pending.append(.failed(message)) }
        }
    }

    func requestDidComplete(_ request: any SNRequest) {
        let id = ObjectIdentifier(request)
        lock.withLock {
            if activeRequest == id { pending.append(.completed) }
        }
    }

    // MARK: Window duration

    private static func allowedDuration(
        near seconds: Double, constraint: SNTimeDurationConstraint, fallback: CMTime
    ) -> CMTime {
        switch constraint {
        case .durationRange(let range):
            let low = range.start.seconds
            let high = range.end.seconds
            guard low.isFinite, high.isFinite, high >= low else { return fallback }
            return CMTime(seconds: min(max(seconds, low), high), preferredTimescale: 48_000)
        case .enumeratedDurations(let durations):
            let closest = durations.min { abs($0.seconds - seconds) < abs($1.seconds - seconds) }
            return closest ?? fallback
        @unknown default:
            return fallback
        }
    }

    private static func constraintText(_ constraint: SNTimeDurationConstraint) -> String {
        switch constraint {
        case .durationRange(let range):
            return "\(text(range.start.seconds))-\(text(range.end.seconds)) s"
        case .enumeratedDurations(let durations):
            return "one of " + durations.map { text($0.seconds) }.joined(separator: ", ") + " s"
        @unknown default:
            return "unknown"
        }
    }

    private static func text(_ seconds: Double) -> String {
        String(format: "%.3f", seconds)
    }
}
