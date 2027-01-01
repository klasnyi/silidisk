import AppKit

@discardableResult
func run(_ tool: String, _ arguments: String...) -> (code: Int32, out: String) {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = arguments
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try! p.run()
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: d, as: UTF8.self))
}
func plist(_ arguments: String...) -> [String: Any] {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
    p.arguments = arguments
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try! p.run()
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] ?? [:]
}

/// An image of a disk made by the checks. Only such disks are ever erased or disconnected here: other programs connect images at the same time, and a number like disk5 may already be theirs.
final class Image {
    let file: String
    private(set) var bsd = "", id: UInt64 = 0
    init(_ folder: String, _ size: String, _ options: [String] = []) {
        file = "\(folder)/\(UUID().uuidString).sparseimage"
        precondition(
            run("/usr/bin/hdiutil", "create", "-quiet", "-size", size, "-type", "SPARSE", "-layout", "NONE", file).code == 0, "no image")
        attach(options)
    }
    /// A disk made elsewhere, for example by Windows; the original stays as it is.
    init(_ folder: String, copyOf other: String, _ options: [String] = [], _ change: (FileHandle) throws -> Void = { _ in }) {
        file = "\(folder)/\(UUID().uuidString).vhd"
        try! FileManager.default.copyItem(atPath: other, toPath: file)
        try! change(FileHandle(forUpdatingAtPath: file)!)
        attach(["-imagekey", "diskimage-class=CRawDiskImage"] + options)
    }
    func attach(_ options: [String]) {
        // Right after it was pulled out macOS may still be busy with it.
        for _ in 0..<40 {
            let p = Process()
            let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = ["attach", "-nomount"] + options + [file]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            try! p.run()
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            // With APFS on it the disk of the volumes may be named first.
            let names = String(decoding: d, as: UTF8.self).split(separator: "\n").map { String($0.prefix { !$0.isWhitespace }.dropFirst(5)) }
            if let new = readDisks().first(where: { names.contains($0.bsd) && $0.image }) {
                (bsd, id) = (new.bsd, new.id)
                return
            }
            sleep(1)
        }
        fatalError("the image cannot be connected")
    }
    var connected: Disk? { readDisks().first { $0.id == id && $0.image } }
    var disk: Disk { connected! }
    /// The process that plays the part of this very image. To find it may take longer than to erase the image.
    lazy var keepers = findKeepers()
    func findKeepers() -> [pid_t] {
        // On a busy Mac hdiutil does not tell of it at once (seen 31.12.2026, 5 times of 40).
        for _ in 0..<50 {
            var own = false
            let all = run("/usr/bin/hdiutil", "info").out.split(separator: "\n").compactMap { line in
                if line.hasPrefix("image-path") { own = line.hasSuffix(file) }
                return own && line.hasPrefix("process ID") ? pid_t(line.split(separator: " ").last!) : nil
            }
            if !all.isEmpty { return all }
            usleep(200_000)
        }
        return []
    }
    /// As if the flash drive were pulled out.
    func pull() { keepers.forEach { kill($0, SIGKILL) } }
    /// Connected once more, it has another one.
    func attachAgain() {
        attach([])
        run("/usr/sbin/diskutil", "mountDisk", bsd)
        keepers = findKeepers()
    }
    func detach(force: Bool = false) {
        if connected != nil { run("/usr/bin/hdiutil", "detach", "/dev/" + bsd, force ? "-force" : "-quiet") }
    }
    func layout(_ arguments: String...) { layout(arguments) }
    /// With six images at work at the same time diskutil itself fails now and then with -69832, 5 times of 76. It gets another try
    /// only on a new image: after the app has worked on one, a failure may be the fault of the app.
    /// Or where a person would have formatted the disk by hand: `again`.
    func layout(_ arguments: [String], again: Bool = false) {
        let done = (1...(again || disk.table == .none ? 3 : 1)).contains { _ in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
            p.arguments = ["partitionDisk", disk.bsd] + arguments
            p.standardOutput = FileHandle.nullDevice
            try! p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
        precondition(done, "layout")
    }
    func byHand(_ arguments: String...) { layout(arguments, again: true) }
    deinit {
        detach(force: true)
        try? FileManager.default.removeItem(atPath: file)
    }
}

/// What this program does when it is started instead of authopen: opens the partition, hands it over and takes the rights from the device, so that opening it for the second time fails.
func pretendToBeAuthopen() -> Int32 {
    let path = CommandLine.arguments.last!
    let flags = Int32(CommandLine.arguments[CommandLine.arguments.firstIndex(of: "-o")! + 1])!
    if getenv("SILIDISK_BUSY") != nil { _ = open(path, O_RDONLY) }
    if let asked = getenv("SILIDISK_ASKED") { close(creat(asked, 0o600)) }
    var fd = open(path, flags)
    // A person types the password for some seconds. macOS itself (fskitd) may hold a partition for two after it has been closed.
    for _ in 0..<50 where fd < 0 && errno == EBUSY && getenv("SILIDISK_BUSY") == nil {
        usleep(100_000)
        fd = open(path, flags)
    }
    if fd < 0 { fputs("authopen: couldn't open \(path): \(String(cString: strerror(errno)))\n", stderr) }  // the words of the real one
    // Only for writing the disk has to be closed for everybody else.
    guard fd >= 0, path.hasPrefix("/dev/rdisk"), flags & O_EXLOCK != 0 || flags & O_ACCMODE == O_RDONLY else { return 1 }
    chmod(path, 0)
    let byte = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
    byte.pointee = 0
    var control: [UInt32] = [16, UInt32(SOL_SOCKET), UInt32(SCM_RIGHTS), UInt32(fd)]
    var io = iovec(iov_base: byte, iov_len: 1)
    return withUnsafeMutablePointer(to: &io) { io in
        control.withUnsafeMutableBytes { c in
            var m = msghdr(
                msg_name: nil, msg_namelen: 0, msg_iov: io, msg_iovlen: 1, msg_control: c.baseAddress, msg_controllen: 16, msg_flags: 0)
            return sendmsg(1, &m, 0) == 1 ? 0 : 1
        }
    }
}
let ownTools = Tools(
    open: { try openWithPassword($0, tool: CommandLine.arguments[0]) },
    openToRead: { try openWithPassword($0, reading: true, tool: CommandLine.arguments[0]) })

private func attempt(_ i: Image, _ p: Purpose, _ name: String = "KINO", _ tools: Tools = ownTools, _ said: (String) -> Void = { _ in })
    -> Trouble?
{
    autoreleasepool {
        do {
            try performInChecks(.erase(p, name), i.disk, said: said, tools: tools, images: true)
            return nil
        } catch { return error as? Trouble ?? .failed(0) }
    }
}
private final class Results {
    private let lock = NSLock()
    private(set) var all: [(String, Bool)] = []
    func add(_ s: String, _ good: Bool) { lock.withLock { all.append((s, good)) } }
}
func openFiles() -> Int { (0..<256).filter { fcntl($0, F_GETFD) >= 0 }.count }

/// Real erasing on own images; macOS itself is the judge. The four parts can go at the same time.
func checkImages(in folder: String, _ part: String) {
    let before = realDisks().map(\.contents)
    switch part {
    case "formats": checkFormats(folder)
    case "trouble": checkTrouble(folder)
    case "replaced": checkReplaced(folder)
    case "mbr", "gpt": checkPartitions(folder, part.uppercased())
    case "partitions": checkPartitionTrouble(folder)
    case "keep", "refused", "broken", "returns", "single": checkKeep(folder, part)
    case "ntfs":
        checkNTFS(folder)
        do {
            let hard = ProcessInfo.processInfo.environment["SILIDISK_NTFS"]! + "/hard.vhd"
            try checkWindowsDisk(folder, hard)
            try checkCloud(folder, hard)
            try checkPulled(folder, ProcessInfo.processInfo.environment["SILIDISK_NTFS"]!)
        } catch { check("the work goes on to the end", false, "\(error)") }
    case "writing", "pulled": checkWriting(folder, pulled: part == "pulled")
    case "carrying": checkCarrying(folder)
    case "sizes-mbr", "sizes-gpt", "sizes-copy", "sizes-mac", "sizes-table": checkSizes(folder, String(part.dropFirst(6)))
    case "page": checkFilesWindow(folder)
    case "locked": checkLocked(folder)
    default: checkWindowAndEvents(folder)
    }
    check("the disks of this Mac are the same as before", realDisks().map(\.contents) == before)
}

private func checkFormats(_ folder: String) {
    let small = Image(folder, "1g")
    print("What is on the disk now")
    check("an empty disk is «not recognised»", small.disk.partitions.count == 1 && small.disk.partitions[0].format == nil)
    var refusal: Trouble?
    do { try perform(.erase(.both, "KINO"), small.disk) { _ in } } catch { refusal = error as? Trouble }
    check(
        "the function of the app does not erase an image",
        refusal == .image && plist("list", "-plist", small.bsd)["AllDisksAndPartitions"].map { "\($0)" }?.contains("Partitions = ") != true,
        "\(String(describing: refusal))")

    print("Formatting")
    let cases: [(Purpose, String, String, String, String)] = [
        (.both, "Йод и Ёжий ", "Йод и Ёжий", "exfat", "FDisk_partition_scheme"),
        (.tv, "kino 1", "KINO 1", "msdos", "FDisk_partition_scheme"),
        (.mac, "Диск «Архив»", "Диск «Архив»", "apfs", "GUID_partition_scheme"),
        (.windows, "Ёжик и Йод, фильмы 2026", "Ёжик и Йод, фильмы 2026", "ntfs", "FDisk_partition_scheme"),
    ]
    for (size, all) in [("1g", cases), ("3t", cases.filter { $0.0 != .tv })] {
        let i = size == "1g" ? small : Image(folder, size)
        for (p, typed, name, kind, table) in all {
            var steps: [String] = []
            let files = openFiles()
            let trouble = attempt(i, p, typed, ownTools) { steps.append($0) }
            let left = openFiles()
            let d = i.disk
            let now = d.partitions[0]
            let info = plist("info", "-plist", now.volumes.first ?? "")
            let judge =
                info["FilesystemType"] as? String == kind && (info["VolumeName"] as? String)?.precomposedStringWithCanonicalMapping == name
                && plist("info", "-plist", i.bsd)["Content"] as? String == (size == "1g" ? table : "GUID_partition_scheme")
            check(
                "\(size), \(p.format.name): macOS sees the right format, name and table",
                trouble == nil && judge && d.partitions.count == 1,
                "\(String(describing: trouble)) \(info["FilesystemType"] ?? "-") \(info["VolumeName"] ?? "-")")
            // APFS on an image gives no more free space than the Mac itself has.
            check(
                "\(size), \(p.format.name): the app sees the same",
                now.format == p.format && now.name.precomposedStringWithCanonicalMapping == name
                    && (now.used.map { $0 < now.size / 4 } == true || p == .mac && size == "3t") && now.mounts.count == 1, "\(now)")
            check(
                "\(size), \(p.format.name): the steps are told, nothing stays open", steps.count >= 4 && left == files,
                "\(steps), \(left) instead of \(files)")
            let path = (now.mounts.first ?? "/nowhere") + "/Файл Ёж.txt"
            if p == .windows {
                check(
                    "\(size), NTFS: macOS opens the folder and does not let write",
                    (try? FileManager.default.contentsOfDirectory(atPath: now.mounts.first ?? "/nowhere")) != nil
                        && !FileManager.default.createFile(atPath: path, contents: nil))
            } else {
                check(
                    "\(size), \(p.format.name): a file is written and read",
                    (try? "файл".write(toFile: path, atomically: false, encoding: .utf8)) != nil
                        && (try? String(contentsOfFile: path, encoding: .utf8)) == "файл")
            }
        }
        if size == "3t" {
            let was = i.disk.contents
            check("3t, FAT32: refused, the disk is as it was", attempt(i, .tv) == .unsuitable && i.disk.contents == was)
        }
    }

}

private func checkTrouble(_ folder: String) {
    let small = Image(folder, "1g")
    print("In use, write-protected, taken out")
    _ = attempt(small, .both, "BUSY")
    let file = small.disk.partitions[0].mounts[0] + "/film.txt"
    try! "film".write(toFile: file, atomically: false, encoding: .utf8)
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/bin/sleep")
    reader.arguments = ["600"]
    let reading = FileHandle(forReadingAtPath: file)!
    reader.standardInput = reading
    try! reader.run()
    try! reading.close()
    for (what, trouble) in [
        ("erasing", attempt(small, .tv)),
        (
            "ejecting",
            {
                do {
                    try eject(small.disk)
                    return nil
                } catch { return error as? Trouble }
            }()
        ),
    ] as [(String, Trouble?)] {
        check("\(what) a disk in use: the holder is named", trouble == .busy([reader.processIdentifier]), "\(String(describing: trouble))")
    }
    check("the file is still there", (try? String(contentsOfFile: file, encoding: .utf8)) == "film")
    let who = holders(small.disk, [])
    check("the holder is found without diskutil and has a name", who.count == 1 && !who[0].name.isEmpty, "\(who.map(\.name))")
    reader.terminate()
    reader.waitUntilExit()
    let mapper = Process()
    mapper.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    mapper.arguments = ["map", file]
    let ready = Pipe()
    mapper.standardOutput = ready
    try! mapper.run()
    check(
        "a file is only in the memory of a program", String(decoding: ready.fileHandleForReading.availableData, as: UTF8.self) == "mapped\n"
    )
    for (what, act) in [
        ("erasing", { attempt(small, .tv) }),
        (
            "ejecting",
            {
                do {
                    try eject(small.disk)
                    return nil
                } catch { return error as? Trouble }
            }
        ),
    ] as [(String, () -> Trouble?)] {
        let trouble = act()
        check("\(what): such a program is named too", trouble == .busy([mapper.processIdentifier]), "\(String(describing: trouble))")
    }
    mapper.terminate()
    mapper.waitUntilExit()
    small.layout("GPT", "ExFAT", "ONE", "300m", "APFS", "TWO", "R")
    check("two partitions, EFI is not shown", small.disk.partitions.map(\.name) == ["ONE", "TWO"], "\(small.disk.partitions.map(\.name))")
    let held = Process()
    held.executableURL = URL(fileURLWithPath: "/bin/sleep")
    held.arguments = ["600"]
    held.currentDirectoryURL = URL(fileURLWithPath: small.disk.partitions[1].mounts[0])
    try! held.run()
    var trouble: Trouble?
    do { try eject(small.disk) } catch { trouble = error as? Trouble }
    check(
        "one of two partitions is in use: both are open afterwards",
        trouble == .busy([held.processIdentifier]) && small.disk.partitions.allSatisfy { !$0.mounts.isEmpty },
        "\(String(describing: trouble)) \(small.disk.partitions.map(\.mounts))")
    held.terminate()
    held.waitUntilExit()
    let refusing = Tools(open: { _ in throw Trouble.password })
    // Somebody connects the new partition while the window with the password is open, and copies a file.
    for early in [true, false] {
        let mounting = Tools(open: { path in
            func mount() {
                run("/usr/sbin/diskutil", "mount", String(path.dropFirst(6)))
                try? "film".write(
                    toFile: small.disk.partitions[0].mounts.first.map { $0 + "/film.txt" } ?? "/nowhere", atomically: false, encoding: .utf8
                )
            }
            if early { mount() }
            let fd = try ownTools.open(path)
            if !early { mount() }
            return fd
        })
        let trouble = attempt(small, .windows, "KINO", mounting)
        let now = small.disk.partitions[0]
        let kept = now.mounts.first.map { FileManager.default.fileExists(atPath: $0 + "/film.txt") } == true
        check(
            "connected \(early ? "before" : "after") the partition is opened: a new file is not written over",
            now.format == .ntfs && trouble == nil && !kept || now.format == .exFAT && trouble != nil && kept,
            "\(String(describing: trouble)) \(now)")
    }
    _ = attempt(small, .both, "KEPT")
    let own = (small.disk.partitions[0].mounts.first ?? "/nowhere") + "/film.txt"
    let written = (try? "film".write(toFile: own, atomically: false, encoding: .utf8)) != nil
    run("/usr/sbin/diskutil", "unmountDisk", small.bsd)
    let kept = open("/dev/r" + small.bsd, O_RDWR | O_EXLOCK | O_NONBLOCK)
    let refused = attempt(small, .tv)
    close(kept)
    run("/usr/sbin/diskutil", "mountDisk", small.bsd)
    check(
        "another program keeps the whole disk open: it is in use, and the file is there",
        written && kept >= 0 && refused == .busy([]) && (try? String(contentsOfFile: own, encoding: .utf8)) == "film",
        "\(written) \(kept) \(String(describing: refused))")
    // As macOS itself does for a moment: the disk is held and then let go, and the app gets it without a word to the person. Held for
    // writing it has no partitions for macOS, and when they are back it may have been changed: then the app does not ask again.
    let awhile = Image(folder, "300m")
    _ = attempt(awhile, .both, "HELD")
    run("/usr/sbin/diskutil", "unmountDisk", awhile.bsd)
    chmod("/dev/r" + awhile.bsd, 0o600)
    let looker = open("/dev/r" + awhile.bsd, O_RDONLY | O_EXLOCK | O_NONBLOCK)
    var patient = ownTools
    var asked = 0
    patient.diskutil = { arguments, line in
        if arguments[0] == "eraseDisk" {
            asked += 1
            if asked == 2 { close(looker) }
        }
        try runDiskutil(arguments, line)
    }
    let got = attempt(awhile, .both, "FREE", patient)
    check("held and let go: the app waits and formats it", looker >= 0 && got == nil && asked > 1 && awhile.disk.name == "FREE", "\(String(describing: got)) \(asked)")

    // macOS lets a program look at a partition that is not connected, and the disk is then given to nobody for writing.
    let watched = Image(folder, "300m")
    _ = attempt(watched, .windows, "WATCHED")
    func rename(_ name: String) -> Trouble? {
        let p = watched.disk.partitions[0]
        chmod("/dev/r" + p.bsd, 0o600)
        do { try performInChecks(.rename(p, name), watched.disk, tools: ownTools, images: true) } catch { return error as? Trouble ?? .failed(0) }
        return nil
    }
    setenv("SILIDISK_BUSY", "1", 1)
    let late = rename("LATE")
    unsetenv("SILIDISK_BUSY")
    check(
        "opened by another program while the password is typed: it is in use, and not that there is no password",
        late == .busy([]) && watched.disk.name == "WATCHED", "\(String(describing: late)) \(watched.disk.partitions)")
    chmod("/dev/r" + watched.disk.partitions[0].bsd, 0o600)
    let watcher = open("/dev/r" + watched.disk.partitions[0].bsd, O_RDONLY)
    let question = folder + "/the password was asked for"
    setenv("SILIDISK_ASKED", question, 1)
    let answer = rename("ONE")
    unsetenv("SILIDISK_ASKED")
    check(
        "held by a program that only reads: it is in use, and the password is not asked for in vain",
        watcher >= 0 && answer == .busy([]) && !FileManager.default.fileExists(atPath: question) && watched.disk.name == "WATCHED" && !watched.disk.partitions[0].mounts.isEmpty,
        "\(watcher) \(String(describing: answer)) \(watched.disk.partitions)")
    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { close(watcher) }
    let after = rename("TWO")
    check("and when the program lets it go, the app goes on", after == nil && watched.disk.name == "TWO", "\(String(describing: after)) \(watched.disk.partitions)")

    let set = [Image(folder, "300m"), Image(folder, "300m")]
    run("/usr/sbin/diskutil", "appleRAID", "create", "concat", "RAIDSET", "ExFAT", set[0].bsd, set[1].bsd)
    for i in set {
        check(
            "a part of a RAID set: neither empty nor without a warning",
            i.disk.partitions.allSatisfy { $0.used == nil && $0.format == .raid }, "\(i.disk.partitions)")
    }
    if let uuid = run("/usr/sbin/diskutil", "appleRAID", "list").out.firstMatch(of: #/RAIDSET[\s\S]*?Unique ID: +([0-9A-F-]+)/#) {
        run("/usr/sbin/diskutil", "appleRAID", "delete", String(uuid.output.1))
    }
    check(
        "no password: an empty exFAT disk stays",
        attempt(small, .windows, "KINO", refusing) == .password && small.disk.partitions[0].format == .exFAT && small.disk.name == "KINO"
            && !small.disk.partitions[0].mounts.isEmpty)
    // As macOS itself does now and then, to look what is on a disk. diskutil says only that it has failed.
    let look = open("/dev/r" + small.disk.partitions[0].bsd, O_RDONLY)
    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { close(look) }
    var ejects: Error?
    do { try eject(small.disk) } catch { ejects = error }
    check("somebody has held the disk for a second: it is ejected all the same", look >= 0 && ejects == nil && small.connected == nil, "\(look) \(String(describing: ejects))")

    let locked = Image(folder, "200m")
    _ = attempt(locked, .both, "LOCKED")
    locked.detach()
    locked.attach(["-readonly"])
    let d = locked.disk
    trouble = nil
    do { try performInChecks(.erase(.tv, "KINO"), d, tools: ownTools, images: true) } catch { trouble = error as? Trouble }
    check("write-protected", !d.writable && trouble == .readOnly, "\(String(describing: trouble))")

    // At every step; the last ones may be over before the image is gone, and the window looks for the disk again itself.
    // More than once diskutil itself waited for ever here (seen 24.12.2026).
    let steps = [
        L("Closing the disk"), L("Creating the partition table"), L("Waiting for the new partition"), L("Creating \("exFAT")"),
        L("Connecting the disk"),
    ]
    let results = Results()
    DispatchQueue.concurrentPerform(iterations: steps.count) { n in
        let pulled = Image(folder, "1g")
        precondition(!pulled.keepers.isEmpty, "nobody to stop")
        let start = Date()
        let t = attempt(pulled, .both, "KINO", ownTools) { if $0 == steps[n] { pulled.pull() } }
        // On a slow Mac the disk is still in the list when diskutil has failed already, or the work is over before the image is gone:
        // the window looks for the disk again itself. A disk that is there has to be what was asked for.
        let failed = if case .failed = t { n > 0 } else { false }
        let done = t == nil && pulled.connected.map { $0.partitions.first?.format == .exFAT } != false
        results.add("\(steps[n]): \(t.map { "\($0)" } ?? "done"), \(Int(Date().timeIntervalSince(start))) s", t == .lost || failed || done)
    }
    results.all.forEach { print("        \($0.0)") }
    check("taken out in the middle", results.all.count == steps.count && results.all.allSatisfy(\.1), "\(results.all)")
    let swapped = Image(folder, "1g")
    trouble = attempt(
        swapped, .windows, "KINO",
        Tools(open: {
            let fd = try ownTools.open($0)
            swapped.pull()
            sleep(1)
            return fd
        }))
    check("taken out while the password is typed", trouble == .lost, "\(String(describing: trouble))")
    let sectors = Image(folder, "200m", ["-blocksize", "4096"])
    check(
        "NTFS on sectors of 4096 bytes: refused, the disk is as it was",
        sectors.disk.sector == 4096 && attempt(sectors, .windows) == .unsuitable && sectors.disk.partitions[0].format == nil)
    check("exFAT on sectors of 4096 bytes", attempt(sectors, .both) == nil && sectors.disk.partitions[0].format == .exFAT)
}

/// Taken out, and another disk is connected while the service behind diskutil still works by the number.
private func checkReplaced(_ folder: String) {
    print("Another disk instead")
    let (table, last) = (L("Creating the partition table"), L("Connecting the disk"))
    for (step, later) in [(L("Closing the disk"), UInt32(1)), (table, 1), (table, 3), (L("Waiting for the new partition"), 1), (L("Creating \("exFAT")"), 1), (last, 1)] {
        let (first, second) = (Image(folder, "1g"), Image(folder, "1g"))
        first.layout("MBR", "ExFAT", "FIRST", "R")
        second.layout("MBR", "ExFAT", "SECOND", "R")
        save("film", rootOf(second) + "/film.txt")
        second.detach()
        precondition(!first.keepers.isEmpty, "nobody to stop")
        let number = first.bsd
        var there = false
        let start = Date()
        let trouble = attempt(first, .both, "KINO", ownTools) {
            guard $0 == step, !there else { return }
            there = true
            first.pull()
            sleep(later)
            second.attach([])
        }
        let time = Int(Date().timeIntervalSince(start))
        sleep(3)  // the service may still be at it
        run("/usr/sbin/diskutil", "mountDisk", second.bsd)
        let whole = second.disk.partitions.first?.label == "SECOND" && (try? String(contentsOfFile: rootOf(second) + "/film.txt", encoding: .utf8)) == "film"
        // At the last step the work may have been over by then.
        let told = trouble == .lost || step == last && trouble == nil
        check(
            "«\(step)», \(later) s later: the other disk has another number and stays as it was", there && whole && number != second.bsd && told && time < 30,
            "\(number) \(second.bsd) \(there) \(whole) \(String(describing: trouble)) \(time) s")
    }
}

private func checkWindowAndEvents(_ folder: String) {
    print("The window and the events, no window on the screen")
    // Images of other programs come and go at the same time, so the own ones have a size nobody else would choose.
    let mine = { readDisks().filter { $0.image && $0.size == 1234 << 20 } }
    var seen: [Disk] = []
    let work = Work(
        open: { _, done in done(true) },
        eject: { d, done in
            var trouble: Trouble?
            do { try eject(d) } catch { trouble = error as? Trouble }
            done(trouble, mine())
        },
        change: { d, job, _, said, done in
            DispatchQueue.global().async {
                var trouble: Trouble?
                do {
                    try performInChecks(job, d, said: { s in DispatchQueue.main.async { said(s) } }, tools: ownTools, images: true)
                } catch { trouble = error as? Trouble }
                let now = mine()
                DispatchQueue.main.async { done(trouble, now) }
            }
        }, holders: holders,
        keep: { d, job, stop, _, moved, done in
            DispatchQueue.global().async {
                var why: Error?
                do {
                    try performKeepingInChecks(
                        job, d, moved: { s, p in DispatchQueue.main.async { moved(s, p) } }, stop: stop, tools: ownTools,
                        home: URL(fileURLWithPath: folder + "/home"))
                } catch { why = error }
                let now = mine()
                DispatchQueue.main.async { done(why, now) }
            }
        }, back: { _, _, _, _ in }, waiting: { [] }, room: { 1 << 40 }, reveal: { _ in }, files: { _, _, _ in })
    let s = Stage("", [], work)
    _ = DiskWatcher(mine) {
        seen = $0
        s.browser.update(seen)
    }
    func until(_ good: () -> Bool) -> Bool {
        let end = Date() + 10
        while Date() < end {
            s.wait(0.1)
            if good() { return true }
        }
        return false
    }
    s.wait(1)
    check("no disks", s.texts.contains(L("Insert a flash drive or connect a disk")))
    let i = Image(folder, "1234m")
    check(
        "connected: the window shows it", until { s.texts.contains(L("The format is not recognised, there may be files on the disk")) },
        "\(s.texts)")
    check("the app itself does not show images", !realDisks().contains { $0.id == i.id } && i.connected != nil)
    s.press(L("Format Disk…"))
    s.press("\(Purpose.windows.title), NTFS")
    s.type("Кино")
    s.press(L("Next"))
    s.press(agreement(L("Untitled")))
    s.press(L("Erase Disk"))
    check(
        "erased by the buttons of the window", s.wait(for: L("The disk “\("Кино")” is ready")) && i.disk.partitions[0].format == .ntfs,
        "\(s.texts)")
    s.press(L("Done"))
    s.press(L("Format Disk…"))
    s.press(L("Next"))
    s.press(L("Keep the files"))
    s.press(agreement("Кино"))
    s.press(L("Erase Disk"))
    _ = s.wait(for: L("The disk “\("Кино")” is ready"))
    s.press(L("Done"))
    run("/usr/sbin/diskutil", "rename", i.disk.partitions[0].bsd, "NEW")
    check("renamed: the window shows it", until { s.texts.contains("NEW") }, "\(s.texts)")
    func film() -> String { (i.disk.partitions[0].mounts.first ?? "/nowhere") + "/film.txt" }
    try! "film".write(toFile: film(), atomically: false, encoding: .utf8)
    s.press(L("Format Disk…"))
    s.press("\(Purpose.tv.title), FAT32")
    s.press(L("Next"))
    s.press(L("Change Format"))
    check(
        "another format by the buttons of the window: the file is there",
        s.wait(for: L("The disk “\("NEW")” is ready")) && i.disk.partitions[0].format == .fat32
            && (try? String(contentsOfFile: film(), encoding: .utf8)) == "film", "\(s.texts)")
    s.press(L("Done"))
    i.layout("GPT", "ExFAT", "ONE", "300m", "APFS", "TWO", "R")
    check("divided: the window shows both partitions", until { s.texts.contains("ONE") && s.texts.contains("TWO") }, "\(s.texts)")
    s.press(L("Eject"))
    check("ejected by the button", s.wait(for: L("The disk “\("ONE")” can be disconnected")), "\(s.texts)")
    let j = Image(folder, "1234m")
    check("connected again", until { !seen.isEmpty })
    j.detach()
    check("taken out: the window shows it", until { s.texts.contains(L("Insert a flash drive or connect a disk")) }, "\(s.texts)")
}

/// The rules for names against diskutil: what the app lets through is accepted and kept, what it stops is refused or spoiled.
func checkNames(in folder: String) {
    let i = Image(folder, "200m")
    let names =
        [
            "KINO", "kino", "My Disk", "ELEVENCHARS", "TWELVECHARSX", "ФЛЕШКА", "ФЛЕШКАФЛЕШК", "ФЛЕШКАФЛЕШКА", "Ёжий", "Е\u{308}жии\u{306}",
            "ФИЛЬМЫ ЙЙЙЙ", "йййййййййййй", "😀😀😀😀😀", "😀😀😀😀😀😀", "É", "№1", " A ", "-A", "%A", ".", ".A", "A.", "1",
            String(repeating: "й", count: 127), String(repeating: "й", count: 128), String(repeating: "a", count: 255),
            String(repeating: "a", count: 256), "A\u{7F}B", "A\u{85}B", "A\u{200E}B", "A\u{202E}B", "👨‍👩‍👧",
        ] + "\"*+,./:;<=>?[\\]|'&()!#@~$%^{}`_-".map { "A\($0)B" }
    for p in [Purpose.both, .tv, .mac] {
        var wrong: [String] = []
        for typed in names {
            let name = p.diskName(typed)
            let done =
                (try? runDiskutil([
                    "eraseDisk", p == .both ? "ExFAT" : p == .tv ? "MS-DOS FAT32" : "APFS", name, p.gpt(0) ? "GPT" : "MBR", i.disk.bsd,
                ]) { _ in }) != nil
            let kept = done && i.disk.partitions[0].label.precomposedStringWithCanonicalMapping == name
            if kept != (p.nameProblem(typed) == nil) {
                wrong.append("«\(typed.prefix(20))» diskutil: \(kept), app: \(p.nameProblem(typed) ?? "yes")")
            }
        }
        check("\(p.format.name): \(names.count) names", wrong.isEmpty, wrong.joined(separator: "; "))
    }
}
