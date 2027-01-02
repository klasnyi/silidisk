import CoreGraphics
import Foundation

/// Why the work did not happen.
enum Trouble: Error, Equatable {
    case gone, changed, locked, image, notWhole, readOnly, unsuitable  // refused, nothing has been touched
    case busy([pid_t])  // the disk has stayed as it was
    case noAccess, odd, notClosed, unchanged(Int?)  // the same, only it went a little further
    case unread(String), spoils  // a file on NTFS could not be moved: the size is what it was
    case onlyRead(NTFS.OnlyRead), smallTable(Int64), between(Int64, Int64)  // refused, nothing has been touched
    case unfit, tooSmall(Int64, NTFS.Wall), stopped  // how large it has to be at least; the size is what it was, and so are the files
    case lost, password
    case ntfs(String)
    case failed(Int?)

    /// What the person reads after unsuccessful work.
    func words(_ job: Job) -> String {
        switch self {
        case .gone: L("The disk was disconnected or replaced. No changes were made. Check the disk and start again.")
        case .changed: L("The disk has changed since the page was opened, the operation wasn’t performed. Check the disk and start again.")
        case .locked, .image, .notWhole: L("This disk can’t be changed. No changes were made.")
        case .readOnly:
            L("The disk is write-protected. If it has a lock switch, move the switch and try again. No changes were made.")
        case .unsuitable: L("The format, size or name isn’t suitable for this disk. No changes were made.")
        case .busy: L("The disk is in use. No changes were made.")
        case .noAccess: L("No access to the disk: an administrator password is required. No changes were made.")
        case .odd where job.isSize: L("The partition map is damaged or contains data that macOS doesn’t show. It can’t be changed. No changes were made.")
        case .odd:
            L(
                "The disk has a hidden or damaged partition, so only the format of the whole disk can be changed. No changes were made."
            )
        case .notClosed:
            L("The disk was disconnected without being ejected or is damaged. Connect it to a Windows computer, check it and eject it. No changes were made.")
        case .tooSmall(let least, let wall):
            switch wall {
            case .files: L("The files on the partition require at least \(bytes(least)). No changes were made.")
            case .system: L("Minimum partition size: \(bytes(least)). It’s limited by Windows system data. No changes were made.")
            case .snapshots:
                L("Minimum partition size: \(bytes(least)). It’s limited by Windows restore points, which can’t be moved. Delete them in Windows or choose a size not smaller than this. No changes were made.")
            }
        case .unfit: L("The size of this NTFS partition can’t be changed: the disk has bad sectors, a non-standard journal or file system errors. Copy the files to another location and check the disk in Windows: This PC → Properties → Tools → Check. No changes were made.")
        case .unread(let file): L("The area of the disk with the file “\(file)” couldn’t be read. The partition size and the other files haven’t changed. The disk may be failing: copy the files you need to another disk.")
        case .spoils: L("The disk doesn’t store data correctly: a written file failed verification. The partition size and the files haven’t changed. The disk may be failing or counterfeit. Copy the files you need to another disk and don’t write to this one any more.")
        case .onlyRead(let why): L("Writing to this disk isn’t available now.") + " " + why.words + " " + L("No changes were made.")
        case .between(let less, let more): L("This size is unavailable because of Windows system data. Choose a size of \(bytes(more)) or more, or a size smaller than the selected one but not less than \(bytes(less)). No changes were made.")
        case .smallTable(let most): L("The partition map was created for a smaller disk, for example by cloning. Maximum partition size: \(bytes(most)). No changes were made.")
        case .stopped: L("The operation was stopped. All files have been kept.")
        case .unchanged(let code): L("The operation couldn’t be completed (macOS error: \(code.map(String.init) ?? "?")). No changes were made.")
        case .lost where job.isSize && job.purpose == .windows:
            L("The disk isn’t responding. All files are still on the disk, some of them may have been moved. Connect the disk to this Mac again, check the files and change the size again. Don’t format the disk.")
        case .lost where job.isSize && job.purpose == .mac: L("The disk isn’t responding. Connect it to this Mac again and check the files. Don’t format the disk.")
        case .lost:
            L("The disk isn’t responding. Disconnect it, connect it again and retry. The previous files may have been deleted.")
        case .password:
            switch job {
            case .create: L("No access to the disk: writing NTFS requires an administrator password. The partition has been created as exFAT.")
            case .format:
                L(
                    "No access to the disk: writing NTFS requires an administrator password. The previous files of the partition have been deleted, it’s now exFAT."
                )
            default:
                L(
                    "No access to the disk: writing NTFS requires an administrator password. The previous files have been deleted, the disk is now exFAT."
                )
            }
        case .ntfs:
            if job.isNew {
                L("The partition has been created but not formatted as NTFS. Change its format again. The other partitions haven’t changed.")
            } else {
                L("NTFS couldn’t be created. Disconnect the disk, connect it again and retry. The previous files have been deleted.")
            }
        case .failed(let code):
            if case .resize(let p, _) = job, p.format == .ntfs {
                L("The size change wasn’t completed. The files are on the disk. Disconnect it, connect it again, check the files and change the size again.")
            } else if job.lost != nil {
                L(
                    "The operation couldn’t be completed (macOS error: \(code.map(String.init) ?? "?")). Disconnect the disk, connect it again and check its contents. The files of the partition “\(job.lost!.name)” may have been deleted."
                )
            } else if case .erase = job {
                L(
                    "The disk couldn’t be formatted (macOS error: \(code.map(String.init) ?? "?")). Disconnect it, connect it again and retry. The previous files may have been deleted."
                )
            } else {
                L(
                    "The operation couldn’t be completed (macOS error: \(code.map(String.init) ?? "?")). Disconnect the disk, connect it again and check its contents."
                )
            }
        }
    }
}

