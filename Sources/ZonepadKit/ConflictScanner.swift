import AppKit
import Darwin
import Foundation
import ZonepadCore

/// spec §25.5 ZP-94: what is on this Mac that may clash with zonepad — running and installed tools from the known
/// list, the documented config files of skhd / AeroSpace / Karabiner-Elements / Hammerspoon, the macOS shortcuts and
/// the edge-tiling setting. Read only: nothing is written, moved or sent, and nothing but the chords that overlap
/// zonepad's leaves a file. Every source is injected (tests); `live()` reads this Mac.
public struct ConflictScanner {
    /// A running process: its bundle id (apps) and executable name (daemons such as yabai, skhd).
    public struct RunningProcess: Equatable, Sendable {
        public var bundleID: String?
        public var name: String?
        public init(bundleID: String?, name: String?) { self.bundleID = bundleID; self.name = name }
    }

    public enum FileRead: Equatable { case missing, data(Data), unreadable }
    public enum FileStatus: String, Equatable, Sendable {
        /// shown as `none` (not `.none`, which Swift reads as a missing dictionary value)
        case notFound = "none", read, unreadable
    }

    public struct Report: Equatable {
        public var findings: [ConflictFinding]
        public var files: [ForeignConfigFile: FileStatus]
        /// macOS shortcuts that are on (`com.apple.symbolichotkeys`).
        public var systemShortcuts: Int
        public var edgeTiling: Bool
        public var windowMode: WindowMode
        /// `saved` (menu · CLI, `modes.json`) or `config`.
        public var windowModeSource = "config"

        public var summary: String { ConflictCheck.summary(findings) }

        /// `zonepad doctor --conflicts` (English).
        public var text: String {
            var lines = ["zonepad doctor --conflicts (read only: nothing is written or sent)", summary]
            lines += findings.map(ConflictCheck.line)
            lines.append("files: " + ForeignConfigFile.allCases.map { "\($0.name) \((files[$0] ?? .notFound).rawValue)" }
                .joined(separator: " · "))
            lines.append("macOS shortcuts: \(systemShortcuts) read · edge tiling: \(edgeTiling ? "on" : "off") · "
                         + "window mode: \(windowMode.rawValue) (\(windowModeSource))")
            return lines.joined(separator: "\n")
        }

        /// `zonepad doctor --conflicts --json`.
        public func json() -> String {
            let conflicts: [[String: String]] = findings.map { f in
                var d = ["source": f.source, "kind": f.kind.rawValue, "risk": f.risk.rawValue, "advice": f.advice.rawValue]
                if let c = f.chord { d["chord"] = c.text }
                if let b = f.binding { d["binding"] = b }
                return d
            }
            let object: [String: Any] = [
                "summary": summary, "conflicts": conflicts,
                "files": Dictionary(uniqueKeysWithValues: ForeignConfigFile.allCases.map { ($0.name, (files[$0] ?? .notFound).rawValue) }),
                "macos_shortcuts": systemShortcuts, "edge_tiling": edgeTiling, "window_mode": windowMode.rawValue,
                "window_mode_source": windowModeSource,
            ]
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
    }

    public var home: URL
    public var running: () -> [RunningProcess] = { [] }
    /// Bundle ids of the apps in /Applications and ~/Applications.
    public var installedBundleIDs: () -> [String] = { [] }
    public var read: (URL) -> FileRead = ConflictScanner.readFile
    public var systemShortcuts: () -> [SystemShortcut] = { [] }
    public var edgeTiling: () -> Bool = { false }
    /// The saved window mode (`modes.json`, set from the menu or the CLI); nil = none saved: the config's.
    public var windowMode: () -> WindowMode? = { nil }

    public init(home: URL) { self.home = home }

