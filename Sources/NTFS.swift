import Foundation

/// An NTFS partition past macOS, which only reads such disks and shows some files wrong; or exFAT and FAT32 behind BitLocker, which
/// macOS gets only for reading. The work is done by the layer in Rust, and it finds out the format by itself.
/// One caller at a time. New names go to the disk in one form of «й», as Windows writes it; names of what is there are given back
/// exactly as `list` gave them. Whether the name is taken in the other form nobody checks here: compare by `alike` with `list`.
final class NTFS {
    struct Item: Equatable {
        var name: String, id: UInt64, size: Int64
        var kind: Int32, streams: Int  // the bits of `kind` are those of disks.h
        var made: Int64, changed: Int64  // nanoseconds since 1970
        var isFolder: Bool { kind & 1 != 0 }
    }
    /// The number from errno.h: ENOSPC, EEXIST and so on.
    struct Refused: Error, Equatable { var code: Int32, why: String }
    /// Why the disk must not be written to; the numbers are those of disks.h.
    enum OnlyRead: Int32 { case notClosed = 1, asleep, damaged, smallBlocks, lockDamaged }
    /// What does not let the volume be smaller.
    enum Wall: Int32 { case files = 1, system, snapshots }
    static let root: UInt64 = 0

    private var volume: UnsafeMutableRawPointer?
    private var fd: Int32
    private let start: Int64
    let size: Int64
    private let sector: Int, writable: Bool, lock: BitLocker?
    let format: Format
    /// exFAT and FAT32 have no place for what macOS adds to files.
    var keepsTags: Bool { format == .ntfs }
    /// How long a file may be.
    var longest: Int64 { [.fat, .fat32].contains(format) ? (4 << 30) - 1 : .max }
    /// Told if it was to be opened for writing: then it is open for reading.
    private(set) var onlyRead: OnlyRead?

    /// Takes the descriptor over: that of the partition, or of the whole disk, and then the partition starts at `start`.
    init(_ fd: Int32, at start: Int64 = 0, _ size: Int64, _ sector: Int, writable: Bool, lock: BitLocker? = nil, format: Format = .ntfs) throws {
        (self.fd, self.start, self.size, self.sector, self.writable, self.lock, self.format) = (fd, start, size, sector, writable, lock, format)
        try open()
    }
    private func open() throws {
        var why: Int32 = 0
        func open(_ key: UnsafeMutableRawPointer?) throws { try answer { disks_open_ntfs(fd, UInt64(start), UInt64(size), UInt32(sector), writable, key, &volume, &why, $0, $1) } }
        if let lock {
            // Locked again meanwhile: without the key the disk is noise.
            try lock.withKey { key in
                guard key != nil, lock.isSame else { throw Refused(code: EBADF, why: "locked") }
                try open(key)
            }
        } else { try open(nil) }
        onlyRead = nil
        if why != 0 { onlyRead = OnlyRead(rawValue: why) ?? .damaged }
    }
    deinit { try? close() }

    /// The disk is marked as closed, and macOS may have it. The object is of no use any more.
    func close() throws {
        defer {
            if fd >= 0 { Darwin.close(fd) }
            fd = -1
        }
        try forget()
    }
    /// The same, but the disk stays open, and the next call reads it anew: while the Mac sleeps another computer may change it.
    func forget() throws {
        guard let v = volume else { return }
        volume = nil
        try answer { disks_close_ntfs(v, $0, $1) }
    }

    /// Everything is on the disk and it is marked as closed, as after `close`, but the work can go on: the next change marks it again.
    func rest() throws { try ask { disks_rest_ntfs($0, $1, $2) } }

    /// The whole folder or an error.
    func list(_ folder: UInt64) throws -> [Item] {
        let (all, trouble) = look(folder)
        if let trouble { throw trouble }
        return all
    }

    /// What can be read of a folder, and what is wrong if that may not be all. Only to show it: whoever decides by a list takes `list`.
    func look(_ folder: UInt64) -> ([Item], Error?) {
        var all: [Item] = []
        do {
            try withUnsafeMutablePointer(to: &all) { all in
                try ask { v, why, room in
                    disks_list_ntfs(
                        v, folder, all,
                        { context, item in
                            let i = item!.pointee
                            context!.assumingMemoryBound(to: [Item].self).pointee.append(
                                Item(
                                    name: String(cString: i.name), id: i.id, size: Int64(clamping: i.size), kind: i.kind, streams: Int(i.streams),
                                    made: i.created, changed: i.modified))
                        }, why, room)
                }
            }
        } catch { return (all, error) }
        return (all, nil)
    }