/// What the work is done with. The checks put their own parts here, the app always uses the real ones.
struct Tools {
    var disks: () -> [Disk] = readDisks
    var diskutil: ([String], (String) -> Void) throws -> Void = runDiskutil
    var open: (String) throws -> Int32 = { try openWithPassword($0) }
    var openToRead: (String) throws -> Int32 = { try openWithPassword($0, reading: true) }
    var ntfs: (Int32, Int64, Int64, Int, String) throws -> Void = formatNTFS
    var label: (Int32, Int64, Int, String) throws -> Void = renameNTFS
    var table: (Int32, Disk, Int64, Int64, () throws -> Void) throws -> Void = addToTable
    var inTable: (Int32, Disk, Int64, Int64) throws -> () throws -> Void = resizeInTable
    var read: (Int32, Disk) throws -> Void = { try readTable($0, $1) }
    var known = Known.shared
    var wait: () -> Void = { usleep(100_000) }
    /// How much this Mac can take.
    var free: () throws -> Int64 = {
        var fs = statfs()
        guard statfs(NSHomeDirectory(), &fs) == 0 else { throw Trouble.unchanged(nil) }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }
    var encrypted: (String) throws -> Bool = isEncrypted
    var snapshots: (String) throws -> Int = countSnapshots
    var screenIsLocked: () -> Bool = { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] != nil }
}

/// The whole disk. Called only from `perform`.
func erase(_ d: Disk, _ p: Purpose, _ name: String, _ said: (String) -> Void, _ t: Tools, images: Bool) throws {
    var now = try verified(d, t, images)
    guard p.problem(now) == nil, p.nameProblem(name) == nil else { throw Trouble.unsuitable }
    let label = p.diskName(name)
    let (kind, first) = p.firstFormat(label)
    var begun = false
    var tries = 10  // on a slow Mac diskutil itself has agreed on the fifth time
    while true {
        do {
            try t.diskutil(["eraseDisk", kind, first, p.gpt(now.size) ? "GPT" : "MBR", now.bsd]) { line in
                if line.hasPrefix("Creating the partition map") { begun = true }
                step(line, p).map(said)
            }
            break
        } catch {
            guard let left = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.lost }
            // From here on the files are gone, whatever the reason; and what diskutil says after this has the name of the disk in it.
            if begun { if case Trouble.failed = error { throw error } else { throw Trouble.failed(nil) } }
            // «Couldn't open device»: another program keeps the disk itself open, not a file on it. Of other errors it is not known
            // whether something has been written.
            let why = error as? Trouble == .failed(-69877) ? Trouble.busy([]) : error
            let named = withHolders(why, now)
            // macOS itself may hold a disk for a moment (seen 25.12.2026). Nothing is written yet; but a volume connected since may have
            // a file nobody has seen.
            if case Trouble.busy(let pids) = named, pids.allSatisfy(isBrief), tries > 0, left.isUntouched(since: now) {
                tries -= 1
                said(L("The disk is in use, waiting"))
                for _ in 0..<10 { t.wait() }
                let again = try verified(d, t, images)
                if again.isUntouched(since: left) {
                    now = again
                    continue
                }
            }
            if case Trouble.busy = why { try? t.diskutil(["mountDisk", now.bsd]) { _ in } }  // the partitions nobody holds have been closed
            throw named
        }
    }
    guard p == .windows else { return }
    do { try makeNTFS(d, at: nil, label, said, t, images) } catch {
        // From here on the old files are gone, and no other words may be said.
        guard t.disks().contains(where: { $0.id == d.id }) else { throw Trouble.lost }
        try? t.diskutil(["mountDisk", now.bsd]) { _ in }
        switch error {
        case Trouble.password, Trouble.ntfs: throw error
        default: throw Trouble.ntfs("\(error)")
        }
    }
}

