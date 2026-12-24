import Foundation

/// The only way to change a disk. Takes the time it needs: not for the main thread.
func perform(_ job: Job, _ d: Disk, said: (String) -> Void) throws { try perform(job, d, said, Tools(), images: false) }

#if CHECKS
    /// Exists only in the program with the checks, the app is built without it.
    func performInChecks(_ job: Job, _ d: Disk, said: (String) -> Void = { _ in }, tools: Tools, images: Bool) throws {
        try perform(job, d, said, tools, images: images)
    }
#endif

private func perform(_ job: Job, _ d: Disk, _ said: (String) -> Void, _ t: Tools, images: Bool) throws {
    if case .erase(let p, let name) = job { return try erase(d, p, name, said, t, images: images) }
    let now = try verified(d, t, images)
    guard now.places == d.places, now.table == d.table, now.entries == d.entries, let job = job.on(now) else { throw Trouble.changed }
    guard job.suits(now) else { throw Trouble.unsuitable }
    var begun = false
    do {
        switch job {
        case .erase: break
        case .rename(let p, _): try rename(p, job.name, now, t, images, said)
        case .delete(let p):
            try release(p, now, t, said)
            said(L("Changing the partition table"))
            begun = true
            let old = p.format == .apfs
            try t.diskutil(old ? ["apfs", "deleteContainer", p.bsd, "free", "free", "0"] : ["eraseVolume", "free", "free", p.bsd]) { _ in }
        case .format(let p, let q, _):
            try release(p, now, t, said)
            said(L("Creating \(q.format.name)"))
            begun = true
            let (kind, first) = q.firstFormat(job.name)
            // The command for APFS takes no other size than 0: the free place right after the partition joins it.
            try t.diskutil(p.format == .apfs ? ["apfs", "deleteContainer", p.bsd, kind, first, "0"] : ["eraseVolume", kind, first, p.bsd]) {
                _ in
            }
            if q == .windows { try makeNTFS(d, at: p.start, job.name, said, t, images) }
        case .create(let g, let size, let q, _):
            try create(g, size, q, job.name, now, t, images, said) { begun = true }
        }
    } catch {
        let left = t.disks().first { $0.id == d.id }
        guard let left else { throw Trouble.lost }
        // Partitions nobody holds may have been closed on the way.
        try? t.diskutil(["mountDisk", left.bsd]) { _ in }
        // An exFAT partition erased a moment ago looks the same as before: about lost files the same look proves nothing.
        if !begun || job.lost == nil && left.contents == now.contents {
            switch error {
            case Trouble.failed(let code): throw Trouble.unchanged(code)
            case Trouble.ntfs: throw Trouble.unchanged(nil)
            case Trouble.password: throw Trouble.noAccess
            default: throw error
            }
        }
        switch error {
        case Trouble.password, Trouble.ntfs, Trouble.failed: throw error
        default: throw Trouble.failed(nil)
        }
    }
    // The other partitions have to be where they were, and this one as it was asked for.
    guard let after = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.lost }
    guard job.isDone(now, after) else { throw Trouble.failed(nil) }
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
            p.used = nil
            p.mounts = []
            p.volumes = []
            p.bsd = ""
            return p
        }
    }
}

extension Job {
    /// Whether `after` is what was asked for, and the partitions beside are the same.
    func isDone(_ before: Disk, _ after: Disk) -> Bool {
        func others(_ d: Disk, _ but: Range<Int64>) -> [Partition] { d.contents.filter { !but.contains($0.start) } }
        switch self {
        case .erase: return after.partitions.count == 1
        case .delete(let p):
            return others(before, p.start..<p.start + 1) == after.contents
        case .rename(let p, _):
            return others(before, p.start..<p.start + 1) == others(after, p.start..<p.start + 1)
                && after.partitions.contains {
                    $0.start == p.start && $0.format == p.format && $0.label.precomposedStringWithCanonicalMapping == name
                }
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
        case .windows: ("ExFAT", Purpose.both.nameProblem(name) == nil ? name : L("USB DISK"))
        }
    }
}

/// Closes one partition. diskutil would delete it together with files that are open right now, without a word (seen 24.12.2026).
private func release(_ p: Partition, _ d: Disk, _ t: Tools, _ said: (String) -> Void) throws {
    guard !p.mounts.isEmpty else { return }
    said(L("Closing the partition"))
    // The volumes of APFS lie on a disk of their own.
    let container = p.format == .apfs ? p.volumes.first?.firstMatch(of: #/^disk[0-9]+/#).map { String($0.output) } : nil
    do { try t.diskutil(container.map { ["unmountDisk", $0] } ?? ["unmount", p.bsd]) { _ in } } catch {
        var only = d
        only.partitions = [p]
        throw withHolders(error, only)
    }
}

private func create(
    _ g: Gap, _ size: Int64, _ p: Purpose, _ name: String, _ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void,
    _ begin: () -> Void
) throws {
    let (kind, first) = p.firstFormat(name)
    let length = size == g.size ? "0" : "\(size)B"
    if d.table == .gpt || d.entries == 0 {
        said(L("Changing the partition table"))
        begin()
        if d.entries == 0 {
            // Nothing is on the disk, and to an empty table diskutil adds nothing: the table is made anew.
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
    if d.table == .mbr, d.entries > 0 {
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
private func appeared(_ t: Tools, _ d: Disk, _ look: (Disk) -> Partition?) throws -> Partition {
    for _ in 0..<50 {
        guard let now = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.lost }
        if let new = look(now) { return new }
        usleep(100_000)
    }
    throw Trouble.failed(nil)
}

private func rename(_ p: Partition, _ name: String, _ d: Disk, _ t: Tools, _ images: Bool, _ said: (String) -> Void) throws {
    said(L("Changing the name"))
    guard p.format == .ntfs else {
        let volume = p.volumes.first ?? p.bsd
        if p.mounts.isEmpty { try t.diskutil(["mount", volume]) { _ in } }
        return try t.diskutil(["rename", volume, name]) { _ in }
    }
    try release(p, d, t, said)
    said(L("Waiting for the password in the macOS window"))
    do {
        let fd = try t.open("/dev/r" + p.bsd)
        defer { close(fd) }
        guard try verified(d, t, images).partitions.contains(where: { $0.start == p.start && $0.bsd == p.bsd && $0.mounts.isEmpty }) else {
            throw Trouble.changed
        }
        said(L("Changing the name"))
        try t.label(fd, p.size, d.sector, name)
    }
    try? t.diskutil(["mount", p.bsd]) { _ in }
}
