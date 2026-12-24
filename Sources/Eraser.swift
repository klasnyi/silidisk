import Foundation

/// Why the work did not happen.
enum Trouble: Error, Equatable {
    case gone, changed, locked, image, notWhole, readOnly, unsuitable  // refused, nothing has been touched
    case busy([pid_t])  // the disk has stayed as it was
    case lost, password
    case ntfs(String)
    case failed(Int?)

    /// What the person reads after an unsuccessful erase.
    var words: String {
        switch self {
        case .gone, .changed: L("The disk has been disconnected or replaced. Nothing has been erased: check the disk and start again.")
        case .locked, .image, .notWhole: L("This disk cannot be erased. Nothing has been erased.")
        case .readOnly:
            L("The disk is write-protected. If the card or the drive has a switch, move it and try again. Nothing has been erased.")
        case .unsuitable: L("This format or name does not suit the disk. Nothing has been erased.")
        case .busy: L("The disk is in use. Nothing has been erased.")
        case .lost:
            L("The disk has stopped responding. Take it out, connect it again and try once more. The files that were on it may be gone.")
        case .password:
            L(
                "The app has not got access to the disk: NTFS needs the password. The old files are erased already, the disk has the exFAT format now."
            )
        case .ntfs: L("NTFS could not be created. Take the disk out, connect it again and try once more. The old files are erased already.")
        case .failed(let code):
            L(
                "macOS could not format the disk, error \(code.map(String.init) ?? "?"). Take it out, connect it again and try once more. The files that were on it may be gone."
            )
        }
    }
}

/// What erasing works with. The checks put their own parts here, the app always uses the real ones.
struct Tools {
    var disks: () -> [Disk] = readDisks
    var diskutil: ([String], (String) -> Void) throws -> Void = runDiskutil
    var open: (String) throws -> Int32 = { try openWithPassword($0) }
    var ntfs: (Int32, Partition, Int, String) throws -> Void = formatNTFS
}

/// The only way to erase a disk. Takes the time it needs: not for the main thread.
func erase(_ d: Disk, for p: Purpose, name: String, said: (String) -> Void) throws {
    try erase(d, p, name, said, Tools(), images: false)
}

#if CHECKS
    /// Exists only in the program with the checks, the app is built without it.
    func eraseInChecks(_ d: Disk, for p: Purpose, name: String, said: (String) -> Void = { _ in }, tools: Tools, images: Bool) throws {
        try erase(d, p, name, said, tools, images: images)
    }
#endif

private func erase(_ d: Disk, _ p: Purpose, _ name: String, _ said: (String) -> Void, _ t: Tools, images: Bool) throws {
    let now = try verified(d, t, images)
    guard p.problem(now) == nil, p.nameProblem(name) == nil else { throw Trouble.unsuitable }
    let label = p.diskName(name)
    let first = p != .windows || Purpose.both.nameProblem(label) == nil ? label : L("USB DISK")  // stays if NTFS does not follow
    let kind =
        switch p {
        case .tv: "MS-DOS FAT32"
        case .mac: "APFS"
        case .both, .windows: "ExFAT"
        }  // exFAT and NTFS have the same type of partition
    var begun = false
    do {
        try t.diskutil(["eraseDisk", kind, first, p.gpt(now.size) ? "GPT" : "MBR", now.bsd]) { line in
            if line.hasPrefix("Creating the partition map") { begun = true }
            step(line, p).map(said)
        }
    } catch {
        guard t.disks().contains(where: { $0.id == d.id }) else { throw Trouble.lost }
        // From here on the files are gone, whatever the reason; and what diskutil says after this has the name of the disk in it.
        if begun { if case Trouble.failed = error { throw error } else { throw Trouble.failed(nil) } }
        let named = withHolders(error, now)
        if case Trouble.busy = error { try? t.diskutil(["mountDisk", now.bsd]) { _ in } }  // the partitions nobody holds have been closed
        throw named
    }
    guard p == .windows else { return }
    do { try makeNTFS(d, label, said, t, images) } catch {
        // From here on the old files are gone, and no other words may be said.
        guard t.disks().contains(where: { $0.id == d.id }) else { throw Trouble.lost }
        try? t.diskutil(["mountDisk", now.bsd]) { _ in }
        switch error {
        case Trouble.password, Trouble.ntfs: throw error
        default: throw Trouble.ntfs("\(error)")
        }
    }
}

/// The disk the person has agreed to erase, found again at this very moment. Numbers like disk4 pass from one disk to another, the record in IOKit does not.
private func verified(_ d: Disk, _ t: Tools, _ images: Bool) throws -> Disk {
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

private func makeNTFS(_ d: Disk, _ name: String, _ said: (String) -> Void, _ t: Tools, _ images: Bool) throws {
    let now = try verified(d, t, images)
    let part = now.partitions[0]
    guard now.partitions.count == 1, part.bsd != now.bsd else { throw Trouble.changed }
    try t.diskutil(["unmount", "force", part.bsd]) { _ in }  // empty, made a moment ago
    said(L("Waiting for the password in the macOS window"))
    do {
        let fd = try t.open("/dev/r" + part.bsd)
        defer { close(fd) }
        // The window with the password may have stayed open for long.
        let still = try verified(d, t, images).partitions
        guard still.map(\.bsd) == [part.bsd], still[0].mounts.isEmpty else { throw Trouble.changed }
        said(L("Creating \("NTFS")"))
        try t.ntfs(fd, part, now.sector, name)
    }
    said(L("Connecting the disk"))
    try? t.diskutil(["mount", part.bsd]) { _ in }  // not connected yet is not a failure
    guard try verified(d, t, images).partitions[0].format == .ntfs else { throw Trouble.ntfs("macOS does not see it") }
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
