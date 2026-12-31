import CryptoKit
import Foundation

/// Another format with the files kept: real work on own images. What is on a disk is told here by other means than in the app.
/// The parts can go at the same time.
func checkKeep(_ folder: String, _ part: String) {
    let desk = Desk(home: URL(fileURLWithPath: folder + "/home"))
    switch part {
    case "keep": checkStay(folder, desk)
    case "refused": checkRefused(folder, desk)
    case "broken": checkBreaks(folder, desk)
    case "returns": checkReturns(folder, desk)
    default: checkOnePartition(folder, desk)
    }
}

private func checkStay(_ folder: String, _ desk: Desk) {
    print("Another format, the files stay")
    for (from, table, purpose) in [
        ("ExFAT", "MBR", Purpose.mac), ("ExFAT", "MBR", .tv), ("MS-DOS FAT32", "MBR", .both), ("APFS", "GPT", .both), ("APFS", "GPT", .tv),
        ("JHFS+", "GPT", .both), ("JHFS+", "GPT", .mac),
    ] {
        let i = Image(folder, "1g")
        i.layout(table, from, "OLD", "R")
        fill(rootOf(i))
        let files = openFiles()
        let modes = from == "JHFS+" && purpose == .mac  // the others keep no rights
        let was = told(rootOf(i), modes: modes)
        var steps: [KeepStep] = []
        var planted = false
        let start = Date()
        let trouble = desk.attempt(i, purpose) { step, part in
            if steps.last != step { steps.append(step) }
            // macOS puts such files on some Macs only, so here is one. Beside a folder: at a file macOS itself takes it away with `rename`;
            // and inside of another, whose date it changes when it goes.
            if step == .back, purpose != .mac, !planted, access(rootOf(i) + "/Папка/Ёжик и Йод", F_OK) == 0 {
                planted = FileManager.default.createFile(atPath: rootOf(i) + "/Папка/._Ёжик и Йод", contents: Data([0, 5, 0x16, 7, 0, 2, 0, 0] + [UInt8](repeating: 0, count: 18)))
            }
            // As if another copy of the app were opened now: it must not take the unfinished copy for something left behind.
            if step == .copy || step == .check { check("\(from): two copies of the app do not disturb each other", desk.kept.isEmpty && desk.left == 1, "\(desk.left)", quiet: true) }
        }
        let what = "\(from) → \(purpose.format.name)"
        check("\(what): done", trouble == nil && i.disk.partitions.first?.format == purpose.format, "\(String(describing: trouble))")
        let now = told(rootOf(i), modes: modes)
        check("\(what): every file, tag, link and date is there, \(was.count) of them, \(tenths(start)) s", was == now && was.count > 300, difference(was, now))
        check("\(what): all steps are told, nothing stays open or on this Mac", steps == KeepStep.allCases && openFiles() == files && desk.isEmpty, "\(steps) \(desk.left) \(openFiles()) instead of \(files)")
        let garbage = everyName(rootOf(i)).filter(isMadeByMac)
        check("\(what): there was a «._» file to throw away", planted == (purpose != .mac), quiet: true)
        check("\(what): no «._» files but those with tags", garbage.count == (purpose == .mac ? 0 : tagged), "\(garbage)")
    }

    // As full as the app agrees to; with a little more it refuses.
    for (from, purpose) in [("ExFAT", Purpose.mac), ("ExFAT", .tv), ("MS-DOS FAT32", .both)] {
        let i = Image(folder, "600m")
        i.layout("MBR", from, "FULL", "R")
        let size = i.disk.size
        var file: String { rootOf(i) + "/film.mov" }  // formatted again, it may be «FULL 1»
        close(open(file, O_CREAT | O_WRONLY, 0o644))
        let most = size - (purpose == .mac ? 64 << 20 : size / 50) - 100_000
        check("room for the large file", truncate(file, most) == 0, quiet: true)
        let trouble = desk.attempt(i, purpose)
        var s = stat()
        stat(rootOf(i) + "/film.mov", &s)
        check("\(from) → \(purpose.format.name): a disk as full as it may be", trouble == nil && s.st_size == most && desk.isEmpty, "\(String(describing: trouble)) \(s.st_size) of \(most)")
        desk.clear()
        guard purpose == .mac else { continue }
        // It would be found only after formatting that APFS itself needs more than on a large disk.
        i.byHand("MBR", from, "FULL", "R")
        close(open(file, O_CREAT | O_WRONLY, 0o644))
        check("room for a file a little larger", truncate(file, size - size / 50 - 100_000) == 0, quiet: true)
        let more = desk.attempt(i, purpose)
        check("\(from) → \(purpose.format.name): a little more, and it is refused before anything is written", { if case .noRoomThere = more as? KeepTrouble { true } else { false } }() && desk.isEmpty, "\(String(describing: more))")
        desk.clear()
    }
}

