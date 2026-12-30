import Foundation

// The files go back to the disk, and every one of them is read there.

/// May be done any number of times: what is already there is not written again, and nobody's other file is written over.
func putBack(_ kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool, _ moved: Moved) throws {
    let mark: String
    do { mark = try returned(kept, d, t, images, moved) } catch {
        #if CHECKS
            print("        \(error)")
        #endif
        throw KeepTrouble.waiting(kept, reason(error))
    }
    kept.remove()
    // After the note: a disk with files and without the mark would be taken for another one.
    for f in [mark, double(of: mark)] { unlink(f) }
    try? settle((mark as NSString).deletingLastPathComponent)
}

private func reason(_ error: Error) -> KeepTrouble.Problem {
    switch error {
    case let e as KeepTrouble.Problem: e
    case Trouble.busy: .busy
    case let e as Unread where e.code == EPERM || e.code == EACCES: .noPermission
    default: .other
    }
}

/// Gives the path of the mark the return leaves in the root of the disk: this is the right one, and the files there are ours.
private func returned(_ kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool, _ moved: Moved) throws -> String {
    guard let lock = Lock(kept.folder) else { throw KeepTrouble.Problem.other }
    defer { lock.free() }
    moved(.back, 0)
    let root = try home(of: kept, d, t, images)
    // Another disk with the same name put in its place at once is connected in the same place.
    let watch = Watch(try verified(d, t, images).bsd)
    defer { watch.end() }
    let ours = device(root)
    let from = kept.inside.path + "/"
    let to = root + "/"
    let all = max(1, Double(kept.bytes))
    var done: Int64 = 0
    var why: [String: Unreturned.Why] = [:]  // the others are returned all the same
    func note(_ i: Item, _ w: Unreturned.Why) { if why.count < listed { why[i.path] = why[i.path] ?? w } }
    let doubles = try hasDoubles(root)
    /// A file «._name» that came from a disk where it was a file like any other: here macOS takes it for the attributes of «name».
    func owned(_ i: Item) -> Bool { doubles && access(double(of: from + i.path), F_OK) == 0 }
    /// Between two attempts somebody has given files tags or the like: which of them. Those stay, and all of ours have to be there too.
    var theirs: [String: Set<String>] = [:]
    /// The files that are not on the disk as they are in the list, and how many there are.
    func different(in root: String, onlyFirst: Bool = false) throws -> ([String], Int) {
        struct Enough: Error {}
        var (some, count) = ([String](), 0)
        done = 0
        moved(.last, 0)
        do {
            try List.each(kept.list) { i in
                if isLoose(i) { return }
                // Before anything is returned the question is only whether this is the disk: a new tag does not make it another one.
                let hands = onlyFirst && !owned(i) ? byHand : theirs[i.path]
                do {
                    try same(i, root + "/" + i.path, on: root, attributes: !owned(i) && hands == nil) {
                        done += Int64($0)
                        moved(.last, Double(done) / all)
                    }
                    if let hands {
                        func ours(_ path: String) throws -> String { try sum(Silidisk.attributes(of: path).filter { !hands.contains($0.0) }) }
                        guard let now = try? ours(root + "/" + i.path), try now == ours(from + i.path) else { throw Different() }
                    }
                } catch is Different {
                    count += 1
                    if some.count < listed { some.append(i.path) }
                    if onlyFirst { throw Enough() }
                }
            }
        } catch is Enough {}
        guard isConnected(root) else { throw Trouble.gone }
        return (some, count)
    }

    let mark = "/.silidisk-" + kept.folder.lastPathComponent
    if access(root + mark, F_OK) != 0 {
        if try hasFiles(root) {
            // Another card in the same reader; or this very disk with all its files, if the app was killed right before formatting.
            // Nothing is written to it.
            if let other = try different(in: root, onlyFirst: true).0.first { throw KeepTrouble.Problem.stranger(other) }
        }
        // On NTFS nothing else is to be expected. Any other disk like that is damaged, and the copy may be needed yet.
        let closed = try isReadOnly(root)
        if closed, try kept.place(verified(d, t, images))?.format != .ntfs { throw KeepTrouble.Problem.closed }
        if try hasFiles(root) { return root + mark }
        guard !closed else { throw KeepTrouble.Problem.notFormatted }
        let fd = open(root + mark, O_CREAT | O_WRONLY, 0o600)
        guard fd >= 0 else { throw posix() }
        close(fd)
        try settle(root)  // taken out in a moment, the disk must not have files without it
    }
    guard try !isReadOnly(root) else { throw KeepTrouble.Problem.closed }
    func isDouble(_ i: Item) -> Bool { doubles && i.kind != .folder && (i.path as NSString).lastPathComponent.hasPrefix("._") }
    /// macOS puts «._name» beside a file it has touched, with nothing but a mark of its own in it.
    func tidy(_ i: Item) {
        if doubles, i.attributes.isEmpty, !owned(i), (try? Silidisk.attributes(of: to + i.path))?.isEmpty == true { unlink(double(of: to + i.path)) }
    }

    for last in [false, true] {
        try List.each(kept.list) { i in
            guard isDouble(i) == last else { return }
            guard !watch.isGone, device(root) == ours else { throw Trouble.gone }
            do {
                let some = try put(i, from + i.path, to + i.path, on: root, over: last, attributes: !owned(i)) {
                    done += Int64($0)
                    moved(.back, Double(done) / all)
                }
                if !some.isEmpty { theirs[i.path] = some }
                if i.kind != .folder {
                    chmod(to + i.path, i)
                    setDates(i, on: to + i.path)
                    if i.marks != 0 { lchflags(to + i.path, i.marks) }
                }
                tidy(i)
            } catch let e as Unreturned.Why {
                note(i, e)
            } catch POSIXError.ENOSPC {
                throw KeepTrouble.Problem.noRoom
            } catch let e as POSIXError where !Unread(code: e.code.rawValue).isDisk || e.code == .EIO && isConnected(root) { note(i, .refused) }
        }
    }
    // Anything done inside a folder changes its date.
    try List.foldersBackwards(kept.list) { i in
        guard !watch.isGone, device(root) == ours else { throw Trouble.gone }
        chmod(to + i.path, i)
        setDates(i, on: to + i.path)
        if i.marks != 0 { lchflags(to + i.path, i.marks) }
        tidy(i)
    }
    try settle(root)

    // Connected once more, so that the files are read from the disk and not from memory.
    guard let p = kept.place(try verified(d, t, images)) else { throw Trouble.changed }
    try release(p, d, t)
    try t.diskutil(["mount", p.volume]) { _ in }
    let again = try home(of: kept, d, t, images)
    let (wrong, count) = try different(in: again)
    guard count == 0 else { throw KeepTrouble.Problem.files(wrong.map { Unreturned(path: $0, why: why[$0] ?? .changed) }, count) }
    return again + mark
}

