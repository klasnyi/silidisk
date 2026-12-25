import CryptoKit
import Foundation

/// A file, a folder or a link, as the list of what is carried over keeps it.
struct Item: Equatable {
    enum Kind: String { case file, folder, link }
    var kind: Kind, path: String, size: Int64 = 0
    var sum = ""  // SHA-256 of the content; for a link where it leads
    var attributes = ""  // SHA-256 of the names and the values, empty if there are none
    var changed: Int64 = 0, made: Int64 = 0, marks: UInt32 = 0, mode: UInt32 = 0  // the dates in nanoseconds
    var extra: Int64 = 0  // how much the attributes take; not kept in the list
}

/// Why a file cannot be carried over.
struct Obstacle: Equatable {
    enum Why { case packed, link, encrypted, unreadable, unseen, special, sameName, tooLarge, tooDeep, tooMany, attributes, name }
    var path: String, why: Why
}

/// What macOS and Windows make on every disk for themselves, and the trash.
private let service: Set = [
    ".spotlight-v100", ".fseventsd", ".trashes", ".temporaryitems", ".documentrevisions-v100", "system volume information", "$recycle.bin",
]
func isService(_ name: String) -> Bool { service.contains((name.hasPrefix("._") ? String(name.dropFirst(2)) : name).lowercased()) }
/// What macOS puts on every file, and on those that somebody has opened.
private let own: Set = ["com.apple.provenance", "com.apple.macl", "com.apple.lastuseddate#PS"]
private let fromInternet = "Zone.Identifier"  // tells it to Windows
private let marksKept = UInt32(UF_HIDDEN | UF_IMMUTABLE)
private let block = 1 << 20

/// Two names that become one: no format we write tells large letters from small ones or «й» from «и» with a mark.
func sameName(_ n: String) -> String { n.precomposedStringWithCanonicalMapping.uppercased().lowercased() }

private func failed(_ code: Int32 = errno) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
/// A file could not be read, as against a failure to write.
struct Unread: Error { var code = errno }

func names(in folder: String) throws -> [String] {
    // FileManager leaves some names out and says nothing.
    guard let d = opendir(folder) else { throw Unread() }
    defer { closedir(d) }
    var all: [String] = []
    errno = 0
    while let e = readdir(d) {
        let n = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(Int(e.pointee.d_namlen)), as: UTF8.self) }
        if n != ".", n != ".." { all.append(n) }
        errno = 0
    }
    guard errno == 0 else { throw Unread() }
    return all
}

/// Everything on the disk, a folder before what is in it. Of all files only the names of one folder are in memory. `each` gets what can
/// be read, `no` what stands in the way. `look`: NTFS past macOS, which shows some files wrong without a word (seen 25.12.2026).
/// `room`: how long the path of the copy is.
func walk(_ root: String, _ look: Look?, for new: Purpose, room: Int, each: (Item, String) throws -> Void, no: (Obstacle) throws -> Void) throws {
    let doubles = try hasDoubles(root)
    var left: [(String, UInt64)] = [("", 0)]
    while let (path, record) = left.popLast() {
        try autoreleasepool {
            let at = path.isEmpty ? root : root + "/" + path
            func inner(_ n: String) -> String { path.isEmpty ? n : path + "/" + n }
            var inside: [String]
            do { inside = try names(in: at) } catch let e as Unread where !path.isEmpty && !e.isDisk {
                return try no(Obstacle(path: path, why: .unreadable))
            }
            // «._name» beside «name»: on such a disk these are its attributes, if macOS can read them. Large and small letters are the same.
            let owners = Dictionary(inside.map { (sameName("._" + $0), $0) }) { a, _ in a }
            func owner(_ n: String) -> String? { n.hasPrefix("._") ? owners[sameName(n)].map { at + "/" + $0 } : nil }
            inside.removeAll {
                path.isEmpty && isService($0) || doubles && owner($0).map { listxattr($0, nil, 0, XATTR_NOFOLLOW) > 0 } == true
            }
            var known: [String: Look.Found] = [:]
            var count: [String: Int] = [:]
            if let look {
                let mine = try look.list(record).filter { !(path.isEmpty && isService($0.name)) }
                let seen = Set(inside.map(\.precomposedStringWithCanonicalMapping))
                for f in mine {
                    let name = f.name.precomposedStringWithCanonicalMapping
                    known[name] = f
                    count[sameName(name), default: 0] += 1
                    if !seen.contains(name) { try no(Obstacle(path: inner(f.name), why: .unseen)) }
                }
            } else {
                for n in inside { count[sameName(n), default: 0] += 1 }
            }
            var lines = 0  // what the folder will take in FAT32
            // Of two files with one name macOS may show the first one twice.
            for n in Set(inside).sorted() {
                let own = inner(n)
                let f = known[n.precomposedStringWithCanonicalMapping]
                let twice: Obstacle.Why? = count[sameName(n), default: 0] > 1 ? .sameName : nil
                if let why = look != nil && f == nil ? .unseen : f.flatMap(obstacle) ?? twice {
                    try no(Obstacle(path: own, why: why))
                    continue
                }
                guard max(root.utf8.count, room) + 1 + own.utf8.count < Int(PATH_MAX) else {
                    try no(Obstacle(path: own, why: .tooDeep))
                    continue
                }
                let full = root + "/" + own
                let item: Item
                do {
                    item = try Item(own, full)
                    if let why = try obstacle(item, n, full, f, for: new, pair: owner(n)) {
                        try no(Obstacle(path: own, why: why))
                        continue
                    }
                } catch let e as Unread where !e.isDisk {
                    try no(Obstacle(path: own, why: .unreadable))
                    continue
                }
                lines += (1 + (n.utf16.count + 12) / 13) * (item.extra > 0 ? 2 : 1)
                try each(item, full)
                if item.kind == .folder { left.append((own, f?.record ?? 0)) }
            }
            // The limit is 65,536; macOS needs a few for a while.
            if new == .tv, lines > 65_000 { try no(Obstacle(path: path.isEmpty ? "/" : path, why: .tooMany)) }
        }
    }
}

