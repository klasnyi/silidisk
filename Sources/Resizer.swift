import Foundation

/// The partition gets another size. On APFS and Mac OS Extended macOS does it. On NTFS the volume becomes smaller first and then its line
/// in the table, larger the other way round: a volume shorter than its partition is a whole one for everybody. exFAT and FAT32 cannot be
/// changed so: here they are empty already, their files wait on this Mac.
func resize(
    _ p: Partition, _ size: Int64, _ d: Disk, _ t: Tools, _ images: Bool, _ stop: Stop, _ copied: Bool, _ said: (String) -> Void, _ begin: () -> Void
) throws {
    // On the others it is the end of all files.
    guard [.apfs, .hfs, .ntfs].contains(p.format) || copied else { throw Trouble.unsuitable }
    if p.format == .apfs || p.format == .hfs {
        said(L("Changing the size"))
        begin()
        return try t.diskutil(
            p.container.isEmpty ? ["resizeVolume", p.bsd, "\(size)B"] : ["apfs", "resizeContainer", p.bsd, size == d.most(p) ? "0" : "\(size)B"]
        ) { _ in }
    }
    said(L("Closing the disk"))
    try releaseAll(d, t, images, stop)
    said(L("Waiting for the password in the macOS window"))
    do {
        let fd = try t.open("/dev/r" + d.bsd)
        defer { close(fd) }
        // The window with the password may have stayed open for long.
        _ = try verified(d, t, images)
        if p.format == .ntfs {
            try resizeNTFS(fd, p, size, d, t, stop, said, begin)
        } else {
            let write = try t.inTable(fd, d, p.start, size)
            said(L("Changing the partition table"))
            begin()
            // Of the old volume nothing may come back to life.
            let zeros = [UInt8](repeating: 0, count: 1 << 20)
            guard pwrite(fd, zeros, zeros.count, off_t(p.start)) == zeros.count else { throw Trouble.failed(nil) }
            try flush(fd)
            try write()
        }
    }
    if p.format != .ntfs, let purpose = p.format?.purpose {
        let new = try appeared(t, d) { $0.partitions.first { $0.start == p.start && $0.size == size } }
        said(L("Creating \(purpose.format.name)"))
        try t.diskutil(["eraseVolume", purpose.firstFormat("").0, p.nameAnew, new.bsd]) { _ in }
    }
    said(L("Connecting the disk"))
    _ = try appeared(t, d) { $0.partitions.first { $0.start == p.start && $0.size == size } }
    try? t.diskutil(["mountDisk", d.bsd]) { _ in }
}

extension Partition {
    /// Made anew, exFAT and FAT32 keep the name, if macOS can give it one like that.
    var nameAnew: String {
        guard let purpose = format?.purpose, purpose.nameProblem(label) == nil else { return format?.purpose?.anyName ?? label }
        return purpose.diskName(label)
    }
}

/// All partitions of the disk at once: their table is one. Spotlight and the like let go in a moment, and a locked screen when it is unlocked.
func releaseAll(_ d: Disk, _ t: Tools, _ images: Bool, _ stop: Stop) throws {
    var tries = 0
    while true {
        // Taken out meanwhile, it may have given its number away.
        _ = try verified(d, t, images)
        if stop.isAsked { throw Trouble.stopped }
        do { return try t.diskutil(["unmountDisk", d.bsd]) { _ in } } catch {
            let named = withHolders(error, d)
            guard case Trouble.busy(let pids) = named, pids.allSatisfy(isBrief), tries < 100 else {
                try? t.diskutil(["mountDisk", d.bsd]) { _ in }  // the partitions nobody holds have been closed
                throw named
            }
            tries += 1
            repeat { t.wait() } while t.screenIsLocked() && !stop.isAsked
        }
    }
}

private func resizeNTFS(
    _ fd: Int32, _ p: Partition, _ size: Int64, _ d: Disk, _ t: Tools, _ stop: Stop, _ said: (String) -> Void, _ begin: () -> Void
) throws {
    // Whatever may be wrong with the table is known before the first file moves.
    let write = try t.inTable(fd, d, p.start, size)
    said(L("Reading the list of files"))
    var left: NTFS?
    defer { try? left?.close() }
    func opened(_ size: Int64) throws -> NTFS {
        do {
            let v = try NTFS(dup(fd), at: p.start, size, d.sector, writable: true)
            left = v
            guard let why = v.onlyRead else { return v }
            throw Trouble.refused(why)
        } catch let e as NTFS.Refused { throw Trouble.before(e) }
    }
    let volume = try opened(p.size)
    do {
        let room = try volume.room(size)
        if size > room.most { throw Trouble.unsuitable }
        if size < room.least {
            let smallest = try volume.room(0).least
            throw smallest < size ? Trouble.between(smallest, room.least) : .tooSmall(room.least, room.wall)
        }
    } catch let e as NTFS.Refused { throw Trouble.before(e) }
    if stop.isAsked { throw Trouble.stopped }
    func change(_ v: NTFS) throws {
        var last = Date.distantPast
        do {
            try v.resize(size) { done, all in
                if Date().timeIntervalSince(last) > 0.2 {  // thousands of small files a second
                    last = Date()
                    said(all == 0 ? L("Changing the size") : L("Moving the files: \(bytes(done)) of \(bytes(all))"))
                }
                return !stop.isAsked
            }
            left = nil
            try v.close()
        } catch let e as NTFS.Refused { throw Trouble.moving(e) }
    }
    begin()
    if size < p.size {
        try change(volume)
        stop.refuse()
        said(L("Changing the partition table"))
        return try write()
    }
    // Opened anew: the volume may grow only as far as the partition it was opened with.
    left = nil
    try volume.close()
    stop.refuse()
    said(L("Changing the partition table"))
    try write()
    // The table is written: whatever goes wrong now, the size has not stayed what it was.
    do { try change(opened(size)) } catch { throw Trouble.failed(nil) }
}

/// What the engine has answered, for the person.
extension Trouble {
    static func refused(_ why: NTFS.OnlyRead) -> Trouble { why == .notClosed ? .notClosed : .onlyRead(why) }
    /// Nothing has been written yet. A record that cannot be read and one that does not agree with the others are the same: the disk is to be checked.
    static func before(_ e: NTFS.Refused) -> Trouble { e.code == EPERM || e.code == EIO ? .unfit : .unchanged(Int(e.code)) }
    /// Files were on the move.
    static func moving(_ e: NTFS.Refused) -> Trouble {
        switch e.code {
        case ECANCELED: .stopped
        case EBADMSG: .unread(e.why)
        case EILSEQ: .spoils
        default: .failed(nil)
        }
    }
}