private func checkRefused(_ folder: String, _ desk: Desk) {
    print("What stands in the way: the disk stays as it was")
    func refused(_ what: String, _ i: Image, _ p: Purpose, tools: Tools = ownTools, stop: Stop = Stop(), moved: @escaping Moved = { _, _ in }, _ good: (Error?) -> Bool) {
        let was = told(rootOf(i))
        let trouble = desk.attempt(i, p, tools: tools, stop: stop, moved: moved)
        check(what, good(trouble) && told(rootOf(i)) == was && writable(i) && desk.isEmpty, "\(String(describing: trouble)) \(difference(was, told(rootOf(i))))")
    }
    let i = Image(folder, "6g")
    i.layout("GPT", "Case-sensitive APFS", "OLD", "R")
    var root: String { rootOf(i) }  // another disk with this name may make it «OLD 2» next time
    func one(_ what: String, _ name: String, _ why: Obstacle.Why, _ p: Purpose = .both, _ make: (String) -> Void) {
        make(root + "/" + name)
        refused(what, i, p) { obstacles($0) == [Obstacle(path: name, why: why)] }
        chmod(root + "/" + name, 0o755)
        try! FileManager.default.removeItem(atPath: root + "/" + name)
    }
    save("1", root + "/Aa.txt")
    save("2", root + "/aA.txt")
    refused("two names that become one", i, .both) { obstacles($0).map(\.path).sorted() == ["Aa.txt", "aA.txt"] && obstacles($0).allSatisfy { $0.why == .sameName } }
    unlink(root + "/aA.txt")
    one("a file that is not a file", "pipe", .special) { mkfifo($0, 0o600) }
    one("a file nobody may read", "secret.txt", .unreadable) { save("1", $0); chmod($0, 0) }
    one("a folder nobody may read", "closed", .unreadable) { mkdir($0, 0) }
    one("a file of 4 GB for FAT32", "film.mov", .tooLarge, .tv) { save("", $0); truncate($0, 4 << 30) }
    one("a tag on a file with a very long name", String(repeating: "я", count: 254), .attributes) { save("1", $0); tag($0, "1") }
    one("a tag on a file «._name»", "._alone", .attributes) { save("1", $0); tag($0, "1") }
    save("1", root + "/basket")
    one("a folder «._name» beside «name»", "._basket", .sameName) { mkdir($0, 0o755) }
    one("a folder too full for FAT32", "many", .tooMany, .tv) { path in
        mkdir(path, 0o755)
        for n in 0..<16_500 { close(open("\(path)/IMG_20250101_\(100_000 + n)_photo.jpg", O_CREAT | O_WRONLY, 0o644)) }
    }
    one("a short addition of a kind FAT does not take", "short.icn", .attributes) { path in
        FileManager.default.createFile(atPath: path, contents: Data("1".utf8))
        setxattr(path, XATTR_RESOURCEFORK_NAME, "100 bytes at most", 17, 0, 0)
    }
    one("more attributes than FAT takes", "tags.txt", .attributes) { path in
        FileManager.default.createFile(atPath: path, contents: Data("1".utf8))
        for n in 0..<300 { setxattr(path, "test.\(n)", "1", 1, 0, 0) }
    }
    // Large and small letters differ, but for the new format it is the file with the attributes of the first one.
    FileManager.default.createFile(atPath: root + "/IMG_1.jpg", contents: Data("photo".utf8))
    tag(root + "/IMG_1.jpg", "1")
    one("a file «._NAME» beside a tagged «name»", "._IMG_1.JPG", .sameName) { FileManager.default.createFile(atPath: $0, contents: Data("text".utf8)) }
    unlink(root + "/IMG_1.jpg")
    var tight = ownTools
    tight.free = { 1 << 30 }
    refused("no room on this Mac", i, .both, tools: tight) { if case .noRoomHere(let n) = $0 as? KeepTrouble { n > 0 } else { false } }
    let toGo = Image(folder, "300m")
    toGo.layout("MBR", "FAT32", "NO NAME", "R")
    save("the program that opens it", rootOf(toGo) + "/BitLockerToGo.exe")
    refused("locked with BitLocker, though it looks like FAT32", toGo, .both) { $0 as? KeepTrouble == .bitLocker }
    var secret = ownTools
    secret.encrypted = { _ in true }
    refused("a disk locked with a password", i, .both, tools: secret) { $0 as? KeepTrouble == .encrypted }
    var backups = ownTools
    backups.snapshots = { _ in 1 }
    refused("a disk with snapshots", i, .both, tools: backups) { $0 as? KeepTrouble == .snapshots }
    var broken = ownTools
    broken.diskutil = { arguments, line in
        if arguments.prefix(2) == ["mount", "readOnly"] { throw Trouble.failed(-69842) }
        try runDiskutil(arguments, line)
    }
    refused("macOS does not connect the disk for reading: it is not said that files are lost", i, .both, tools: broken) { $0 as? Trouble == .unchanged(-69842) }
    var careless = ownTools
    careless.diskutil = { arguments, line in try runDiskutil(arguments.filter { $0 != "readOnly" }, line) }
    refused("macOS connects the disk for writing, though it was asked not to", i, .both, tools: careless) { $0 as? Trouble == .unchanged(nil) }
    refused("somebody has connected the disk for writing meanwhile", i, .both, moved: at(.check) {
        run("/usr/sbin/diskutil", "unmount", i.disk.partitions[0].volumes[0])
        run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].volumes[0])
    }) { $0 as? Trouble == .changed }
    let (ours, twin) = (Image(folder, "300m"), Image(folder, "100m"))
    ours.layout("GPT", "APFS", twinName, "R")
    FileManager.default.createFile(atPath: rootOf(ours) + "/a.txt", contents: Data("1".utf8))
    let (place, volume) = (rootOf(ours), ours.disk.partitions[0].volumes[0])
    insist("unmount", volume)
    twin.layout("MBR", "ExFAT", twinName, "R")
    insist("unmountDisk", twin.bsd)
    insist("mount", volume)
    var taken = false
    let answer = desk.attempt(ours, .both, moved: at(.check) {
        insist("unmount", volume)
        insist("mount", "readOnly", twin.disk.partitions[0].bsd)
        insist("mount", volume)
        taken = rootOf(twin) == place && (try? isReadOnly(place)) == true && rootOf(ours) != "/nowhere"
        FileManager.default.createFile(atPath: rootOf(ours) + "/new.txt", contents: Data("new".utf8))
    })
    check("the place of the disk is taken by another one with the same name", taken, "\(place) \(rootOf(ours)) \(rootOf(twin))")
    check(
        "it is seen that this is not the same disk any more: a new file stays",
        answer as? Trouble == .changed && FileManager.default.contents(atPath: rootOf(ours) + "/new.txt") == Data("new".utf8) && desk.isEmpty,
        "\(String(describing: answer)) \(rootOf(ours))")
    var refusing = ownTools
    var asked = 0
    refusing.diskutil = { arguments, line in
        guard arguments[0] == "eraseDisk" else { return try runDiskutil(arguments, line) }
        asked += 1
        run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].volumes.first ?? i.disk.partitions[0].bsd)
        FileManager.default.createFile(atPath: rootOf(i) + "/new.txt", contents: Data("new".utf8))
        throw Trouble.failed(-69877)
    }
    let why = desk.attempt(i, .both, tools: refusing)
    check(
        "connected again with a new file while diskutil refused: the file stays",
        why as? Trouble == .busy([]) && asked == 1 && FileManager.default.contents(atPath: rootOf(i) + "/new.txt") == Data("new".utf8) && desk.isEmpty,
        "\(String(describing: why)) \(asked)")
    unlink(rootOf(i) + "/new.txt")
    refused("the copy has changed before the disk is formatted", i, .both, moved: at(.check) { flip(desk.copied("Aa.txt"), 0) }) { $0 as? KeepTrouble == .badCopy }
    for step in [KeepStep.list, .copy, .check, .format] {
        let stop = Stop()
        refused("stopped at «\(step)»", i, .tv, stop: stop, moved: at(step) { stop.ask() }) { $0 as? KeepTrouble == .stopped }
    }
    // The kind that is not shown to the person.
    let second = "Data \(getpid())"
    run("/usr/sbin/diskutil", "apfs", "addVolume", i.disk.partitions[0].container, "APFS", second, "-role", "D")
    run("/usr/sbin/diskutil", "unmount", second)
    check("a second volume, though it is not connected: the files are not promised to stay", i.disk.partitions[0].mounted.count == 1 && i.disk.partitions[0].mounts.count == 1 && i.disk.partitions[0].everything == 2 && Job.erase(.both, "NEW").source(i.disk) == nil, "\(i.disk.partitions)")

    let crowded = Image(folder, "300m")
    crowded.layout("GPT", "APFS", "OLD", "R")
    let there = rootOf(crowded)
    for n in 0..<9500 {
        let fd = open(there + "/\(n)", O_CREAT | O_WRONLY, 0o644)
        Darwin.write(fd, "x", 1)
        close(fd)
    }
    refused("small files that will not fit in large blocks", crowded, .both) { if case .noRoomThere(let n) = $0 as? KeepTrouble { n > 0 } else { false } }

    // What exFAT takes and a Mac does not. It is found when the copy is made, and the file is named.
    let odd = Image(folder, "300m")
    odd.layout("MBR", "ExFAT", "OLD", "R")
    let name = "\u{D7FF} папка"
    mkdir(rootOf(odd) + "/" + name, 0o755)
    FileManager.default.createFile(atPath: rootOf(odd) + "/" + name + "/inside.txt", contents: Data("1".utf8))
    refused("a name this Mac does not take", odd, .mac) { obstacles($0) == [Obstacle(path: name, why: .name)] }
    run("/bin/rm", "-r", rootOf(odd) + "/" + name)
    mkdir(rootOf(odd) + "/with an icon", 0o755)
    let fork = [UInt8](repeating: 7, count: 300)
    check("a folder has a fork on exFAT", setxattr(rootOf(odd) + "/with an icon", XATTR_RESOURCEFORK_NAME, fork, 300, 0, 0) == 0, quiet: true)
    refused("a folder with an addition this Mac does not take", odd, .tv) { obstacles($0) == [Obstacle(path: "with an icon", why: .attributes)] }
}
// MARK: NTFS

