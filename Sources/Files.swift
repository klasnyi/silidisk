import CryptoKit
import Foundation

/// A file, a folder or a link, as the list of what is carried over keeps it.
struct Item: Equatable {
    enum Kind: String { case file, folder, link }
    var kind: Kind, path: String, size: Int64 = 0
    var sum = ""  // SHA-256 of the content; for a link where it leads
    var attributes = ""  // SHA-256 of the names and the values, empty if there are none
    var changed: Int64 = 0, made: Int64 = 0, marks: UInt32 = 0  // the dates in nanoseconds
}

/// Why a file cannot be carried over.
struct Obstacle: Equatable {
    enum Why { case packed, link, encrypted, unreadable, unseen, special, sameName, tooLarge, tooDeep }
    var path: String, why: Why
}

/// What macOS and Windows make on every disk for themselves, and the trash.
private let service: Set = [
    ".spotlight-v100", ".fseventsd", ".trashes", ".temporaryitems", ".documentrevisions-v100", "system volume information", "$recycle.bin",
    "recycler",
]
/// macOS puts the first one on every file, the second one tells Windows that a file is from the internet.
private let foreign: Set = ["com.apple.provenance", "Zone.Identifier"]
private let marksKept = UInt32(UF_HIDDEN | UF_IMMUTABLE)
private let block = 1 << 20

/// Two names that become one: no format we write tells large letters from small ones or «й» from «и» with a mark.
func sameName(_ n: String) -> String { n.precomposedStringWithCanonicalMapping.uppercased().lowercased() }

private func failed(_ code: Int32 = errno) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }

private func names(in folder: String) throws -> [String] {
    // FileManager leaves some names out and says nothing.
    guard let d = opendir(folder) else { throw failed() }
    defer { closedir(d) }
    var all: [String] = []
    errno = 0
    while let e = readdir(d) {
        let n = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(Int(e.pointee.d_namlen)), as: UTF8.self) }
        if n != ".", n != ".." { all.append(n) }
        errno = 0
    }
    guard errno == 0 else { throw failed() }
    return all
}

/// Everything on the disk, folders before what is in them. Only one folder at a time is in memory. `each` gets what can be read, `no`
/// what stands in the way. `look`: NTFS past macOS, which shows some files wrong without a word (seen 25.12.2026).
/// `room`: how long the path of the copy is.
func walk(_ root: String, _ look: Look?, for new: Purpose, room: Int, each: (Item, String) throws -> Void, no: (Obstacle) throws -> Void) throws {
    let doubles = try hasDoubles(root)
    func folder(_ path: String, _ record: UInt64) throws {
        let at = path.isEmpty ? root : root + "/" + path
        var inside = try names(in: at).filter { !(path.isEmpty && service.contains($0.lowercased())) }
        let all = Set(inside)
        func isDouble(_ n: String) -> Bool { n.hasPrefix("._") && all.contains(String(n.dropFirst(2))) }
        if doubles { inside.removeAll(where: isDouble) }
        func inner(_ n: String) -> String { path.isEmpty ? n : path + "/" + n }
        var known: [String: Look.Found] = [:]
        var there: [String]?
        if let look {
            let mine = try look.list(record).filter { !(path.isEmpty && service.contains($0.name.lowercased())) }
            for f in mine { known[f.name.precomposedStringWithCanonicalMapping] = f }
            let seen = Set(inside.map(\.precomposedStringWithCanonicalMapping))
            for f in mine where !seen.contains(f.name.precomposedStringWithCanonicalMapping) { try no(Obstacle(path: inner(f.name), why: .unseen)) }
            there = mine.map(\.name)
        }
        // Of two files with one name macOS may show the first one twice.
        var count: [String: Int] = [:]
        for n in there ?? inside { count[sameName(n), default: 0] += 1 }
        for n in Set(inside).sorted() {
            let own = inner(n)
            let full = root + "/" + own
            if count[sameName(n), default: 0] > 1 {
                try no(Obstacle(path: own, why: .sameName))
                continue
            }
            let f = known[n.precomposedStringWithCanonicalMapping]
            if look != nil {
                guard let f else {
                    try no(Obstacle(path: own, why: .unseen))
                    continue
                }
                if f.kind & 4 != 0 || f.kind & 2 != 0 {
                    try no(Obstacle(path: own, why: f.kind & 4 != 0 ? .encrypted : f.size > 0 ? .packed : .link))
                    continue
                }
            }
            if max(root.utf8.count, room) + 1 + own.utf8.count >= Int(PATH_MAX) {
                try no(Obstacle(path: own, why: .tooDeep))
                continue
            }
            var s = stat()
            guard lstat(full, &s) == 0 else {
                if errno == EIO || errno == ENXIO { throw failed() }
                try no(Obstacle(path: own, why: .unreadable))
                continue
            }
            var item = Item(
                kind: .file, path: own, changed: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec),
                made: Int64(s.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_birthtimespec.tv_nsec), marks: s.st_flags & marksKept)
            switch s.st_mode & S_IFMT {
            case S_IFDIR:
                item.kind = .folder
                if let f, f.kind & 1 == 0 { try no(Obstacle(path: own, why: .unreadable)) } else {
                    try each(item, full)
                    do { try folder(own, f?.record ?? 0) } catch let e as POSIXError where e.code == .EACCES || e.code == .EPERM {
                        try no(Obstacle(path: own, why: .unreadable))
                    }
                }
            case S_IFREG:
                item.size = Int64(s.st_size)
                if let f, f.size != item.size || f.kind & 1 != 0 {
                    try no(Obstacle(path: own, why: .unreadable))
                } else if new == .tv, item.size >= 4 << 30 {
                    try no(Obstacle(path: own, why: .tooLarge))
                } else if new.format.hasDoubles, isDouble(n), try !attributes(of: (at as NSString).appendingPathComponent(String(n.dropFirst(2)))).isEmpty {
                    // Both would lie in one file there.
                    try no(Obstacle(path: own, why: .sameName))
                } else {
                    try each(item, full)
                }
            case S_IFLNK:
                item.kind = .link
                try each(item, full)
            default: try no(Obstacle(path: own, why: .special))
            }
        }
    }
    try folder("", 0)
}

