import Foundation

// Files carried between this Mac and an NTFS partition, past macOS, which only reads such disks. The same rules in both directions:
// folders with one name become one, about every file with a name that is taken the person is asked, and a file gets its name when it is whole.

/// A file or a folder on either side.
struct Thing: Equatable {
    var name: String, path: String  // `path` is for the person: from the place where the work has begun
    var isFolder = false
    var size: Int64 = 0, made: Int64 = 0, changed: Int64 = 0  // the dates in nanoseconds
    var at = ""  // where it is on this Mac
    var id: UInt64 = 0  // and on the disk
    var why: Obstacle.Why?  // it cannot be carried
}

enum CarryTrouble: Error, Equatable {
    /// How much more it takes; nil: nobody knows, the room has ended on the way.
    case noRoom(Int64?)
    case damaged(String)  // the list of this folder cannot be read whole, and nothing may be put there
    case taken, badName, noPermission
    /// The disk fails or is gone. What was sent to it before is there, but it is marked as not closed.
    case gone
}

/// One side of the work.
protocol Place: AnyObject {
    /// `false`: there may be more in the folder than this.
    func inside(_ folder: Thing) throws -> ([Thing], Bool)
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
    func free(_ folder: Thing) throws -> Int64
    /// Everything so far is on the disk itself.
    func settle() throws
}

/// The tags of Finder with their colours.
private let tagsName = "com.apple.metadata:_kMDItemUserTags"
/// What macOS leaves beside files: the look of a folder, and attributes where a disk has no other place for them.
private func isLitter(_ name: String, _ head: () -> [UInt8]?) -> Bool { name == ".DS_Store" || name.hasPrefix("._") && head() == [0, 5, 0x16, 7, 0, 2, 0, 0] }

final class MacPlace: Place {
    static func thing(_ at: String, _ path: String) -> Thing {
        var t = Thing(name: (at as NSString).lastPathComponent, path: path, at: at)
        var s = stat()
        guard lstat(at, &s) == 0 else {
            t.why = .unreadable
            return t
        }
        (t.made, t.changed) = (nanoseconds(s.st_birthtimespec), nanoseconds(s.st_mtimespec))
        switch s.st_mode & S_IFMT {
        case S_IFDIR: t.isFolder = true
        case S_IFREG: t.size = Int64(s.st_size)
        case S_IFLNK: t.why = .link
        default: t.why = .special
        }
        return t
    }

    /// What the person has chosen in Finder.
    static func things(_ paths: [String]) -> [Thing] {
        paths.filter { at in
            !isLitter((at as NSString).lastPathComponent) { try? FileHandle(forReadingFrom: URL(fileURLWithPath: at)).read(upToCount: 8).map { [UInt8]($0) } }
        }.map { thing($0, ($0 as NSString).lastPathComponent) }
    }

