import Foundation

// The two sides files are carried between: a folder of this Mac and a partition past macOS.

/// A file or a folder on either side.
struct Thing: Equatable {
    var name: String, path: String  // `path` is for the person: from the place where the work has begun
    var isFolder = false
    var size: Int64 = 0, made: Int64 = 0, changed: Int64 = 0  // the dates in nanoseconds
    var at = ""  // where it is on this Mac
    var id: UInt64 = 0  // and on the disk
    var why: Obstacle.Why?  // it cannot be carried
}

/// One side of the work.
protocol Place: AnyObject {
    /// `false`: there may be more in the folder than this.
    func inside(_ folder: Thing) throws -> ([Thing], Bool)
    /// No file can be longer there.
    var longest: Int64 { get }
    /// A failure to read is always `Unread`.
    func read(_ file: Thing, _ take: (UnsafeRawBufferPointer) throws -> Void) throws
    func tags(_ thing: Thing) -> Data?
    func make(_ name: String, in folder: Thing) throws -> Thing
    /// `over`: what has this name goes when the new file is in its place.
    func write(
        _ like: Thing, _ name: String, in folder: Thing, over: Thing?, tags: Data?, _ fill: ((UnsafeRawBufferPointer) throws -> Void) throws -> Void
    ) throws -> Thing
    /// Whatever is done inside a folder changes its date.
    func finish(_ folder: Thing, like: Thing, tags: Data?) throws
    /// Not less than there is, if so much is needed.
    func free(_ folder: Thing, for need: Int64) throws -> Int64
    /// Everything so far is on the disk itself.
    func settle() throws
}

extension Unread { static let changed: Int32 = -1 }  // it has been read, but it is not what it was a moment ago

/// The tags of Finder with their colours.
private let tagsName = "com.apple.metadata:_kMDItemUserTags"
/// What macOS leaves beside files: the look of a folder, and attributes where a disk has no other place for them.
private func isLitter(_ name: String, _ head: () -> [UInt8]?) -> Bool { name == ".DS_Store" || name.hasPrefix("._") && head() == [0, 5, 0x16, 7, 0, 2, 0, 0] }

final class MacPlace: Place {
    var longest: Int64 { .max }
    /// Files go here, and what is left of those that were not whole is thrown away.
    private let cleans: Bool
    init(cleans: Bool = false) { self.cleans = cleans }
    static func thing(_ at: String, _ path: String) -> Thing {
        var t = Thing(name: (at as NSString).lastPathComponent, path: path, at: at)
        var s = stat()
        guard lstat(at, &s) == 0 else {
            t.why = .unreadable
            return t
        }
        (t.made, t.changed, t.why) = (nanoseconds(s.st_birthtimespec), nanoseconds(s.st_mtimespec), trouble(s, at))
        switch s.st_mode & S_IFMT {
        case S_IFDIR: t.isFolder = true
        case S_IFREG: t.size = Int64(s.st_size)
        case S_IFLNK: t.why = .link
        default: t.why = .special
        }
        return t
    }

    /// Something else than the content would come out, and macOS says nothing.
    static func trouble(_ s: stat, _ at: String) -> Obstacle.Why? {
        // To read it, a folder too, is to wait until all of it has come, and neither «Stop» nor sleep would be heard.
        if s.st_flags & UInt32(SF_DATALESS) != 0 { return .cloud }
        guard s.st_mode & S_IFMT == S_IFREG else { return nil }
        // An old font: all of it lies in the resource fork, and an empty file would come out.
        if s.st_size == 0 { return getxattr(at, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) > 0 ? .attributes : nil }
        // On another NTFS disk what Windows has packed or keeps in the cloud takes no place and comes out as zeros. A small file lies in its
        // record and takes no place either, but it has something in it.
        var fs = statfs()
        guard s.st_blocks == 0, statfs(at, &fs) == 0, withUnsafeBytes(of: fs.f_fstypename, { $0.starts(with: Array("ntfs".utf8)) }) else { return nil }
        let start = try? FileHandle(forReadingFrom: URL(fileURLWithPath: at)).read(upToCount: 4096)
        return s.st_size > 4096 || start?.allSatisfy { $0 == 0 } == true ? .packed : nil
    }

    /// What the person has chosen in Finder.
    static func things(_ paths: [String]) -> [Thing] {
        paths.filter { at in
            !isLitter((at as NSString).lastPathComponent) { try? FileHandle(forReadingFrom: URL(fileURLWithPath: at)).read(upToCount: 8).map { [UInt8]($0) } }
        }.map { thing($0, ($0 as NSString).lastPathComponent) }
    }

