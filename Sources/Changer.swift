import Foundation

/// The only way to change a disk. Takes the time it needs: not for the main thread.
func perform(_ job: Job, _ d: Disk, stop: Stop = Stop(), said: (String) -> Void) throws { try perform(job, d, said, Tools(), images: false, stop) }

#if CHECKS
    /// Exists only in the program with the checks, the app is built without it.
    func performInChecks(_ job: Job, _ d: Disk, said: (String) -> Void = { _ in }, tools: Tools, images: Bool, stop: Stop = Stop()) throws {
        try perform(job, d, said, tools, images: images, stop)
    }
#endif

/// `images` is true only in the checks.
/// `copied`: the files of the partition are on this Mac, every one of them checked.
func perform(_ job: Job, _ d: Disk, _ said: (String) -> Void, _ t: Tools, images: Bool, _ stop: Stop = Stop(), copied: Bool = false) throws {
    if case .erase(let p, let name) = job { return try erase(d, p, name, said, t, images: images) }
    let now = try verified(d, t, images)
    guard now.places == d.places, now.table == d.table, now.entries == d.entries, let job = job.on(now) else { throw Trouble.changed }
    guard job.suits(now) else { throw Trouble.unsuitable }
    var begun = false
    do {
        switch job {
        case .erase: break
        case .rename(let p, _): try rename(p, job.name, now, t, images, said) { begun = true }
        case .delete(let old):
            let p = try release(old, now, t, images, said)
            said(L("Changing the partition table"))
            begun = true
            try t.diskutil(
                p.container.isEmpty ? ["eraseVolume", "free", "free", p.bsd] : ["apfs", "deleteContainer", p.bsd, "free", "free", "0"]
            ) { _ in }
        case .format(let old, let q, _):
            let p = try release(old, now, t, images, said)
            said(L("Creating \(q.format.name)"))
            begun = true
            let (kind, first) = q.firstFormat(job.name)
            // The command for APFS takes no other size than 0: the free place right after the partition joins it.
            try t.diskutil(
                p.container.isEmpty ? ["eraseVolume", kind, first, p.bsd] : ["apfs", "deleteContainer", p.bsd, kind, first, "0"]
            ) { _ in }
            if q == .windows { try makeNTFS(d, at: p.start, job.name, said, t, images) }
        case .resize(let p, let size): try resize(p, size, now, t, images, stop, copied, said) { begun = true }
        case .create(let g, let size, let q, _):
            try create(g, size, q, job.name, now, t, images, said) { begun = true }
        }
    } catch {
        if begun { t.known.forget(d) }
        guard let left = t.disks().first(where: { $0.id == d.id }) else { throw begun ? Trouble.lost : .gone }
        // Partitions and volumes nobody holds may have been closed on the way.
        try? t.diskutil(["mountDisk", left.bsd]) { _ in }
        // Only where nothing could be lost the same look of the disk proves that nothing has happened: a partition erased a
        // moment ago may look the same too, and a line that macOS has not noticed yet does not show at all.
        let same = (job.isNew || job.isSize && job.purpose == .mac) && now.table == .gpt && left.contents == now.contents && left.entries == now.entries
        switch error {
        case Trouble.failed(let code) where !begun || same: throw Trouble.unchanged(code)
        case Trouble.ntfs where !begun || same: throw Trouble.unchanged(nil)
        case Trouble.password where !begun || same: throw Trouble.noAccess
        case Trouble.password, Trouble.ntfs, Trouble.failed, Trouble.notClosed, Trouble.stopped, Trouble.tooSmall, Trouble.unfit, Trouble.unread, Trouble.spoils, Trouble.onlyRead, Trouble.smallTable, Trouble.between: throw error
        default: throw begun ? Trouble.failed(nil) : error
        }
    }
    // The other partitions have to be where they were, and this one as it was asked for. macOS needs a moment to look at them.
    for _ in 0..<50 {
        guard let after = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.lost }
        if job.isDone(now, after) {
            // Another name says nothing of the table: it was not read for that.
            if job.lost != nil || job.isNew || job.isSize { t.known.add(after) }
            return
        }
        t.wait()
    }
    throw Trouble.failed(nil)
}

