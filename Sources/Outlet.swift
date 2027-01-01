import Foundation

/// An unlocked disk for macOS to read: `diskutil image attach` takes the address. Nothing is ever written from here.
/// The address is seen by everybody on this Mac. While the disk is being connected, programs of this user are let in, `diskutil` is
/// one of them; after `settle` none of them is, and macOS still gets as many connections as it asks for.
final class Outlet {
    private let size: Int64, helped: Bool, read: (Int64, UnsafeMutableRawBufferPointer) throws -> Void
    private let port: UInt16, secret = "silidisk-" + UUID().uuidString
    private let door: DispatchSourceRead, lock = NSLock(), serving = DispatchGroup()
    private var settled = false, closed = false
    private var open: [Int32: pid_t] = [:]  // connections, and the programs of this user that have made them; 0: macOS, or another person
    private var helpers: Set<pid_t> = []  // with sectors of another size macOS reads the disk by a helper that works for this user
    var address: String { "http://127.0.0.1:\(port)/\(secret).img" }
    private static let most = 100  // an app may have 256 descriptors in all, and macOS asks for three dozen

    /// `helped`: macOS will read it by a helper of its own that works for this user.
    init(_ size: Int64, helped: Bool = false, _ read: @escaping (Int64, UnsafeMutableRawBufferPointer) throws -> Void) throws {
        (self.size, self.helped, self.read) = (size, helped, read)
        let server = socket(AF_INET, SOCK_STREAM, 0)
        guard server >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let done = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, n) == 0 && listen(server, 64) == 0 && getsockname(server, $0, &n) == 0 }
        }
        port = UInt16(bigEndian: a.sin_port)
        guard done, fcntl(server, F_SETFL, O_NONBLOCK) == 0 else {
            Darwin.close(server)
            throw POSIXError(.EIO)
        }
        door = DispatchSource.makeReadSource(fileDescriptor: server, queue: DispatchQueue(label: "outlet", qos: .userInitiated))
        door.setCancelHandler { Darwin.close(server) }
        door.setEventHandler { [weak self] in
            var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
            let c = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(server, $0, &n) } }
            // No descriptors left: the others are served, and this one is asked again a little later.
            guard c >= 0 else { if errno == EMFILE || errno == ENFILE { usleep(100_000) }; return }
            guard let self else { Darwin.close(c); return }
            self.meet(c, UInt16(bigEndian: a.sin_port))
        }
        door.activate()
    }
    deinit { door.cancel() }

    /// The disk is connected: programs of this user that have come in so far are turned out.
    func settle() {
        lock.withLock {
            settled = true
            helpers = Set(open.values.filter { helped && $0 != 0 && executable($0)?.hasPrefix("/System/Library/PrivateFrameworks/DiskImages.framework/") == true })
            for (c, pid) in open where pid != 0 && !helpers.contains(pid) { shutdown(c, SHUT_RDWR) }
        }
    }

    /// Every connection ends: whoever reads gets an error, and macOS does not hang.
    func close() {
        lock.withLock {
            closed = true
            open.keys.forEach { shutdown($0, SHUT_RDWR) }
        }
        door.cancel()
        _ = serving.wait(timeout: .now() + 20)  // longer only if the disk itself does not answer
    }

    /// Nobody is there on this Mac: the app that has shown the disk is not alive.
    static func isDead(_ port: UInt16) -> Bool {
        let c = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(c) }
        var a = sockaddr_in()
        (a.sin_family, a.sin_port, a.sin_addr.s_addr) = (sa_family_t(AF_INET), port.bigEndian, UInt32(0x7F00_0001).bigEndian)
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(c, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } != 0 && errno == ECONNREFUSED
    }

    private func meet(_ c: Int32, _ peer: UInt16) {
        let pid = Outlet.owner(peer, port)
        let welcome = lock.withLock {
            guard !closed, !settled || pid == 0 || helpers.contains(pid), open.count < Self.most else { return false }
            open[c] = pid
            return true
        }
        guard welcome else { Darwin.close(c); return }
        var yes: Int32 = 1
        _ = fcntl(c, F_SETFL, 0)  // not as the door
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &yes, 4)
        Outlet.patience(c, 20)
        serving.enter()
        Thread.detachNewThread { [self] in
            serve(c)
            lock.withLock {
                open[c] = nil
                Darwin.close(c)
            }
            serving.leave()
        }
    }
    /// How long one waits for a request; 0: for ever.
    private static func patience(_ c: Int32, _ seconds: Int) {
        var t = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    /// The program of this user that has the other end of the connection, or 0: of others the system does not tell.
    private static func owner(_ peer: UInt16, _ port: UInt16) -> pid_t {
        var all = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = Int(proc_listallpids(&all, Int32(all.count * 4)))
        return all.prefix(max(0, n)).first { pid in
            let one = MemoryLayout<proc_fdinfo>.stride
            var fds = [proc_fdinfo](repeating: .init(), count: Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / one + 16)
            let got = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * one))) / one
            return fds.prefix(max(0, got)).contains { fd in
                var s = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                guard fd.proc_fdtype == PROX_FDTYPE_SOCKET, proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &s, size) == size, s.psi.soi_kind == SOCKINFO_TCP
                else { return false }
                let i = s.psi.soi_proto.pri_tcp.tcpsi_ini
                return UInt16(truncatingIfNeeded: i.insi_lport).byteSwapped == peer && UInt16(truncatingIfNeeded: i.insi_fport).byteSwapped == port
            }
        } ?? 0
    }

    private func serve(_ c: Int32) {
        var head = Data(), part = [UInt8](repeating: 0, count: 4096)
        var room = [UInt8](repeating: 0, count: 1 << 20)
        func send(_ b: UnsafeRawBufferPointer) -> Bool {
            var at = 0
            while at < b.count {
                let n = Darwin.send(c, b.baseAddress! + at, b.count - at, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                at += n
            }
            return true
        }
        while true {
            while head.range(of: Data("\r\n\r\n".utf8)) == nil {
                let n = recv(c, &part, part.count, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0, head.count < 16384 else { return }
                head.append(contentsOf: part[..<n])
            }
            let end = head.range(of: Data("\r\n\r\n".utf8))!
            let lines = String(decoding: head[head.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            head = Data(head[end.upperBound...])
            let what = lines[0].split(separator: " ")
            guard what.count == 3, what[1] == "/\(secret).img", ["GET", "HEAD"].contains(what[0]) else {
                _ = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8CString.withUnsafeBytes { send(.init(rebasing: $0.dropLast())) }
                return
            }
            Outlet.patience(c, 0)  // who knows the address is macOS, and it may be silent for hours
            var (at, last, whole) = (Int64(0), size - 1, true)
            if let r = lines.dropFirst().first(where: { $0.lowercased().hasPrefix("range:") }) {
                let ends = r.components(separatedBy: "bytes=").last!.split(separator: "-", omittingEmptySubsequences: false).map { Int64($0.trimmingCharacters(in: .whitespaces)) }
                guard ends.count == 2, let from = ends[0], from < size else { return }
                (at, last, whole) = (from, min(ends[1] ?? size - 1, size - 1), false)
                guard last >= at else { return }
            }
            let answer = "HTTP/1.1 \(whole ? "200 OK" : "206 Partial Content")\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nETag: \"1\"\r\n"
                + (whole ? "" : "Content-Range: bytes \(at)-\(last)/\(size)\r\n") + "Content-Length: \(last - at + 1)\r\n\r\n"
            guard answer.utf8CString.withUnsafeBytes({ send(.init(rebasing: $0.dropLast())) }) else { return }
            if what[0] == "HEAD" { continue }
            while at <= last {
                // The disk is read in whole sectors.
                let from = at / 4096 * 4096, n = Int(min(Int64(room.count), (last / 4096 + 1) * 4096 - from, size - from))
                let skip = Int(at - from), good = min(Int64(n), last + 1 - from)
                let sent = room.withUnsafeMutableBytes { b -> Bool in
                    guard (try? read(from, .init(rebasing: b[..<n]))) != nil else { return false }
                    return send(.init(rebasing: UnsafeRawBufferPointer(b)[skip..<Int(good)]))
                }
                // Too late to say why: macOS sees a broken connection and gives an error to whoever reads.
                guard sent else { return }
                at = from + good
            }
        }
    }
}
