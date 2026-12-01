import Foundation

/// Timestamps used in the night files. Written by hand from calendar
/// components so the output is identical on iOS and on Windows.
public enum TimeFormat {
    /// ISO 8601 with milliseconds and a numeric offset,
    /// e.g. `2026-12-01T23:15:02.250-06:00`.
    public static func iso(_ date: Date, timeZone: TimeZone) -> String {
        // Round to the millisecond first so 59.9996 s carries into the minute.
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = millis >= 0 ? millis / 1000 : (millis - 999) / 1000
        let ms = Int(millis - seconds * 1000)
        let whole = Date(timeIntervalSince1970: Double(seconds))
        let c = calendar(timeZone).dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: whole)
        let offset = timeZone.secondsFromGMT(for: whole)
        let sign = offset < 0 ? "-" : "+"
        let absOffset = abs(offset)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03d%@%02d:%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0,
            c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ms,
            sign, absOffset / 3600, (absOffset % 3600) / 60)
    }

    /// Parses the output of `iso(_:timeZone:)`. Also accepts a trailing `Z`
    /// and a missing fraction.
    public static func parseISO(_ text: String) -> Date? {
        let s = Array(text.utf8)
        // Fixed layout: YYYY-MM-DDTHH:MM:SS
        guard s.count >= 19,
              s[4] == UInt8(ascii: "-"), s[7] == UInt8(ascii: "-"),
              s[10] == UInt8(ascii: "T") || s[10] == UInt8(ascii: " "),
              s[13] == UInt8(ascii: ":"), s[16] == UInt8(ascii: ":"),
              let year = int(s[0..<4]), let month = int(s[5..<7]), let day = int(s[8..<10]),
              let hour = int(s[11..<13]), let minute = int(s[14..<16]), let second = int(s[17..<19])
        else { return nil }

        var index = 19
        var fraction = 0.0
        if index < s.count, s[index] == UInt8(ascii: ".") {
            index += 1
            var scale = 0.1
            while index < s.count, let digit = digitValue(s[index]) {
                fraction += Double(digit) * scale
                scale /= 10
                index += 1
            }
        }

        var offsetSeconds = 0
        if index < s.count {
            let mark = s[index]
            if mark == UInt8(ascii: "Z") {
                guard index + 1 == s.count else { return nil }
            } else if mark == UInt8(ascii: "+") || mark == UInt8(ascii: "-") {
                let rest = s[(index + 1)...].filter { $0 != UInt8(ascii: ":") }
                guard rest.count == 4, let hh = int(rest[0..<2]), let mm = int(rest[2..<4])
                else { return nil }
                offsetSeconds = (hh * 3600 + mm * 60) * (mark == UInt8(ascii: "-") ? -1 : 1)
            } else {
                return nil
            }
        }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let utc = TimeZone(secondsFromGMT: 0),
              let date = calendar(utc).date(from: components)
        else { return nil }
        return date.addingTimeInterval(fraction - Double(offsetSeconds))
    }

    /// Folder name of a night, e.g. `2026-12-01_23-15-02` in local time.
    public static func nightID(for date: Date, timeZone: TimeZone) -> String {
        let c = calendar(timeZone).dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02d_%02d-%02d-%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0,
            c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func digitValue(_ byte: UInt8) -> Int? {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") ? Int(byte - UInt8(ascii: "0")) : nil
    }

    private static func int<S: Sequence>(_ bytes: S) -> Int? where S.Element == UInt8 {
        var value = 0
        var any = false
        for byte in bytes {
            guard let digit = digitValue(byte) else { return nil }
            value = value * 10 + digit
            any = true
        }
        return any ? value : nil
    }
}
