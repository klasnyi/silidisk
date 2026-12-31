import Foundation

enum KeepTrouble: Error, Equatable {
    // The disk is as it was.
    case obstacles([Obstacle], Int), noRoomHere(Int64), noRoomThere(Int64), noPermission, encrypted, bitLocker, snapshots, unread, badList, badCopy, stopped
    case unseen(NTFS.OnlyRead)  // Windows may know of files that are not in any list here
    case waiting(Kept, Problem)  // the files are on this Mac

    /// Why they are not back yet. `files`: all others are, and have been checked; not more than `listed` are named, the number tells
    /// of all. `stranger`: the first file that is not on the disk or is not the same. `closed`: macOS does not connect it for writing.
    enum Problem: Error, Equatable { case files([Unreturned], Int), stranger(String), notFormatted, closed, noRoom, busy, noPermission, other }
}
struct Unreturned: Equatable {
    enum Why: Error { case changed, damaged, refused }  // on the disk; the copy; macOS does not let it be written
    var path: String, why: Why
}
let listed = 200  // of files that are named to the person

/// The person has asked to stop.
final class Stop {
    private let lock = NSLock()
    private var asked = false, late = false
    func ask() { lock.withLock { asked = true } }
    var isAsked: Bool { lock.withLock { asked } }
    /// From now on the work goes to its end.
    func refuse() { lock.withLock { late = true } }
    var isTooLate: Bool { lock.withLock { late } }
    func check() throws { if isAsked { throw KeepTrouble.stopped } }
    /// Signalled when the work has ended, however it did.
    let over = DispatchSemaphore(value: 0)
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
        // The line about the file in its folder, and a file «._name» with the attributes; macOS makes one for every folder, for a while.
        let extra = i.extra > 0 ? i.extra + 4096 : i.kind == .folder && format.hasDoubles ? 4096 : 0
        return whole(i.kind == .file ? i.size : 1) + 1024 + whole(extra)
    }
}

extension Job {
    /// The partition whose files can stay.
    func source(_ d: Disk) -> Partition? {
        switch self {
        case .erase:
            // What macOS does not show would be lost without a word.
            d.partitions.count == 1 && d.entries <= 2 ? d.partitions.first.flatMap { $0.canKeep ? $0 : nil } : nil
        case .format(let p, _, _): d.partitions.first { $0.start == p.start && $0.size == p.size && $0.canKeep }
        case .resize(let p, _):
            p.format == .exFAT || p.format == .fat32 ? d.partitions.first { $0.start == p.start && $0.size == p.size && $0.canKeep } : nil
        case .create, .delete, .rename: nil
        }
    }
}

extension Partition {
    /// One volume with files that macOS can read, and no others, not even hidden ones.
    var canKeep: Bool { mounts.count == 1 && everything == 1 && format?.purpose != nil }
    var volume: String { volumes.first ?? bsd }
}

// MARK: The work

/// Another format, and the files stay: they are copied to this Mac, read back, and only then the partition is formatted. The copy
/// goes away when every file has been read from the new partition.
func performKeeping(_ job: Job, _ d: Disk, said: (String) -> Void, moved: Moved, stop: Stop) throws {
    try performKeeping(job, d, said, moved, stop, Tools(), images: false, home: Kept.home)
}