/// Finder writes it anew as soon as somebody looks into the folder.
func isLoose(_ i: Item) -> Bool { (i.path as NSString).lastPathComponent == ".DS_Store" }

/// Something in the root that macOS has not put there by itself.
private func hasFiles(_ root: String) throws -> Bool {
    try names(in: root).contains { !isService($0) && ![".DS_Store", ".apdisk"].contains($0) && !$0.hasPrefix("._") && !$0.hasPrefix(".com.apple.") }
}

/// Where the files belong, connected; only for reading if macOS does not agree to more.
private func home(of kept: Kept, _ d: Disk, _ t: Tools, _ images: Bool) throws -> String {
    var tries = 0
    for _ in 0..<50 {
        let now = try verified(d, t, images)
        guard kept.homes([now]).count == 1 else { throw Trouble.changed }
        // macOS needs a moment to look at a disk that has just been connected.
        if let p = kept.place(now), p.format?.purpose != nil {
            // Killed right before formatting, the app has left the disk connected only for reading. And one that was taken out in the middle
            // may stay damaged: macOS connects it only for reading or not at all.
            if let mount = p.mounts.first {
                guard tries < 3, p.format != .ntfs, try isReadOnly(mount) else { return mount }
                try? t.diskutil(["unmount", p.volume]) { _ in }
            }
            guard tries < 3 else { throw KeepTrouble.Problem.closed }
            tries += 1
            try? t.diskutil(["mount", p.volume]) { _ in }
        }
        t.wait()
    }
    throw KeepTrouble.Problem.notFormatted
}