    func inside(_ folder: Thing) throws -> ([Thing], Bool) {
        let all = try Self.things(names(in: folder.at).sorted().map { folder.at + "/" + $0 })
        return (all.map { Self.thing($0.at, folder.path + "/" + $0.name) }, true)
    }
    func read(_ file: Thing, _ take: (UnsafeRawBufferPointer) throws -> Void) throws { _ = try content(of: file.at, take) }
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
        let part = folder.at + "/.silidisk-" + UUID().uuidString
        let fd = open(part, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { throw posix() }
        var new = like
        (new.name, new.path, new.at) = (name, folder.path + "/" + name, folder.at + "/" + name)
        do {
            defer { close(fd) }
            try fill { bytes in
                var sent = 0
                while sent < bytes.count {
                    let n = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { throw posix() }
                    sent += n
                }
            }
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
            // The same name in other letters: here it may have been another file, and then it is still there.
            var now = stat()
            if known, let over, lstat(over.at, &now) == 0, now.st_ino == old.st_ino { unlink(over.at) }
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
    func free(_ folder: Thing) throws -> Int64 {
        var fs = statfs()
        guard statfs(folder.at, &fs) == 0 else { throw posix() }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }
    func settle() throws {}
}

final class DiskPlace: Place {
    let volume: NTFS
    /// Files that are not whole yet. After the disk was pulled out in the middle they are found here, and nowhere else.
    private var store: (id: UInt64, name: String)?
    private var count = 0
    private static let storeName = ".silidisk-files-"
    static let root = Thing(name: "", path: "", isFolder: true, id: NTFS.root)

    init(_ volume: NTFS) { self.volume = volume }

    func inside(_ folder: Thing) throws -> ([Thing], Bool) {
        let (all, trouble) = volume.look(folder.id)
        if all.isEmpty, let trouble, (trouble as? NTFS.Refused)?.code != EIO { throw trouble }
        let isRoot = folder.id == NTFS.root
        let things = all.filter { i in
            !(isRoot && (isService(i.name) || i.name.hasPrefix(Self.storeName))) && !isLitter(i.name) { head(i) }
        }.map { i in
            Thing(
                name: i.name, path: folder.path.isEmpty ? i.name : folder.path + "/" + i.name, isFolder: i.isFolder, size: i.size, made: i.made,
                changed: i.changed, id: i.id, why: i.kind & 4 != 0 ? .encrypted : i.kind & 2 != 0 ? (i.size > 0 ? .packed : .link) : nil)
        }
        return (things, trouble == nil)
    }
    private func head(_ i: NTFS.Item) -> [UInt8]? {
        var b = [UInt8](repeating: 0, count: 8)
        return (try? b.withUnsafeMutableBytes { try volume.read(i.id, at: 0, into: $0) }) == 8 ? b : nil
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
    func tags(_ thing: Thing) -> Data? { try? volume.attribute(tagsName, of: thing.id) }
    func make(_ name: String, in folder: Thing) throws -> Thing {
        let id = try volume.create(name, in: folder.id, isFolder: true)
        return Thing(name: name.precomposedStringWithCanonicalMapping, path: folder.path + "/" + name, isFolder: true, id: id)
    }
    func write(
        _ like: Thing, _ name: String, in folder: Thing, over: Thing?, tags: Data?, _ fill: ((UnsafeRawBufferPointer) throws -> Void) throws -> Void
    ) throws -> Thing {
        let store = try aside()
        count += 1
        let part = String(count)
        var new = like
        (new.name, new.path) = (name.precomposedStringWithCanonicalMapping, folder.path + "/" + name)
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
        // Another system may have left the same name in another form of «й»: for the engine it was a different file, and it is still there.
        if let over, over.name.unicodeScalars.map(\.value) != new.name.unicodeScalars.map(\.value), try volume.list(folder.id).contains(where: { $0.id == over.id }) {
            try volume.remove(over.name, in: folder.id)
        }
        return new
    }
    func finish(_ folder: Thing, like: Thing, tags: Data?) throws {
        if let tags { try volume.setAttribute(tagsName, of: folder.id, tags) }
        try volume.setDates(folder.id, made: like.made, changed: like.changed)
    }
    func free(_: Thing) throws -> Int64 { try volume.free() }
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
        if let store { try clear(store.id, store.name) }
        store = nil
        try volume.rest()
    }
    /// Files a disk that was pulled out has kept half way. A folder of the person may have a name like ours: only the mark tells.
    func tidy() throws {
        for i in try volume.list(NTFS.root) where i.isFolder && i.name.hasPrefix(Self.storeName) {
            let mark = i.name.dropFirst(Self.storeName.count)
            let inside = try volume.list(i.id)
            guard UUID(uuidString: String(mark)) != nil, inside.contains(where: { $0.name == mark && $0.size == 0 && !$0.isFolder }) else { continue }
            guard inside.allSatisfy({ !$0.isFolder && ($0.name == mark || Int($0.name) != nil) }) else { continue }
            try clear(i.id, i.name)
        }
        try volume.rest()
    }
    /// The mark goes last: until then the folder is known to be ours.
    private func clear(_ id: UInt64, _ name: String) throws {
        let mark = name.dropFirst(Self.storeName.count)
        for i in try volume.list(id).sorted(by: { a, _ in a.name != mark }) { try volume.remove(i.name, in: id) }
        try volume.remove(name, in: NTFS.root)
    }
}

/// One piece of work: files go from one place to another, or files on the disk go for good.
final class Carrier {
    struct Progress: Equatable { var name = "", files = 0, all = 0, bytes: Int64 = 0, allBytes: Int64 = 0 }
    enum Answer { case replace, skip, both }
    /// The name is taken. A folder and a file cannot take each other's place.
    struct Question: Equatable {
        var new: Thing, old: Thing
        var mayReplace: Bool { !new.isFolder && !old.isFolder }
    }
    /// The answer, and whether it is the same for all that follow.
    var ask: (Question) throws -> (Answer, Bool) = { _ in (.skip, false) }
    var moved: (Progress) -> Void = { _ in }
    var stop = Stop()
    /// Is the disk still connected.
    var isThere: () -> Bool = { true }

    private(set) var now = Progress()
    /// Files that are on the disk whatever happens next; those that were skipped; what could not be carried, not more than `listed`.
    private(set) var safe = 0, skipped = 0, left: [Obstacle] = [], leftCount = 0
    private var always: Answer?
    private var settled = Date()

    private func note(_ path: String, _ why: Obstacle.Why) {
        leftCount += 1
        if left.count < listed { left.append(Obstacle(path: path, why: why)) }
    }

    // MARK: Copying

    func carry(_ things: [Thing], from: Place, to: Place, _ folder: Thing) throws {
        var least: Int64 = 0
        try count(things, from, to, folder, &least)
        let free = try to.free(folder)
        guard least <= free else { throw CarryTrouble.noRoom(least - free) }
        settled = Date()
        do { try copy(things, from, to, folder) } catch {
            if error as? CarryTrouble != .gone, (try? to.settle()) != nil { safe = now.files }
            throw error
        }
        try reached { try to.settle() }
        safe = now.files
        moved(now)
    }

    /// How much there is, and how much room it takes at least: those whose names are taken may be skipped or take the room of the old ones.
    private func count(_ things: [Thing], _ from: Place, _ to: Place, _ folder: Thing?, _ least: inout Int64) throws {
        var there: [String: Thing] = [:]
        if let folder {
            let (all, whole) = try reached { try to.inside(folder) }
            guard whole else { throw CarryTrouble.damaged(folder.path) }
            there = Dictionary(all.map { (sameName($0.name), $0) }) { a, _ in a }
        }
        for t in things where t.why == nil {
            try stop.check()
            let old = there[sameName(t.name)]
            if t.isFolder {
                // What cannot be read is told of when it comes to copying.
                try autoreleasepool { try count((try? from.inside(t).0) ?? [], from, to, old?.isFolder == true && old?.why == nil ? old : nil, &least) }
            } else {
                now.all += 1
                now.allBytes += t.size
                if old == nil { least += (t.size + 4095) / 4096 * 4096 + 1024 }
            }
        }
    }

    private func copy(_ things: [Thing], _ from: Place, _ to: Place, _ folder: Thing) throws {
        let (all, whole) = try reached { try to.inside(folder) }
        guard whole else { return note(folder.path, .unseen) }
        var there = Dictionary(all.map { (sameName($0.name), $0) }) { a, _ in a }
        for t in things {
            try stop.check()
            try autoreleasepool { try one(t, from, to, folder, &there) }
        }
    }

    private func one(_ t: Thing, _ from: Place, _ to: Place, _ folder: Thing, _ there: inout [String: Thing]) throws {
        if let why = t.why { return note(t.path, why) }
        var (name, over) = (t.name, Thing?.none)
        if let old = there[sameName(name)] {
            if t.isFolder, old.isFolder {
                // Behind a link lies another place.
                guard old.why == nil else { return note(t.path, .link) }
                return try fill(old, t, from, to)
            }
            let q = Question(new: t, old: old)
            var answer = always
            if answer == nil || answer == .replace && !q.mayReplace {
                let (one, all) = try ask(q)
                answer = one
                if all { always = one }
                try stop.check()
            }
            switch answer! {
            case .skip:
                (now.all, now.allBytes) = (now.all - (t.isFolder ? 0 : 1), now.allBytes - t.size)
                skipped += 1
                return
            case .both: name = Self.another(name, t.isFolder) { there[sameName($0)] != nil }
            case .replace: over = old
            }
        }
        now.name = t.name
        moved(now)
        do {
            guard !t.isFolder else {
                let new = try to.make(name, in: folder)
                there[sameName(name)] = new
                try fill(new, t, from, to)
                return try to.finish(new, like: t, tags: from.tags(t))
            }
            let free = try to.free(folder)
            guard t.size <= free else { throw CarryTrouble.noRoom(t.size - free) }
            // While a long one goes, those before it must not wait for it in memory.
            if t.size > 8 << 20, safe < now.files { try settle(to) }
            let before = now.bytes
            do {
                there[sameName(name)] = try to.write(t, name, in: folder, over: over, tags: from.tags(t)) { give in
                    try from.read(t) { bytes in
                        try stop.check()
                        try give(bytes)
                        now.bytes += Int64(bytes.count)
                        moved(now)
                    }
                }
            } catch {
                now.bytes = before + t.size
                throw error
            }
            now.files += 1
        } catch { try passed(t, to, error) }
        if Date().timeIntervalSince(settled) > 1 { try settle(to) }
    }
    private func settle(_ to: Place) throws {
        try reached { try to.settle() }
        (safe, settled) = (now.files, Date())
    }

    private func fill(_ new: Thing, _ t: Thing, _ from: Place, _ to: Place) throws {
        let (inside, whole): ([Thing], Bool)
        do { (inside, whole) = try from.inside(t) } catch {
            guard isThere() else { throw CarryTrouble.gone }
            return note(t.path, .unreadable)
        }
        if !whole { note(t.path, .unseen) }
        try copy(inside, from, to, new)
    }

    /// One file could not be carried. The work goes on, unless it is about all of them.
    private func passed(_ t: Thing, _ to: Place, _ error: Error) throws {
        if error is Unread {
            guard isThere() else { throw CarryTrouble.gone }
            return note(t.path, .unreadable)
        }
        guard let code = code(error) else { throw error }
        switch code {
        case ENOSPC, EDQUOT: throw CarryTrouble.noRoom(nil)
        case EACCES, EROFS: throw CarryTrouble.noPermission
        case EPERM where error is POSIXError: throw CarryTrouble.noPermission
        case EINVAL, ENAMETOOLONG, EILSEQ: note(t.path, .name)
        default:
            // Is it this file or the whole disk?
            try reached { try to.settle() }
            note(t.path, .unwritten)
        }
    }

    private func code(_ error: Error) -> Int32? {
        (error as? NTFS.Refused)?.code ?? (error as? POSIXError)?.code.rawValue ?? (error as? Unread)?.code
    }

    /// Whatever fails here is the disk itself, or macOS keeps the app out of this folder.
    private func reached<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch {
            guard let code = code(error) else { throw error }
            if code == ENOSPC { throw CarryTrouble.noRoom(nil) }
            throw [EACCES, EPERM].contains(code) && !(error is NTFS.Refused) ? CarryTrouble.noPermission : CarryTrouble.gone
        }
    }

    /// «Photo.jpg» is there: «Photo 2.jpg», as Finder does it.
    static func another(_ name: String, _ isFolder: Bool, _ isTaken: (String) -> Bool) -> String {
        let end = isFolder ? "" : (name as NSString).pathExtension
        let tail = end.isEmpty ? "" : "." + end
        var head = String(name.dropLast(tail.count))
        for n in 2... {
            // No name is longer than 255 letters.
            while (head + " \(n)" + tail).utf16.count > 255 { head.removeLast() }
            if !isTaken(head + " \(n)" + tail) { return head + " \(n)" + tail }
        }
        fatalError()
    }

    // MARK: On the disk

    /// How many files go with these, those that are not shown among them.
    static func countAll(_ things: [Thing], _ v: NTFS) -> Int {
        things.reduce(0) { sum, t in
            sum + (t.isFolder ? countAll(v.look(t.id).0.map { Thing(name: $0.name, path: "", isFolder: $0.isFolder, id: $0.id) }, v) : 1)
        }
    }

    /// Past the trash. What is inside a folder goes before it; a folder that cannot be read whole stays.
    func remove(_ things: [Thing], in folder: Thing, _ v: NTFS) throws {
        now.all = Self.countAll(things, v)
        for t in things { _ = try remove(t, folder.id, v) }
        try reached { try v.sync() }
        safe = now.files
    }
    private func remove(_ t: Thing, _ folder: UInt64, _ v: NTFS) throws -> Bool {
        now.name = t.name
        moved(now)
        try stop.check()
        do {
            if t.isFolder {
                var all = true
                for i in try v.list(t.id) {
                    let inner = Thing(name: i.name, path: t.path + "/" + i.name, isFolder: i.isFolder, id: i.id)
                    if try !autoreleasepool(invoking: { try remove(inner, t.id, v) }) { all = false }
                }
                guard all else { return false }
            }
            try v.remove(t.name, in: folder)
            if !t.isFolder { now.files += 1 }
            return true
        } catch is NTFS.Refused {
            try reached { try v.sync() }
            note(t.path, .unwritten)
            return false
        }
    }

    static func makeFolder(_ name: String, in folder: Thing, _ v: NTFS) throws -> UInt64 {
        try check(name, in: folder, v, but: nil)
        return try v.create(name, in: folder.id, isFolder: true)
    }
    static func rename(_ t: Thing, to name: String, in folder: Thing, _ v: NTFS) throws {
        try check(name, in: folder, v, but: t.id)
        try v.move(t.name, in: folder.id, to: folder.id, as: name)
    }
    private static func check(_ name: String, in folder: Thing, _ v: NTFS, but own: UInt64?) throws {
        guard !name.isEmpty, name != ".", name != "..", name.utf16.count <= 255, !name.contains("/"), !name.contains("\0") else { throw CarryTrouble.badName }
        let all: [NTFS.Item]
        do { all = try v.list(folder.id) } catch { throw CarryTrouble.damaged(folder.path) }
        guard !all.contains(where: { $0.id != own && sameName($0.name) == sameName(name) }) else { throw CarryTrouble.taken }
    }
}