#if CHECKS
    func performKeepingInChecks(
        _ job: Job, _ d: Disk, said: (String) -> Void = { _ in }, moved: Moved = { _, _ in }, stop: Stop = Stop(), tools: Tools, home: URL
    ) throws { try performKeeping(job, d, said, moved, stop, tools, images: true, home: home) }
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
    var whole = false
    func closed(_ p: Partition) -> Bool? { p.mounts.first.map { (try? isReadOnly($0)) == true } }  // nil: not connected
    let was = closed(p)
    do {
        // At once and not after an hour of copying: it needs the password.
        try readFirst(before, t, images, said)
        if job.isSize {
            // In the old table nothing can be wrong that macOS does not show: `readFirst` has looked. The new one is read here.
            if case .resize(let p, let size) = job, before.table == .gpt {
                said(L("Waiting for the password in the macOS window"))
                let fd = try t.openToRead("/dev/r" + before.bsd)
                defer { close(fd) }
                _ = try verified(before, t, images)
                _ = try t.inTable(fd, before, p.start, size)
                said(" ")
            }
            // The partitions beside have to let go as well. Better to know it now than when everything is copied.
            try releaseAll(before, t, images, stop)
        }
        let (now, root) = try alone(before, p, t, images, isClosed: job.isSize)
        if job.isSize { try? t.diskutil(["mountDisk", now.bsd]) { _ in } }
        try FileManager.default.createDirectory(at: kept.inside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock = Lock(kept.folder)
        guard lock != nil else { throw Trouble.unchanged(nil) }
        var size = job.result(now).partitions.first { $0.start == job.place ?? $0.start }!.size
        // On a disk over 2 GB with GPT diskutil puts a hidden partition of 210 MB beside this one (measured 25.12.2026).
        if job.place == nil, purpose.gpt(d.size), d.size > 2 << 30 { size -= 220 << 20 }
        try copy(&kept, p, root, purpose, size, now, said, moved, stop, t)
        whole = true
        // Connected anew by somebody meanwhile, it may have other files by now; and so may a partition or a volume that was not there.
        // Its old place may be taken by another disk with the same name.
        let late = try verified(before, t, images)
        guard late.entries == now.entries, job.source(late)?.mounts == [root], let job = job.on(now), (try? isReadOnly(root)) == true else { throw Trouble.changed }
        moved(.format, 0)
        try stop.check()
        try release(p, before, t)
        do {
            try perform(job, now, said, t, images: images, copied: true)
            said(" ")
        } catch {
            // Only what is known to have happened before anything was written lets the copy go.
            throw (error as? Trouble)?.touched == false ? error : KeepTrouble.waiting(kept, .other) as Error
        }
    } catch {
        defer { lock?.free() }
        if case KeepTrouble.waiting = error { throw error }
        // Only what has been done to it is undone: a disk that is in use has stayed as it was, and one that is gone has given its number away.
        let there = t.disks().first { $0.id == d.id }?.partitions.first { $0.start == p.start }
        if let there, closed(there) != was {
            try? release(p, before, t)
            try? t.diskutil(["mount", p.volume]) { _ in }
        }
        if job.isSize, let now = t.disks().first(where: { $0.id == d.id }) { try? t.diskutil(["mountDisk", now.bsd]) { _ in } }
        // The files are where they were. But a whole copy goes only when they have been seen there: the disk may be failing, or somebody
        // else has formatted it meanwhile.
        if whole, !areThere(kept, p, d, t) { throw KeepTrouble.waiting(kept, .other) }
        kept.remove()
        // Taken out, a disk seems to fail, or to have files that cannot be read.
        if !t.disks().contains(where: { $0.id == d.id }) { throw Trouble.gone }
        throw untouched(error)
    }
    lock?.free()
    try putBack(kept, before, t, images, moved)
}

/// macOS has connected the partition, and every file of the copy is on it as it was. The content is not read once more.
private func areThere(_ kept: Kept, _ p: Partition, _ d: Disk, _ t: Tools) -> Bool {
    for _ in 0..<50 {
        guard let now = t.disks().first(where: { $0.id == d.id }) else { return false }
        if let root = now.partitions.first(where: { $0.start == p.start })?.mounts.first {
            return (try? List.each(kept.list) { i in
                var s = stat()
                guard isLoose(i) || lstat(root + "/" + i.path, &s) == 0 && (i.kind != .file || s.st_size == i.size && nanoseconds(s.st_mtimespec) == i.changed)
                else { throw Trouble.changed }
            }) != nil
        }
        t.wait()
    }
    return false
}

