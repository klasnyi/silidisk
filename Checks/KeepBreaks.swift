import Foundation

func checkBreaks(_ folder: String, _ desk: Desk) {
    print("Killed, taken out, broken")
    let i = Image(folder, "1g")
    i.layout("MBR", "ExFAT", "OLD", "R")
    fill(rootOf(i))
    let was = told(rootOf(i))
    for step in KeepStep.allCases {
        let died = desk.die(i, at: step)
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
    i.attachAgain()
    var why = desk.back(i)
    check("connected again: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")

    let calm = i.disk
    var dying = ownTools
    dying.disks = { spoiled.isEmpty ? readDisks() : [] }
    trouble = desk.attempt(i, .tv, tools: dying, moved: at(.copy) { spoiled = Set((0..<300).map { rootOf(i) + "/Папка/\($0).bin" }) })
    spoiled = []
    check("the disk fails and is not there any more: it is said that it is gone, not that it is failing", trouble as? Trouble == .gone && desk.isEmpty, "\(String(describing: trouble))")
    trouble = desk.attempt(i, .tv, moved: at(.copy, 0.3) { i.pull() })
    check("taken out while the files are copied: it is said so, and not that the disk is failing", trouble as? Trouble == .gone && desk.isEmpty, "\(String(describing: trouble)) \(desk.left)")
    i.attachAgain()
    check("connected again: nothing has changed", i.disk.places == calm.places && told(rootOf(i)) == was)

    let stop = Stop()
    var (stopped, once) = (false, true)
    var held = ownTools
    held.diskutil = { arguments, line in
        if stopped, once, arguments[0] == "unmount" {
            once = false
            throw Trouble.busy([])
        }
        try runDiskutil(arguments, line)
    }
    trouble = desk.attempt(i, .tv, tools: held, stop: stop) { step, _ in
        if step == .check, !stopped {
            stopped = true
            stop.ask()
        }
    }
    check("stopped, and somebody looks at the disk at that moment: it can be written to again", trouble as? KeepTrouble == .stopped && !once && writable(i), "\(String(describing: trouble)) \(once)")

    // Another disk with the same name gets the same place at once.
    let beside = Image(folder, "1g")
    beside.layout("MBR", "ExFAT", twinName, "R")
    save("theirs", rootOf(beside) + "/theirs.txt")
    // The same names as on the disk of the person: a tag, and a file that looks like attributes.
    mkdir(rootOf(beside) + "/Папка", 0o755)
    tag(rootOf(beside) + "/Папка", "theirs")
    FileManager.default.createFile(atPath: rootOf(beside) + "/._один", contents: Data("theirs".utf8))
    let (theirs, there) = (told(rootOf(beside)), rootOf(beside))
    run("/usr/sbin/diskutil", "unmountDisk", beside.bsd)
    beside.detach()
    trouble = desk.attempt(i, .erase(.both, twinName), moved: at(.back, 0.3) {
        i.pull()
        beside.attach([])
        run("/usr/sbin/diskutil", "mountDisk", beside.bsd)
    })
    check("another disk in its place while the files go back: nothing is written to it", problem(trouble) == .other && rootOf(beside) == there && told(there) == theirs, "\(String(describing: trouble)) \(rootOf(beside)) \(there) \(difference(theirs, told(rootOf(beside))))")
    beside.detach(force: true)
    i.attachAgain()
    why = desk.kept.isEmpty ? .other : desk.back(i)
    check("the right one again: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
    desk.clear()

    // Nobody takes the disk out, it is only disconnected, and its place goes to the other one.
    var given = false
    trouble = desk.attempt(i, .erase(.both, twinName), moved: at(.back, 0.3) {
        insist("unmount", "force", i.disk.partitions[0].bsd)
        beside.attach([])
        insist("mountDisk", beside.bsd)
        given = rootOf(beside) == there
    })
    check("the place of the disk goes to another one while the files go back", given, "\(rootOf(beside)) \(there)")
    check("in its place, without being taken out: nothing on the other disk is changed", problem(trouble) == .other && told(rootOf(beside)) == theirs, "\(String(describing: trouble)) \(difference(theirs, told(rootOf(beside))))")
    beside.detach(force: true)
    why = desk.kept.isEmpty ? .other : desk.back(i)
    check("the right one is connected: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
    desk.clear()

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
    i.byHand("MBR", "ExFAT", "SMALL", "6m", "free", "none", "R")
    check("formatted by hand, but too small: it is said that there is no room", desk.back(i) == .noRoom && desk.kept.count == 1, "\(i.disk.partitions)")
    i.byHand("MBR", "ExFAT", "AGAIN", "R")
    why = desk.back(i)
    check("formatted by hand: every file is back", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")

    for (what, error) in [("nobody knows how formatting has ended", POSIXError(.EPIPE) as Error), ("macOS says only that it has failed", Trouble.failed(-69760))] {
        var strange = ownTools
        strange.diskutil = { arguments, line in
            if arguments[0] == "eraseDisk" { throw error }
            try runDiskutil(arguments, line)
        }
        trouble = desk.attempt(i, .tv, tools: strange)
        check("\(what): the copy stays", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
        why = desk.kept.isEmpty ? .other : desk.back(i)
        check("all files are still on the disk: nothing more is needed", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
    }

    // The copy is whole, and the disk may never be read again.
    for what in ["the copy is checked", "macOS is asked again", "the disk is waited for"] {
        var formatting = false
        var pulled = false
        // A slow Mac does not let it go at the first attempt.
        func pull() {
            guard !pulled else { return }
            pulled = (0..<20).contains { _ in
                i.detach(force: true)
                return i.connected == nil || usleep(300_000) != 0
            }
        }
        var unplugged = ownTools
        unplugged.diskutil = { arguments, line in
            if formatting, !pulled, what == "macOS is asked again", arguments[0] == "eraseDisk" { throw Trouble.failed(-69877) }
            if formatting, !pulled, what == "the disk is waited for", arguments[0] == "unmount" { throw Trouble.busy([]) }
            try runDiskutil(arguments, line)
        }
        unplugged.wait = {
            if formatting { pull() }
            usleep(100_000)
        }
        trouble = desk.attempt(i, .tv, tools: unplugged) { step, _ in
            if step == .check, what == "the copy is checked" { pull() }
            if step == .format { formatting = true }
        }
        check("taken out while \(what): the files are on this Mac", pulled && problem(trouble) == .other && desk.kept.count == 1, "\(pulled) \(String(describing: trouble)) \(desk.left)")
        i.attachAgain()
        why = desk.kept.isEmpty ? .other : desk.back(i)
        check("connected again: every file is there", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
        desk.clear()
    }
    var sick = ownTools
    var refused = false
    sick.diskutil = { arguments, line in
        refused = refused || arguments[0] == "eraseDisk"
        if refused { throw Trouble.busy([1]) }
        try runDiskutil(arguments, line)
    }
    sick.wait = {}
    trouble = desk.attempt(i, .tv, tools: sick)
    check("not formatted, and macOS does not connect it any more: the files are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    run("/usr/sbin/diskutil", "mountDisk", i.bsd)
    why = desk.kept.isEmpty ? .other : desk.back(i)
    check("connected by hand: every file is there", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why))")
    desk.clear()
    // Whoever has changed the disk meanwhile, the copy is the only one now, though a partition is in the same place and connected.
    let ends: [(String, () -> Void)] = [
        ("formatted by another program", { i.byHand("MBR", "ExFAT", "OLD", "R") }),
        ("one file is gone", {
            for word in ["unmount", "mount"] { run("/usr/sbin/diskutil", word, i.disk.partitions[0].bsd) }
            unlink(rootOf(i) + "/Папка/12.bin")
        }),
        ("one file is written anew", {
            for word in ["unmount", "mount"] { run("/usr/sbin/diskutil", word, i.disk.partitions[0].bsd) }
            save("another", rootOf(i) + "/Папка/12.bin")
        }),
    ]
    for (what, act) in ends {
        trouble = desk.attempt(i, .tv, moved: at(.check, 0, act))
        check("\(what) while the copy is checked: the files are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble)) \(desk.left)")
        i.byHand("MBR", "ExFAT", "OLD", "R")
        why = desk.kept.isEmpty ? .other : desk.back(i)
        check("the files are returned: every one is there", why == nil && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(rootOf(i))))")
        desk.clear()
    }

    for (what, arguments) in [("a partition", ["ExFAT", "NEW"]), ("a hidden partition", ["%C12A7328-F81F-11D2-BA4B-00A0C93EC93B%", "%noformat%"])] {
        let half = Image(folder, "1g")
        half.layout("GPT", "ExFAT", "OLD", "400m", "free", "none", "R")
        fill(rootOf(half))
        trouble = desk.attempt(half, .mac, moved: at(.check) { try? runDiskutil(["addPartition", half.bsd] + arguments + ["300m"]) { _ in } })
        check("\(what) made while the files were copied: it is not erased", trouble as? Trouble == .changed && half.disk.entries == 2 && desk.isEmpty, "\(String(describing: trouble)) \(half.disk.entries)")
    }
    let apple = Image(folder, "1g")
    apple.layout("GPT", "APFS", "OLD", "R")
    fill(rootOf(apple))
    trouble = desk.attempt(apple, .both, moved: at(.check) { try? runDiskutil(["apfs", "addVolume", apple.disk.partitions[0].container, "APFS", "NEW"]) { _ in } })
    check("a volume made while the files were copied: it is not erased", trouble as? Trouble == .changed && apple.disk.partitions[0].everything == 2 && desk.isEmpty, "\(String(describing: trouble)) \(apple.disk.partitions)")
    let pair = Image(folder, "1g")
    pair.layout("GPT", "ExFAT", "MINE", "400m", "ExFAT", "BESIDE", "R")
    save("mine", rootOf(pair) + "/mine.txt")
    save("beside", rootOf(pair, 1) + "/beside.txt")
    trouble = desk.attempt(pair, .format(pair.disk.partitions[0], .tv, "NEW"), moved: at(.check) { try? runDiskutil(["rename", pair.disk.partitions[1].bsd, "OTHER"]) { _ in } })
    check(
        "the partition beside got another name meanwhile: it is no trouble",
        trouble == nil && pair.disk.partitions.map(\.label) == ["NEW", "OTHER"] && (try? String(contentsOfFile: rootOf(pair) + "/mine.txt", encoding: .utf8)) == "mine"
            && (try? String(contentsOfFile: rootOf(pair, 1) + "/beside.txt", encoding: .utf8)) == "beside" && desk.isEmpty, "\(String(describing: trouble)) \(pair.disk.partitions.map(\.label))")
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
    check("Finder has opened the disk meanwhile: it is no trouble", trouble == nil && whole(), "\(String(describing: trouble)) \(desk.left) \(difference(was, files()))")

    trouble = desk.attempt(i, .both, moved: at(.last) { setxattr(rootOf(i) + "/🎉.txt", "com.apple.lastuseddate#PS", "0123456789abcdef", 16, 0, 0) })
    check("somebody has opened a file meanwhile: it is no trouble", trouble == nil && whole(), "\(String(describing: trouble))")

    trouble = desk.attempt(i, .both, moved: at(.last) { flip(rootOf(i) + "/" + bad) })
    check("a byte has changed on the new disk: the file is named, the copy stays", problem(trouble) == only(bad, .changed) && desk.kept.count == 1, "\(String(describing: trouble))")
    unlink(rootOf(i) + "/" + bad)
    check("the bad file is removed: all is well", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.back, 1e-12) { save("чужой", rootOf(i) + "/фото.bin") })
    check("somebody's other file with this name: it is named and not written over", problem(trouble) == only("фото.bin", .changed) && (try? String(contentsOfFile: rootOf(i) + "/фото.bin", encoding: .utf8)) == "чужой", "\(String(describing: trouble))")
    check("the other files are on the disk all the same", some("фото.bin"), difference(was, files()))
    unlink(rootOf(i) + "/фото.bin")
    check("it is taken away: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.back, 1e-12) { save("", rootOf(i) + "/фото.bin") })
    check("a name with nothing in it, as a disk pulled out leaves it: the file is put there", trouble == nil && whole(), "\(String(describing: trouble)) \(difference(was, files()))")

    // The work is interrupted, and a file that is back already gets a tag before the rest comes.
    trouble = desk.attempt(i, .both, moved: at(.back, 1e-12) { save("чужой", rootOf(i) + "/фото.bin") })
    unlink(rootOf(i) + "/фото.bin")
    let label = "com.apple.metadata:_kMDItemUserTags"
    setxattr(rootOf(i) + "/" + bad, label, "mine", 4, 0, XATTR_NOFOLLOW)
    setxattr(rootOf(i) + "/Папка", label, "mine", 4, 0, XATTR_NOFOLLOW)
    // The power went while macOS was writing this one: its end is zeros. Nor is that the work of a person.
    let (torn, plist) = ("Папка/7.bin", try! PropertyListSerialization.data(fromPropertyList: ["Важное\n6"], format: .binary, options: 0))
    let half = plist.prefix(20) + Data(count: plist.count - 20)
    func labelled(_ path: String) -> String? {
        var b = Data(count: 200)
        let n = b.withUnsafeMutableBytes { getxattr(rootOf(i) + "/" + path, label, $0.baseAddress, 200, 0, XATTR_NOFOLLOW) }
        return n < 0 ? nil : String(data: b.prefix(n), encoding: .utf8)
    }
    let isTorn = half.withUnsafeBytes { setxattr(rootOf(i) + "/" + torn, label, $0.baseAddress, half.count, 0, XATTR_NOFOLLOW) } == 0 && labelled(torn) != "метка 1"
    // And what lies in the fork of another one has come damaged: that is not the work of a person.
    let forked = "Папка/11.bin"
    func fork() -> Data? {
        var b = Data(count: 1 << 16)
        let n = b.withUnsafeMutableBytes { getxattr(rootOf(i) + "/" + forked, XATTR_RESOURCEFORK_NAME, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        return n < 0 ? nil : b.prefix(n)
    }
    let right = fork()
    // Longer than it was, too.
    let garbage = Data(repeating: 0x5A, count: 310_000)
    let isDamaged = garbage.withUnsafeBytes { setxattr(rootOf(i) + "/" + forked, XATTR_RESOURCEFORK_NAME, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) } == 0 && fork() != right
    let since = desk.back(i)
    check("a damaged fork is written anew", isDamaged && right?.isEmpty == false && fork() == right && getxattr(rootOf(i) + "/" + forked, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) == 300_000, "\(String(describing: right?.count)) \(String(describing: fork()?.count))")
    check("a tag torn by the power is written anew", isTorn && labelled(torn) == "метка 1", "\(isTorn) \(String(describing: labelled(torn)))")
    let tags = [bad, "Папка"].map { getxattr(rootOf(i) + "/" + $0, label, nil, 0, 0, XATTR_NOFOLLOW) }
    check("tags somebody has put there since stay, on a folder too, and all files are back", since == nil && tags == [4, 4] && desk.isEmpty, "\(String(describing: since)) \(tags)")
    // Without them the disk has to be what it was for all that follows, dates too.
    func both() -> [String] { [bad, "Папка"].map { rootOf(i) + "/" + $0 } }
    func times() -> [[timespec]] {
        both().map { p in
            var s = stat()
            lstat(p, &s)
            return [s.st_atimespec, s.st_mtimespec]
        }
    }
    func untag(_ dates: [[timespec]]) {
        let both = both()
        for p in both { removexattr(p, label, XATTR_NOFOLLOW) }
        for (p, d) in zip(both, dates) { utimensat(AT_FDCWD, p, d, AT_SYMLINK_NOFOLLOW) }
    }
    untag(times())
    check("the disk is what it was", whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.format) { flip(desk.copied(bad)) })
    check("a byte has changed on this Mac: the file is named, the copy stays, the others are on the disk", problem(trouble) == only(bad, .damaged) && desk.kept.count == 1 && some(bad), "\(String(describing: trouble)) \(difference(was, files()))")
    flip(desk.copied(bad))
    let other = "Папка/13.bin"
    try! FileManager.default.moveItem(atPath: desk.copied(other), toPath: folder + "/aside")
    unlink(rootOf(i) + "/" + other)
    check("a file of the copy cannot be read: it is named, the others are on the disk", desk.back(i) == only(other, .damaged) && some(other, "Папка"), difference(was, files()))
    try! FileManager.default.moveItem(atPath: folder + "/aside", toPath: desk.copied(other))
    unlink(rootOf(i) + "/" + bad)
    let tag = "com.apple.metadata:_kMDItemUserTags"
    removexattr(desk.copied("фото.bin"), tag, 0)
    unlink(rootOf(i) + "/фото.bin")
    check("a tag of the copy is lost: the file is named", desk.back(i) == only("фото.bin", .damaged) && some("фото.bin", "Папка"), difference(was, files()))
    setxattr(desk.copied("фото.bin"), tag, "метка 0", 12, 0, 0)
    check("all are whole again: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    // The app was killed right before formatting, and in Finder the person has given a file a tag.
    let stopped = desk.die(i, at: .format)
    for word in ["unmountDisk", "mountDisk"] { run("/usr/sbin/diskutil", word, i.disk.bsd) }
    let untouched = times()
    setxattr(rootOf(i) + "/" + bad, label, "mine", 4, 0, XATTR_NOFOLLOW)
    let same = desk.back(i)
    check("a new tag does not make it another disk, and the tag stays", stopped && same == nil && desk.isEmpty && labelled(bad) == "mine", "\(String(describing: same)) \(String(describing: labelled(bad)))")
    desk.clear()
    untag(untouched)
    check("the disk is what it was once more", whole(), difference(was, files()))

    // The app was killed right before formatting, and the person went on with the disk.
    let died = desk.die(i, at: .format)
    for word in ["unmountDisk", "mountDisk"] { run("/usr/sbin/diskutil", word, i.disk.bsd) }  // connected anew, for writing
    save("a newer text", rootOf(i) + "/Папка/20.bin")
    let newer = files()
    check("the disk has been used since: the newer file is named, nothing is written, the copy stays", died && desk.back(i) == .stranger("Папка/20.bin") && files() == newer && desk.kept.count == 1, difference(newer, files()))
    let lock = Lock(desk.kept[0].folder)
    check("another copy of the app is at work with the files: nothing is done", lock != nil && desk.kept.isEmpty)
    lock?.free()
    let kept = desk.kept[0]
    let held = Lock(kept.folder)
    do {
        try putBack(kept, i.disk, ownTools, true) { _, _ in }
        check("the return waits for the other copy of the app", false)
    } catch { check("the return waits for the other copy of the app", problem(error) == .other && access(kept.inside.path, F_OK) == 0) }
    held?.free()

    // A disk that was taken out in the middle: macOS knows the format and does not connect it for writing.
    i.byHand("MBR", "ExFAT", "AGAIN", "R")
    var closed = ownTools
    closed.diskutil = { arguments, line in try runDiskutil(arguments[0] == "mount" ? ["mount", "readOnly", arguments.last!] : arguments, line) }
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    check("macOS connects the disk only for reading: it is said so, and the disk stays connected", desk.back(i, closed) == .closed && rootOf(i) != "/nowhere")
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    run("/usr/sbin/diskutil", "mountDisk", i.disk.bsd)
    save("new", rootOf(i) + "/new.txt")
    check("the same with files that are not from here: they are spoken of first", { if case .stranger = desk.back(i, closed) { true } else { false } }() && rootOf(i) != "/nowhere")
    i.byHand("MBR", "ExFAT", "AGAIN", "R")
    closed.diskutil = { arguments, line in
        if arguments[0] == "mount" { throw Trouble.failed(-69842) }
        try runDiskutil(arguments, line)
    }
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    let start = Date()
    check("macOS does not connect it at all: it is said so, and not after a minute", desk.back(i, closed) == .closed && Date().timeIntervalSince(start) < 20, tenths(start))
    check("macOS connects it again: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    // Connected once more, the disk may be «NEW 1»: other checks have disks with this name as well.
    spoiled = Set(([""] + (1...20).map { " \($0)" }).map { "/Volumes/NEW\($0)/\(other)" })
    trouble = desk.attempt(i, .both)
    check("a place on the disk that cannot be read: the file is named, the others are checked", problem(trouble) == only(other, .changed) && some(), "\(String(describing: trouble))")
    check("tried again, it is named again", desk.back(i) == only(other, .changed))
    spoiled = []
    check("the disk reads it: all is well", desk.back(i) == nil && whole(), difference(was, files()))

    // macOS lets no disk go while the screen is locked: «busy» from loginwindow, here for twelve seconds, longer than the app waits otherwise.
    for step in [KeepStep.check, .last] {
        var (now, since) = (false, Date?.none)
        var (asked, place) = (0, KeepStep.list)  // how many times before that very step
        var away = ownTools
        away.screenIsLocked = { now && since.map { Date().timeIntervalSince($0) < 12 } != false }
        away.diskutil = { arguments, line in
            if arguments[0] == "unmount", away.screenIsLocked() {
                since = since ?? Date()
                if place == (step == .check ? .format : .back) { asked += 1 }
                throw Trouble.busy([])
            }
            try runDiskutil(arguments, line)
        }
        let locked = desk.attempt(i, .both, tools: away) { at, _ in
            place = at
            if at == (step == .check ? .check : .back) { now = true }
        }
        check("the screen is locked at «\(step)»: the work waits, does not ask macOS all the time, and is done", locked == nil && (1...3).contains(asked) && whole(), "\(String(describing: locked)) \(asked)")
        desk.clear()
    }

    var greedy = ownTools
    var last = false
    greedy.diskutil = { arguments, line in
        if last, arguments[0] == "unmount" { throw Trouble.busy([1]) }
        try runDiskutil(arguments, line)
    }
    greedy.wait = { if !last { usleep(100_000) } }
    trouble = desk.attempt(i, .both, tools: greedy, moved: { step, part in last = step == .back && part > 0.99 })
    check("a program does not let the disk go before the last look at the files: it is said so", problem(trouble) == .busy && some(), "\(String(describing: trouble))")
    check("it has let it go: all is well", desk.back(i) == nil && whole(), difference(was, files()))

    // Never formatted, this very disk with all its files, and damaged since.
    let still = desk.die(i, at: .format)
    var damaged = ownTools
    damaged.diskutil = { arguments, line in try runDiskutil(arguments[0] == "mount" ? ["mount", "readOnly", arguments.last!] : arguments, line) }
    check("all files are still on the disk, but macOS does not connect it for writing: the copy stays", still && desk.back(i, damaged) == .closed && desk.kept.count == 1)
    desk.clear()
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    run("/usr/sbin/diskutil", "mountDisk", i.disk.bsd)

    // Two cards in one reader have the same number, and in the root of both there is only this folder.
    let card = Image(folder, "1g")
    card.layout("MBR", "ExFAT", "CAMERA", "R")
    mkdir(rootOf(card) + "/DCIM", 0o755)
    save("mine", rootOf(card) + "/DCIM/IMG_1.jpg")
    trouble = desk.attempt(card, .tv, moved: at(.back, 0.5) { card.pull() })
    let another = Image(folder, "1g")
    another.layout("MBR", "ExFAT", "CAMERA", "R")
    mkdir(rootOf(another) + "/DCIM", 0o755)
    check("another card of the same kind, still empty: nothing is written to it", desk.back(another) == .stranger("DCIM/IMG_1.jpg") && Set(told(rootOf(another)).keys) == ["DCIM"], "\(told(rootOf(another)).keys)")
    save("theirs", rootOf(another) + "/DCIM/IMG_1.jpg")
    save("theirs", rootOf(another) + "/DCIM/IMG_2.jpg")
    let theirs = told(rootOf(another))
    check("another card with photos of the same names: nobody is told to take them away", desk.back(another) == .stranger("DCIM/IMG_1.jpg") && told(rootOf(another)) == theirs, "\(told(rootOf(another)).keys)")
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
    mac.layout("GPT", "APFS", "OLD", "R")
    let shut = desk.die(mac, at: .format)
    for word in ["unmountDisk", "mountDisk"] { run("/usr/sbin/diskutil", word, mac.disk.bsd) }
    chmod(rootOf(mac), 0)
    check("macOS does not let the app look at the disk: it is said so", shut && desk.back(mac) == .noPermission && desk.kept.count == 1)
    chmod(rootOf(mac), 0o755)
    desk.clear()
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
    // From before 1970, as scanned photos may have.
    let old = rootOf(mac) + "/1965.txt"
    FileManager.default.createFile(atPath: old, contents: Data("old".utf8))
    let then = [timespec(tv_sec: -150_000_001, tv_nsec: 250_000_000), timespec(tv_sec: -150_000_001, tv_nsec: 250_000_000)]
    utimensat(AT_FDCWD, old, then, 0)
    func date() -> [Int] {
        var s = stat()
        return lstat(rootOf(mac) + "/1965.txt", &s) == 0 ? [s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec] : []
    }
    check("the date is set", date() == [-150_000_001, 250_000_000], "\(date())", quiet: true)
    let (before, rights) = (told(rootOf(mac), modes: true), marks())
    trouble = desk.attempt(mac, .mac, moved: at(.format) { ["closed", "locked"].forEach { flip(desk.copied($0 + "/2.txt")) } })
    check("two damaged files in closed folders: both are named", problem(trouble) == .files(["locked/2.txt", "closed/2.txt"].map { Unreturned(path: $0, why: .damaged) }, 2) && marks() == rights, "\(String(describing: trouble)) \(marks())")
    ["closed", "locked"].forEach { flip(desk.copied($0 + "/2.txt")) }
    var why = desk.back(mac)
    check("it is whole again: it is back in the closed folder, and the rights are the same", why == nil && told(rootOf(mac), modes: true) == before && marks() == rights && date() == [-150_000_001, 250_000_000] && desk.isEmpty, "\(String(describing: why)) \(marks()) \(date()) \(difference(before, told(rootOf(mac), modes: true)))")

    trouble = desk.attempt(mac, .mac, moved: at(.back, 0.1) { lchflags(rootOf(mac) + "/locked", UInt32(UF_IMMUTABLE)) })
    let there = told(rootOf(mac)).filter { !$0.key.hasPrefix(".silidisk-") }
    check(
        "macOS does not let some files be written: each is named, the others are on the disk",
        problem(trouble) == .files((1...3).map { Unreturned(path: "locked/\($0).txt", why: .refused) }, 3) && there.keys.filter { $0.hasPrefix("closed/") }.count == 3 && !there.keys.contains { $0.hasPrefix("locked/") && !$0.hasSuffix("/.silidisk-part") },
        "\(String(describing: trouble)) \(there.keys)")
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
    i.attachAgain()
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
    i.attachAgain()
    let way = desk.kept.first?.room(on: i.disk)
    check("the partition is not recognised any more: it is the one to be formatted, and not the whole disk", problem(trouble) == .other && mine().format == nil && way?.target == .partition(mine()), "\(String(describing: trouble)) \(String(describing: way))")
    _ = (1...3).contains { _ in run("/usr/sbin/diskutil", "eraseVolume", "ExFAT", "AGAIN", mine().bsd).code == 0 }
    why = desk.back(i)
    check("formatted once more: every file is back", why == nil && whole(), "\(String(describing: why)) \(difference())")
    desk.clear()

    // A large card as cameras format it: the partition begins far from the start, and macOS does not say whether something is hidden there.
    i.byHand("MBR", "ExFAT", "FIRST", "40m", "ExFAT", "CARD", "R")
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
