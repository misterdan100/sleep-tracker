import Foundation
import SleepCore

/// Paths of one night's folder.
struct NightFolder: Sendable {
    let id: String
    let url: URL

    var infoURL: URL { url.appendingPathComponent("night.json") }
    var windowsURL: URL { url.appendingPathComponent("windows.csv") }
    var logURL: URL { url.appendingPathComponent("session.log") }
    var classesURL: URL { url.appendingPathComponent("classes.txt") }
    var audioDirectory: URL { url.appendingPathComponent("audio", isDirectory: true) }
    var segmentsURL: URL { audioDirectory.appendingPathComponent("segments.csv") }
}

/// Files instead of a database: everything lives under Documents, which is
/// visible in the Files app and over USB (UIFileSharingEnabled).
enum NightStore {
    static let documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static var nightsRoot: URL { documents.appendingPathComponent("nights", isDirectory: true) }
    static var appLogURL: URL { documents.appendingPathComponent("app.log") }
    static var configURL: URL { documents.appendingPathComponent("config.json") }
    static var exampleConfigURL: URL { documents.appendingPathComponent("config.example.json") }

    /// Writing must keep working after the phone locks during the night.
    private static var attributes: [FileAttributeKey: Any] {
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    }

    static func createNight(at date: Date) throws -> NightFolder {
        let manager = FileManager.default
        let base = TimeFormat.nightID(for: date, timeZone: .current)
        var id = base
        var suffix = 2
        while manager.fileExists(atPath: nightsRoot.appendingPathComponent(id).path(percentEncoded: false)) {
            id = "\(base)_\(suffix)"
            suffix += 1
        }
        let folder = NightFolder(id: id, url: nightsRoot.appendingPathComponent(id, isDirectory: true))
        try manager.createDirectory(
            at: folder.audioDirectory, withIntermediateDirectories: true, attributes: attributes)
        return folder
    }

    /// `config.json` is optional and may hold only the keys to change.
    static func loadConfig() -> (config: Config, note: String) {
        guard let data = try? Data(contentsOf: configURL) else {
            return (Config(), "no config.json: using defaults")
        }
        do {
            return (try Config.decode(data), "config.json loaded")
        } catch {
            return (Config(), "config.json could not be read (\(error)): using defaults")
        }
    }

    /// Reference copy of the defaults, rewritten on every launch.
    static func writeExampleConfig() {
        guard let data = try? Config().encoded() else { return }
        try? data.write(to: exampleConfigURL, options: .atomic)
    }

    static func write(_ info: NightInfo, to folder: NightFolder) throws {
        try info.encoded().write(to: folder.infoURL, options: .atomic)
    }

    static func write(lines: [String], to url: URL) throws {
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }

    /// Bytes the system would let the app use, or nil when unknown.
    static var freeBytes: Int64? {
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// Append-only text file. Every line goes straight to the system, so a crash
/// loses nothing that was already written. Not thread-safe: one owner.
final class LineFile {
    private let handle: FileHandle
    private(set) var failures = 0

    /// Opens `url` for appending; creates it with `header` when missing.
    init?(url: URL, header: String? = nil) {
        let path = url.path(percentEncoded: false)
        let manager = FileManager.default
        if !manager.fileExists(atPath: path) {
            let contents = header.map { Data(($0 + "\n").utf8) }
            guard manager.createFile(atPath: path, contents: contents) else { return nil }
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? handle.seekToEnd()
        self.handle = handle
    }

    func append(_ line: String) {
        do {
            try handle.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            failures += 1
        }
    }

    func close() {
        try? handle.close()
    }
}
