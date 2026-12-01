import Foundation
import Testing
@testable import SleepCore

private let bogota = TimeZone(secondsFromGMT: -5 * 3600)!
private let origin = Date(timeIntervalSince1970: 1_796_000_000)

private func sine(amplitude: Float, frames: Int, sampleRate: Double = 48_000, frequency: Double = 440) -> [Float] {
    (0..<frames).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / sampleRate)) }
}

private func assembler(
    window: Double = 1, overlap: Double = 0, latency: Double = 3, watchCount: Int = 0
) -> WindowAssembler {
    WindowAssembler(
        sampleRate: 1000, windowSeconds: window, overlapFactor: overlap, maxLatency: latency,
        watchCount: watchCount, origin: origin, originOffset: 100, engine: "test")
}

private func result(_ start: Double, _ duration: Double = 1, label: String = "snoring") -> WindowClassification {
    WindowClassification(start: start, duration: duration, top: [ClassScore(label: label, confidence: 0.9)])
}

// MARK: Level

@Test func fullScaleSineIsMinusThreeDb() {
    var levels = LevelAccumulator(sampleRate: 48_000)
    levels.add(samples: sine(amplitude: 1, frames: 48_000), startFrame: 0)
    let level = levels.measure(from: 0, to: 1)
    #expect(level != nil)
    #expect(abs(level!.rmsDb - -3.01) < 0.02)
    #expect(abs(level!.peakDb) < 0.01)
    #expect(level!.count == 48_000)
}

@Test func silenceSitsOnTheFloor() {
    var levels = LevelAccumulator(sampleRate: 48_000)
    levels.add(samples: [Float](repeating: 0, count: 4800), startFrame: 0)
    let level = levels.measure(from: 0, to: 0.1)
    #expect(level?.rmsDb == LevelMeasure.floorDb)
    #expect(level?.peakDb == LevelMeasure.floorDb)
}

@Test func levelIsReadPerTimeRangeWhateverTheBufferSize() {
    var levels = LevelAccumulator(sampleRate: 1000)
    // One second quiet, one second loud, delivered in odd-sized buffers.
    let samples = [Float](repeating: 0.01, count: 1000) + [Float](repeating: 0.5, count: 1000)
    var frame = 0
    for size in [333, 700, 17, 950] {
        levels.add(samples: Array(samples[frame..<frame + size]), startFrame: Int64(frame))
        frame += size
    }
    #expect(frame == 2000)
    #expect(abs(levels.measure(from: 0, to: 1)!.rmsDb - -40) < 0.01)
    #expect(abs(levels.measure(from: 1, to: 2)!.rmsDb - -6.02) < 0.01)
    #expect(levels.measure(from: 2, to: 3) == nil)
}

@Test func nonFiniteSamplesDoNotPoisonTheLevel() {
    var levels = LevelAccumulator(sampleRate: 1000)
    levels.add(samples: [0.5, .nan, .infinity, 0.5], startFrame: 0)
    let level = levels.measure(from: 0, to: 0.05)!
    #expect(level.sumSquares == 0.5)
    #expect(level.peak == 0.5)
}

@Test func oldBinsAreDropped() {
    var levels = LevelAccumulator(sampleRate: 1000)
    levels.add(samples: [Float](repeating: 0.1, count: 10_000), startFrame: 0)
    #expect(levels.binCount == 200)
    levels.removeBins(before: 9)
    #expect(levels.binCount == 20)
    #expect(levels.measure(from: 0, to: 9) == nil)
    #expect(levels.measure(from: 9, to: 10) != nil)
}

// MARK: Assembler

@Test func rowsFollowTheClassifier() {
    var a = assembler()
    a.addSamples([Float](repeating: 0.5, count: 2000), startFrame: 0)
    var rows = a.addClassification(result(0), streamTime: 1.1)
    rows += a.addClassification(result(1), streamTime: 2.0)
    rows += a.advance(to: 2.0)
    #expect(rows.count == 2)
    #expect(rows.map(\.offset) == [100, 101])
    #expect(rows[1].time == origin.addingTimeInterval(1))
    #expect(rows.allSatisfy { $0.isClassified && $0.engine == "test" })
    #expect(abs(rows[0].rmsDb! - -6.02) < 0.01)
}

