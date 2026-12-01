import AVFoundation
import SleepCore

/// Writes the full-night audio as a series of AAC files (`part-0001.m4a`,
/// ...). An `.m4a` that is not closed properly cannot be read, so short
/// segments bound what a crash can lose. Every segment is one unbroken piece
/// of audio and is listed in `segments.csv` with the time it starts at.
///
/// Not thread-safe: used from the recorder's queue only.
final class SegmentedAudioWriter {
    private let directory: URL
    private let index: LineFile?
    private let segmentSeconds: Double
    private let log: SessionLog

    /// Bit rates still to try; nil is the encoder's default. The first entry
    /// is the one in use.
    private var ladder: [Int?]
    /// True once a segment has accepted audio with the first entry.
    private var bitRateConfirmed = false

    private var file: AVAudioFile?
    private var fileURL: URL?
    private var framesInSegment: Int64 = 0
    /// Row of `segments.csv` for the open file, written once it holds audio.
    private var pendingIndexLine: String?
    private var nextIndex = 1
    private var consecutiveFailures = 0

    private(set) var disabled = false
    private(set) var segmentCount = 0
    private(set) var writeErrors = 0

    init(directory: URL, indexURL: URL, bitRates: [Int], segmentSeconds: Double, log: SessionLog) {
        self.directory = directory
        self.segmentSeconds = segmentSeconds
        self.log = log
        self.ladder = bitRates.map { Optional($0) } + [nil]
        self.index = LineFile(url: indexURL, header: "index,file,time,offset_s,sample_rate,channels,bit_rate")
    }

    /// Appends a buffer. `nightOffset` and `time` say when its first frame
    /// was captured; they are recorded when the buffer opens a new segment.
    func write(_ buffer: AVAudioPCMBuffer, nightOffset: Double, time: Date) {
        guard !disabled else { return }

        if let file {
            let current = file.processingFormat
            let full = Double(framesInSegment) >= segmentSeconds * current.sampleRate
            let changed = current.sampleRate != buffer.format.sampleRate
                || current.channelCount != buffer.format.channelCount
            if full || changed {
                closeSegment()
            }
        }

        // The encoder may refuse a bit rate when the file is created or on
        // the first write. In both cases step down the ladder and try the
        // same buffer again, so no audio is lost while settling.
        while !disabled {
            if file == nil, !openSegment(format: buffer.format, nightOffset: nightOffset, time: time) {
                return
            }
            guard let file else { return }
            do {
                try file.write(from: buffer)
                framesInSegment += Int64(buffer.frameLength)
                if let line = pendingIndexLine {
                    index?.append(line)
                    pendingIndexLine = nil
                }
                bitRateConfirmed = true
                consecutiveFailures = 0
                return
            } catch {
                writeErrors += 1
                let firstWrite = framesInSegment == 0
                log.add("audiofile", "write failed (bit rate \(bitRateText)): \(describe(error))")
                discardSegment(deleteFile: firstWrite)
                if firstWrite, stepDown() {
                    continue
                }
                noteFailure()
                return
            }
        }
    }

    /// Finishes the current file. The next buffer starts a new one.
    func closeSegment() {
        file?.close()
        file = nil
        fileURL = nil
        framesInSegment = 0
        pendingIndexLine = nil
    }

    private func openSegment(format: AVAudioFormat, nightOffset: Double, time: Date) -> Bool {
        while true {
            let name = String(format: "part-%04d.m4a", nextIndex)
            let url = directory.appendingPathComponent(name)
            var settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: Int(format.channelCount),
            ]
            if let bitRate = ladder.first ?? nil {
                settings[AVEncoderBitRateKey] = bitRate
            }
            do {
                // Same layout as the capture buffers: 32-bit float, one
                // plane per channel.
                file = try AVAudioFile(
                    forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                fileURL = url
                framesInSegment = 0
                segmentCount += 1
                pendingIndexLine =
                    "\(nextIndex),\(name),\(TimeFormat.iso(time, timeZone: .current)),"
                    + String(format: "%.3f", nightOffset)
                    + ",\(Int(format.sampleRate)),\(format.channelCount),\(bitRateText)"
                nextIndex += 1
                return true
            } catch {
                writeErrors += 1
                log.add("audiofile", "could not create \(name) (bit rate \(bitRateText)): \(describe(error))")
                try? FileManager.default.removeItem(at: url)
                if stepDown() {
                    continue
                }
                noteFailure()
                return false
            }
        }
    }

    private var bitRateText: String {
        if let bitRate = ladder.first ?? nil {
            return "\(bitRate)"
        }
        return "default"
    }

    /// Moves to the next bit rate. False when the current one is known to
    /// work or there is nothing left to try.
    private func stepDown() -> Bool {
        guard !bitRateConfirmed, ladder.count > 1 else { return false }
        ladder.removeFirst()
        log.add("audiofile", "trying bit rate \(bitRateText)")
        return true
    }

    private func discardSegment(deleteFile: Bool) {
        let url = fileURL
        file = nil
        fileURL = nil
        framesInSegment = 0
        pendingIndexLine = nil
        if deleteFile, let url {
            // Nothing was written: reuse the number for the next attempt.
            try? FileManager.default.removeItem(at: url)
            segmentCount -= 1
            nextIndex -= 1
        }
    }

    private func noteFailure() {
        consecutiveFailures += 1
        if consecutiveFailures >= 5 {
            disabled = true
            log.add("audiofile", "giving up on the full-night audio after repeated errors")
        }
    }
}
