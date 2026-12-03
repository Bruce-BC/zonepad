import Foundation
import ZonepadCore

/// One small JSON state file of the app in `~/Library/Application Support/Zonepad/` (`locks.json`, `modes.json`).
/// - Written atomically: a temporary file created 0600 in the same folder (0700), then renamed over the old one — the
///   file never exists with wider permissions, not even for a moment.
/// - An unreadable file is moved aside to `<name>.corrupt` (the newest one kept) and the store starts empty;
///   `loadProblem` says so once for the app log (ZE404). A failed write is kept in `saveError` (ZE405).
/// Main thread only.
struct StateFile<Content: Codable> {
    /// nil = memory only (tests, and the app when the folder cannot be resolved).
    let url: URL?
    /// The file could not be read (moved aside to `.corrupt`); nil = read, or absent.
    private(set) var loadProblem: String?
    /// The last write error; nil = saved (or nothing to save).
    private(set) var saveError: String?

    init(url: URL?) { self.url = url }

    static func folder() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Zonepad")
    }

    var corruptURL: URL? { url.map { $0.appendingPathExtension("corrupt") } }

    /// The content; nil = no file (or memory only), or a file that could not be decoded (kept as `.corrupt`).
    mutating func load() -> Content? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(Content.self, from: data)
        } catch {
            let fm = FileManager.default
            if let aside = corruptURL {
                try? fm.removeItem(at: aside)
                try? fm.moveItem(at: url, to: aside)
            }
            loadProblem = "\(url.lastPathComponent) unreadable (\(Self.describe(error))); kept as \(url.lastPathComponent).corrupt"
            return nil
        }
    }

    /// Writes `content`; nil = removes the file.
    mutating func save(_ content: Content?) {
        guard let url else { return }
        let fm = FileManager.default
        guard let content else {
            do {
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                saveError = nil
            } catch {
                saveError = "\(url.lastPathComponent): \(Self.describe(error))"
            }
            return
        }
        do {
            let dir = url.deletingLastPathComponent()
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(content)
            let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(getpid()).tmp")
            try? fm.removeItem(at: temp)
            guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
            }
            guard rename(temp.path, url.path) == 0 else {
                let code = errno
                try? fm.removeItem(at: temp)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            saveError = nil
        } catch {
            saveError = "\(url.lastPathComponent): \(Self.describe(error))"
        }
    }

    /// A short reason (the log line): never a path or the file's contents.
    static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted: return "not valid JSON"
        case DecodingError.keyNotFound(let key, _): return "missing \(key.stringValue)"
        case DecodingError.typeMismatch, DecodingError.valueNotFound: return "unexpected value"
        case let e as POSIXError: return e.code == .EACCES ? "permission denied" : "error \(e.code.rawValue)"
        default:  // never a localized description: it can carry the home folder's path
            let e = error as NSError
            return e.domain == NSCocoaErrorDomain && e.code == NSFileWriteNoPermissionError ? "permission denied" : "\(e.domain) \(e.code)"
        }
    }
}