private func chmod(_ path: String, _ i: Item) { if i.kind != .link { _ = Darwin.chmod(path, mode_t(i.mode)) } }

/// `over`: what lies there may have been made by macOS. Gives the names of attributes somebody has put on it since it is there.
private func put(_ i: Item, _ from: String, _ to: String, on root: String, over: Bool, attributes: Bool, _ moved: (Int) -> Void) throws -> Set<String> {
    var s = stat()
    let there = lstat(to, &s) == 0
    // After an interrupted return the file is there already: the name is given only to a whole one, but it may have no attributes yet.
    var whole = false
    if there {
        do {
            try same(i, to, on: root, attributes: false, moved)
            whole = true
            // Its rights and marks may be back as well, and in a closed folder nothing can be made.
            if i.kind != .link {
                lchflags(to, 0)
                Darwin.chmod(to, 0o755)
            }
            // Any other difference in what has come from the disk is damage, and it is written anew.
            if attributes, let mine = try? Silidisk.attributes(of: from), sum(mine) == i.attributes {
                let new = try Silidisk.attributes(of: to).filter { a in
                    !mine.contains { $0.0 == a.0 } || byHand.contains(a.0) && isWhole(a) && !mine.contains { $0 == a }
                }
                let theirs = Set(new.map(\.0))
                if !theirs.isEmpty {
                    try setAttributes(mine.filter { !theirs.contains($0.0) }, on: to)
                    return theirs
                }
            }
        } catch is Different {}
    }
    // Pulled out in the middle, a disk may have the name of a file and nothing of its content (seen 28.12.2026). An empty file is no loss.
    let isBare = there && i.kind == .file && s.st_mode & S_IFMT == S_IFREG && s.st_size == 0
    guard whole || !there || over || isBare else { throw Unreturned.Why.changed }
    if !whole {
        switch i.kind {
        case .folder: guard mkdir(to, 0o755) == 0 else { throw posix() }
        case .link: guard symlink(i.sum, to) == 0 else { throw posix() }
        case .file:
            let part = (to as NSString).deletingLastPathComponent + "/.silidisk-part"
            unlink(part)
            do {
                let (size, sum) = try copyContent(from, part, moved)
                guard size == i.size, sum == i.sum else { throw Unread() }
            } catch {
                unlink(part)
                throw error is Unread ? Unreturned.Why.damaged : error
            }
            guard rename(part, to) == 0 else { throw posix() }
            unlink(double(of: part))
        }
    }
    if attributes, try sum(Silidisk.attributes(of: to)) != i.attributes {
        guard let extra = try? Silidisk.attributes(of: from), sum(extra) == i.attributes else { throw Unreturned.Why.damaged }
        try setAttributes(extra, on: to)
    }
    return []
}
/// The power may go while macOS writes a tag or a comment, and the end of it is lost.
private func isWhole(_ a: (String, Data)) -> Bool {
    !a.0.hasPrefix("com.apple.metadata:") || (try? PropertyListSerialization.propertyList(from: a.1, format: nil)) != nil
}
/// What a person changes in Finder.
private let byHand: Set = [XATTR_FINDERINFO_NAME, "com.apple.metadata:_kMDItemUserTags", "com.apple.metadata:kMDItemFinderComment"]
