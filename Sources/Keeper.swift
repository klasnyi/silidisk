import Foundation

enum KeepTrouble: Error, Equatable {
    // The disk is as it was.
    case obstacles([Obstacle], Int), noRoomHere(Int64), noRoomThere(Int64), noPermission, encrypted, unread, badCopy, stopped
    case waiting(Kept, Problem)  // the files are on this Mac

    /// Why they are not back yet, and which file it is about.
    enum Problem: Error, Equatable { case changed(String), damaged(String), stranger(String), notFormatted, other }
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

extension Purpose {
    /// How much a file will take in this format. The sizes of blocks are those diskutil chooses (measured 25.12.2026).
    func room(_ size: Int64, _ i: Item) -> Int64 {
        let gb: Int64 = 1 << 30
        let block: Int64 =
            switch self {
            case .both: size <= gb / 4 ? 4096 : size <= 32 * gb ? 32768 : size <= 2048 * gb ? 131072 : size >> 23
            case .tv: size <= 8 * gb ? 4096 : size <= 16 * gb ? 8192 : size <= 32 * gb ? 16384 : 65536
            case .mac, .windows: 4096
            }
        func whole(_ n: Int64) -> Int64 { (n + block - 1) / block * block }
        // The line about the file in its folder, and a file «._name» with the attributes.
        return whole(i.kind == .file ? i.size : 1) + 1024 + (i.extra > 0 ? whole(i.extra + 4096) : 0)
    }
}

extension Job {
    /// The partition whose files can stay.
    func source(_ d: Disk) -> Partition? {
        switch self {
        case .erase:
            // What macOS does not show would be lost without a word.
            d.partitions.count == 1 && d.entries <= 2 && !Known.shared.mustRead(d) ? d.partitions.first.flatMap { $0.canKeep ? $0 : nil } : nil
        case .format(let p, _, _): d.partitions.first { $0.start == p.start && $0.size == p.size && $0.canKeep }
        case .create, .delete, .rename: nil
        }
    }
}

extension Partition {
    /// One volume with files that macOS can read, and no others, not even hidden ones.
    var canKeep: Bool { mounts.count == 1 && everything == 1 && format?.purpose != nil }
    fileprivate var volume: String { volumes.first ?? bsd }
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
    guard let p = job.source(before), let purpose = job.purpose, purpose != .windows, job.suits(before) else { throw Trouble.unsuitable }
    moved(.list, 0)
    var kept = Kept(serial: d.serial, size: d.size, start: job.place, name: p.name)
    kept.folder = home.appending(path: UUID().uuidString)
    var lock: Lock?
    do {
        let (now, root) = try alone(before, p, t, images)
        try FileManager.default.createDirectory(at: kept.inside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock = Lock(kept.folder)
        guard lock != nil else { throw Trouble.unchanged(nil) }
        var size = job.result(now).partitions.first { $0.start == job.place ?? $0.start }!.size
        // On a disk over 2 GB with GPT diskutil puts a hidden partition of 210 MB beside this one (measured 25.12.2026).
        if job.place == nil, purpose.gpt(d.size), d.size > 2 << 30 { size -= 220 << 20 }
        try copy(&kept, p, root, purpose, size, now, said, moved, stop, t)
        guard let job = job.on(now) else { throw Trouble.changed }
        moved(.format, 0)
        try stop.check()
        do { try perform(job, now, said, t, images: images) } catch let e as Trouble where e.touched { throw KeepTrouble.waiting(kept, .other) }
    } catch {
        lock?.free()
        if case KeepTrouble.waiting = error { throw error }
        // The files are where they were.
        kept.remove()
        try? t.diskutil(["unmount", p.volume]) { _ in }
        try? t.diskutil(["mount", p.volume]) { _ in }
        throw untouched(error)
    }
    lock?.free()
    try putBack(kept, before, t, images, moved)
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

/// The words for these must not say that something has been erased: it has not come to that.
private func untouched(_ error: Error) -> Error {
    switch error {
    case is Different: KeepTrouble.badCopy
    case let e as Unread where e.isDisk: e.code == EIO ? KeepTrouble.unread as Error : Trouble.gone
    case is Unread: KeepTrouble.noPermission
    case POSIXError.ENOSPC: KeepTrouble.noRoomHere(0)
    case let e as POSIXError: Trouble.unchanged(Int(e.code.rawValue))
    case Trouble.password: Trouble.noAccess
    case Trouble.failed(let code): Trouble.unchanged(code)
    case Trouble.ntfs: KeepTrouble.unread
    case Trouble.lost: Trouble.gone
    case is Trouble, is KeepTrouble: error
    default: Trouble.unchanged(nil)
    }
}

/// Nobody writes to the partition while it is copied: it is connected once more, only for reading.
private func alone(_ d: Disk, _ p: Partition, _ t: Tools, _ images: Bool) throws -> (Disk, String) {
    if !p.container.isEmpty, try t.encrypted(p.volume) { throw KeepTrouble.encrypted }
    do { try t.diskutil(["unmount", p.volume]) { _ in } } catch {
        var only = d
        only.partitions = [p]
        throw withHolders(error, only)
    }
    try t.diskutil(["mount", "readOnly", p.volume]) { _ in }
    let now = try verified(d, t, images)
    guard now.places == d.places, let same = now.partitions.first(where: { $0.start == p.start }), same.canKeep else { throw Trouble.changed }
    guard try isReadOnly(same.mounts[0]) else { throw Trouble.unchanged(nil) }
    return (now, same.mounts[0])
}

private func isReadOnly(_ mount: String) throws -> Bool {
    var fs = statfs()
    guard statfs(mount, &fs) == 0 else { throw Unread() }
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
        said(" ")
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
    let copy = kept.inside.path
    try walk(root, look, for: purpose, room: copy.utf8.count) { i, _ in
        try stop.check()
        if i.kind == .file { kept.files += 1 }
        kept.bytes += i.size
        there += purpose.room(size, i)
        here += (i.size + i.extra + 4095) / 4096 * 4096 + 4096
    } no: { no($0) }
    guard troubles == 0 else { throw KeepTrouble.obstacles(found, troubles) }
    guard there <= size - size / 50 else { throw KeepTrouble.noRoomThere(there - size + size / 50) }
    let free = try t.free()
    guard here + 2 << 30 <= free else { throw KeepTrouble.noRoomHere(here + 2 << 30 - free) }

    // The copy, and the list with the sums.
    var folder = kept.folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    let list = try List(kept.list, "w")
    let all = max(1, Double(kept.bytes))
    var done: Int64 = 0
    var files = 0
    moved(.copy, 0)
    try walk(root, look, for: purpose, room: copy.utf8.count) { item, full in
        try stop.check()
        var i = item
        let to = copy + "/" + i.path
        do {
            switch i.kind {
            case .folder: guard mkdir(to, 0o755) == 0 else { throw posix() }
            case .link:
                i.sum = try target(of: full)
                guard symlink(i.sum, to) == 0 else { throw posix() }
            case .file:
                files += 1
                let size: Int64
                (size, i.sum) = try copyContent(full, to) {
                    done += Int64($0)
                    moved(.copy, Double(done) / all)
                    try stop.check()
                }
                guard size == i.size else { return no(Obstacle(path: i.path, why: .unreadable)) }
            }
            let extra = try attributes(of: full)
            i.attributes = sum(extra)
            try setAttributes(extra, on: to)
        } catch let e as Unread where !e.isDisk { return no(Obstacle(path: i.path, why: .unreadable)) }
        try list.add(i)
    } no: { no($0) }
    guard troubles == 0 else { throw KeepTrouble.obstacles(found, troubles) }
    guard files == kept.files else { throw Trouble.changed }
    try list.end()
    try settle(kept.folder.path)

    done = 0
    moved(.check, 0)
    do {
        try List.each(kept.list) { i in
            try stop.check()
            try same(i, copy + "/" + i.path) {
                done += Int64($0)
                moved(.check, Double(done) / all)
                try stop.check()
            }
        }
    } catch is Unread { throw KeepTrouble.badCopy }
    try kept.note()
}

/// Reads the item where it lies now and compares it with the list.
private func same(_ i: Item, _ path: String, attributes extra: Bool = true, _ moved: (Int) throws -> Void) throws {
    var s = stat()
    guard lstat(path, &s) == 0 else { throw errno == ENOENT ? Different() : Unread() as Error }
    let good: Bool
    switch i.kind {
    case .folder: good = s.st_mode & S_IFMT == S_IFDIR
    case .link: good = try s.st_mode & S_IFMT == S_IFLNK && target(of: path) == i.sum
    case .file:
        guard s.st_mode & S_IFMT == S_IFREG else { throw Different() }
        let (size, sum) = try content(of: path) { try moved($0.count) }
        good = size == i.size && sum == i.sum
    }
    guard good, try !extra || sum(attributes(of: path)) == i.attributes else { throw Different() }
}
private struct Different: Error {}

// MARK: Back to the disk

/// May be done any number of times: what is already there is not written again, and nobody's other file is written over.
func putBack(_ kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool, _ moved: Moved) throws {
    do { try returned(kept, d, t, images, moved) } catch {
        #if CHECKS
            print("        \(error)")
        #endif
        throw KeepTrouble.waiting(kept, error as? KeepTrouble.Problem ?? .other)
    }
    kept.remove()
}

private func returned(_ kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool, _ moved: Moved) throws {
    guard let lock = Lock(kept.folder) else { throw KeepTrouble.Problem.other }
    defer { lock.free() }
    moved(.back, 0)
    let root = try home(of: kept, d, t, images)
    if let n = try stranger(kept, root) { throw KeepTrouble.Problem.stranger(n) }
    let from = kept.inside.path + "/"
    let to = root + "/"
    let all = max(1, Double(kept.bytes))
    var done: Int64 = 0
    var problem: KeepTrouble.Problem?  // with one file; the others are returned all the same
    let doubles = try hasDoubles(root)
    /// A file «._name» that came from a disk where it was a file like any other: here macOS takes it for the attributes of «name».
    func owned(_ i: Item) -> Bool { doubles && access(double(of: from + i.path), F_OK) == 0 }
    func isDouble(_ i: Item) -> Bool { doubles && i.kind != .folder && (i.path as NSString).lastPathComponent.hasPrefix("._") }
    /// macOS puts «._name» beside a file it has touched, with nothing but a mark of its own in it.
    func tidy(_ i: Item) { if doubles, i.attributes.isEmpty, !owned(i) { unlink(double(of: to + i.path)) } }

    for last in [false, true] {
        try List.each(kept.list) { i in
            guard isDouble(i) == last else { return }
            do {
                try put(i, from + i.path, to + i.path, over: last, attributes: !owned(i)) {
                    done += Int64($0)
                    moved(.back, Double(done) / all)
                }
                if i.kind != .folder {
                    chmod(to + i.path, i)
                    setDates(i, on: to + i.path)
                    if i.marks != 0 { lchflags(to + i.path, i.marks) }
                }
                tidy(i)
            } catch let e as KeepTrouble.Problem { problem = problem ?? e }
        }
    }
    // Anything done inside a folder changes its date.
    try List.foldersBackwards(kept.list) { i in
        chmod(to + i.path, i)
        setDates(i, on: to + i.path)
        if i.marks != 0 { lchflags(to + i.path, i.marks) }
        tidy(i)
    }
    try settle(root)
    if let problem { throw problem }

    // Connected once more, so that the files are read from the disk and not from memory.
    done = 0
    moved(.last, 0)
    guard let p = kept.place(try verified(d, t, images)) else { throw Trouble.changed }
    try t.diskutil(["unmount", p.volume]) { _ in }
    try t.diskutil(["mount", p.volume]) { _ in }
    let again = try home(of: kept, d, t, images) + "/"
    try List.each(kept.list) { i in
        if isLoose(i) { return }
        do {
            try same(i, again + i.path, attributes: !owned(i)) {
                done += Int64($0)
                moved(.last, Double(done) / all)
            }
        } catch is Different { throw KeepTrouble.Problem.changed(i.path) }
    }
}

/// Finder writes it anew as soon as somebody looks into the folder.
private func isLoose(_ i: Item) -> Bool { (i.path as NSString).lastPathComponent == ".DS_Store" }

/// Something in the root that is not ours: it may be another disk of the same kind.
private func stranger(_ kept: Kept, _ root: String) throws -> String? {
    let ours = Set(try names(in: kept.inside.path).map(sameName) + [".ds_store", ".silidisk-part", ".apdisk"])
    return try names(in: root).first { !isService($0) && !$0.hasPrefix("._") && !$0.hasPrefix(".com.apple.") && !ours.contains(sameName($0)) }
}

/// Where the files belong, connected.
private func home(of kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool) throws -> String {
    for _ in 0..<50 {
        let now = try verified(d, t, images)
        guard kept.homes([now]).count == 1 else { throw Trouble.changed }
        guard let p = kept.place(now), p.format?.purpose != nil else { throw KeepTrouble.Problem.notFormatted }
        if let mount = p.mounts.first {
            // Killed right before formatting, the app has left the disk connected only for reading.
            guard p.format != .ntfs, try isReadOnly(mount) else { return mount }
            try t.diskutil(["unmount", p.volume]) { _ in }
        }
        try? t.diskutil(["mount", p.volume]) { _ in }
        t.wait()
    }
    throw Trouble.failed(nil)
}

private func chmod(_ path: String, _ i: Item) { if i.kind != .link { _ = Darwin.chmod(path, mode_t(i.mode)) } }

/// `over`: what lies there may have been made by macOS.
private func put(_ i: Item, _ from: String, _ to: String, over: Bool, attributes: Bool, _ moved: (Int) -> Void) throws {
    var s = stat()
    let there = lstat(to, &s) == 0
    if there, isLoose(i) { return }
    // After an interrupted return the file is there already: the name is given only to a whole one, but it may have no attributes yet.
    var whole = false
    if there { do { try same(i, to, attributes: false, moved); whole = true } catch is Different {} }
    guard whole || !there || over else { throw KeepTrouble.Problem.changed(i.path) }
    if !whole {
        switch i.kind {
        case .folder: guard mkdir(to, 0o755) == 0 else { throw posix() }
        case .link: guard symlink(i.sum, to) == 0 else { throw posix() }
        case .file:
            let part = (to as NSString).deletingLastPathComponent + "/.silidisk-part"
            unlink(part)
            let (size, sum) = try copyContent(from, part, moved)
            guard size == i.size, sum == i.sum else {
                unlink(part)
                throw KeepTrouble.Problem.damaged(i.path)
            }
            guard rename(part, to) == 0 else { throw posix() }
            unlink(double(of: part))
        }
    }
    if attributes, try sum(Silidisk.attributes(of: to)) != i.attributes { try setAttributes(Silidisk.attributes(of: from), on: to) }
}
