import Foundation

/// Files of a disk that are waiting on this Mac until they are back on it.
struct Kept: Codable, Equatable {
    var serial: String, size: Int64, start: Int64?  // the disk, and the partition unless it is the whole disk
    var name: String, files = 0, bytes: Int64 = 0
    var folder = URL(fileURLWithPath: "/")
    private enum CodingKeys: CodingKey { case serial, size, start, name, files, bytes }
    var inside: URL { folder.appending(path: "files") }
    var list: URL { folder.appending(path: "list") }
    /// It appears when everything has been read back from this Mac; before that the disk has not been touched.
    private var about: URL { folder.appending(path: "about.plist") }

    static let home = URL.applicationSupportDirectory.appending(path: "Silidisk")
    /// What an interrupted work has left. A copy that was not finished is of no use: the files are on the disk.
    static func waiting(in home: URL = home) -> [Kept] {
        let all = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        return all.compactMap { folder in
            // Another copy of the app may be at work with it right now.
            guard UUID(uuidString: folder.lastPathComponent) != nil, let lock = Lock(folder) else { return nil }
            var k = Kept(serial: "", size: 0, start: nil, name: L("Untitled"))
            k.folder = folder
            // Without the files the person has thrown them away in Finder.
            if [k.about, k.inside].contains(where: { access($0.path, F_OK) != 0 && errno == ENOENT }) {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(at: folder)
                    lock.free()
                }
                return nil
            }
            defer { lock.free() }
            // Whatever is wrong with the note, these may be the only files there are.
            guard let data = try? Data(contentsOf: k.about), let told = try? PropertyListDecoder().decode(Kept.self, from: data) else { return k }
            k = told
            k.folder = folder
            return k
        }.sorted { $0.name < $1.name }
    }
    func note() throws {
        try PropertyListEncoder().encode(self).write(to: about, options: .atomic)
        try settle(folder.path)
    }
    /// The note goes first: what is left after a break must not look whole.
    func remove() {
        unlink(about.path)
        try? FileManager.default.removeItem(at: folder)
    }

    /// Cards in one reader and cheap flash drives may have the same number or none, so there may be several.
    func homes(_ disks: [Disk]) -> [Disk] { disks.filter { $0.serial == serial && $0.size == size && !$0.locked && !$0.raid } }
    /// The partition the files are from; it may have been deleted and made anew, a little aside.
    func place(_ d: Disk) -> Partition? { start == nil ? d.partitions.first : d.partitions.first { covers($0.start, $0.size) } }
    func covers(_ from: Int64, _ size: Int64) -> Bool { start.map { from - Gap.step <= $0 && $0 < from + size } ?? false }
    /// The app can find the disk and return the files by itself.
    var isReadable: Bool { size > 0 }
}

/// Whoever works with the folder holds it; it is let go even if the app is killed.
struct Lock {
    private let fd: Int32
    init?(_ folder: URL) {
        fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return nil
        }
    }
    func free() { close(fd) }
}

/// Everything written to this volume is on the disk itself.
func settle(_ path: String) throws {
    guard sync_volume_np(path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 else { throw posix() }
}
func posix() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

/// One line for every file, a folder before what is in it. It stays in a file: a disk may have millions of them.
final class List {
    private var file: UnsafeMutablePointer<FILE>
    init(_ url: URL, _ mode: String) throws {
        guard let f = fopen(url.path, mode) else { throw posix() }
        file = f
    }
    deinit { fclose(file) }

    func add(_ i: Item) throws {
        for f in [i.kind.rawValue, i.path, "\(i.size)", i.sum, i.attributes, "\(i.changed)", "\(i.made)", "\(i.marks)", "\(i.mode)"] {
            guard fputs(f, file) >= 0, fputc(0, file) == 0 else { throw posix() }
        }
    }
    func end() throws { guard fflush(file) == 0, fsync(fileno(file)) == 0 else { throw posix() } }

    private func next() throws -> Item? {
        var fields: [String] = []
        var line: UnsafeMutablePointer<CChar>?
        var room = 0
        defer { free(line) }
        while fields.count < 9 {
            if getdelim(&line, &room, 0, file) <= 0 {
                if fields.isEmpty, ferror(file) == 0 { return nil }
                throw POSIXError(.EIO)
            }
            fields.append(String(cString: line!))
        }
        guard let kind = Item.Kind(rawValue: fields[0]), let size = Int64(fields[2]), let changed = Int64(fields[5]), let made = Int64(fields[6]),
            let marks = UInt32(fields[7]), let mode = UInt32(fields[8])
        else { throw POSIXError(.EIO) }
        return Item(
            kind: kind, path: fields[1], size: size, sum: fields[3], attributes: fields[4], changed: changed, made: made, marks: marks, mode: mode)
    }
    static func each(_ url: URL, _ act: (Item) throws -> Void) throws {
        let list = try List(url, "r")
        while try autoreleasepool(invoking: {
            guard let i = try list.next() else { return false }
            try act(i)
            return true
        }) {}
    }
    /// Folders from the last to the first: what is inside comes before the folder. Only their places in the list are in memory.
    static func foldersBackwards(_ url: URL, _ act: (Item) throws -> Void) throws {
        let list = try List(url, "r")
        var places: [Int] = []
        while try autoreleasepool(invoking: {
            let at = Int(ftello(list.file))
            guard let i = try list.next() else { return false }
            if i.kind == .folder { places.append(at) }
            return true
        }) {}
        for at in places.reversed() {
            guard fseeko(list.file, off_t(at), SEEK_SET) == 0, let i = try list.next() else { throw POSIXError(.EIO) }
            try act(i)
        }
    }
}