extension Format {
    /// Tags and other attributes lie in files of their own, «._name» beside «name».
    var hasDoubles: Bool { [.exFAT, .fat32, .fat].contains(self) }
}
func hasDoubles(_ root: String) throws -> Bool {
    var fs = statfs()
    guard statfs(root, &fs) == 0 else { throw failed() }
    return ["msdos", "exfat"].contains(withUnsafeBytes(of: fs.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) })
}
func double(of path: String) -> String { (path as NSString).deletingLastPathComponent + "/._" + (path as NSString).lastPathComponent }

// MARK: One file

/// Copies the content and says what its sum is; nothing may lie at `to` yet.
func copyContent(_ from: String, _ to: String, _ moved: (Int) throws -> Void) throws -> (Int64, String) {
    let new = open(to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
    guard new >= 0 else { throw failed() }
    defer { close(new) }
    _ = fcntl(new, F_NOCACHE, 1)  // what is read back later has to come from the disk
    let done = try content(of: from) { bytes in
        var sent = 0
        while sent < bytes.count {
            let n = write(new, bytes.baseAddress! + sent, bytes.count - sent)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw failed() }
            sent += n
        }
        try moved(bytes.count)
    }
    return done
}

/// Reads the whole file: how long it is and the sum.
@discardableResult
func content(of path: String, _ take: (UnsafeRawBufferPointer) throws -> Void) throws -> (Int64, String) {
    let fd = open(path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { throw failed() }
    defer { close(fd) }
    _ = fcntl(fd, F_NOCACHE, 1)
    let room = UnsafeMutableRawBufferPointer.allocate(byteCount: block, alignment: 16384)
    defer { room.deallocate() }
    var sum = SHA256()
    var size: Int64 = 0
    while true {
        let n = read(fd, room.baseAddress, block)
        if n < 0 && errno == EINTR { continue }
        guard n >= 0 else { throw failed() }
        if n == 0 { break }
        let part = UnsafeRawBufferPointer(rebasing: room[..<n])
        sum.update(bufferPointer: part)
        size += Int64(n)
        try take(part)
    }
    return (size, hex(sum.finalize()))
}

private func hex(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }

/// Tags, comments and whatever else programs keep beside the content.
func attributes(of path: String) throws -> [(String, Data)] {
    let n = listxattr(path, nil, 0, XATTR_NOFOLLOW)
    guard n > 0 else { if n == 0 || errno == ENOTSUP || errno == EPERM && isDouble(path) { return [] } else { throw failed() } }
    var list = [CChar](repeating: 0, count: n)
    let got = listxattr(path, &list, n, XATTR_NOFOLLOW)
    guard got >= 0 else { throw failed() }
    return try list[..<got].split(separator: 0).map { String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }.sorted().filter {
        !foreign.contains($0)
    }.map { name in
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { throw failed() }
        guard size <= 64 << 20 else { throw failed(E2BIG) }  // it is taken into memory whole
        var value = Data(count: size)
        let read = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read == size else { throw failed() }
        return (name, value)
    }.filter { $0.0 != "com.apple.FinderInfo" || !saysOnlyHidden($0.1) }
}
/// Where «hidden» is a mark of the file, macOS makes an attribute out of it as well.
private func saysOnlyHidden(_ info: Data) -> Bool { info.enumerated().allSatisfy { $1 == 0 || $0 == 8 && $1 == 0x40 } }
private func isDouble(_ path: String) -> Bool { (path as NSString).lastPathComponent.hasPrefix("._") }

func sum(_ all: [(String, Data)]) -> String {
    guard !all.isEmpty else { return "" }
    var h = SHA256()
    for (name, value) in all {
        h.update(data: Data("\(name)\0\(value.count)\0".utf8))
        h.update(data: value)
    }
    return hex(h.finalize())
}

func target(of link: String) throws -> String {
    var b = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
    let n = readlink(link, &b, Int(PATH_MAX))
    guard n >= 0 else { throw failed() }
    return String(decoding: b[..<n].map(UInt8.init(bitPattern:)), as: UTF8.self)
}

func setAttributes(_ all: [(String, Data)], on path: String) throws {
    for (name, value) in all {
        let done = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        guard done == 0 else { throw failed() }
    }
}

/// A date the format cannot keep is no reason to stop.
func setDates(_ i: Item, on path: String) {
    func time(_ n: Int64) -> timespec { timespec(tv_sec: Int(n / 1_000_000_000), tv_nsec: Int(n % 1_000_000_000)) }
    var list = attrlist(bitmapcount: UInt16(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: UInt32(bitPattern: ATTR_CMN_CRTIME), volattr: 0, dirattr: 0, fileattr: 0, forkattr: 0)
    var made = time(i.made)
    setattrlist(path, &list, &made, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW))
    let changed = [time(i.changed), time(i.changed)]
    utimensat(AT_FDCWD, path, changed, AT_SYMLINK_NOFOLLOW)
}

// MARK: NTFS past macOS

final class Look {
    struct Found {
        var name: String, record: UInt64, size: Int64, kind: Int32  // the bits are those of disks.h
    }
    private let volume: UnsafeMutableRawPointer, fd: Int32

    /// Takes the descriptor over.
    init(_ fd: Int32, _ size: Int64, _ sector: Int) throws {
        var why = [CChar](repeating: 0, count: 256)
        guard let v = disks_open_ntfs(fd, UInt64(size), UInt32(sector), &why, why.count) else {
            close(fd)
            throw Trouble.ntfs(String(cString: why))
        }
        (volume, self.fd) = (v, fd)
    }
    deinit {
        disks_close_ntfs(volume)
        close(fd)
    }

    func list(_ folder: UInt64) throws -> [Found] {
        var all: [Found] = []
        var why = [CChar](repeating: 0, count: 256)
        let done = withUnsafeMutablePointer(to: &all) { all in
            disks_list_ntfs(
                volume, folder, all,
                { context, name, record, size, kind in
                    context!.assumingMemoryBound(to: [Found].self).pointee.append(
                        Found(name: String(cString: name!), record: record, size: Int64(size), kind: kind))
                }, &why, why.count)
        }
        guard done == 0 else { throw Trouble.ntfs(String(cString: why)) }
        return all
    }
}
