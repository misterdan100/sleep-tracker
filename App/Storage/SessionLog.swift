import Foundation
import SleepCore
import os

/// Event log of the app. Every line goes to `Documents/app.log`, to the
/// `session.log` of the open night, and to the system log, where
/// `pymobiledevice3 syslog live` shows it over USB.
///
/// Line format: `time<TAB>category<TAB>message`.
final class SessionLog: @unchecked Sendable {
    static let shared = SessionLog()

    private let lock = NSLock()
    private let system = Logger(subsystem: "com.misterdan100.sleeptracker", category: "night")
    private let recentLimit = 80

    // Guarded by `lock`.
    private var appFile: LineFile?
    private var appFileTried = false
    private var nightFile: LineFile?
    private var recent: [String] = []

    private init() {}

    func add(_ category: String, _ message: String) {
        let text = message
            .replacingOccurrences(of: "\n", with: " | ")
            .replacingOccurrences(of: "\t", with: " ")
        let line = "\(TimeFormat.iso(Date(), timeZone: .current))\t\(category)\t\(text)"
        system.log("\(category, privacy: .public): \(text, privacy: .public)")
        lock.withLock {
            if !appFileTried {
                appFileTried = true
                appFile = LineFile(url: NightStore.appLogURL)
            }
            appFile?.append(line)
            nightFile?.append(line)
            recent.append(line)
            if recent.count > recentLimit {
                recent.removeFirst(recent.count - recentLimit)
            }
        }
    }

    func openNight(at url: URL) {
        lock.withLock {
            nightFile?.close()
            nightFile = LineFile(url: url)
        }
    }

    func closeNight() {
        lock.withLock {
            nightFile?.close()
            nightFile = nil
        }
    }

    func recentLines(_ count: Int) -> [String] {
        lock.withLock { Array(recent.suffix(count)) }
    }
}

/// One-line description of an error with its domain and code; audio errors
/// are often four-character codes such as '!int' or '!pla'.
func describe(_ error: any Error) -> String {
    let ns = error as NSError
    var text = "\(ns.domain) \(ns.code)"
    if let code = fourCharacterCode(ns.code) {
        text += " '\(code)'"
    }
    let message = ns.localizedDescription
    if !message.isEmpty {
        text += ": \(message)"
    }
    return text.replacingOccurrences(of: "\n", with: " ")
}

private func fourCharacterCode(_ code: Int) -> String? {
    guard code >= 0x2020_2020, code <= 0x7E7E_7E7E else { return nil }
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
    guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
    return String(decoding: bytes, as: UTF8.self)
}