@Test func overlappingWindowsEachGetARow() {
    var a = assembler(window: 1, overlap: 0.5)
    a.addSamples([Float](repeating: 0.5, count: 3000), startFrame: 0)
    var rows: [Window] = []
    for start in [0.0, 0.5, 1.0, 1.5] {
        rows += a.addClassification(result(start), streamTime: start + 1)
    }
    #expect(rows.map(\.offset) == [100, 100.5, 101, 101.5])
    #expect(rows.allSatisfy { $0.duration == 1 && $0.isClassified })
    #expect(a.lateClassifications == 0)
}

@Test func silentClassifierStillProducesLevelRows() {
    var a = assembler(latency: 3)
    a.addSamples([Float](repeating: 0.5, count: 10_000), startFrame: 0)
    #expect(a.advance(to: 3.9).isEmpty)
    let rows = a.advance(to: 10)
    // Rows are held back by the latency: 0...6 are due at t = 10.
    #expect(rows.map(\.offset) == [100, 101, 102, 103, 104, 105, 106])
    #expect(rows.allSatisfy { !$0.isClassified && $0.rmsDb != nil })
}

@Test func gapInClassificationsIsFilled() {
    var a = assembler()
    a.addSamples([Float](repeating: 0.5, count: 6000), startFrame: 0)
    var rows = a.addClassification(result(0), streamTime: 1)
    rows += a.addClassification(result(4), streamTime: 5)
    #expect(rows.map(\.offset) == [100, 101, 102, 103, 104])
    #expect(rows.map(\.isClassified) == [true, false, false, false, true])
}

@Test func finishCoversTheTail() {
    var a = assembler()
    a.addSamples([Float](repeating: 0.5, count: 2600), startFrame: 0)
    var rows = a.addClassification(result(0), streamTime: 1)
    rows += a.finish(at: 2.6)
    #expect(rows.map(\.offset) == [100, 101, 102])
    #expect(abs(rows[2].duration - 0.6) < 1e-9)
    #expect(a.finish(at: 2.6).isEmpty)
}

@Test func lateAndImpossibleClassificationsAreCounted() {
    var a = assembler(latency: 2)
    a.addSamples([Float](repeating: 0.5, count: 10_000), startFrame: 0)
    _ = a.advance(to: 10)
    let late = a.addClassification(result(1), streamTime: 10)
    #expect(late.count == 1)
    #expect(a.lateClassifications == 1)

    // A result from the future or with a broken range must not loop forever.
    #expect(a.addClassification(result(1e9), streamTime: 10).isEmpty)
    #expect(a.addClassification(result(.nan), streamTime: 10).isEmpty)
    #expect(a.addClassification(result(3, 0), streamTime: 10).isEmpty)
    #expect(a.rejectedClassifications == 3)
}

@Test func watchedColumnsArePaddedOnFillerRows() {
    var a = assembler(latency: 0, watchCount: 3)
    a.addSamples([Float](repeating: 0.5, count: 2000), startFrame: 0)
    let rows = a.advance(to: 2)
    #expect(rows.count == 2)
    #expect(rows[0].watched == [nil, nil, nil])
}

// MARK: Time

@Test func isoTimestampsRoundTrip() {
    let date = Date(timeIntervalSince1970: 1_796_000_000.25)
    let text = TimeFormat.iso(date, timeZone: bogota)
    #expect(text.hasSuffix(".250-05:00"))
    #expect(TimeFormat.parseISO(text) == date)

    let utc = TimeZone(secondsFromGMT: 0)!
    #expect(TimeFormat.iso(Date(timeIntervalSince1970: 0), timeZone: utc) == "1970-01-01T00:00:00.000+00:00")
    #expect(TimeFormat.parseISO("1970-01-01T00:00:01Z") == Date(timeIntervalSince1970: 1))
    #expect(TimeFormat.parseISO("1970-01-01T01:00:00.5+01:00") == Date(timeIntervalSince1970: 0.5))
    #expect(TimeFormat.parseISO("not a date") == nil)
}

@Test func millisecondsCarryIntoTheNextSecond() {
    let utc = TimeZone(secondsFromGMT: 0)!
    let text = TimeFormat.iso(Date(timeIntervalSince1970: 59.9996), timeZone: utc)
    #expect(text == "1970-01-01T00:01:00.000+00:00")
}

@Test func nightIDUsesLocalTime() {
    let utc = TimeZone(secondsFromGMT: 0)!
    #expect(TimeFormat.nightID(for: Date(timeIntervalSince1970: 0), timeZone: utc) == "1970-01-01_00-00-00")
    #expect(TimeFormat.nightID(for: Date(timeIntervalSince1970: 0), timeZone: bogota) == "1969-12-31_19-00-00")
}