extension Disk {
    /// The partition made in a free place. macOS puts it at the start of the place or up to a megabyte before.
    func new(in g: Gap, before: Disk) -> Partition? {
        partitions.first { p in
            p.start > g.start - Gap.step && p.start < g.start + g.size && !before.partitions.contains { $0.start == p.start }
        }
    }
    /// Where everything lies, without what is inside.
    var places: [[Int64]] { partitions.map { [$0.start, $0.size] } }
    /// Everything except how full the disk is and what is connected: that changes by itself.
    var contents: [Partition] {
        partitions.map {
            var p = $0
            p.id = 0
            p.used = nil
            (p.length, p.block) = (nil, nil)
            p.mounts = []
            p.mounted = []
            p.volumes = []
            p.container = ""
            p.bsd = ""
            return p
        }
    }
}

extension Job {
    /// Whether `after` is what was asked for, and the partitions beside are the same.
    func isDone(_ before: Disk, _ after: Disk) -> Bool {
        func others(_ d: Disk, _ but: Range<Int64>) -> [Partition] { d.contents.filter { !but.contains($0.start) } }
        // A hidden partition must not get lost either. diskutil may add one of its own.
        func hidden(_ d: Disk) -> Int { d.entries - d.partitions.count }
        guard hidden(after) >= hidden(before) else { return false }
        switch self {
        case .erase: return after.partitions.count == 1
        case .delete(let p):
            return others(before, p.start..<p.start + 1) == after.contents
        case .rename(let p, _):
            return others(before, p.start..<p.start + 1) == others(after, p.start..<p.start + 1)
                && after.partitions.contains {
                    $0.start == p.start && $0.format == p.format && $0.label.precomposedStringWithCanonicalMapping == name
                }
        case .resize(let p, let size):
            return others(before, p.start..<p.start + 1) == others(after, p.start..<p.start + 1)
                && after.partitions.contains { $0.start == p.start && $0.format == p.format && abs($0.size - size) <= (p.format?.purpose == .mac ? 4 : 1) * Gap.step }
        case .format(let p, let q, _):
            return others(before, p.start..<p.start + 1) == others(after, p.start..<p.start + 1)
                && after.partitions.contains { $0.start == p.start && $0.format == q.format }
        case .create(let g, _, let q, _):
            guard let new = after.new(in: g, before: before) else { return false }
            return others(after, new.start..<new.start + 1) == before.contents && new.format == q.format
                && new.start + new.size <= g.start + g.size + Gap.step
        }
    }
}

extension Purpose {
    /// What diskutil makes. NTFS follows in the place of exFAT, both have the same type of partition.
    func firstFormat(_ name: String) -> (String, String) {
        switch self {
        case .tv: ("MS-DOS FAT32", name)
        case .mac: ("APFS", name)
        case .both: ("ExFAT", name)
        case .windows: ("ExFAT", Purpose.both.nameProblem(name) == nil ? name : Purpose.both.anyName)
        }
    }
}

/// Closes one partition and finds it once more. diskutil would delete it together with files that are open right now, without a
/// word (seen 24.12.2026).
private func release(_ p: Partition, _ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void) throws -> Partition {
    try readFirst(d, t, images, said)
    // The volumes of APFS lie on a disk of their own, and not all of them are shown to the person.
    if !p.mounted.isEmpty || !p.container.isEmpty {
        said(L("Closing the partition"))
        do { try t.diskutil(p.container.isEmpty ? ["unmount", p.bsd] : ["unmountDisk", p.container]) { _ in } } catch {
            var only = d
            only.partitions = [p]
            throw withHolders(error, only)
        }
    }
    // Closing may take long, and it is the last moment to look.
    let now = try verified(d, t, images)
    guard now.places == d.places, now.entries == d.entries,
        let same = now.partitions.first(where: { $0.start == p.start && $0.size == p.size && $0.mounted.isEmpty })
    else { throw Trouble.changed }
    return same
}

/// The partition table, if there may be something in it that macOS does not show.
func readFirst(_ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void) throws {
    guard t.known.mustRead(d) else { return }
    said(L("Waiting for the password in the macOS window"))
    let fd = try t.openToRead("/dev/r" + d.bsd)
    defer { close(fd) }
    _ = try verified(d, t, images)
    try t.read(fd, d)
    t.known.add(d)
}

