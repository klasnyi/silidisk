import Foundation
import UniformTypeIdentifiers

// Files carried between this Mac and an NTFS partition, past macOS, which only reads such disks. The same rules in both directions:
// folders with one name become one, about every file with a name that is taken the person is asked, and a file gets its name when it is whole.

enum CarryTrouble: Error, Equatable {
    /// How much more it takes; nil: nobody knows, the room has ended on the way.
    case noRoom(Int64?)
    case damaged(String)  // the list of this folder cannot be read whole, and nothing may be put there
    case taken, badName, noPermission
    /// The folder on this Mac where the files go is not there any more.
    case noPlace
    /// The disk fails or is gone. What was sent to it before is there, but it is marked as not closed.
    case gone
}

/// One piece of work: files go from one place to another, or files on the disk go for good.
final class Carrier {
    struct Progress: Equatable { var name = "", files = 0, all = 0, bytes: Int64 = 0, allBytes: Int64 = 0 }
    enum Answer { case replace, skip, both }
    /// The name is taken. A folder and a file cannot take each other's place, nor can packages.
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
    /// The answers for all that follow: where the old one may be replaced, and where it may not.
    private var always: Answer?, beside: Answer?
    /// What has come since two things with one name were met, or a name was made up: none of them may go because of another.
    private var fresh: Set<String>?
    private func key(_ t: Thing) -> String { t.at.isEmpty ? "\(t.id)" : t.at }
    private var settled = Date()
    private(set) var removes = false
    /// Of the files that were there so many at most have gone because of new ones.
    private(set) var replaced = 0

    /// Such a folder is one file for the person: made one with another of its name it is neither the old nor the new.
    private static func isPackage(_ t: Thing) -> Bool {
        t.isFolder && UTType(filenameExtension: (t.name as NSString).pathExtension, conformingTo: .package)?.isDynamic == false
    }

    private func note(_ path: String, _ why: Obstacle.Why) {
        leftCount += 1
        if left.count < listed { left.append(Obstacle(path: path, why: why)) }
    }

    // MARK: Copying

