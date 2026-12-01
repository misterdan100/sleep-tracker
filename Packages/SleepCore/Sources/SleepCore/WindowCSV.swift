import Foundation

/// Reads and writes `windows.csv`.
///
/// Columns: `time, offset_s, duration_s, rms_dbfs, peak_dbfs, engine`, then
/// `classN, confN` for the top classes, then one `w_<label>` column per
/// watched class. Empty cells mean "no value".
public struct WindowCSV: Sendable, Equatable {
    public let topCount: Int
    public let watchLabels: [String]
    public let timeZone: TimeZone

    static let fixedColumns = ["time", "offset_s", "duration_s", "rms_dbfs", "peak_dbfs", "engine"]
    static let watchPrefix = "w_"

    public init(topCount: Int = 5, watchLabels: [String] = [], timeZone: TimeZone = .current) {
        self.topCount = max(0, topCount)
        self.watchLabels = watchLabels
        self.timeZone = timeZone
    }

    public var columns: [String] {
        var columns = Self.fixedColumns
        for i in 0..<topCount {
            columns.append("class\(i + 1)")
            columns.append("conf\(i + 1)")
        }
        columns += watchLabels.map { Self.watchPrefix + $0 }
        return columns
    }

    /// Header line, without the line break.
    public var header: String {
        columns.map(Self.escape).joined(separator: ",")
    }

    /// One row, without the line break.
    public func row(for window: Window) -> String {
        var fields: [String] = []
        fields.reserveCapacity(Self.fixedColumns.count + topCount * 2 + watchLabels.count)
        fields.append(TimeFormat.iso(window.time, timeZone: timeZone))
        fields.append(Self.number(window.offset, decimals: 3))
        fields.append(Self.number(window.duration, decimals: 3))
        fields.append(window.rmsDb.map { Self.number($0, decimals: 2) } ?? "")
        fields.append(window.peakDb.map { Self.number($0, decimals: 2) } ?? "")
        fields.append(Self.escape(window.engine))
        for i in 0..<topCount {
            if i < window.top.count {
                fields.append(Self.escape(window.top[i].label))
                fields.append(Self.number(window.top[i].confidence, decimals: 4))
            } else {
                fields.append("")
                fields.append("")
            }
        }
        for i in 0..<watchLabels.count {
            let value = i < window.watched.count ? window.watched[i] : nil
            fields.append(value.map { Self.number($0, decimals: 4) } ?? "")
        }
        return fields.joined(separator: ",")
    }

    // MARK: Reading

    public struct Parsed: Sendable, Equatable {
        public var csv: WindowCSV
        public var windows: [Window]
        /// Lines that could not be read, e.g. a row cut short by a crash.
        public var skippedLines: Int
    }

    public enum ParseError: Error, Equatable {
        case missingHeader
        case unexpectedHeader(String)
    }

    /// Parses a whole file. The layout is taken from the header.
    public static func parse(_ text: String, timeZone: TimeZone = .current) throws -> Parsed {
        var lines = text.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }[...]
        guard let headerLine = lines.popFirst() else { throw ParseError.missingHeader }
        let header = splitFields(String(headerLine))
        guard header.count >= fixedColumns.count, Array(header.prefix(fixedColumns.count)) == fixedColumns
        else { throw ParseError.unexpectedHeader(String(headerLine)) }

        var topCount = 0
        var watchLabels: [String] = []
        var index = fixedColumns.count
        while index + 1 < header.count,
              header[index] == "class\(topCount + 1)", header[index + 1] == "conf\(topCount + 1)" {
            topCount += 1
            index += 2
        }
        while index < header.count {
            guard header[index].hasPrefix(watchPrefix)
            else { throw ParseError.unexpectedHeader(String(headerLine)) }
            watchLabels.append(String(header[index].dropFirst(watchPrefix.count)))
            index += 1
        }

        let csv = WindowCSV(topCount: topCount, watchLabels: watchLabels, timeZone: timeZone)
        var windows: [Window] = []
        var skipped = 0
        for line in lines {
            if let window = csv.window(from: splitFields(String(line))) {
                windows.append(window)
            } else {
                skipped += 1
            }
        }
        return Parsed(csv: csv, windows: windows, skippedLines: skipped)
    }

    private func window(from fields: [String]) -> Window? {
        let fixed = Self.fixedColumns.count
        guard fields.count == fixed + topCount * 2 + watchLabels.count,
              let time = TimeFormat.parseISO(fields[0]),
              let offset = Double(fields[1]),
              let duration = Double(fields[2])
        else { return nil }

        var top: [ClassScore] = []
        for i in 0..<topCount {
            let label = fields[fixed + i * 2]
            guard !label.isEmpty else { continue }
            guard let confidence = Double(fields[fixed + i * 2 + 1]) else { return nil }
            top.append(ClassScore(label: label, confidence: confidence))
        }
        var watched: [Double?] = []
        for i in 0..<watchLabels.count {
            let field = fields[fixed + topCount * 2 + i]
            if field.isEmpty {
                watched.append(nil)
            } else if let value = Double(field) {
                watched.append(value)
            } else {
                return nil
            }
        }
        return Window(
            time: time,
            offset: offset,
            duration: duration,
            rmsDb: Double(fields[3]),
            peakDb: Double(fields[4]),
            engine: fields[5],
            top: top,
            watched: watched)
    }

    // MARK: Fields

    static func number(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "" }
        return String(format: "%.\(decimals)f", value)
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
        else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func splitFields(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var quoted = false
        var iterator = line.makeIterator()
        var pending = iterator.next()
        while let character = pending {
            pending = iterator.next()
            if quoted {
                if character == "\"" {
                    if pending == "\"" {
                        current.append("\"")
                        pending = iterator.next()
                    } else {
                        quoted = false
                    }
                } else {
                    current.append(character)
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        fields.append(current)
        return fields
    }
}