    public func scan(_ configuration: ZonepadConfiguration) -> Report {
        var inputs = ConflictInputs()
        var files: [ForeignConfigFile: FileStatus] = [:]
        for file in ForeignConfigFile.allCases {
            files[file] = .notFound
            for path in file.homePaths {
                let result = read(home.appendingPathComponent(path))
                guard result != .missing else { continue }
                guard case .data(let data) = result else { files[file] = .unreadable; break }
                files[file] = .read
                let text = String(decoding: data, as: UTF8.self)
                switch file {
                case .skhd:
                    let b = ForeignHotkeys.skhdBindings(text)
                    inputs.fileChords[file] = b.main; inputs.modalFileChords[file] = b.modal
                case .aerospace:
                    let b = ForeignHotkeys.aerospaceBindings(text)
                    inputs.fileChords[file] = b.main; inputs.modalFileChords[file] = b.modal
                case .hammerspoon: inputs.fileChords[file] = ForeignHotkeys.hammerspoon(text)
                case .karabiner:
                    let k = ForeignHotkeys.karabiner(data)
                    inputs.fileChords[file] = k.chords
                    inputs.remappedKeys = k.remapped
                }
                break
            }
        }
        var running: [KnownConflict] = []
        for p in self.running() {
            if let k = KnownConflicts.match(bundleID: p.bundleID, processName: p.name), !running.contains(k) { running.append(k) }
        }
        inputs.running = running
        var installed: [KnownConflict] = []
        for id in installedBundleIDs() {
            if let k = KnownConflicts.match(bundleID: id, processName: nil), !running.contains(k), !installed.contains(k) {
                installed.append(k)
            }
        }
        inputs.installed = installed
        inputs.systemShortcuts = systemShortcuts()
        inputs.edgeTiling = edgeTiling()
        inputs.windowMode = windowMode()
        // the findings keep the source, kind, chord and zonepad binding only: the parsed chords go here
        return Report(findings: ConflictCheck.findings(configuration: configuration, inputs: inputs), files: files,
                      systemShortcuts: inputs.systemShortcuts.count, edgeTiling: inputs.edgeTiling,
                      windowMode: inputs.windowMode ?? configuration.windowMode,
                      windowModeSource: inputs.windowMode == nil ? "config" : "saved")
    }

    /// Missing (no such file) · the bytes · unreadable (a folder, no permission); never throws.
    public static func readFile(_ url: URL) -> FileRead {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .missing }
        guard !isDirectory.boolValue, let data = try? Data(contentsOf: url) else { return .unreadable }
        return .data(data)
    }

    // MARK: - this Mac

    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ConflictScanner {
        var s = ConflictScanner(home: home)
        s.running = { runningProcesses() }
        s.installedBundleIDs = { installedBundleIDs(home: home) }
        s.systemShortcuts = { SystemShortcuts.current() }
        s.edgeTiling = { edgeTilingOn() }
        return s
    }

    /// §25.5 step 5: the running tools that move windows (K3), for a ZE306 line.
    public static func runningWindowTools() -> [String] {
        var names: [String] = []
        for p in runningProcesses() {
            if let k = KnownConflicts.match(bundleID: p.bundleID, processName: p.name), k.kinds.contains(.k3),
               !names.contains(k.name) { names.append(k.name) }
        }
        return names
    }

    /// The running apps, plus the processes whose executable name a known tool without a bundle uses.
    static func runningProcesses() -> [RunningProcess] {
        var out = NSWorkspace.shared.runningApplications.map {
            RunningProcess(bundleID: $0.bundleIdentifier, name: $0.executableURL?.lastPathComponent)
        }
        let wanted = Set(KnownConflicts.all.flatMap(\.processNames))
        out += processNames(in: wanted).map { RunningProcess(bundleID: nil, name: $0) }
        return out
    }

    /// Executable names of running processes that are in `wanted` (libproc; nothing else is kept).
    static func processNames(in wanted: Set<String>) -> [String] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        var found: [String] = []
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let name = (String(cString: path) as NSString).lastPathComponent
            if wanted.contains(name), !found.contains(name) { found.append(name) }
        }
        return found
    }

    /// The bundle ids of `.app` folders in /Applications (and Utilities, Setapp) and ~/Applications — each app's
    /// Info.plist only.
    static func installedBundleIDs(home: URL) -> [String] {
        let folders = ["/Applications", "/Applications/Utilities", "/Applications/Setapp"].map { URL(fileURLWithPath: $0) }
            + [home.appendingPathComponent("Applications")]
        var ids: [String] = []
        for folder in folders {
            let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for app in apps where app.pathExtension == "app" {
                let plist = app.appendingPathComponent("Contents/Info.plist")
                if let id = NSDictionary(contentsOf: plist)?["CFBundleIdentifier"] as? String { ids.append(id) }
            }
        }
        return ids
    }

    /// macOS 15+: 「Drag windows to screen edges to tile」 (`com.apple.WindowManager` EnableTilingByEdgeDrag), on
    /// unless turned off; earlier macOS has none.
    static func edgeTilingOn() -> Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 else { return false }
        let value = UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "EnableTilingByEdgeDrag")
        return (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? true
    }
}
