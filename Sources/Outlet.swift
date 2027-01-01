import Foundation

/// An unlocked disk for macOS to read: `diskutil image attach` takes the address. Nothing is ever written from here.
/// The address is seen by everybody on this Mac. While the disk is being connected, programs of this user are let in, `diskutil` is
/// one of them; after `settle` none of them is, and macOS still gets as many connections as it asks for.
final class Outlet {
    private let server: Int32, size: Int64, read: (Int64, UnsafeMutableRawBufferPointer) throws -> Void
    private let port: UInt16, secret = UUID().uuidString
    private let lock = NSLock()
    private var settled = false, open: Set<Int32> = []
    var address: String { "http://127.0.0.1:\(port)/\(secret).img" }

    init(_ size: Int64, _ read: @escaping (Int64, UnsafeMutableRawBufferPointer) throws -> Void) throws {
        (self.size, self.read) = (size, read)
        let server = socket(AF_INET, SOCK_STREAM, 0)
        self.server = server
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let done = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, n) == 0 && listen(server, 64) == 0 && getsockname(server, $0, &n) == 0 }
        }
        port = UInt16(bigEndian: a.sin_port)
        guard done else { Darwin.close(server); throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        Thread.detachNewThread { [weak self] in
            while true {
                var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
                let c = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(server, $0, &n) } }
                guard c >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                guard let self else { Darwin.close(c); return }
                self.meet(c, UInt16(bigEndian: a.sin_port))
            }
        }
    }

    func settle() { lock.withLock { settled = true } }

    /// Every connection ends; whoever reads gets an error, and macOS does not hang.
    func close() {
        shutdown(server, SHUT_RDWR); Darwin.close(server)
        lock.withLock { open.forEach { shutdown($0, SHUT_RDWR) } }
    }

    private func meet(_ c: Int32, _ peer: UInt16) {
        let late = lock.withLock { settled }
        guard !late || !Outlet.isOurs(peer, port) else { Darwin.close(c); return }
        var yes: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4); setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &yes, 4)
        lock.withLock { _ = open.insert(c) }
        Thread.detachNewThread { [self] in
            serve(c)
            lock.withLock { _ = open.remove(c) }
            Darwin.close(c)
        }
    }

    /// A program of this user has the other end of the connection. Of others the system does not tell.
    private static func isOurs(_ peer: UInt16, _ port: UInt16) -> Bool {
        var all = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = Int(proc_listallpids(&all, Int32(all.count * 4)))
        return all.prefix(max(0, n)).contains { pid in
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
        }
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