extension Trouble {
    /// Whether something may have been written to the disk.
    fileprivate var touched: Bool {
        switch self {
        case .gone, .changed, .locked, .image, .notWhole, .readOnly, .unsuitable, .busy, .noAccess, .odd, .notClosed, .unchanged, .unfit, .tooSmall, .stopped, .onlyRead, .smallTable, .between: false
        case .lost, .password, .ntfs, .failed, .unread, .spoils: true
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
    case is NTFS.Refused: KeepTrouble.badList
    case Trouble.lost: Trouble.gone
    case is Trouble, is KeepTrouble: error
    default: Trouble.unchanged(nil)
    }
}

/// Nobody writes to the partition while it is copied: it is connected once more, only for reading.
private func alone(_ d: Disk, _ p: Partition, _ t: Tools, _ images: Bool, isClosed: Bool) throws -> (Disk, String) {
    if !p.container.isEmpty {
        if try t.encrypted(p.volume) { throw KeepTrouble.encrypted }
        if try t.snapshots(p.volume) > 0 { throw KeepTrouble.snapshots }
    }
    // diskutil fails with one that is closed already.
    do { if !isClosed { try t.diskutil(["unmount", p.volume]) { _ in } } } catch {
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

func isReadOnly(_ mount: String) throws -> Bool {
    var fs = statfs()
    guard statfs(mount, &fs) == 0 else { throw Unread() }
    return fs.f_flags & UInt32(MNT_RDONLY) != 0
}

/// Which disk is connected at this place. Another one with the same name may take it.
func device(_ mount: String) -> String? {
    var fs = statfs()
    return statfs(mount, &fs) == 0 ? withUnsafeBytes(of: fs.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } : nil
}

/// While the screen is locked macOS does not let disks go, and after an hour of copying it may well be. A program that only looks at the
/// disk, as Spotlight does, holds it for a moment.
func release(_ p: Partition, _ d: Disk, _ t: Tools) throws {
    var tries = 0
    while true {
        do { return try t.diskutil(["unmount", p.volume]) { _ in } } catch {
            guard case Trouble.busy = error, tries < 100 else {
                var only = d
                only.partitions = [p]
                throw withHolders(error, only)
            }
            tries += 1
            repeat { t.wait() } while t.screenIsLocked()
        }
    }
}

private func copy(
    _ kept: inout Kept, _ p: Partition, _ root: String, _ purpose: Purpose, _ size: Int64, _ d: Disk, _ said: (String) -> Void, _ moved: Moved,
    _ stop: Stop, _ t: Tools
) throws {
    var look: NTFS?
    if p.format == .ntfs {
        said(L("Waiting for the password in the macOS window"))
        let fd = try t.openToRead("/dev/r" + p.bsd)
        // It is the app that cannot, the disk may be sound.
        do { look = try NTFS(fd, p.size, d.sector, writable: false) } catch { throw Trouble.unchanged(nil) }
        // Pulled out of Windows, a disk may have its last files only in the log of Windows, and nobody else sees them.
        if let why = look?.onlyRead { throw why == .damaged ? KeepTrouble.badList : .unseen(why) }
        said(" ")
    }
    // Locked by Windows, a disk may look like a sound FAT32 with the program that opens it; its own files are in no list here (seen 31.12.2026).
    if p.format == .fat32, try names(in: root).contains("BitLockerToGo.exe") { throw KeepTrouble.bitLocker }
    // First without reading the files: whatever stands in the way is found in seconds, not after an hour of copying.
    var found: [Obstacle] = []
    var troubles = 0
    func no(_ o: Obstacle) {
        troubles += 1
        if found.count < listed { found.append(o) }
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
    // APFS takes about 30 MB for itself, however small the disk is (measured 25.12.2026).
    let room = size - max(size / 50, purpose == .mac ? 64 << 20 : 0)
    guard there <= room else { throw KeepTrouble.noRoomThere(there - room) }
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
            do { try setAttributes(extra, on: to) } catch POSIXError.EPERM { return no(Obstacle(path: i.path, why: .attributes)) }
        } catch let e as Unread where !e.isDisk {
            return no(Obstacle(path: i.path, why: .unreadable))
        } catch POSIXError.EILSEQ {
            return no(Obstacle(path: i.path, why: .name))
        } catch POSIXError.ENOENT where troubles > 0 { return }  // the folder it is in has been refused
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

/// Reads the item where it lies now and compares it with the list. `root`: while this disk is there, a place it cannot read is the matter
/// of one file.
func same(_ i: Item, _ path: String, on root: String? = nil, attributes extra: Bool = true, _ moved: (Int) throws -> Void) throws {
    do {
        var s = stat()
        guard lstat(path, &s) == 0 else { throw Unread() }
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
    } catch let e as Unread where !e.isDisk || e.code == EIO && root.map(isConnected) == true { throw Different() }
}
struct Different: Error {}

func isConnected(_ root: String) -> Bool {
    var fs = statfs()
    // Taken out, the disk leaves an empty place or none, and then every file seems to be gone.
    return statfs(root, &fs) == 0 && withUnsafeBytes(of: fs.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } == root
}
