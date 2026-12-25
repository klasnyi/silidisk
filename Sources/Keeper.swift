import Foundation

/// Files of a disk that are waiting on this Mac until they are back on it.
struct Kept: Codable, Equatable {
    var serial: String, size: Int64, start: Int64?  // the disk, and the partition unless it is the whole disk
    var name: String, files = 0, bytes: Int64 = 0
    var safe = false  // everything has been read back from this Mac; before that the disk has not been touched
    var folder = URL(fileURLWithPath: "/")
    private enum CodingKeys: CodingKey { case serial, size, start, name, files, bytes, safe }
    var inside: URL { folder.appending(path: "files") }
    fileprivate var list: URL { folder.appending(path: "list") }

    static let home = URL.applicationSupportDirectory.appending(path: "Silidisk")
    /// What an interrupted work has left. A copy that was not finished is of no use: the files are on the disk.
    static func waiting(in home: URL = home) -> [Kept] {
        let all = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        return all.compactMap { folder in
            // Another copy of the app may be at work with it right now.
            guard UUID(uuidString: folder.lastPathComponent) != nil, let lock = Lock(folder) else { return nil }
            defer { lock.free() }
            guard let data = try? Data(contentsOf: folder.appending(path: "about.plist")),
                var k = try? PropertyListDecoder().decode(Kept.self, from: data), k.safe
            else {
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
            k.folder = folder
            return k
        }.sorted { $0.name < $1.name }
    }
    fileprivate func note() throws {
        try PropertyListEncoder().encode(self).write(to: folder.appending(path: "about.plist"), options: .atomic)
        try settle(folder.path)
    }
    func isHome(_ d: Disk) -> Bool { d.serial == serial && d.size == size && !d.locked && place(d) != nil }
    fileprivate func place(_ d: Disk) -> Partition? { start == nil ? d.partitions.first : d.partitions.first { $0.start == start } }
}

/// Whoever works with the folder holds it; it is let go even if the app is killed.
private struct Lock {
    private let fd: Int32
    init?(_ folder: URL) {
        fd = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return nil
        }
    }
    func free() { close(fd) }
}

enum KeepTrouble: Error, Equatable {
    case obstacles([Obstacle], Int), noRoomHere(Int64), noRoomThere(Int64), noPermission, encrypted, unread, badCopy, stopped  // the disk is as it was
    case waiting(Kept, String)  // the files are on this Mac
}

/// The person has asked to stop.
final class Stop {
    private let lock = NSLock()
    private var asked = false
    func ask() { lock.withLock { asked = true } }
    func check() throws { if lock.withLock({ asked }) { throw KeepTrouble.stopped } }
}

/// What is going on, and how much of it is done, from 0 to 1.
enum KeepStep: Int, CaseIterable { case list, copy, check, format, back, last }
typealias Moved = (KeepStep, Double) -> Void