private func create(
    _ g: Gap, _ size: Int64, _ p: Purpose, _ name: String, _ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void,
    _ begin: () -> Void
) throws {
    let (kind, first) = p.firstFormat(name)
    let length = size == g.size ? "0" : "\(size)B"
    // An empty MBR may hide what macOS does not show; only a table the app knows is made anew without looking.
    let anew = d.entries == 0 && (d.table == .gpt || t.known.has(d))
    if d.table == .gpt || anew {
        said(L("Changing the partition table"))
        begin()
        if anew {
            // Nothing is on the disk, and to an empty GPT diskutil adds nothing: the table is made anew.
            let rest = size == g.size ? [] : ["free", "free", "0"]
            try t.diskutil(
                ["partitionDisk", d.bsd, rest.isEmpty ? "1" : "2", d.table == .gpt ? "GPT" : "MBR", kind, first, length] + rest) { _ in }
        } else {
            try t.diskutil(["addPartition", g.after, kind, first, length]) { _ in }
        }
    } else {
        said(L("Closing the disk"))
        do { try t.diskutil(["unmountDisk", d.bsd]) { _ in } } catch { throw withHolders(error, d) }
        said(L("Waiting for the password in the macOS window"))
        do {
            let fd = try t.open("/dev/r" + d.bsd)
            defer { close(fd) }
            // The window with the password may have stayed open for long. While the whole disk is open, macOS does not
            // list its partitions, so they are compared with the table itself.
            _ = try verified(d, t, images)
            said(L("Changing the partition table"))
            try t.table(fd, d, g.start, size) {
                if p == .windows { try t.ntfs(fd, g.start, size, d.sector, name) }
                begin()
            }
        }
    }
    let new = try appeared(t, d, { $0.new(in: g, before: d) })
    if d.table == .mbr, !anew {
        if p != .windows {
            said(L("Creating \(p.format.name)"))
            try t.diskutil(["eraseVolume", kind, first, new.bsd]) { _ in }
        }
        said(L("Connecting the disk"))
        try? t.diskutil(["mountDisk", d.bsd]) { _ in }
    } else if p == .windows {
        try makeNTFS(d, at: new.start, name, said, t, images)
    }
}

/// The new partition, as soon as the system knows of it.
func appeared(_ t: Tools, _ d: Disk, _ look: (Disk) -> Partition?) throws -> Partition {
    for _ in 0..<50 {
        guard let now = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.lost }
        if let new = look(now) { return new }
        t.wait()
    }
    throw Trouble.failed(nil)
}

private func rename(
    _ p: Partition, _ name: String, _ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void, _ begin: () -> Void
) throws {
    said(L("Changing the name"))
    guard p.format == .ntfs else {
        let volume = p.volumes.first ?? p.bsd
        if p.mounts.isEmpty {
            try t.diskutil(["mount", volume]) { _ in }
            // Only now it is seen that there is BitLocker under it, and where its keys are is told by the very sector a name goes to.
            guard try !verified(d, t, images).partitions.contains(where: { $0.start == p.start && $0.isDisguised }) else { throw Trouble.unsuitable }
        }
        return try t.diskutil(["rename", volume, name]) { _ in }
    }
    if !p.mounts.isEmpty {
        do { try t.diskutil(["unmount", p.bsd]) { _ in } } catch {
            var only = d
            only.partitions = [p]
            throw withHolders(error, only)
        }
    }
    said(L("Waiting for the password in the macOS window"))
    do {
        let fd = try t.open("/dev/r" + p.bsd)
        defer { close(fd) }
        guard try verified(d, t, images).partitions.contains(where: { $0.start == p.start && $0.bsd == p.bsd && $0.mounts.isEmpty }) else {
            throw Trouble.changed
        }
        said(L("Changing the name"))
        begin()
        do { try t.label(fd, p.size, d.sector, name) } catch {
            guard error as? Trouble == .notClosed else { throw Trouble.failed(nil) }
            // Windows may sleep on it, and then another one must not check it.
            throw Trouble.refused((try? NTFS(dup(fd), p.size, d.sector, writable: false))?.onlyRead ?? .notClosed)
        }
    }
    try? t.diskutil(["mount", p.bsd]) { _ in }
}