extension Unread {
    /// The disk itself fails or is gone, not one file.
    var isDisk: Bool { [EIO, ENXIO, ENODEV].contains(code) }
}

/// What the engine says of a file on NTFS.
private func obstacle(_ f: Look.Found) -> Obstacle.Why? {
    f.kind & 4 != 0 ? .encrypted : f.kind & 2 != 0 ? (f.size > 0 ? .packed : .link) : nil
}

/// `pair`: the file whose attributes would lie in this one.
private func obstacle(_ i: Item, _ name: String, _ full: String, _ f: Look.Found?, for new: Purpose, pair: String?) throws -> Obstacle.Why? {
    guard i.mode & special == 0 else { return .special }
    if let f, (f.kind & 1 != 0) != (i.kind == .folder) || i.kind == .file && f.size != i.size { return .unreadable }
    if new == .tv, i.size >= 4 << 30 { return .tooLarge }
    let extra = try attributeNames(of: full)
    // macOS does not show streams whose names are too long for it.
    if let f, try f.streams > allNames(of: full).filter({ $0 != fromInternet }).count { return .attributes }
    if new.format.hasDoubles {
        // macOS puts no more than 256 there, its own among them (seen 25.12.2026).
        if extra.count > 250 { return .attributes }
        // Such a short one macOS does not take there (seen 25.12.2026).
        if extra.contains(XATTR_RESOURCEFORK_NAME), getxattr(full, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) < 286 { return .attributes }
        if !extra.isEmpty, name.hasPrefix("._") || name.utf16.count > 253 { return .attributes }
        // Both would lie in one file; and a folder with such a name macOS throws away when «name» is renamed (seen 25.12.2026).
        if let pair, try i.kind == .folder || !attributeNames(of: pair).isEmpty { return .sameName }
    }
    return i.extra > 64 << 20 ? .attributes : nil  // they are taken into memory whole
}

private let special: UInt32 = 1 << 31  // neither a file nor a folder nor a link

extension Item {
    fileprivate init(_ own: String, _ full: String) throws {
        var s = stat()
        guard lstat(full, &s) == 0 else { throw Unread() }
        self.init(
            kind: .file, path: own, changed: nanoseconds(s.st_mtimespec), made: nanoseconds(s.st_birthtimespec), marks: s.st_flags & marksKept,
            mode: UInt32(s.st_mode & 0o777))
        switch s.st_mode & S_IFMT {
        case S_IFDIR: kind = .folder
        case S_IFLNK: kind = .link
        case S_IFREG: size = Int64(s.st_size)
        default:
            mode |= special
            return
        }
        for name in try attributeNames(of: full) {
            let n = getxattr(full, name, nil, 0, 0, XATTR_NOFOLLOW)
            // macOS shows a stream with a long name and does not let it be read.
            guard n >= 0 else {
                extra = .max
                return
            }
            extra += Int64(n + name.utf8.count)
        }
    }
}

/// NTFS begins in 1601, and so many nanoseconds do not fit into the number: such a date comes out as 1684.
private func nanoseconds(_ t: timespec) -> Int64 { Int64(min(max(t.tv_sec, -9_000_000_000), 9_000_000_000)) * 1_000_000_000 + Int64(t.tv_nsec) }

extension Format {
    /// Tags and other attributes lie in files of their own, «._name» beside «name».
    var hasDoubles: Bool { [.exFAT, .fat32, .fat].contains(self) }
}
func hasDoubles(_ root: String) throws -> Bool {
    var fs = statfs()
    guard statfs(root, &fs) == 0 else { throw Unread() }
    return ["msdos", "exfat"].contains(withUnsafeBytes(of: fs.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) })
}
func double(of path: String) -> String { (path as NSString).deletingLastPathComponent + "/._" + (path as NSString).lastPathComponent }

// MARK: One file

