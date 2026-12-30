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
    do { try t.diskutil(["unmountDisk", d.bsd]) { _ in } } catch { throw withHolders(error, d) }
    said(L("Waiting for the password in the macOS window"))
    do {
        let fd = try t.open("/dev/r" + d.bsd)
        defer { close(fd) }
        // The window with the password may have stayed open for long.
        _ = try verified(d, t, images)
        if p.format == .ntfs {
            try resizeNTFS(fd, p, size, d, t, stop, said, begin)
        } else {
            said(L("Changing the partition table"))
            try t.resizeInTable(fd, d, p.start, size) {
                begin()
                // Of the old volume nothing may come back to life.
                let zeros = [UInt8](repeating: 0, count: 1 << 20)
                guard pwrite(fd, zeros, zeros.count, off_t(p.start)) == zeros.count else { throw Trouble.failed(nil) }
                try flush(fd)
            }
        }
    }
    if p.format != .ntfs, let purpose = p.format?.purpose {
        let new = try appeared(t, d) { $0.partitions.first { $0.start == p.start && $0.size == size } }
        said(L("Creating \(purpose.format.name)"))
        let name = purpose.nameProblem(p.label) == nil ? purpose.diskName(p.label) : purpose.anyName
        try t.diskutil(["eraseVolume", purpose.firstFormat(name).0, name, new.bsd]) { _ in }
    }
    said(L("Connecting the disk"))
    _ = try appeared(t, d) { $0.partitions.first { $0.start == p.start && $0.size == size } }
    try? t.diskutil(["mountDisk", d.bsd]) { _ in }
}

private func resizeNTFS(
    _ fd: Int32, _ p: Partition, _ size: Int64, _ d: Disk, _ t: Tools, _ stop: Stop, _ said: (String) -> Void, _ begin: () -> Void
) throws {
    said(L("Reading the list of files"))
    // Both may be shorter than the other after a power cut, and then only one of them is left to be changed.
    let volume = try NTFS(dup(fd), at: p.start, p.size, d.sector, writable: true)
    var left: NTFS? = volume
    defer { try? left?.close() }
    if volume.onlyRead != nil { throw Trouble.notClosed }
    do {
        let room = try volume.room()
        if size < room.least { throw Trouble.tooSmall(room.least, room.wall) }
    } catch let e as NTFS.Refused { throw e.code == EPERM ? Trouble.notClosed : Trouble.unchanged(Int(e.code)) }
    func change(_ v: NTFS) throws {
        var last = Date.distantPast
        do {
            try v.resize(size) { done, all in
                guard Date().timeIntervalSince(last) > 0.2 else { return !stop.isAsked }  // thousands of small files a second
                last = Date()
                said(all == 0 ? L("Changing the size") : L("Moving the files: \(bytes(done)) of \(bytes(all))"))
                return !stop.isAsked
            }
            try v.close()
        } catch let e as NTFS.Refused {
            if e.code == ECANCELED { throw Trouble.stopped }
            throw Trouble.failed(nil)
        }
    }
    if size < p.size {
        begin()
        try change(volume)
        left = nil
        said(L("Changing the partition table"))
        return try t.resizeInTable(fd, d, p.start, size) {}
    }
    // Opened anew: the volume may grow only as far as the partition it was opened with.
    try volume.close()
    left = nil
    said(L("Changing the partition table"))
    try t.resizeInTable(fd, d, p.start, size) { begin() }
    let larger = try NTFS(dup(fd), at: p.start, size, d.sector, writable: true)
    left = larger
    if larger.onlyRead != nil { throw Trouble.failed(nil) }
    try change(larger)
    left = nil
}