/// Everything written to this volume is on the disk itself.
private func settle(_ path: String) throws {
    guard sync_volume_np(path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

extension Purpose {
    /// How much the files will take in this format. The sizes of blocks are those diskutil chooses (measured 25.12.2026).
    func room(_ size: Int64, files: [(Int64, Bool)]) -> Int64 { files.reduce(0) { $0 + room(size, $1.0, extra: $1.1) } }
    func room(_ size: Int64, _ bytes: Int64, extra: Bool) -> Int64 {
        let gb: Int64 = 1 << 30
        let block: Int64 =
            switch self {
            case .both: size <= gb / 4 ? 4096 : size <= 32 * gb ? 32768 : size <= 2048 * gb ? 131072 : size >> 23
            case .tv: size <= 8 * gb ? 4096 : size <= 16 * gb ? 8192 : size <= 32 * gb ? 16384 : 65536
            case .mac, .windows: 4096
            }
        // The line about the file in its folder, and a file «._name» with the attributes.
        return (bytes + block - 1) / block * block + 1024 + (extra ? block : 0)
    }
}

// MARK: The list

/// One line for every file, in the order they are met. It stays in a file: a disk may have millions of them.
private final class List {
    private var file: UnsafeMutablePointer<FILE>
    init(_ url: URL, _ mode: String) throws {
        guard let f = fopen(url.path, mode) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        file = f
    }
    deinit { fclose(file) }

    func add(_ i: Item) throws {
        let fields = [i.kind.rawValue, i.path, "\(i.size)", i.sum, i.attributes, "\(i.changed)", "\(i.made)", "\(i.marks)"]
        for f in fields {
            guard fputs(f, file) >= 0, fputc(0, file) == 0 else { throw POSIXError(.EIO) }
        }
    }
    func end() throws { guard fflush(file) == 0, fsync(fileno(file)) == 0 else { throw POSIXError(.EIO) } }

    func next() throws -> Item? {
        var fields: [String] = []
        var line: UnsafeMutablePointer<CChar>?
        var room = 0
        defer { free(line) }
        while fields.count < 8 {
            let n = getdelim(&line, &room, 0, file)
            if n <= 0 {
                if fields.isEmpty, ferror(file) == 0 { return nil }
                throw POSIXError(.EIO)
            }
            fields.append(String(cString: line!))
        }
        guard let kind = Item.Kind(rawValue: fields[0]), let size = Int64(fields[2]), let changed = Int64(fields[5]), let made = Int64(fields[6]),
            let marks = UInt32(fields[7])
        else { throw POSIXError(.EIO) }
        return Item(
            kind: kind, path: fields[1], size: size, sum: fields[3], attributes: fields[4], changed: changed, made: made, marks: marks)
    }
    static func each(_ url: URL, _ act: (Item) throws -> Void) throws {
        let list = try List(url, "r")
        while let i = try list.next() { try autoreleasepool { try act(i) } }
    }
}

// MARK: The work

/// Another format, and the files stay: they are copied to this Mac, read back, and only then the partition is formatted. The copy
/// goes away when every file has been read from the new partition.
func performKeeping(_ job: Job, _ d: Disk, said: (String) -> Void, moved: Moved, stop: Stop) throws {
    try performKeeping(job, d, said, moved, stop, Tools(), images: false, home: Kept.home)
}

#if CHECKS
    func performKeepingInChecks(
        _ job: Job, _ d: Disk, moved: Moved = { _, _ in }, stop: Stop = Stop(), tools: Tools, home: URL
    ) throws { try performKeeping(job, d, { _ in }, moved, stop, tools, images: true, home: home) }
#endif

private func performKeeping(
    _ job: Job, _ d: Disk, _ said: (String) -> Void, _ moved: Moved, _ stop: Stop, _ t: Tools, images: Bool, home: URL
) throws {
    let before = try verified(d, t, images)
    guard let old = job.source(before), let purpose = job.purpose, purpose != .windows, job.suits(before) else { throw Trouble.unsuitable }
    moved(.list, 0)
    let (now, p, root) = try alone(before, old, t, images)
    var kept = Kept(serial: d.serial, size: d.size, start: job.place, name: old.name)
    kept.folder = home.appending(path: UUID().uuidString)
    var lock: Lock?
    do {
        try FileManager.default.createDirectory(at: kept.inside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock = Lock(kept.folder)
        try copy(&kept, p, root, purpose, job.result(now).partitions.first { $0.start == job.place ?? $0.start }!.size, now, said, moved, stop, t)
        moved(.format, 0)
        guard let job = job.on(now) else { throw Trouble.changed }
        do { try perform(job, now, said, t, images: images) } catch let e as Trouble where e.touched { throw KeepTrouble.waiting(kept, "\(e)") }
    } catch {
        lock?.free()
        if case KeepTrouble.waiting = error { throw error }
        // The files are where they were.
        try? FileManager.default.removeItem(at: kept.folder)
        try? t.diskutil(["unmount", p.volumes.first ?? p.bsd]) { _ in }
        try? t.diskutil(["mount", p.volumes.first ?? p.bsd]) { _ in }
        throw plain(error)
    }
    lock?.free()
    try putBack(kept, now, t, images, moved)
}

/// What of it the person can do something about.
private func plain(_ error: Error) -> Error {
    switch (error as? POSIXError)?.code {
    case nil: error is Different ? KeepTrouble.badCopy : error
    case .EPERM, .EACCES: KeepTrouble.noPermission
    case .ENOSPC: KeepTrouble.noRoomHere(0)
    case .ENXIO, .ENODEV: Trouble.gone
    default: KeepTrouble.unread
    }
}

extension Trouble {
    /// Whether something may have been written to the disk.
    fileprivate var touched: Bool {
        switch self {
        case .gone, .changed, .locked, .image, .notWhole, .readOnly, .unsuitable, .busy, .noAccess, .odd, .unchanged: false
        case .lost, .password, .ntfs, .failed: true
        }
    }
}

extension Job {
    /// The partition whose files can stay.
    func source(_ d: Disk) -> Partition? {
        switch self {
        case .erase: d.partitions.count == 1 && d.entries <= 2 ? d.partitions.first.flatMap { $0.canKeep ? $0 : nil } : nil
        case .format(let p, _, _): d.partitions.first { $0.start == p.start && $0.size == p.size && $0.canKeep }
        case .create, .delete, .rename: nil
        }
    }
}

extension Partition {
    /// One volume with files that macOS can read.
    var canKeep: Bool { mounts.count == 1 && mounted.count == 1 && volumes.count <= 1 && format?.purpose != nil }
}

/// Nobody writes to the partition while it is copied: it is connected once more, only for reading.
private func alone(_ d: Disk, _ p: Partition, _ t: Tools, _ images: Bool) throws -> (Disk, Partition, String) {
    let volume = p.volumes.first ?? p.bsd
    if !p.container.isEmpty, try t.encrypted(volume) { throw KeepTrouble.encrypted }
    do { try t.diskutil(["unmount", volume]) { _ in } } catch {
        var only = d
        only.partitions = [p]
        throw withHolders(error, only)
    }
    try t.diskutil(["mount", "readOnly", volume]) { _ in }
    let now = try verified(d, t, images)
    guard now.places == d.places, let same = now.partitions.first(where: { $0.start == p.start }), same.canKeep else { throw Trouble.changed }
    guard try isReadOnly(same.mounts[0]) else { throw Trouble.unchanged(nil) }
    return (now, same, same.mounts[0])
}

private func isReadOnly(_ mount: String) throws -> Bool {
    var fs = statfs()
    guard statfs(mount, &fs) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return fs.f_flags & UInt32(MNT_RDONLY) != 0
}

private func copy(
    _ kept: inout Kept, _ p: Partition, _ root: String, _ purpose: Purpose, _ size: Int64, _ d: Disk, _ said: (String) -> Void, _ moved: Moved,
    _ stop: Stop, _ t: Tools
) throws {
    var look: Look?
    if p.format == .ntfs {
        said(L("Waiting for the password in the macOS window"))
        look = try Look(try t.openToRead("/dev/r" + p.bsd), p.size, d.sector)
    }
    // First without reading the files: whatever stands in the way is found in seconds, not after an hour of copying.
    var found: [Obstacle] = []
    var troubles = 0
    func no(_ o: Obstacle) {
        troubles += 1
        if found.count < 200 { found.append(o) }
    }
    var there: Int64 = 0
    var here: Int64 = 0
    let long = kept.inside.path.utf8.count
    try walk(root, look, for: purpose, room: long) { i, full in
        try stop.check()
        if i.kind == .file { kept.files += 1 }
        kept.bytes += i.size
        there += purpose.room(size, i.kind == .file ? i.size : 1, extra: listxattr(full, nil, 0, XATTR_NOFOLLOW) > 0)
        here += (i.size + 4095) / 4096 * 4096 + 4096
    } no: { no($0) }
    guard troubles == 0 else { throw KeepTrouble.obstacles(found, troubles) }
    guard there <= size - size / 50 else { throw KeepTrouble.noRoomThere(there - size + size / 50) }
    let free = try t.free()
    guard here + 2 << 30 <= free else { throw KeepTrouble.noRoomHere(here + 2 << 30 - free) }
    moved(.list, 1)

    // The copy, and the list with the sums.
    var folder = kept.folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    let list = try List(kept.list, "w")
    let all = max(1, Double(kept.bytes))
    var done: Int64 = 0
    var met = 0
    let copy = kept.inside.path
    try walk(root, look, for: purpose, room: long) { item, full in
        try stop.check()
        var i = item
        let to = copy + "/" + i.path
        switch i.kind {
        case .folder: guard mkdir(to, 0o755) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        case .link:
            i.sum = try target(of: full)
            guard symlink(i.sum, to) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        case .file:
            met += 1
            var size: Int64 = 0
            do {
                (size, i.sum) = try copyContent(full, to) {
                    done += Int64($0)
                    moved(.copy, Double(done) / all)
                    try stop.check()
                }
            } catch let e as POSIXError where e.code != .ENOSPC && e.code != .EIO && e.code != .ENXIO {
                return no(Obstacle(path: i.path, why: .unreadable))
            }
            guard size == i.size else { return no(Obstacle(path: i.path, why: .unreadable)) }
        }
        let extra = try attributes(of: full)
        i.attributes = sum(extra)
        try setAttributes(extra, on: to)
        try list.add(i)
    } no: { no($0) }
    guard troubles == 0 else { throw KeepTrouble.obstacles(found, troubles) }
    guard met == kept.files else { throw Trouble.changed }
    try list.end()
    try settle(kept.folder.path)

    done = 0
    try List.each(kept.list) { i in
        try same(i, copy + "/" + i.path) {
            done += Int64($0)
            moved(.check, Double(done) / all)
            try stop.check()
        }
    }
    try stop.check()
    kept.safe = true
    try kept.note()
}

/// Reads the item where it lies now and compares it with the list.
private func same(_ i: Item, _ path: String, attributes extra: Bool = true, _ moved: (Int) throws -> Void) throws {
    var s = stat()
    guard lstat(path, &s) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let good: Bool
    switch i.kind {
    case .folder: good = s.st_mode & S_IFMT == S_IFDIR
    case .link: good = try s.st_mode & S_IFMT == S_IFLNK && target(of: path) == i.sum
    case .file:
        guard s.st_mode & S_IFMT == S_IFREG else { throw Different(path: i.path) }
        let (size, sum) = try content(of: path) { try moved($0.count) }
        good = size == i.size && sum == i.sum
    }
    guard good, try !extra || sum(attributes(of: path)) == i.attributes else { throw Different(path: i.path) }
}
private struct Different: Error { var path: String }

// MARK: Back to the disk

/// May be done any number of times: what is already there is not written again, and nobody's other file is written over.
func putBack(_ kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool, _ moved: Moved) throws {
    let lock = Lock(kept.folder)
    defer { lock?.free() }
    do {
        guard lock != nil else { throw Trouble.busy([]) }
        moved(.back, 0)
        let root = try home(of: kept, d, t, images)
        let all = max(1, Double(kept.bytes))
        var done: Int64 = 0
        func count(_ step: KeepStep, _ n: Int) {
            done += Int64(n)
            moved(step, Double(done) / all)
        }
        let doubles = try hasDoubles(root)
        /// A file «._name» that came from a disk where it was a file like any other: here macOS takes it for the attributes of «name».
        func owned(_ i: Item) -> Bool { doubles && access(double(of: kept.inside.path + "/" + i.path), F_OK) == 0 }
        func isDouble(_ i: Item) -> Bool { doubles && (i.path as NSString).lastPathComponent.hasPrefix("._") }
        for last in [false, true] {
            try List.each(kept.list) { i in
                guard isDouble(i) == last else { return }
                let (from, to) = (kept.inside.path + "/" + i.path, root + "/" + i.path)
                try put(i, from, to, over: last) { count(.back, $0) }
                // macOS has put «._name» beside the new file, with nothing but a mark of its own in it.
                if doubles, i.attributes.isEmpty, !owned(i) { unlink(double(of: to)) }
            }
        }
        // A folder gets its date after everything is in it, and a lock comes last.
        try List.each(kept.list) { i in
            if i.kind == .folder { setDates(i, on: root + "/" + i.path) }
            if i.marks != 0 { lchflags(root + "/" + i.path, i.marks) }
        }
        try settle(root)
        // Connected once more, so that the files are read from the disk and not from memory.
        done = 0
        moved(.last, 0)
        let now = try verified(d, t, images)
        guard let p = kept.place(now) else { throw Trouble.changed }
        try t.diskutil(["unmount", p.volumes.first ?? p.bsd]) { _ in }
        try t.diskutil(["mount", p.volumes.first ?? p.bsd]) { _ in }
        let again = try home(of: kept, d, t, images)
        try List.each(kept.list) { i in try same(i, again + "/" + i.path, attributes: !owned(i)) { count(.last, $0) } }
    } catch { throw KeepTrouble.waiting(kept, "\((error as? Different)?.path ?? "\(error)")") }
    try? FileManager.default.removeItem(at: kept.folder)
}

/// Where the files belong, connected.
private func home(of kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool) throws -> String {
    for _ in 0..<50 {
        let now = try verified(d, t, images)
        guard kept.isHome(now), let p = kept.place(now) else { throw Trouble.changed }
        if let mount = p.mounts.first {
            // Killed right before formatting, the app has left the disk connected only for reading.
            guard p.format != .ntfs, try isReadOnly(mount) else { return mount }
            try t.diskutil(["unmount", p.volumes.first ?? p.bsd]) { _ in }
        }
        try? t.diskutil(["mount", p.volumes.first ?? p.bsd]) { _ in }
        t.wait()
    }
    throw Trouble.failed(nil)
}

/// `over`: what lies there may have been made by macOS.
private func put(_ i: Item, _ from: String, _ to: String, over: Bool, _ moved: (Int) -> Void) throws {
    var s = stat()
    let there = lstat(to, &s) == 0
    // After an interrupted return the file is there already: the name is given only to a whole one, but it may have no attributes yet.
    let whole = there && (try? same(i, to, attributes: false, moved)) != nil
    guard whole || !there || over else { throw Different(path: i.path) }
    if !whole {
        switch i.kind {
        case .folder: guard mkdir(to, 0o755) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        case .link: guard symlink(i.sum, to) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        case .file:
            let part = (to as NSString).deletingLastPathComponent + "/.silidisk-part"
            unlink(part)
            let (size, sum) = try copyContent(from, part, moved)
            guard size == i.size, sum == i.sum else { throw Different(path: i.path) }
            guard rename(part, to) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            unlink(double(of: part))
        }
    }
    if try sum(attributes(of: to)) != i.attributes { try setAttributes(attributes(of: from), on: to) }
    if i.kind != .folder { setDates(i, on: to) }
}