/// Copies the content and says how long it is and what its sum is; nothing may lie at `to` yet.
func copyContent(_ from: String, _ to: String, _ moved: (Int) throws -> Void) throws -> (Int64, String) {
    let new = open(to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
    guard new >= 0 else { throw failed() }
    defer { close(new) }
    _ = fcntl(new, F_NOCACHE, 1)  // what is read back later has to come from the disk
    return try content(of: from) { bytes in
        var sent = 0
        while sent < bytes.count {
            let n = write(new, bytes.baseAddress! + sent, bytes.count - sent)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw failed() }
            sent += n
        }
        try moved(bytes.count)
    }
}

#if CHECKS
    /// Files in places a disk cannot read: an image has no such places.
    var spoiled: Set<String> = []
#endif

/// Reads the whole file: how long it is and the sum.
func content(of path: String, _ take: (UnsafeRawBufferPointer) throws -> Void) throws -> (Int64, String) {
    #if CHECKS
        if spoiled.contains(path) { throw Unread(code: EIO) }
    #endif
    let fd = open(path, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { throw Unread() }
    defer { close(fd) }
    _ = fcntl(fd, F_NOCACHE, 1)
    let room = UnsafeMutableRawBufferPointer.allocate(byteCount: block, alignment: 16384)
    defer { room.deallocate() }
    var sum = SHA256()
    var size: Int64 = 0
    while true {
        let n = read(fd, room.baseAddress, block)
        if n < 0 && errno == EINTR { continue }
        guard n >= 0 else { throw Unread() }
        if n == 0 { break }
        let part = UnsafeRawBufferPointer(rebasing: room[..<n])
        sum.update(bufferPointer: part)
        size += Int64(n)
        try take(part)
    }
    return (size, hex(sum.finalize()))
}

private func hex(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }

private func allNames(of path: String) throws -> [String] {
    let n = listxattr(path, nil, 0, XATTR_NOFOLLOW)
    // macOS lets nobody ask a file «._name» for attributes where it keeps those of others.
    // ENOATTR: beside it lies a file «._name» that is not from macOS.
    if n == 0 || n < 0 && (errno == ENOTSUP || errno == ENOATTR || errno == EPERM && (path as NSString).lastPathComponent.hasPrefix("._")) { return [] }
    guard n > 0 else { throw Unread() }
    var list = [CChar](repeating: 0, count: n)
    let got = listxattr(path, &list, n, XATTR_NOFOLLOW)
    guard got >= 0 else { throw Unread() }
    return list[..<got].split(separator: 0).map { String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }
}
/// Tags, comments and whatever else programs keep beside the content.
private func attributeNames(of path: String) throws -> [String] {
    try allNames(of: path).sorted().filter {
        try !own.contains($0) && $0 != fromInternet && ($0 != finder || !finderInfo(of: path).allSatisfy { $0 == 0 })
    }
}
private let finder = XATTR_FINDERINFO_NAME

/// Where «hidden» is a mark of the file, macOS shows it here as well; the mark is carried over by itself.
private func finderInfo(of path: String) throws -> Data {
    var info = try value(of: finder, path)
    if info.count > 8 { info[8] &= ~0x40 }
    return info
}

private func value(of name: String, _ path: String) throws -> Data {
    let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
    guard size >= 0 else { throw Unread() }
    var value = Data(count: size)
    guard value.withUnsafeMutableBytes({ getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }) == size else { throw Unread() }
    return value
}

func attributes(of path: String) throws -> [(String, Data)] {
    try attributeNames(of: path).map { ($0, try $0 == finder ? finderInfo(of: path) : value(of: $0, path)) }
}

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
    guard n >= 0 else { throw Unread() }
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
    func time(_ n: Int64) -> timespec {
        let part = (n % 1_000_000_000 + 1_000_000_000) % 1_000_000_000  // before 1970 too it is counted forwards
        return timespec(tv_sec: Int((n - part) / 1_000_000_000), tv_nsec: Int(part))
    }
    // This one first: APFS moves the date of creation back to it.
    let changed = [time(i.changed), time(i.changed)]
    utimensat(AT_FDCWD, path, changed, AT_SYMLINK_NOFOLLOW)
    var list = attrlist()
    list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    list.commonattr = UInt32(bitPattern: ATTR_CMN_CRTIME)
    var made = time(i.made)
    setattrlist(path, &list, &made, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW))
}

// MARK: NTFS past macOS

final class Look {
    struct Found {
        var name: String, record: UInt64, size: Int64, kind: Int32, streams: Int  // the bits are those of disks.h
    }
    private let volume: UnsafeMutableRawPointer, fd: Int32

    /// Takes the descriptor over.
    init(_ fd: Int32, _ size: Int64, _ sector: Int) throws {
        var why = [CChar](repeating: 0, count: 256)
        guard let v = disks_open_ntfs(fd, UInt64(size), UInt32(sector), &why, why.count) else {
            close(fd)
            // It is the app that cannot, the disk may be sound.
            throw Trouble.unchanged(nil)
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
                { context, name, record, size, kind, streams in
                    context!.assumingMemoryBound(to: [Found].self).pointee.append(
                        Found(name: String(cString: name!), record: record, size: Int64(size), kind: kind, streams: Int(streams)))
                }, &why, why.count)
        }
        guard done == 0 else { throw Trouble.ntfs(String(cString: why)) }
        return all
    }
}