    func carry(_ things: [Thing], from: Place, to: Place, _ folder: Thing) throws {
        var least: Int64 = 0
        try count(things, from, to, folder, &least)
        let free = try to.free(folder, for: least)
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
            there = Dictionary(all.map { (alike($0.name), $0) }) { a, _ in a }
        }
        for t in things where t.why == nil {
            try stop.check()
            let old = there[alike(t.name)]
            if t.isFolder {
                var none: Int64 = 0  // all of it may be skipped
                if old != nil, Self.isPackage(t) {
                    try count((try? from.inside(t).0) ?? [], from, to, nil, &none)
                    continue
                }
                // What cannot be read is told of when it comes to copying.
                try autoreleasepool { try count((try? from.inside(t).0) ?? [], from, to, old?.isFolder == true && old?.why == nil ? old : nil, &least) }
            } else if t.size <= to.longest {
                now.all += 1
                now.allBytes += t.size
                if old == nil { least += (t.size + 4095) / 4096 * 4096 + 1024 }
            }
        }
    }

    private func size(of t: Thing, _ from: Place, _ to: Place) throws -> (Int, Int64) {
        try stop.check()
        guard t.isFolder else { return (1, t.size) }
        return try ((try? from.inside(t).0) ?? []).filter { $0.why == nil && $0.size <= to.longest }.map { try size(of: $0, from, to) }.reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
    }

    private func copy(_ things: [Thing], _ from: Place, _ to: Place, _ folder: Thing) throws {
        let (all, whole) = try reached { try to.inside(folder) }
        guard whole else { return note(folder.path, .unseen) }
        if fresh == nil, Set(things.map { alike($0.name) }).count < things.count { fresh = [] }
        var there = Dictionary(grouping: all) { alike($0.name) }
        for t in things {
            try stop.check()
            try autoreleasepool { try one(t, from, to, folder, &there) }
        }
    }

    private func one(_ t: Thing, _ from: Place, _ to: Place, _ folder: Thing, _ there: inout [String: [Thing]]) throws {
        if let why = t.why { return note(t.path, why) }
        if !t.isFolder, t.size > to.longest { return note(t.path, .tooLarge) }
        var (name, over) = (t.name, Thing?.none)
        // Where large letters are not small ones both may be there: the very same name first.
        let same = there[alike(name)] ?? []
        if let old = same.first(where: { $0.name == name }) ?? same.first {
            if t.isFolder, old.isFolder, !Self.isPackage(t) {
                // Behind a link lies another place.
                if let why = old.why { return note(t.path, why) }
                return try fill(old, t, from, to)
            }
            let q = Question(new: t, old: old)
            var answer = fresh?.contains(key(old)) == true ? .both : q.mayReplace ? always : beside ?? (always == .replace ? nil : always)
            if answer == nil {
                let (one, all) = try ask(q)
                answer = one
                if all { if q.mayReplace { always = one } else { beside = one } }
                try stop.check()
            }
            switch answer! {
            case .skip:
                let (files, bytes) = try size(of: t, from, to)
                (now.all, now.allBytes) = (now.all - files, now.allBytes - bytes)
                skipped += 1
                return
            case .both:
                if fresh == nil { fresh = [] }  // the name made up here may be that of a file still to come
                name = Self.another(name, t.isFolder && !Self.isPackage(t)) { there[alike($0)] != nil }
            case .replace: over = old
            }
        }
        now.name = t.name
        moved(now)
        do {
            guard !t.isFolder else {
                let new = try to.make(name, in: folder)
                there[alike(name), default: []].append(new)
                fresh?.insert(key(new))
                try fill(new, t, from, to)
                return try to.finish(new, like: t, tags: from.tags(t))
            }
            let free = try to.free(folder, for: t.size)
            guard t.size <= free else { throw CarryTrouble.noRoom(t.size - free) }
            // While a long one goes, those before it must not wait for it in memory.
            if t.size > 8 << 20, safe < now.files { try settle(to) }
            let before = now.bytes
            if over != nil { replaced += 1 }
            do {
                let new = try to.write(t, name, in: folder, over: over, tags: from.tags(t)) { give in
                    try from.read(t) { bytes in
                        try stop.check()
                        try give(bytes)
                        now.bytes += Int64(bytes.count)
                        moved(now)
                    }
                }
                there[alike(name), default: []].removeAll { $0 == over }
                there[alike(name), default: []].append(new)
                fresh?.insert(key(new))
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
            return note(t.path, (error as? Unread)?.code == Unread.changed ? .changing : .unreadable)
        }
        guard let code = code(error) else { throw error }
        switch code {
        case ENOSPC, EDQUOT: throw CarryTrouble.noRoom(nil)
        case EACCES, EROFS: throw CarryTrouble.noPermission
        case EEXIST: note(t.path, .sameName)
        case ERANGE: note(t.path, .tooMany)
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
            throw error is NTFS.Refused ? CarryTrouble.gone : [EACCES, EPERM].contains(code) ? .noPermission : .noPlace
        }
    }

    /// «Photo.jpg» is there: «Photo 2.jpg», as Finder does it.
    static func another(_ name: String, _ isFolder: Bool, _ isTaken: (String) -> Bool) -> String {
        let last = isFolder ? "" : (name as NSString).pathExtension
        let end = last.utf16.count > 20 ? "" : last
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
    static func countAll(_ things: [Thing], _ v: NTFS, _ stop: Stop) throws -> Int {
        try stop.check()
        return try things.reduce(0) { sum, t in
            try sum + (t.isFolder ? countAll(v.look(t.id).0.map { Thing(name: $0.name, path: "", isFolder: $0.isFolder, id: $0.id) }, v, stop) : 1)
        }
    }

    /// Past the trash. What is inside a folder goes before it; a folder that cannot be read whole stays.
    func remove(_ things: [Thing], in folder: Thing, _ v: NTFS) throws {
        removes = true
        now.all = try Self.countAll(things, v, stop)
        let beside = v.companions(in: folder.id)
        do {
            for t in things where try remove(t, folder.id, v) {
                if let b = beside[alike(t.name)] { try? v.remove(b.name, in: folder.id) }
            }
        } catch {
            if error as? CarryTrouble != .gone, (try? v.sync()) != nil { safe = now.files }
            throw error
        }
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
        let id = try v.create(name, in: folder.id, isFolder: true)
        if let b = v.companions(in: folder.id)[alike(name)] { try? v.remove(b.name, in: folder.id) }  // of a folder that is gone
        return id
    }
    static func rename(_ t: Thing, to name: String, in folder: Thing, _ v: NTFS) throws {
        try check(name, in: folder, v, but: t.id)
        let beside = v.companions(in: folder.id)
        try v.move(t.name, in: folder.id, to: folder.id, as: name)
        if alike(name) != alike(t.name), let b = beside[alike(name)] { try? v.remove(b.name, in: folder.id) }
        if let b = beside[alike(t.name)] { try? v.move(b.name, in: folder.id, to: folder.id, as: "._" + name) }
    }
    private static func check(_ name: String, in folder: Thing, _ v: NTFS, but own: UInt64?) throws {
        guard !name.isEmpty, name != ".", name != "..", name.utf16.count <= 255, !name.contains("/"), !name.contains("\0") else { throw CarryTrouble.badName }
        let all: [NTFS.Item]
        do { all = try v.list(folder.id) } catch { throw CarryTrouble.damaged(folder.path) }
        guard !all.contains(where: { $0.id != own && alike($0.name) == alike(name) }) else { throw CarryTrouble.taken }
    }
}