extension Disk {
    /// Every partition is where it was, and no volume has been connected.
    fileprivate func isUntouched(since before: Disk) -> Bool {
        func open(_ d: Disk) -> Set<String> { Set(d.partitions.flatMap { $0.mounts + $0.mounted }) }
        return places == before.places && table == before.table && entries == before.entries && open(self).isSubset(of: open(before))
    }
}

/// The disk the person has agreed to change, found again at this very moment. Numbers like disk4 pass from one disk to another, the record in IOKit does not.
func verified(_ d: Disk, _ t: Tools, _ images: Bool) throws -> Disk {
    guard let now = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.gone }
    guard now.serial == d.serial else { throw Trouble.changed }
    guard now.size == d.size else { throw Trouble.changed }
    guard now.kind != .builtIn else { throw Trouble.locked }
    guard !now.running else { throw Trouble.locked }
    guard !now.image || images else { throw Trouble.image }
    guard now.bsd.wholeMatch(of: #/disk[0-9]+/#) != nil else { throw Trouble.notWhole }  // a partition or a network volume
    guard !now.raid else { throw Trouble.locked }
    guard now.writable else { throw Trouble.readOnly }
    return now
}

/// `start` tells which partition; without it the disk has to have only one.
func makeNTFS(_ d: Disk, at start: Int64?, _ name: String, _ said: (String) -> Void, _ t: Tools, _ images: Bool) throws {
    func partition() throws -> (Disk, Partition) {
        let now = try verified(d, t, images)
        guard let p = now.partitions.first(where: { $0.start == start ?? $0.start }), p.bsd != now.bsd,
            start != nil || now.partitions.count == 1
        else { throw Trouble.changed }
        return (now, p)
    }
    let (now, part) = try partition()
    try t.diskutil(["unmount", "force", part.bsd]) { _ in }  // empty, made a moment ago
    said(L("Waiting for the password"))
    do {
        let fd: Int32
        // The words for a disk in use say that nothing has been changed, but the old files are gone already.
        do { fd = try t.open("/dev/r" + part.bsd) } catch Trouble.busy { throw Trouble.ntfs("in use") }
        defer { close(fd) }
        // The window with the password may have stayed open for long.
        let still = try partition().1
        guard still.bsd == part.bsd, still.size == part.size, still.mounts.isEmpty else { throw Trouble.changed }
        said(L("Creating \("NTFS")"))
        try t.ntfs(fd, 0, part.size, now.sector, name)
    }
    said(L("Mounting the disk"))
    try? t.diskutil(["mount", part.bsd]) { _ in }  // not connected yet is not a failure
    guard try partition().1.format == .ntfs else { throw Trouble.ntfs("macOS does not see it") }
}

/// What diskutil is doing right now, in the words of the app. Lines that mean nothing to the person are left out.
private func step(_ line: String, _ p: Purpose) -> String? {
    if line.hasPrefix("Unmounting disk") { return L("Preparing the disk") }
    if line.hasPrefix("Creating the partition map") { return L("Creating the partition map") }
    if line.hasPrefix("Waiting for") { return L("Waiting for the new partition") }
    if line.hasPrefix("Formatting disk") { return p == .windows ? L("Preparing the partition") : L("Creating \(p.format.name)") }
    if line.hasPrefix("Mounting disk") { return L("Mounting the disk") }
    return nil
}
