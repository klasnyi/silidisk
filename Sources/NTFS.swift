import Foundation

/// An NTFS partition past macOS, which only reads such disks and shows some files wrong. The work is done by the layer in Rust.
/// One caller at a time. New names go to the disk in one form of «й», as Windows writes it; names of what is there are given back
/// exactly as `list` gave them. Whether the name is taken in the other form nobody checks here: compare by `sameName` with `list`.
final class NTFS {
    struct Item: Equatable {
        var name: String, id: UInt64, size: Int64
        var kind: Int32, streams: Int  // the bits of `kind` are those of disks.h
        var made: Int64, changed: Int64  // nanoseconds since 1970
        var isFolder: Bool { kind & 1 != 0 }
    }
    /// The number from errno.h: ENOSPC, EEXIST and so on.
    struct Refused: Error, Equatable { var code: Int32, why: String }
    static let root: UInt64 = 0

    private var volume: UnsafeMutableRawPointer?
    private let fd: Int32

    /// Takes the descriptor over. EPERM: the disk may only be read, see disks.h.
    init(_ fd: Int32, _ size: Int64, _ sector: Int, writable: Bool) throws {
        self.fd = fd
        try answer { disks_open_ntfs(fd, UInt64(size), UInt32(sector), writable, &volume, $0, $1) }
    }
    deinit {
        try? close()
        Darwin.close(fd)
    }

    /// Only after this the disk is marked as closed and may be taken out. The object is of no use any more.
    func close() throws {
        guard let v = volume else { return }
        volume = nil
        try answer { disks_close_ntfs(v, $0, $1) }
    }

    func list(_ folder: UInt64) throws -> [Item] {
        var all: [Item] = []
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
        return all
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

    /// Everything changed so far is on the disk after this.
    func sync() throws { try ask { disks_sync_ntfs($0, $1, $2) } }

    private func ask(_ work: (UnsafeMutableRawPointer, UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        guard let volume else { throw Refused(code: EBADF, why: "closed") }
        try answer { work(volume, $0, $1) }
    }
    private func answer(_ work: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
        var why = [CChar](repeating: 0, count: 256)
        let code = work(&why, why.count)
        guard code == 0 else { throw Refused(code: code, why: String(cString: why)) }
    }
}
