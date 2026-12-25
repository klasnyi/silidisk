import Foundation

func checkBreaks(_ folder: String, _ desk: Desk) {
    print("Killed, taken out, broken")
    let i = Image(folder, "1g")
    i.layout("MBR", "ExFAT", "OLD", "R")
    fill(rootOf(i))
    let was = told(rootOf(i))
    for step in KeepStep.allCases {
        let d = i.disk
        for bsd in [d.bsd] + d.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["keep-and-die", d.bsd, desk.home.path, "\(step.rawValue)"]
        try! child.run()
        child.waitUntilExit()
        let died = child.terminationReason == .uncaughtSignal
        run("/usr/sbin/diskutil", "mountDisk", d.bsd)
        let waiting = desk.kept.count
        let expected = step.rawValue < KeepStep.format.rawValue ? 0 : 1
        let trouble = waiting == 0 ? nil : desk.back(i)
        let now = told(rootOf(i))
        check(
            "killed at «\(step)»: \(expected == 0 ? "the disk has not been touched" : "the files are returned later")",
            died && waiting == expected && trouble == nil && now == was && (waiting == 0 || writable(i)) && desk.isEmpty,
            "\(died) \(waiting) \(String(describing: trouble)) \(desk.left) \(difference(was, now))")
        desk.clear()
    }

    var trouble = desk.attempt(i, .mac, moved: at(.back, 0.3) { i.pull() })
    check("taken out while the files go back: they are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    i.attach([])
    run("/usr/sbin/diskutil", "mountDisk", i.bsd)
    var why = desk.back(i)
    check("connected again: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")

    // diskutil fails, and there is really nothing on the disk after it.
    var failing = ownTools
    failing.diskutil = { arguments, line in
        guard arguments[0] == "eraseDisk" else { return try runDiskutil(arguments, line) }
        line("Creating the partition map")
        try runDiskutil(["partitionDisk", arguments.last!, "1", "MBR", "free", "none", "R"]) { _ in }
        throw Trouble.failed(-69832)
    }
    trouble = desk.attempt(i, .both, tools: failing)
    check("macOS fails in the middle of formatting: the files are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    check("there is nowhere to return them yet: it is said so", desk.back(i) == .notFormatted && desk.kept.count == 1)
    try! performInChecks(.erase(.windows, "NTFS"), i.disk, tools: ownTools, images: true)
    check("formatted by hand to NTFS: there is still nowhere", i.disk.partitions[0].format == .ntfs && desk.back(i) == .notFormatted && desk.kept.count == 1)
    run("/usr/sbin/diskutil", "partitionDisk", i.disk.bsd, "2", "MBR", "ExFAT", "SMALL", "6m", "free", "none", "R")
    check("formatted by hand, but too small: it is said that there is no room", desk.back(i) == .noRoom && desk.kept.count == 1, "\(i.disk.partitions)")
    run("/usr/sbin/diskutil", "eraseDisk", "ExFAT", "AGAIN", "MBR", i.disk.bsd)
    why = desk.back(i)
    check("formatted by hand: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")

    var strange = ownTools
    strange.diskutil = { arguments, line in
        if arguments[0] == "eraseDisk" { throw POSIXError(.EPIPE) }
        try runDiskutil(arguments, line)
    }
    trouble = desk.attempt(i, .tv, tools: strange)
    check("nobody knows how formatting has ended: the copy stays", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    why = desk.back(i)
    check("all files are still on the disk: nothing more is needed", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
}

func checkReturns(_ folder: String, _ desk: Desk) {
    print("What is wrong is noticed")
    let i = Image(folder, "1g")
    i.layout("MBR", "ExFAT", "OLD", "R")
    fill(rootOf(i))
    save("as it was", rootOf(i) + "/.DS_Store")
    /// Without the file of Finder: macOS itself throws it away when a disk is connected again (seen 25.12.2026).
    func files() -> [String: String] { told(rootOf(i)).filter { $0.key != ".DS_Store" } }
    /// While the files are not back the disk has the mark of the app.
    func some(_ but: String...) -> Bool { files().filter { !$0.key.hasPrefix(".silidisk-") && !but.contains($0.key) } == was.filter { !but.contains($0.key) } }
    let was = files()
    let bad = "Папка/12.bin"
    func whole() -> Bool { files() == was && desk.isEmpty }

    var trouble = desk.attempt(i, .both, moved: at(.back, 0.5) { save("Finder was here", rootOf(i) + "/.DS_Store") })
    check("Finder has opened the disk meanwhile: it is no trouble", trouble == nil && whole(), "\(String(describing: trouble))")

    trouble = desk.attempt(i, .both, moved: at(.last) { setxattr(rootOf(i) + "/🎉.txt", "com.apple.lastuseddate#PS", "0123456789abcdef", 16, 0, 0) })
    check("somebody has opened a file meanwhile: it is no trouble", trouble == nil && whole(), "\(String(describing: trouble))")

    trouble = desk.attempt(i, .both, moved: at(.last) { flip(rootOf(i) + "/" + bad) })
    check("a byte has changed on the new disk: the file is named, the copy stays", problem(trouble) == .changed(bad) && desk.kept.count == 1, "\(String(describing: trouble))")
    unlink(rootOf(i) + "/" + bad)
    check("the bad file is removed: all is well", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.back, 1e-12) { save("чужой", rootOf(i) + "/фото.bin") })
    check("somebody's other file with this name: it is named and not written over", problem(trouble) == .changed("фото.bin") && (try? String(contentsOfFile: rootOf(i) + "/фото.bin", encoding: .utf8)) == "чужой", "\(String(describing: trouble))")
    check("the other files are on the disk all the same", some("фото.bin"), difference(was, files()))
    unlink(rootOf(i) + "/фото.bin")
    check("it is taken away: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.format) { flip(desk.copied(bad)) })
    check("a byte has changed on this Mac: the file is named, the copy stays, the others are on the disk", problem(trouble) == .damaged(bad) && desk.kept.count == 1 && some(bad), "\(String(describing: trouble)) \(difference(was, files()))")
    flip(desk.copied(bad))
    let other = "Папка/13.bin"
    try! FileManager.default.moveItem(atPath: desk.copied(other), toPath: folder + "/aside")
    unlink(rootOf(i) + "/" + other)
    check("a file of the copy cannot be read: it is named, the others are on the disk", desk.back(i) == .damaged(other) && some(other, "Папка"), difference(was, files()))
    try! FileManager.default.moveItem(atPath: folder + "/aside", toPath: desk.copied(other))
    unlink(rootOf(i) + "/" + bad)
    check("both are whole again: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    // Two cards in one reader have the same number, and in the root of both there is only this folder.
    let card = Image(folder, "1g")
    card.layout("MBR", "ExFAT", "CAMERA", "R")
    mkdir(rootOf(card) + "/DCIM", 0o755)
    save("mine", rootOf(card) + "/DCIM/IMG_1.jpg")
    trouble = desk.attempt(card, .tv, moved: at(.back, 0.5) { card.pull() })
    let another = Image(folder, "1g")
    another.layout("MBR", "ExFAT", "CAMERA", "R")
    mkdir(rootOf(another) + "/DCIM", 0o755)
    check("another card of the same kind, still empty: nothing is written to it", desk.back(another) == .stranger("DCIM") && Set(told(rootOf(another)).keys) == ["DCIM"], "\(told(rootOf(another)).keys)")
    save("theirs", rootOf(another) + "/DCIM/IMG_1.jpg")
    save("theirs", rootOf(another) + "/DCIM/IMG_2.jpg")
    let theirs = told(rootOf(another))
    check("another card with photos of the same names: nobody is told to take them away", desk.back(another) == .stranger("DCIM") && told(rootOf(another)) == theirs, "\(told(rootOf(another)).keys)")
    let note = desk.kept[0].folder.appending(path: "about.plist")
    let good = try! Data(contentsOf: note)
    try! Data("not a note".utf8).write(to: note)
    check("the note cannot be read: the only copy is not thrown away, and it is shown", desk.kept.count == 1 && !desk.kept[0].isReadable && !desk.isEmpty)
    try! good.write(to: note)
    card.attach([])
    run("/usr/sbin/diskutil", "mountDisk", card.bsd)
    check("the right card: its photo is back", desk.back(card) == nil && (try? String(contentsOfFile: rootOf(card) + "/DCIM/IMG_1.jpg", encoding: .utf8)) == "mine" && told(rootOf(card)).count == 2 && desk.isEmpty, "\(told(rootOf(card)))")

    let rest = desk.home.appending(path: UUID().uuidString)
    try! FileManager.default.createDirectory(at: rest.appending(path: "files"), withIntermediateDirectories: true)
    check("what is left of a copy without its note is not offered and goes away", desk.kept.isEmpty && desk.isEmpty)
    try! FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
    try! good.write(to: rest.appending(path: "about.plist"))
    check("the person has thrown the files away in Finder: they are not offered any more", desk.kept.isEmpty && desk.isEmpty)

    // Rights are kept only from a disk of a Mac to a disk of a Mac.
    let mac = Image(folder, "1g")
    mac.layout("GPT", "JHFS+", "OLD", "R")
    for name in ["closed", "locked"] {
        mkdir(rootOf(mac) + "/" + name, 0o755)
        for n in 1...3 { FileManager.default.createFile(atPath: rootOf(mac) + "/\(name)/\(n).txt", contents: Data("file \(n)".utf8)) }
    }
    chmod(rootOf(mac) + "/closed/3.txt", 0o400)
    chmod(rootOf(mac) + "/closed", 0o555)
    lchflags(rootOf(mac) + "/locked/3.txt", UInt32(UF_IMMUTABLE))
    lchflags(rootOf(mac) + "/locked", UInt32(UF_IMMUTABLE))
    func marks() -> [String] {
        ["closed", "closed/3.txt", "locked", "locked/3.txt"].map {
            var s = stat()
            lstat(rootOf(mac) + "/" + $0, &s)
            return "\($0) \(String(s.st_mode & 0o777, radix: 8)) \(s.st_flags & UInt32(UF_IMMUTABLE))"
        }
    }
    let (before, rights) = (told(rootOf(mac), modes: true), marks())
    trouble = desk.attempt(mac, .mac, moved: at(.format) { ["closed", "locked"].forEach { flip(desk.copied($0 + "/2.txt")) } })
    check("a damaged file in a closed folder is named", [.damaged("closed/2.txt"), .damaged("locked/2.txt")].contains(problem(trouble)) && marks() == rights, "\(String(describing: trouble)) \(marks())")
    ["closed", "locked"].forEach { flip(desk.copied($0 + "/2.txt")) }
    var why = desk.back(mac)
    check("it is whole again: it is back in the closed folder, and the rights are the same", why == nil && told(rootOf(mac), modes: true) == before && marks() == rights && desk.isEmpty, "\(String(describing: why)) \(marks()) \(difference(before, told(rootOf(mac), modes: true)))")

    trouble = desk.attempt(mac, .mac, moved: at(.back, 1e-12) { lchflags(rootOf(mac) + "/locked", UInt32(UF_IMMUTABLE)) })
    let there = Set(told(rootOf(mac)).keys)
    check("macOS does not let some files be written: the first one is named, the others are on the disk", problem(trouble) == .refused("locked/1.txt") && there.contains("closed/3.txt"), "\(String(describing: trouble)) \(there)")
    why = desk.back(mac)
    check("tried again: every file is back", why == nil && told(rootOf(mac), modes: true) == before && marks() == rights && desk.isEmpty, "\(String(describing: why)) \(marks())")
}

/// Started by the check to be killed in the middle.
func keepAndDie(_ bsd: String, _ home: String, _ step: Int) {
    try? performKeepingInChecks(
        .erase(.both, "NEW"), readDisks().first { $0.bsd == bsd && $0.image }!,
        moved: { s, part in if s.rawValue == step, part > 0.4 || [.list, .format].contains(s) || s == .last { kill(getpid(), SIGKILL) } },
        tools: ownTools, home: URL(fileURLWithPath: home))
}

/// One partition of two: whatever happens, its neighbour must not notice anything.
func checkOnePartition(_ folder: String, _ desk: Desk) {
    print("One partition of two")
    let i = Image(folder, "2g")
    i.layout("GPT", "ExFAT", "FIRST", "900m", "ExFAT", "SECOND", "R")
    fill(rootOf(i))
    fill(rootOf(i, 1))
    let was = (told(rootOf(i)), told(rootOf(i, 1)))
    func mine() -> Partition { i.disk.partitions.last! }
    func whole() -> Bool { told(rootOf(i)) == was.0 && told(rootOf(i, 1)) == was.1 && desk.isEmpty }
    func difference() -> String { "neighbour: \(Silidisk.difference(was.0, told(rootOf(i)))), mine: \(Silidisk.difference(was.1, told(rootOf(i, 1))))" }

    var trouble = desk.attempt(i, .format(mine(), .tv, "NEW"))
    check("another format: its files and those beside it are there", trouble == nil && i.disk.partitions.map(\.format) == [.exFAT, .fat32] && whole(), "\(String(describing: trouble)) \(difference())")

    trouble = desk.attempt(i, .format(mine(), .both, "NEW"), moved: at(.back, 0.3) { i.pull() })
    check("taken out while the files go back: they are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    i.attach([])
    run("/usr/sbin/diskutil", "mountDisk", i.bsd)
    var why = desk.back(i)
    check("connected again: every file is back", why == nil && whole(), "\(String(describing: why)) \(difference())")

    var failing = ownTools
    failing.diskutil = { arguments, line in
        guard arguments[0] == "eraseVolume" else { return try runDiskutil(arguments, line) }
        try runDiskutil(["eraseVolume", "free", "free", arguments.last!]) { _ in }
        throw Trouble.failed(-69832)
    }
    trouble = desk.attempt(i, .format(mine(), .tv, "NEW"), tools: failing)
    let gap = i.disk.gaps.first
    let gone = desk.kept.first?.room(on: i.disk)
    check("macOS fails and the partition is gone: the files are on this Mac, those beside it are there", problem(trouble) == .other && i.disk.partitions.count == 1 && told(rootOf(i)) == was.0, "\(String(describing: trouble))")
    check("the way back is a new partition in that place, and not the whole disk", gone?.target == gap.map { .gap($0) } && gone?.problem == nil, "\(String(describing: gone))")
    check("there is nowhere to return them yet, and the neighbour is not taken for the place", desk.back(i) == .notFormatted && told(rootOf(i)) == was.0)
    if let gap {
        do { try performInChecks(.create(gap, gap.size, .both, "AGAIN"), i.disk, tools: ownTools, images: true) } catch { check("a new partition", false, "\(error)") }
    }
    why = desk.back(i)
    check("there is a partition again: every file is back", why == nil && whole(), "\(String(describing: why)) \(difference())")

    // The partition is there, but nothing is on it.
    failing.diskutil = { arguments, line in
        guard arguments[0] == "eraseVolume" else { return try runDiskutil(arguments, line) }
        chmod("/dev/r" + arguments.last!, 0o600)
        let fd = open("/dev/r" + arguments.last!, O_RDWR)
        let zeros = [UInt8](repeating: 0, count: 4 << 20)
        check("the start of the partition is wiped", pwrite(fd, zeros, zeros.count, 0) == zeros.count, quiet: true)
        close(fd)
        throw Trouble.failed(-69832)
    }
    trouble = desk.attempt(i, .format(mine(), .tv, "NEW"), tools: failing)
    i.detach(force: true)
    i.attach([])
    run("/usr/sbin/diskutil", "mountDisk", i.bsd)
    let way = desk.kept.first?.room(on: i.disk)
    check("the partition is not recognised any more: it is the one to be formatted, and not the whole disk", problem(trouble) == .other && mine().format == nil && way?.target == .partition(mine()), "\(String(describing: trouble)) \(String(describing: way))")
    run("/usr/sbin/diskutil", "eraseVolume", "ExFAT", "AGAIN", mine().bsd)
    why = desk.back(i)
    check("formatted once more: every file is back", why == nil && whole(), "\(String(describing: why)) \(difference())")
    desk.clear()

    // A large card as cameras format it: the partition begins far from the start, and macOS does not say whether something is hidden there.
    run("/usr/sbin/diskutil", "partitionDisk", i.disk.bsd, "MBR", "ExFAT", "FIRST", "40m", "ExFAT", "CARD", "R")
    run("/usr/sbin/diskutil", "eraseVolume", "free", "free", i.disk.partitions[0].bsd)
    save("photo", rootOf(i) + "/IMG_1.jpg")
    let card = told(rootOf(i))
    var asked: [String] = []
    var tools = ownTools
    tools.openToRead = {
        asked.append($0)
        throw Trouble.password
    }
    trouble = desk.attempt(i, .tv, tools: tools)
    check("a card with a place before the partition: the table is read first; no password — nothing is changed", trouble as? Trouble == .noAccess && asked == ["/dev/r" + i.bsd] && told(rootOf(i)) == card && desk.isEmpty, "\(String(describing: trouble)) \(asked) \(desk.left) \(Silidisk.difference(card, told(rootOf(i))))")
    asked = []
    tools.openToRead = {
        asked.append($0)
        return try ownTools.openToRead($0)
    }
    trouble = desk.attempt(i, .tv, tools: tools)
    check("with the password its files stay", trouble == nil && asked.count == 1 && told(rootOf(i)) == card && mine().format == .fat32 && desk.isEmpty, "\(String(describing: trouble)) \(asked)")
}
