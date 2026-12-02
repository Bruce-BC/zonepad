import Foundation
import Darwin

public enum SocketError: Error, Equatable {
    case notRunning(path: String)
    case io(String)
    case badResponse
}

public enum SocketTransport {
    /// `$ZONEPAD_SOCKET`, else `zonepad.sock` in the per-user Darwin temp directory. `$TMPDIR` is not used:
    /// a CLI started from a shell and the app started by launchd must agree on the path.
    public static func defaultPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = environment["ZONEPAD_SOCKET"], !p.isEmpty { return p }
        return userTempDirectory() + "zonepad.sock"
    }

    /// `confstr(_CS_DARWIN_USER_TEMP_DIR)` (the same directory for every process of this user), with a trailing
    /// slash; `NSTemporaryDirectory()` only if confstr fails.
    public static func userTempDirectory() -> String {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 0 else { return NSTemporaryDirectory() }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size) > 0 else { return NSTemporaryDirectory() }
        let dir = String(cString: buffer)
        guard !dir.isEmpty else { return NSTemporaryDirectory() }
        return dir.hasSuffix("/") ? dir : dir + "/"
    }

    static func makeAddress(_ path: String) throws(SocketError) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < cap else { throw .io("socket path too long (\(bytes.count) >= \(cap)): \(path)") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return addr
    }

    static func connectFD(path: String, timeoutSeconds: Double) throws(SocketError) -> Int32 {
        var addr = try makeAddress(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .io("socket: \(String(cString: strerror(errno)))") }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setTimeout(fd, timeoutSeconds)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc != 0 {
            let e = errno
            close(fd)
            if e == ENOENT || e == ECONNREFUSED { throw .notRunning(path: path) }
            throw .io("connect: \(String(cString: strerror(e)))")
        }
        return fd
    }

    static func setTimeout(_ fd: Int32, _ seconds: Double) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - Double(Int(seconds))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var off = 0
        return data.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Bool in
            while off < data.count {
                let n = write(fd, p.baseAddress! + off, data.count - off)
                if n < 0 { if errno == EINTR { continue }; return false }
                if n == 0 { return false }
                off += n
            }
            return true
        }
    }

    /// Reads until a newline (excluded) or EOF. nil on error/timeout with no data.
    static func readLine(_ fd: Int32, limit: Int = 1 << 20) -> Data? {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while out.count < limit {
            let n = read(fd, &buf, buf.count)
            if n < 0 { if errno == EINTR { continue }; return out.isEmpty ? nil : out }
            if n == 0 { break }
            if let nl = buf[0..<n].firstIndex(of: 10) { out.append(contentsOf: buf[0..<nl]); return out }
            out.append(contentsOf: buf[0..<n])
        }
        return out.isEmpty ? nil : out
    }

    public static func send(_ request: ZonepadRequest, path: String, timeoutSeconds: Double = 5) throws(SocketError) -> ZonepadResponse {
        let fd = try connectFD(path: path, timeoutSeconds: timeoutSeconds)
        defer { close(fd) }
        guard var data = try? JSONEncoder().encode(request) else { throw .io("encode failed") }
        data.append(10)
        guard writeAll(fd, data) else { throw .io("write: \(String(cString: strerror(errno)))") }
        guard let line = readLine(fd) else { throw .io("no response (timeout or closed)") }
        guard let resp = try? JSONDecoder().decode(ZonepadResponse.self, from: line) else { throw .badResponse }
        return resp
    }
}

public final class SocketListener: @unchecked Sendable {
    private let path: String
    private let handler: @Sendable (ZonepadRequest) -> ZonepadResponse
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var thread: Thread?
    private var done: DispatchSemaphore?

    public init(path: String, handler: @escaping @Sendable (ZonepadRequest) -> ZonepadResponse) {
        self.path = path
        self.handler = handler
    }

    public func start() throws(SocketError) {
        lock.lock(); defer { lock.unlock() }
        guard fd < 0 else { return }
        var addr = try SocketTransport.makeAddress(path)
        try Self.clearStalePath(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw .io("socket: \(String(cString: strerror(errno)))") }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { let e = errno; close(s); throw .io("bind: \(String(cString: strerror(e)))") }
        chmod(path, 0o600)
        guard listen(s, 8) == 0 else { let e = errno; close(s); unlink(path); throw .io("listen: \(String(cString: strerror(e)))") }
        fd = s
        let sem = DispatchSemaphore(value: 0)
        done = sem
        let handler = self.handler
        let t = Thread { [s] in
            while true {
                let c = accept(s, nil, nil)
                if c < 0 { if errno == EINTR { continue }; break }
                DispatchQueue.global().async { Self.serve(c, handler) }
            }
            sem.signal()
        }
        t.name = "zonepad.socket.accept"
        thread = t
        t.start()
    }

    /// Removes a leftover file at `path` only when it is provably stale.
    private static func clearStalePath(_ path: String) throws(SocketError) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) != S_IFSOCK { unlink(path); return }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw .io("socket: \(String(cString: strerror(errno)))") }
        defer { close(probe) }
        SocketTransport.setTimeout(probe, 1)
        var addr = try SocketTransport.makeAddress(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc == 0 { throw .io("already running") }
        let e = errno
        if e == ECONNREFUSED || e == ENOENT { unlink(path); return }
        throw .io("cannot probe existing socket \(path): \(String(cString: strerror(e)))")
    }

    private static func serve(_ c: Int32, _ handler: @Sendable (ZonepadRequest) -> ZonepadResponse) {
        defer { close(c) }
        var one: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        SocketTransport.setTimeout(c, 1)
        guard let line = SocketTransport.readLine(c) else { return }
        let resp: ZonepadResponse
        if let req = try? JSONDecoder().decode(ZonepadRequest.self, from: line) {
            resp = handler(req)
        } else {
            resp = ZonepadResponse(ok: false, message: "bad request")
        }
        guard var out = try? JSONEncoder().encode(resp) else { return }
        out.append(10)
        _ = SocketTransport.writeAll(c, out)
    }

    public func stop() {
        lock.lock()
        let s = fd; fd = -1
        let sem = done; done = nil
        thread = nil
        lock.unlock()
        guard s >= 0 else { return }
        shutdown(s, SHUT_RDWR)
        close(s)
        _ = sem?.wait(timeout: .now() + 2)
        unlink(path)
    }

    deinit { stop() }
}
