import Foundation

/// Energy and peak of a set of samples.
public struct LevelMeasure: Equatable, Sendable {
    public static let floorDb = -120.0

    public var sumSquares: Double
    public var peak: Double
    public var count: Int

    public init(sumSquares: Double = 0, peak: Double = 0, count: Int = 0) {
        self.sumSquares = sumSquares
        self.peak = peak
        self.count = count
    }

    /// RMS level in dB relative to full scale (a full-scale sine is -3.01).
    public var rmsDb: Double {
        guard count > 0, sumSquares > 0 else { return Self.floorDb }
        return max(Self.floorDb, 10 * log10(sumSquares / Double(count)))
    }

    public var peakDb: Double {
        guard peak > 0 else { return Self.floorDb }
        return max(Self.floorDb, 20 * log10(peak))
    }

    mutating func merge(_ other: LevelMeasure) {
        sumSquares += other.sumSquares
        peak = max(peak, other.peak)
        count += other.count
    }
}

/// Accumulates samples into fixed bins on the stream's frame timeline so the
/// level of any time range can be read back, whatever size the capture
/// buffers happen to be.
public struct LevelAccumulator: Sendable {
    public let sampleRate: Double
    public let binFrames: Int64
    private var bins: [Int64: LevelMeasure] = [:]

    public init(sampleRate: Double, binSeconds: Double = 0.05) {
        self.sampleRate = sampleRate
        self.binFrames = max(1, Int64((sampleRate * binSeconds).rounded()))
    }

    public var binCount: Int { bins.count }

    /// Adds mono samples whose first frame sits at `startFrame`.
    public mutating func add(samples: UnsafeBufferPointer<Float>, startFrame: Int64) {
        var index = 0
        var frame = max(0, startFrame)
        let total = samples.count
        while index < total {
            let bin = frame / binFrames
            let binEnd = (bin + 1) * binFrames
            let n = Int(min(Int64(total - index), binEnd - frame))
            var sum = 0.0
            var peak: Float = 0
            for i in index ..< index + n {
                let v = samples[i]
                if v.isFinite {
                    sum += Double(v) * Double(v)
                    let a = abs(v)
                    if a > peak { peak = a }
                }
            }
            bins[bin, default: LevelMeasure()].merge(
                LevelMeasure(sumSquares: sum, peak: Double(peak), count: n))
            index += n
            frame += Int64(n)
        }
    }

    public mutating func add(samples: [Float], startFrame: Int64) {
        samples.withUnsafeBufferPointer { add(samples: $0, startFrame: startFrame) }
    }

    /// Level over the bins whose centre lies in `[from, to)` seconds; nil when
    /// no samples were recorded there.
    public func measure(from: Double, to: Double) -> LevelMeasure? {
        guard to > from else { return nil }
        let half = Double(binFrames) / 2
        let fromFrame = from * sampleRate
        let toFrame = to * sampleRate
        var bin = Int64(((fromFrame - half) / Double(binFrames)).rounded(.up))
        if bin < 0 { bin = 0 }
        var result = LevelMeasure()
        while Double(bin * binFrames) + half < toFrame {
            if let m = bins[bin] { result.merge(m) }
            bin += 1
        }
        return result.count > 0 ? result : nil
    }

    /// Drops the bins that end at or before `time` seconds.
    public mutating func removeBins(before time: Double) {
        let frame = Int64((time * sampleRate).rounded(.down))
        guard frame > 0, !bins.isEmpty else { return }
        bins = bins.filter { ($0.key + 1) * binFrames > frame }
    }
}
