import Foundation

/// What a classifier reported for one window, on the stream timeline
/// (seconds since the first frame of the stream).
public struct WindowClassification: Equatable, Sendable {
    public var start: Double
    public var duration: Double
    public var top: [ClassScore]
    public var watched: [Double?]

    public init(start: Double, duration: Double, top: [ClassScore], watched: [Double?] = []) {
        self.start = start
        self.duration = duration
        self.top = top
        self.watched = watched
    }
}

/// Joins sound levels and classifier results into `Window` rows.
///
/// Rows normally follow the classifier: one per result, with the level of the
/// same time range. When the classifier is silent, level-only filler rows are
/// emitted once `maxLatency` has passed, so the CSV never has a hole while
/// audio is arriving: a row without classes means the classifier failed, a
/// missing row means capture failed.
public struct WindowAssembler: Sendable {
    public let origin: Date
    public let originOffset: Double
    public let engine: String
    public let windowSeconds: Double
    public let overlapFactor: Double
    /// Step of the filler rows.
    public let hop: Double
    public let maxLatency: Double
    public let watchCount: Int

    /// Stream time up to which rows have been emitted.
    public private(set) var cursor: Double = 0
    /// Results that arrived after their time range had been filled in.
    public private(set) var lateClassifications = 0
    /// Results with an impossible time range, dropped.
    public private(set) var rejectedClassifications = 0

    private var levels: LevelAccumulator

    /// - Parameters:
    ///   - origin: wall-clock time of stream time 0.
    ///   - originOffset: seconds between the start of the night and `origin`.
    public init(
        sampleRate: Double,
        windowSeconds: Double,
        overlapFactor: Double,
        maxLatency: Double,
        watchCount: Int,
        origin: Date,
        originOffset: Double,
        engine: String
    ) {
        let overlap = min(max(overlapFactor, 0), 0.9)
        self.origin = origin
        self.originOffset = originOffset
        self.engine = engine
        self.windowSeconds = max(0.1, windowSeconds)
        self.overlapFactor = overlap
        self.hop = max(0.1, max(0.1, windowSeconds) * (1 - overlap))
        self.maxLatency = max(0, maxLatency)
        self.watchCount = watchCount
        self.levels = LevelAccumulator(sampleRate: sampleRate)
    }

    public mutating func addSamples(_ samples: UnsafeBufferPointer<Float>, startFrame: Int64) {
        levels.add(samples: samples, startFrame: startFrame)
    }

    public mutating func addSamples(_ samples: [Float], startFrame: Int64) {
        levels.add(samples: samples, startFrame: startFrame)
    }

    /// Adds a classifier result. `streamTime` is how much audio has been
    /// received so far; a result that claims to lie beyond it is dropped.
    public mutating func addClassification(
        _ c: WindowClassification, streamTime: Double
    ) -> [Window] {
        guard c.start.isFinite, c.duration.isFinite, c.duration > 0,
              c.start >= -0.5, c.start <= streamTime + 1
        else {
            rejectedClassifications += 1
            return []
        }

        var out: [Window] = []
        let tolerance = hop * 0.5
        if c.start < cursor - tolerance {
            lateClassifications += 1
        } else {
            // The classifier skipped a stretch: cover it with filler rows.
            while c.start - cursor >= tolerance {
                let duration = min(hop, c.start - cursor)
                out.append(row(start: cursor, duration: duration, classification: nil))
                cursor += duration
            }
        }

        out.append(row(start: c.start, duration: c.duration, classification: c))
        let step = max(0.1, c.duration * (1 - overlapFactor))
        cursor = max(cursor, c.start + step)
        prune()
        return out
    }

    /// Emits filler rows for audio the classifier should have reported by now.
    public mutating func advance(to streamTime: Double) -> [Window] {
        var out: [Window] = []
        while cursor + hop + maxLatency <= streamTime {
            out.append(row(start: cursor, duration: hop, classification: nil))
            cursor += hop
        }
        if !out.isEmpty { prune() }
        return out
    }

    /// Covers whatever is left when the stream ends at `streamTime`.
    public mutating func finish(at streamTime: Double) -> [Window] {
        var out: [Window] = []
        while streamTime - cursor >= hop {
            out.append(row(start: cursor, duration: hop, classification: nil))
            cursor += hop
        }
        if streamTime - cursor >= 0.05 {
            out.append(row(start: cursor, duration: streamTime - cursor, classification: nil))
            cursor = streamTime
        }
        prune()
        return out
    }

    private func row(start: Double, duration: Double, classification: WindowClassification?) -> Window {
        let level = levels.measure(from: start, to: start + duration)
        var watched = classification?.watched ?? []
        if watched.count < watchCount {
            watched += Array(repeating: nil, count: watchCount - watched.count)
        }
        return Window(
            time: origin.addingTimeInterval(start),
            offset: originOffset + start,
            duration: duration,
            rmsDb: level?.rmsDb,
            peakDb: level?.peakDb,
            engine: engine,
            top: classification?.top ?? [],
            watched: watched)
    }

    private mutating func prune() {
        levels.removeBins(before: cursor - windowSeconds - 2)
    }
}
