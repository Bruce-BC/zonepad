import Foundation
import ZonepadCore
import ZonepadKit

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func runApp() -> Never { AppRuntime.run() }

func localDoctor() -> Never {
    print(BuildInfo.line(BuildInfo.current))  // §16.6b: this CLI's own bundle stamp
    print("zonepad doctor (local)")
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
        print("config: error\(line): \(error.message)")
    }
    print("app not running — permission, Secure Input and license not checked")
    exit(2)
}

let args = Array(CommandLine.arguments.dropFirst())
if Bundle.main.bundlePath.hasSuffix(".app") && CLIParser.isAppLaunch(args) { runApp() }

switch CLIParser.parse(args) {
case .failure(let e):
    err("zonepad: \(e.message)")
    err(CLIParser.helpText)
    exit(64)
case .success(.help):
    print(CLIParser.helpText)
    exit(0)
case .success(.version):
    print(ZonepadKitVersion.value)
    exit(0)
case .success(.runApp):
    runApp()
case .success(.request(var request, let json)):
    let path = SocketTransport.defaultPath()
    var timeout: Double = 5
    if case .debugMissionControlDump(let options) = request {  // ZP-57 step 0: the app writes `--out`, so make it absolute
        request = .debugMissionControlDump(options.resolvingOut(cwd: FileManager.default.currentDirectoryPath,
                                                                home: NSHomeDirectory()))
        timeout = CLIParser.lateReplyTimeout
    }
    if CommandHandler.repliesLater(request) { timeout = CLIParser.lateReplyTimeout }  // §18: license calls wait for the provider
    do {
        let resp = try SocketTransport.send(request, path: path, timeoutSeconds: timeout)
        print(json ? (resp.json ?? resp.message) : resp.message)
        exit(resp.processExitCode)  // 3 = license required (§18.8)
    } catch {
        switch error {
        case .notRunning:
            if request == .doctor { localDoctor() }
            err("zonepad app is not running (socket \(path))")
            exit(2)
        case .io(let m): err("zonepad: \(m)"); exit(1)
        case .badResponse: err("zonepad: bad response from app"); exit(1)
        }
    }
}
