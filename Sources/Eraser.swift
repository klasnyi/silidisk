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
        case .gone: L("The disk has been disconnected or replaced. Nothing has been changed: check the disk and start again.")
        case .changed: L("The disk is not the same as it was a moment ago. Nothing has been changed: check the disk and start again.")
        case .locked, .image, .notWhole: L("This disk cannot be changed. Nothing has been touched.")
        case .readOnly:
            L("The disk is write-protected. If the card or the drive has a switch, move it and try again. Nothing has been changed.")
        case .unsuitable: L("This format, size or name does not suit the disk. Nothing has been changed.")
        case .busy: L("The disk is in use. Nothing has been changed.")
        case .noAccess: L("The app has not got access to the disk: macOS gives it only for the password. Nothing has been changed.")
        case .odd where job.isSize: L("The partition table of this disk is damaged, or it tells of something that macOS does not show. The app does not change such a table. Nothing has been changed.")
        case .odd:
            L(
                "There is something on the disk that macOS does not show: a hidden or damaged partition. The app does not touch single partitions of such a disk, only the whole disk can be formatted. Nothing has been changed."
            )
        case .notClosed:
            L("The disk was taken out of a computer without ejecting, or it is damaged. Connect it to a computer with Windows, let it check the disk and eject it there. Nothing has been changed.")
        case .tooSmall(let least, let wall):
            switch wall {
            case .files: L("The files on it need at least \(bytes(least)). Nothing has been changed.")
            case .system: L("What Windows needs on the disk itself ends at \(bytes(least)), and the partition cannot be smaller. Nothing has been changed.")
            case .snapshots:
                L("Windows keeps restore points on this partition, they end at \(bytes(least)) and cannot be moved. Delete them in Windows, or choose at least this size. Nothing has been changed.")
            }
        case .unfit: L("The size of this NTFS partition cannot be changed: there are bad places on the disk, its log is an unusual one, or its lists do not agree with each other. Copy the files to another place, and let Windows check the disk: This PC → Properties of the disk → Tools → Check. Nothing has been changed.")
        case .unread(let file): L("A place on the disk cannot be read, and the file “\(file)” lies there. The partition has the size it had, and the other files have not been changed. The disk may be failing: copy the files you need to another one.")
        case .spoils: L("The disk does not keep what is written to it: a file read back is not the same. The partition has the size it had, and the files have not been changed. The disk may be failing or a fake: copy the files you need to another one, and write nothing more to this one.")
        case .onlyRead(let why): L("This disk must not be written to now.") + " " + why.words + " " + L("Nothing on the disk has changed.")
        case .between(let less, let more): L("Just this size cannot be made: what Windows keeps for the disk itself lies in the way. Choose \(bytes(more)) or more, or a smaller one, down to \(bytes(less)). Nothing has been changed.")
        case .smallTable(let most): L("The partition table of this disk was made for a smaller one, as after copying a whole disk to a larger one. With it the partition can have at most \(bytes(most)). Nothing has been changed.")
        case .stopped: L("The work has been stopped. The size is what it was, and every file is there.")
        case .unchanged(let code): L("macOS could not do it, error \(code.map(String.init) ?? "?"). Nothing has been changed.")
        case .lost where job.isSize && job.purpose == .windows:
            L("The disk has stopped responding. The files are on it: every one of them is either in its old place or in the new one. Connect the disk to this Mac again, look whether everything is there, and change the size once more. Do not format it.")
        case .lost where job.isSize && job.purpose == .mac: L("The disk has stopped responding. Connect it to this Mac again and look whether everything is there. Do not format it.")
        case .lost:
            L("The disk has stopped responding. Take it out, connect it again and try once more. The files that were on it may be gone.")
        case .password:
            switch job {
            case .create: L("The app has not got access to the disk: NTFS needs the password. The partition is there, its format is exFAT.")
            case .format:
                L(
                    "The app has not got access to the disk: NTFS needs the password. The old files of the partition are erased already, its format is exFAT now."
                )
            default:
                L(
                    "The app has not got access to the disk: NTFS needs the password. The old files are erased already, the disk has the exFAT format now."
                )
            }
        case .ntfs:
            if job.isNew {
                L("The partition is there, but NTFS could not be created on it. Format this partition once more. The other partitions have not been touched.")
            } else {
                L("NTFS could not be created. Take the disk out, connect it again and try once more. The old files are erased already.")
            }
        case .failed(let code):
            if case .resize(let p, _) = job, p.format == .ntfs {
                L("The size could not be changed to the end. The files are on the disk. Take it out, connect it again and look whether everything is there, then change the size once more.")
            } else if job.lost != nil {
                L(
                    "macOS could not do it, error \(code.map(String.init) ?? "?"). Take the disk out, connect it again and look what is on it. The files of the partition “\(job.lost!.name)” may be gone."
                )
            } else if case .erase = job {
                L(
                    "macOS could not format the disk, error \(code.map(String.init) ?? "?"). Take it out, connect it again and try once more. The files that were on it may be gone."
                )
            } else {
                L(
                    "macOS could not finish the work, error \(code.map(String.init) ?? "?"). Take the disk out, connect it again and look what is on it."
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
                said(L("The disk is still in use, waiting"))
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
    said(L("Waiting for the password in the macOS window"))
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
    said(L("Connecting the disk"))
    try? t.diskutil(["mount", part.bsd]) { _ in }  // not connected yet is not a failure
    guard try partition().1.format == .ntfs else { throw Trouble.ntfs("macOS does not see it") }
}

/// What diskutil is doing right now, in the words of the app. Lines that mean nothing to the person are left out.
private func step(_ line: String, _ p: Purpose) -> String? {
    if line.hasPrefix("Unmounting disk") { return L("Closing the disk") }
    if line.hasPrefix("Creating the partition map") { return L("Creating the partition table") }
    if line.hasPrefix("Waiting for") { return L("Waiting for the new partition") }
    if line.hasPrefix("Formatting disk") { return p == .windows ? L("Preparing the partition") : L("Creating \(p.format.name)") }
    if line.hasPrefix("Mounting disk") { return L("Connecting the disk") }
    return nil
}