// MARK: CSV

@Test func csvRoundTrips() throws {
    let csv = WindowCSV(topCount: 3, watchLabels: ["snoring", "cough"], timeZone: bogota)
    let windows = [
        Window(
            time: origin, offset: 0, duration: 1, rmsDb: -42.5, peakDb: -20.25, engine: "apple-sn-v1",
            top: [ClassScore(label: "snoring", confidence: 0.875), ClassScore(label: "odd, \"label\"", confidence: 0.5)],
            watched: [0.875, nil]),
        Window(
            time: origin.addingTimeInterval(0.5), offset: 0.5, duration: 1, rmsDb: nil, peakDb: nil,
            engine: "apple-sn-v1", top: [], watched: [nil, nil]),
    ]
    let text = ([csv.header] + windows.map(csv.row(for:))).joined(separator: "\n") + "\n"
    #expect(csv.header == "time,offset_s,duration_s,rms_dbfs,peak_dbfs,engine,class1,conf1,class2,conf2,class3,conf3,w_snoring,w_cough")

    let parsed = try WindowCSV.parse(text, timeZone: bogota)
    #expect(parsed.csv == csv)
    #expect(parsed.windows == windows)
    #expect(parsed.skippedLines == 0)
    #expect(parsed.windows[1].isClassified == false)
}

@Test func truncatedLastRowIsSkipped() throws {
    let csv = WindowCSV(topCount: 1, watchLabels: [], timeZone: bogota)
    let row = csv.row(for: Window(time: origin, offset: 0, duration: 1, rmsDb: -30, peakDb: -10, engine: "e"))
    let text = csv.header + "\r\n" + row + "\r\n" + String(row.prefix(30))
    let parsed = try WindowCSV.parse(text, timeZone: bogota)
    #expect(parsed.windows.count == 1)
    #expect(parsed.skippedLines == 1)
}

@Test func unknownHeaderIsRejected() {
    #expect(throws: WindowCSV.ParseError.self) { try WindowCSV.parse("a,b,c\n1,2,3\n") }
    #expect(throws: WindowCSV.ParseError.missingHeader) { try WindowCSV.parse("") }
}

// MARK: Config and night info

@Test func missingConfigKeysKeepDefaults() throws {
    let config = try Config.decode(Data(#"{"capture": {"windowSeconds": 3, "micDataSource": "Front"}}"#.utf8))
    #expect(config.capture.windowSeconds == 3)
    #expect(config.capture.overlapFactor == CaptureConfig().overlapFactor)
    #expect(config.capture.sanitized().micDataSource == "front")
    #expect(try Config.decode(Data("{}".utf8)) == Config())
    #expect(try Config.decode(Config().encoded()) == Config())
}

@Test func configValuesAreForcedIntoRange() {
    var capture = CaptureConfig()
    capture.windowSeconds = 0
    capture.overlapFactor = 1
    capture.topClassCount = -3
    capture.audioSegmentMinutes = .nan
    capture.audioBitRates = [0, 32_000, 9_999_999]
    capture.micDataSource = "  "
    let clean = capture.sanitized()
    #expect(clean.windowSeconds == 0.5)
    #expect(clean.overlapFactor == 0.9)
    #expect(clean.hopSeconds > 0)
    #expect(clean.topClassCount == 0)
    #expect(clean.audioSegmentMinutes == 10)
    #expect(clean.audioBitRates == [32_000])
    #expect(clean.micDataSource == "auto")
}

@Test func nightInfoRoundTrips() throws {
    var info = NightInfo(
        id: "2026-12-01_23-15-02", startedAt: Date(timeIntervalSince1970: 1_796_000_000),
        timeZone: "America/Bogota", appVersion: "0.1.0", appBuild: "2", deviceModel: "iPhone16,2",
        systemVersion: "27.2.1", engine: "apple-sn-v1", capture: CaptureConfig())
    info.deviceAtStart = DeviceReading(
        time: info.startedAt, batteryLevel: 0.8, batteryState: "charging", thermalState: "nominal", lowPowerMode: false)
    info.counters.windows = 12
    let decoded = try NightInfo.decode(info.encoded())
    #expect(decoded == info)
    #expect(decoded.endedAt == nil)
    #expect(info.deviceAtStart?.summary == "battery 80% charging, thermal nominal")
}