private struct Made: Decodable { var why: String, sum: String?, streams: [String: String]? }

/// The disks Checks/ntfs.py has made on Windows. macOS shows some files there wrong and says nothing about it.
func checkNTFS(_ folder: String) {
    guard let from = ProcessInfo.processInfo.environment["SILIDISK_NTFS"] else { return check("SILIDISK_NTFS: the folder with disks from Windows", false) }
    let home = URL(fileURLWithPath: folder + "/home")
    func disk(_ name: String) -> (Image, [String: Made]) {
        let i = Image(folder, copyOf: "\(from)/\(name).vhd")
        run("/usr/sbin/diskutil", "mountDisk", i.bsd)
        for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        let made = try! JSONDecoder().decode([String: Made].self, from: Data(contentsOf: URL(fileURLWithPath: "\(from)/\(name).json")))
        return (i, made)
    }
    func sum(_ file: String) -> String { run("/usr/bin/shasum", "-a", "256", file).out.split(separator: " ").first.map(String.init) ?? "" }
    func plain(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    print("A disk from Windows")
    for purpose in [Purpose.both, .mac] {
        let (i, made) = disk("clean")
        var trouble: Error?
        do { try performKeepingInChecks(.erase(purpose, "NEW"), i.disk, tools: ownTools, home: home) } catch { trouble = error }
        let root = i.disk.partitions[0].mounts.first ?? "/nowhere"
        check("NTFS → \(purpose.format.name): done", trouble == nil && i.disk.partitions[0].format == purpose.format, "\(String(describing: trouble))")
        let wrong = made.filter { path, m in
            sum(root + "/" + path) != m.sum
                || m.streams!.contains { name, value in run("/usr/bin/xattr", "-p", name, root + "/" + path).out != value + "\n" }
        }
        check("NTFS → \(purpose.format.name): what Windows wrote is there, \(made.count) files", made.count > 70 && wrong.isEmpty, "\(wrong.keys.sorted().prefix(5))")
        let there = Set(everyFile(root).map(plain))
        let extra = there.subtracting(made.keys.map(plain)).filter { !["Потоки/._файл.txt", "С Mac/._из другой программы.txt"].map(plain).contains($0) }
        check("NTFS → \(purpose.format.name): and nothing else", extra.isEmpty, "\(extra.sorted().prefix(5))")
    }

    let (untouched, _) = disk("clean")
    let desk = Desk(home: home)
    let was = sum(untouched.file)
    let died = desk.die(untouched, at: .format)
    let waiting = desk.kept.count
    let why = desk.back(untouched)
    run("/usr/sbin/diskutil", "unmountDisk", untouched.bsd)
    check("NTFS, killed right before formatting: all files are still there, and nothing more is needed", died && waiting == 1 && why == nil && desk.isEmpty && sum(untouched.file) == was, "\(died) \(waiting) \(String(describing: why)) \(desk.left)")
    desk.clear()

    let (i, made) = disk("hard")
    checkPacked(i.disk.partitions[0].mounts.first ?? "/nowhere")
    let before = sum(i.file)
    var found: [Obstacle] = []
    var count = 0
    var silent = ownTools
    silent.openToRead = { _ in throw Trouble.password }
    do { try performKeepingInChecks(.erase(.both, "NEW"), i.disk, tools: silent, home: home) } catch {
        check("no password: it is not said that anything has been erased", error as? Trouble == .noAccess && !(i.disk.partitions[0].mounts.isEmpty), "\(error)")
    }
    do { try performKeepingInChecks(.erase(.both, "NEW"), i.disk, tools: ownTools, home: home) } catch {
        if case .obstacles(let all, let n) = error as? KeepTrouble { (found, count) = (all, n) }
    }
    let deep = found.filter { $0.why == .tooDeep }
    let told = Dictionary(found.filter { $0.why != .tooDeep }.map { (plain($0.path), "\($0.why)") }) { a, _ in a }
    let expected = Dictionary(made.filter { !$0.value.why.isEmpty }.map { (plain($0.key), $0.value.why) }) { a, _ in a }
    check("every file that would be lost is named, \(expected.count) of them, and the reason is right", told == expected && count == found.count, difference(expected, told))
    check("a path that is too long is named once", deep.count == 1 && deep[0].path.hasPrefix("Глубоко/"), "\(deep.map(\.path.count))")
    run("/usr/sbin/diskutil", "unmountDisk", i.bsd)
    check("not a byte of the disk has changed", sum(i.file) == before)
    check("nothing is left on this Mac", ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []).isEmpty)
}

private func everyFile(_ root: String) -> [String] {
    autoreleasepool {
        run("/usr/bin/find", root, "-type", "f").out.split(separator: "\n").map { String($0.dropFirst(root.count + 1)) }.filter {
            !$0.hasPrefix(".fseventsd") && !$0.hasPrefix(".Spotlight") && !$0.hasPrefix(".Trashes")
        }
    }
}
