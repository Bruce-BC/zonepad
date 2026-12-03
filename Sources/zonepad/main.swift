import Foundation
import ZonepadCore
import ZonepadKit

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func runApp() -> Never { AppRuntime.run() }

/// The local doctor's text (app not running): config, conflicts, how the last run ended.
func localDoctorText() -> String {
    var out: [String] = [BuildInfo.line(BuildInfo.current), "zonepad doctor (local)"]  // §16.6b: this CLI's own stamp
    func print(_ s: String) { out.append(s) }
    do {
        let (cfg, warnings) = try ConfigurationLoader.load(url: ConfigurationLoader.defaultURL)
        print("config: ok (\(ConfigurationLoader.defaultURL.path))")
        for w in warnings { print("config warning: \(w)") }
        for c in ShortcutAudit.conflicts(configuration: cfg, system: []) {
            print("conflict: \(c.binding) \(c.chord) with \(c.with)")
        }
        if let w = CommandHandler.specialCharacterLine(cfg) { print(w) }  // §20.1
    } catch {
        let line = error.line.map { " (line \($0))" } ?? ""
        print("config: error\(line) \(error.code.rawValue): \(error.message)")
    }
    // §21.3: the marker of a run that is not running now = that run ended abnormally (the app reports it at launch)
    print(RunMarker().peek().doctorLine)
    print("app not running — permission, Secure Input and license not checked")
    return out.joined(separator: "\n")
}

func localDoctor() -> Never {
    print(localDoctorText())
    exit(2)
}

/// `open -R <file>`: selects it in Finder; nil = done, else why not.
func revealInFinder(_ url: URL) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-R", url.path]
    let errPipe = Pipe()
    p.standardError = errPipe
    do { try p.run() } catch { return error.localizedDescription }
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {
        let text = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.isEmpty ? "open -R exited \(p.terminationStatus)" : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return nil
}

/// §21.4: `zonepad report` while the app is not running (e.g. after it crashed) — the same zip, built here.
func localReport(since: TimeInterval, out: String?) -> Never {
    let builder = ReportBuilder(log: AppLog.defaultDirectory.appendingPathComponent(AppLog.fileName),
                                placementLog: PlacementTrace.defaultURL, configURL: ConfigurationLoader.defaultURL,
                                marker: RunMarker(), doctor: localDoctorText,
                                environment: .current(build: BuildInfo.current))
    do {
        let result = try builder.build(since: since, out: out.map { URL(fileURLWithPath: $0, isDirectory: true) })
        print(result.text)
        // §21.4: shown in Finder like the app's report (fix round 2); a failure here is reported, not fatal
        if let why = revealInFinder(result.zip) { err("zonepad: could not show the zip in Finder: \(why)") }
        exit(0)
    } catch {
        err(CLIFailure(code: .ze999, message: "report failed: \((error as? ReportError)?.message ?? "\(error)")", exitCode: 1).stderrLine)
        exit(1)
    }
}

/// §25.5 ZP-94: `zonepad doctor --conflicts` — in this process, read only (no app needed); exit 0.
func conflicts(json: Bool) -> Never {
    var configuration = ZonepadConfiguration.defaults
    var note: String?
    do { configuration = try ConfigurationLoader.load(url: ConfigurationLoader.defaultURL).0 } catch {
        note = "config: error \(error.code.rawValue) — zonepad's default chords compared"
    }
    var scanner = ConflictScanner.live()
    let saved = WindowModeStore.peek()  // the app's saved mode, read without touching the file (review M3)
    scanner.windowMode = { saved }
    let report = scanner.scan(configuration)
    print(json ? report.json() : ([BuildInfo.line(BuildInfo.current)] + (note.map { [$0] } ?? []) + [report.text])
        .joined(separator: "\n"))
    exit(0)
}

let args = Array(CommandLine.arguments.dropFirst())
// §25.4: the QC test window's helper process (started by the app for `zonepad debug qc-windows`)
if args.count == 2, args[0] == QCHost.argument, let kind = QCKind(rawValue: args[1]) { QCHost.run(kind) }
if Bundle.main.bundlePath.hasSuffix(".app") && CLIParser.isAppLaunch(args) { runApp() }

switch CLIParser.parse(args) {
case .failure(let e):
    let failure = CLIFailure.usage(e.message)  // §21.1: `zonepad: ZE702 …`, exit 64 as before
    err(failure.stderrLine)
    err(CLIParser.helpText)
    exit(failure.exitCode)
case .success(.help):
    print(CLIParser.helpText)
    exit(0)
case .success(.version):
    print(ZonepadKitVersion.versionOutput())
    exit(0)
case .success(.runApp):
    runApp()
case .success(.conflicts(let json)):
    conflicts(json: json)
case .success(.request(var request, let json)):
    let path = SocketTransport.defaultPath()
    var timeout: Double = 5
    if case .debugMissionControlDump(let options) = request {  // ZP-57 step 0: the app writes `--out`, so make it absolute
        request = .debugMissionControlDump(options.resolvingOut(cwd: FileManager.default.currentDirectoryPath,
                                                                home: NSHomeDirectory()))
        timeout = CLIParser.lateReplyTimeout
    }
    if case .report(let since, let out) = request {  // §21.4: the app writes `--out`, so make it absolute
        request = .report(since: since, out: out.map {
            resolvePath($0, cwd: FileManager.default.currentDirectoryPath, home: NSHomeDirectory())
        })
        timeout = CLIParser.lateReplyTimeout
    }
    if CommandHandler.repliesLater(request) { timeout = CLIParser.lateReplyTimeout }  // §18: license calls wait for the provider
    if case .debugQCWindows(let kinds) = request { timeout = 20 * Double(kinds.count) + 10 }  // §25.4: 2 s per placement
    do {
        let resp = try SocketTransport.send(request, path: path, timeoutSeconds: timeout)
        // §21.1: failures to stderr (`zonepad: [<code> ]<message>`), with --json also their JSON on stdout
        let output = resp.cliOutput(json: json)
        if let out = output.stdout { print(out) }
        if let line = output.stderr { err(line) }
        exit(resp.processExitCode)  // 3 = license required (§18.8)
    } catch {
        if case .notRunning = error {
            if request == .doctor { localDoctor() }
            if case .report(let since, let out) = request { localReport(since: since, out: out) }
        }
        let failure = CLIFailure.socket(error)  // ZE701 exit 2 · ZE703/704/705 exit 1
        err(failure.stderrLine)
        exit(failure.exitCode)
    }
}