    func create(_ name: String, in folder: UInt64, isFolder: Bool = false) throws -> UInt64 {
        var id: UInt64 = 0
        try ask { disks_create_ntfs($0, folder, name.precomposedStringWithCanonicalMapping, isFolder, &id, $1, $2) }
        return id
    }

    /// 0 at the end of the file.
    func read(_ file: UInt64, at: Int64, into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        var got = 0
        guard let to = buffer.baseAddress else { return 0 }
        try ask { disks_read_ntfs($0, file, UInt64(at), to, buffer.count, &got, $1, $2) }
        return got
    }

    func write(_ file: UInt64, at: Int64, _ data: UnsafeRawBufferPointer) throws {
        guard let from = data.baseAddress else { return }
        try ask { disks_write_ntfs($0, file, UInt64(at), from, data.count, $1, $2) }
    }

    func setDates(_ id: UInt64, made: Int64, changed: Int64) throws { try ask { disks_date_ntfs($0, id, made, changed, $1, $2) } }

    /// An extended attribute as macOS knows it; nil if there is none, and for one too long to be a tag.
    func attribute(_ name: String, of id: UInt64) throws -> Data? {
        var data = Data(count: 1 << 16)
        var got = 0
        do {
            try data.withUnsafeMutableBytes { b in try ask { disks_attribute_ntfs($0, id, name, b.baseAddress, b.count, &got, $1, $2) } }
        } catch let e as Refused where e.code == ENOENT { return nil }
        return got < data.count ? data.prefix(got) : nil
    }

    /// Is there anything in it. If it cannot be read, there is.
    func hasAttribute(_ name: String, of id: UInt64) -> Bool {
        var (byte, got) = (UInt8(0), 0)
        do { try ask { disks_attribute_ntfs($0, id, name, &byte, 1, &got, $1, $2) } } catch { return (error as? Refused)?.code != ENOENT }
        return got > 0
    }

    func setAttribute(_ name: String, of id: UInt64, _ value: Data) throws {
        try value.withUnsafeBytes { b in try ask { disks_set_attribute_ntfs($0, id, name, b.baseAddress, b.count, $1, $2) } }
    }

    /// A file or an empty folder.
    func remove(_ name: String, in folder: UInt64) throws { try ask { disks_remove_ntfs($0, folder, name, $1, $2) } }

    /// Another name, another folder or both. With `replacing` a file in the way goes when the new one is in its place.
    func move(_ name: String, in folder: UInt64, to other: UInt64, as new: String, replacing: Bool = false) throws {
        try ask { disks_move_ntfs($0, folder, name, other, new.precomposedStringWithCanonicalMapping, replacing, $1, $2) }
    }

    func free() throws -> Int64 {
        var free: UInt64 = 0
        try ask { disks_free_ntfs($0, &free, $1, $2) }
        return Int64(free)
    }

    /// How long the partition has to be at least and may be at most, and what does not let it be smaller. `least` is not below `wanted`, and
    /// equal to it if that very size can be made: not every one above the smallest can.
    func room(_ wanted: Int64) throws -> (least: Int64, most: Int64, wall: Wall) {
        var (least, now, most, wall) = (UInt64(0), UInt64(0), UInt64(0), Int32(0))
        try ask { disks_room_ntfs($0, UInt64(wanted), &least, &now, &most, &wall, $1, $2) }
        return (Int64(least), Int64(clamping: most), Wall(rawValue: wall) ?? .system)
    }

    /// The volume gets the size of such a partition with all its files. `told`: how many bytes of how many have moved; `false` stops it,
    /// and that is ECANCELED. EBADMSG: a file cannot be read, `why` is its path. EILSEQ: the disk does not keep
    /// what is written. After both the size is what it was.
    func resize(_ size: Int64, _ told: (Int64, Int64) -> Bool) throws {
        try withoutActuallyEscaping(told) { told in
            var told = told
            try withUnsafeMutablePointer(to: &told) { p in
                try ask { v, why, room in
                    disks_resize_ntfs(
                        v, UInt64(size), p,
                        { $0!.assumingMemoryBound(to: ((Int64, Int64) -> Bool).self).pointee(Int64($1), Int64($2)) }, why, room)
                }
            }
        }
    }

    /// Everything changed so far is on the disk after this.
    func sync() throws { try ask { disks_sync_ntfs($0, $1, $2) } }

    private func ask(_ work: (UnsafeMutableRawPointer, UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        if volume == nil, fd >= 0 { try open() }
        guard let volume else { throw Refused(code: EBADF, why: "closed") }
        try answer { work(volume, $0, $1) }
    }
    private func answer(_ work: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        var why = [CChar](repeating: 0, count: 4096)  // it may be the path of a file
        let code = work(&why, why.count)
        guard code == 0 else { throw Refused(code: code, why: String(cString: why)) }
    }
}