    func inside(_ folder: Thing) throws -> ([Thing], Bool) {
        // Another disk is dragged as a whole: its trash is not for this one.
        let isDisk = isConnected(folder.at)
        var inside = try names(in: folder.at)
        // A disk was pulled out in the middle of a file, or the app was killed.
        for n in inside where cleans && n.hasPrefix(Self.partName) && UUID(uuidString: String(n.dropFirst(Self.partName.count))) != nil {
            unlink(folder.at + "/" + n)
            inside.removeAll { $0 == n }
        }
        let all = Self.things(inside.filter { !isDisk || !isService($0) }.sorted().map { folder.at + "/" + $0 })
        return (all.map { Self.thing($0.at, folder.path + "/" + $0.name) }, true)
    }
    func read(_ file: Thing, _ take: (UnsafeRawBufferPointer) throws -> Void) throws {
        let (size, _) = try content(of: file.at, take)
        // Somebody has written to it meanwhile, or it is still being downloaded: this is neither the old file nor the new one.
        let now = Self.thing(file.at, "")
        guard size == file.size, now.size == size, now.changed == file.changed else { throw Unread(code: Unread.changed) }
    }
    func tags(_ thing: Thing) -> Data? {
        var b = Data(count: 1 << 16)
        let n = b.withUnsafeMutableBytes { getxattr(thing.at, tagsName, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        return n > 0 ? b.prefix(n) : nil
    }
    func make(_ name: String, in folder: Thing) throws -> Thing {
        guard mkdir(folder.at + "/" + name, 0o755) == 0 else { throw posix() }
        return Thing(name: name, path: folder.path + "/" + name, isFolder: true, at: folder.at + "/" + name)
    }
    func write(
        _ like: Thing, _ name: String, in folder: Thing, over: Thing?, tags: Data?, _ fill: ((UnsafeRawBufferPointer) throws -> Void) throws -> Void
    ) throws -> Thing {
        last = folder.at
        let part = folder.at + "/" + Self.partName + UUID().uuidString
        // NTFS does not say which of them are programs; macOS itself gives this right to all files on it.
        let fd = open(part, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o755)
        // The whole folder is locked, not one file in it.
        guard fd >= 0 else { throw errno == EPERM ? POSIXError(.EACCES) : posix() }
        var new = like
        (new.name, new.path, new.at) = (name, folder.path + "/" + name, folder.at + "/" + name)
        do {
            do {
                try fill { bytes in
                    var sent = 0
                    while sent < bytes.count {
                        let n = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                        if n < 0 && errno == EINTR { continue }
                        guard n > 0 else { throw posix() }
                        sent += n
                    }
                }
                // Only so a failure of the disk is known; and an old file goes only when the new one is not in memory any more.
                guard fsync(fd) == 0 else { throw posix() }
            } catch {
                close(fd)
                throw error
            }
            guard close(fd) == 0 else { throw posix() }
            new.at = part
            try finish(new, like: like, tags: tags)
            new.at = folder.at + "/" + name
            var old = stat()
            let known = over.map { lstat($0.at, &old) == 0 } ?? false
            // Some disks do not know the way that never takes the place of another file.
            guard
                over == nil && renamex_np(part, new.at, UInt32(RENAME_EXCL)) == 0
                    || (over != nil || errno == ENOTSUP && access(new.at, F_OK) != 0) && rename(part, new.at) == 0
            else { throw posix() }
            // Where large letters are not small ones, the old name is another file, and it is still there.
            var now = stat()
            if known, let over, over.name != name, pathconf(folder.at, _PC_CASE_SENSITIVE) == 1, lstat(over.at, &now) == 0, now.st_ino == old.st_ino { unlink(over.at) }
        } catch {
            unlink(part)
            throw error
        }
        return new
    }
    func finish(_ folder: Thing, like: Thing, tags: Data?) throws {
        if let tags { _ = tags.withUnsafeBytes { setxattr(folder.at, tagsName, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) } }
        setDates(Item(kind: like.isFolder ? .folder : .file, path: "", changed: like.changed, made: like.made), on: folder.at)
    }
    func free(_ folder: Thing, for need: Int64) throws -> Int64 {
        var fs = statfs()
        guard statfs(folder.at, &fs) == 0 else { throw posix() }
        let now = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        guard now < need else { return now }
        // With what macOS frees when somebody needs it. It is asked for long, so only now.
        let more = try? URL(fileURLWithPath: folder.at).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return max(now, more ?? 0)
    }
    func settle() throws {
        guard let last else { return }
        // Not every disk can be asked.
        do { try Silidisk.settle(last) } catch let e as POSIXError where [.ENOTSUP, .EINVAL, .ENOTTY, .EPERM, .EACCES].contains(e.code) {}
    }
    private var last: String?
    /// A file that is not whole yet. `Returner` has a mark with a name of its own.
    private static let partName = ".silidisk-part-"
}

/// exFAT and FAT32 have no place for tags, icons and old fonts: macOS puts them beside a file as «._name», and there they go where the file goes.
extension NTFS {
    fileprivate func head(_ i: Item, _ count: Int = 8) -> [UInt8]? {
        var b = [UInt8](repeating: 0, count: count)
        return (try? b.withUnsafeMutableBytes { try read(i.id, at: 0, into: $0) }) == count ? b : nil
    }
    fileprivate func litter(_ all: [Item]) -> [Item] { all.filter { i in isLitter(i.name) { head(i) } } }
    /// By the name of the file they belong to.
    fileprivate func companions(_ litter: [Item]) -> [String: Item] {
        keepsTags ? [:] : Dictionary(litter.filter { $0.name.hasPrefix("._") }.map { (alike(String($0.name.dropFirst(2))), $0) }) { a, _ in a }
    }
    func companions(in folder: UInt64) -> [String: Item] { keepsTags ? [:] : companions(litter((try? list(folder)) ?? [])) }
    /// An empty file with a fork of its own: an old font. macOS itself puts 286 bytes there that say nothing.
    fileprivate func hasFork(_ beside: Item) -> Bool {
        guard let b = head(beside, 82) else { return false }
        func number(_ at: Int, _ count: Int) -> Int { b[at..<at + count].reduce(0) { $0 << 8 | Int($1) } }
        return (0..<min(4, number(24, 2))).contains { number(26 + $0 * 12, 4) == 2 && number(34 + $0 * 12, 4) > 286 }
    }
}

final class DiskPlace: Place {
    let volume: NTFS
    /// What lies beside the files of the folders seen so far.
    private var beside: [UInt64: [String: NTFS.Item]] = [:]
    /// Files that are not whole yet. After the disk was pulled out in the middle they are found here, and nowhere else.
    private var store: (id: UInt64, name: String)?
    private var count = 0
    private static let storeName = ".silidisk-files-"
    static let root = Thing(name: "", path: "", isFolder: true, id: NTFS.root)

    init(_ volume: NTFS) { self.volume = volume }
    var longest: Int64 { volume.longest }

    func inside(_ folder: Thing) throws -> ([Thing], Bool) {
        let (all, trouble) = volume.look(folder.id)
        if all.isEmpty, let trouble, (trouble as? NTFS.Refused)?.code != EIO { throw trouble }
        let isRoot = folder.id == NTFS.root
        let litter = volume.litter(all), hidden = Set(litter.map(\.id))
        beside[folder.id] = volume.companions(litter)
        let things = all.filter { i in
            !(isRoot && (isService(i.name) || i.name.hasPrefix(Self.storeName))) && !hidden.contains(i.id)
        }.map { i in
            Thing(
                name: i.name, path: folder.path.isEmpty ? i.name : folder.path + "/" + i.name, isFolder: i.isFolder, size: i.size, made: i.made,
                changed: i.changed, id: i.id,
                why: reason(i, in: folder.id))
        }
        return (things, trouble == nil)
    }
    private func reason(_ i: NTFS.Item, in folder: UInt64) -> Obstacle.Why? {
        // Such a name leads out of the folder it would be put into. Windows makes no such names.
        if i.name.contains("/") || i.name == ".." { return .name }
        if i.kind & 4 != 0 { return .encrypted }
        if i.kind & 2 != 0 { return i.size > 0 ? .packed : .link }
        // Its record is damaged, and by such a size there would never be room for the others.
        if i.size > volume.size { return .unreadable }
        // An old font: all of it lies beside, and an empty file would come out. The second name is that of a server.
        if !i.isFolder, i.size == 0, let b = beside[folder]?[alike(i.name)], volume.hasFork(b) { return .attributes }
        guard !i.isFolder, i.size == 0, i.streams > 0 else { return nil }
        return [XATTR_RESOURCEFORK_NAME, "AFP_Resource"].contains { volume.hasAttribute($0, of: i.id) } ? .attributes : nil
    }
    /// What lies there beside a file of this name belonged to another one.
    private func isNew(_ name: String, in folder: UInt64) {
        if let old = beside[folder]?.removeValue(forKey: alike(name)) { try? volume.remove(old.name, in: folder) }
    }
    func read(_ file: Thing, _ take: (UnsafeRawBufferPointer) throws -> Void) throws {
        let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16384)
        defer { room.deallocate() }
        var at: Int64 = 0
        while true {
            let n: Int
            do { n = try volume.read(file.id, at: at, into: room) } catch let e as NTFS.Refused { throw Unread(code: e.code) }
            if n == 0 { break }
            try take(UnsafeRawBufferPointer(rebasing: room[..<n]))
            at += Int64(n)
        }
        guard at == file.size else { throw Unread(code: EIO) }
    }
    func tags(_ thing: Thing) -> Data? { volume.keepsTags ? try? volume.attribute(tagsName, of: thing.id) : nil }
    func make(_ name: String, in folder: Thing) throws -> Thing {
        let id = try volume.create(name, in: folder.id, isFolder: true)
        isNew(name, in: folder.id)
        return Thing(name: name.precomposedStringWithCanonicalMapping, path: folder.path + "/" + name, isFolder: true, id: id)
    }
    func write(
        _ like: Thing, _ name: String, in folder: Thing, over: Thing?, tags: Data?, _ fill: ((UnsafeRawBufferPointer) throws -> Void) throws -> Void
    ) throws -> Thing {
        let store = try aside()
        count += 1
        let part = String(count)
        var new = like
        (new.name, new.path, new.at) = (name.precomposedStringWithCanonicalMapping, folder.path + "/" + name, "")
        new.id = try volume.create(part, in: store)
        do {
            var at: Int64 = 0
            try fill { bytes in
                try volume.write(new.id, at: at, bytes)
                at += Int64(bytes.count)
            }
            new.size = at
            try finish(new, like: like, tags: tags)
            try volume.move(part, in: store, to: folder.id, as: new.name, replacing: over != nil)
        } catch {
            try? volume.remove(part, in: store)
            throw error
        }
        isNew(new.name, in: folder.id)
        // Another system may have left the same name in another form of «й»: for the engine it was a different file, and it is still there.
        if let over, over.name.unicodeScalars.map(\.value) != new.name.unicodeScalars.map(\.value), try volume.list(folder.id).contains(where: { $0.id == over.id }) {
            try volume.remove(over.name, in: folder.id)
        }
        return new
    }
    func finish(_ folder: Thing, like: Thing, tags: Data?) throws {
        if let tags, volume.keepsTags { try volume.setAttribute(tagsName, of: folder.id, tags) }
        try volume.setDates(folder.id, made: like.made, changed: like.changed)
    }
    func free(_: Thing, for _: Int64) throws -> Int64 { try volume.free() }
    func settle() throws { try volume.sync() }

    /// The folder for what is not whole, with a mark in it by which it is known to be ours.
    private func aside() throws -> UInt64 {
        if let store { return store.id }
        let mark = UUID().uuidString
        let id = try volume.create(Self.storeName + mark, in: NTFS.root, isFolder: true)
        store = (id, Self.storeName + mark)
        _ = try volume.create(mark, in: id)
        return id
    }
    /// After every piece of work: nothing of ours is left, and the disk may be taken out.
    func rest() throws {
        // What could not be thrown away is thrown away the next time; that is no reason to leave the disk open.
        if let store { try? clear(store.id, store.name) }
        store = nil
        try volume.rest()
    }
    /// Files a disk that was pulled out has kept half way. A folder of the person may have a name like ours: only the mark tells.
    /// `false`: the list of the root is damaged, and nothing can be put there.
    func tidy() throws -> Bool {
        // A damaged list is no reason to keep the person from the files; but no name can be taken out of it.
        let (all, trouble) = volume.look(NTFS.root)
        for i in all where trouble == nil && i.isFolder && i.name.hasPrefix(Self.storeName) {
            let mark = i.name.dropFirst(Self.storeName.count)
            guard let inside = try? volume.list(i.id) else { continue }
            guard UUID(uuidString: String(mark)) != nil, inside.contains(where: { $0.name == mark && $0.size == 0 && !$0.isFolder }) else { continue }
            guard inside.allSatisfy({ !$0.isFolder && ($0.name == mark || Int($0.name) != nil) }) else { continue }
            try? clear(i.id, i.name)
        }
        try volume.rest()
        return trouble == nil
    }
    /// The mark goes last: until then the folder is known to be ours.
    private func clear(_ id: UInt64, _ name: String) throws {
        let mark = name.dropFirst(Self.storeName.count)
        for i in try volume.list(id).sorted(by: { a, _ in a.name != mark }) { try volume.remove(i.name, in: id) }
        try volume.remove(name, in: NTFS.root)
    }
}
