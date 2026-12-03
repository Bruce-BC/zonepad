import Darwin
import XCTest
import ZonepadCore
@testable import ZonepadKit

/// Task 9 fix round 2: SIGTERM takes the normal quit path (install.sh fallback, `kill`), and permission codes are
/// logged once per state change.
final class LifecycleTests: XCTestCase {
    /// SIGTERM no longer kills the process at once: the handler runs (the app: `NSApp.terminate` → marker removed).
    func testSIGTERMRunsTheQuitHandler() {
        let fired = expectation(description: "handler")
        let queue = DispatchQueue(label: "test.sigterm")
        let source = TerminationSignal.install(queue: queue) { fired.fulfill() }
        defer { source.cancel(); signal(SIGTERM, SIG_DFL) }
        kill(getpid(), SIGTERM)  // still alive afterwards: SIG_IGN + dispatch source
        wait(for: [fired], timeout: 2)
    }

    /// ZE101 when trust is lost (or missing at launch), once; ZE203 when Secure Input turns on, once — a toggle of
    /// the other one does not log again.
    func testPermissionCodesOncePerStateChange() {
        var f = PermissionLogFilter()
        XCTAssertEqual(f.codes(trusted: false, secureInput: false), [.ze101])
        XCTAssertEqual(f.codes(trusted: false, secureInput: true), [.ze203], "Secure Input toggles: no second ZE101")
        XCTAssertEqual(f.codes(trusted: false, secureInput: false), [])
        XCTAssertEqual(f.codes(trusted: false, secureInput: true), [.ze203])
        XCTAssertEqual(f.codes(trusted: true, secureInput: true), [])
        XCTAssertEqual(f.codes(trusted: false, secureInput: true), [.ze101])
        var g = PermissionLogFilter()
        XCTAssertEqual(g.codes(trusted: true, secureInput: false), [], "a normal launch logs nothing")
    }
}
