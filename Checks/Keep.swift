import CryptoKit
import Foundation

/// Another format with the files kept: real work on own images. What is on a disk is told here by other means than in the app.
/// The parts can go at the same time.
func checkKeep(_ folder: String, _ part: String) {
    let desk = Desk(home: URL(fileURLWithPath: folder + "/home"))
    switch part {
    case "keep": checkStay(folder, desk)
    case "refused": checkRefused(folder, desk)
    default:
        checkBreaks(folder, desk)
        checkReturns(folder, desk)
    }
}

/// Where the copies of one part lie.
private struct Desk {
    let home: URL
    var left: Int { (try? FileManager.default.contentsOfDirectory(atPath: home.path))?.count ?? 0 }
    var kept: [Kept] { Kept.waiting(in: home) }
    /// What was not finished is thrown away aside, a moment later.
    var isEmpty: Bool { (0..<50).contains { _ in left == 0 || usleep(100_000) != 0 } }
    /// What one check has left must not spoil the next one.
    func clear() { kept.forEach { $0.remove() } }
    func copied(_ path: String) -> String { try! FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)[0].path + "/files/" + path }

    func attempt(_ i: Image, _ job: Job, tools: Tools = ownTools, stop: Stop = Stop(), moved: @escaping Moved = { _, _ in }) -> Error? {
        for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        return autoreleasepool {
            do {
                try performKeepingInChecks(job, i.disk, moved: moved, stop: stop, tools: tools, home: home)
                return nil
            } catch { return error }
        }
    }
    func attempt(_ i: Image, _ p: Purpose, tools: Tools = ownTools, stop: Stop = Stop(), moved: @escaping Moved = { _, _ in }) -> Error? {
        attempt(i, .erase(p, "NEW"), tools: tools, stop: stop, moved: moved)
    }
    func back(_ i: Image) -> KeepTrouble.Problem? {
        guard let k = kept.first else { return .other }
        do { try putBack(k, i.disk, ownTools, true) { _, _ in } } catch { return problem(error) }
        return nil
    }
}
private func problem(_ e: Error?) -> KeepTrouble.Problem? { if case .waiting(_, let p) = e as? KeepTrouble { p } else { nil } }
private func obstacles(_ e: Error?) -> [Obstacle] { if case .obstacles(let all, _) = e as? KeepTrouble { all } else { [] } }
private func mount(_ i: Image, _ n: Int = 0) -> String { i.disk.partitions.indices.contains(n) ? i.disk.partitions[n].mounts.first ?? "/nowhere" : "/nowhere" }
private func writable(_ i: Image) -> Bool {
    let f = mount(i) + "/probe"
    defer { unlink(f) }
    return FileManager.default.createFile(atPath: f, contents: nil)
}
private func write(_ text: String, _ path: String) { try! text.write(toFile: path, atomically: false, encoding: .utf8) }
/// It happens at this step, once.
private func at(_ step: KeepStep, _ from: Double = 0, _ act: @escaping () -> Void) -> Moved {
    var once = true
    return { s, part in
        guard s == step, part >= from, once else { return }
        once = false
        act()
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
        fill(mount(i))
        let files = openFiles()
        let modes = from == "JHFS+" && purpose == .mac  // the others keep no rights
        let was = told(mount(i), modes: modes)
        var steps: [KeepStep] = []
        let start = Date()
        let trouble = desk.attempt(i, purpose) { step, part in
            if steps.last != step { steps.append(step) }
            // As if another copy of the app were opened now: it must not take the unfinished copy for something left behind.
            if step == .copy || step == .check { check("\(from): two copies of the app do not disturb each other", desk.kept.isEmpty && desk.left == 1, "\(desk.left)", quiet: true) }
        }
        let what = "\(from) → \(purpose.format.name)"
        check("\(what): done", trouble == nil && i.disk.partitions.first?.format == purpose.format, "\(String(describing: trouble))")
        let now = told(mount(i), modes: modes)
        check("\(what): every file, tag, link and date is there, \(was.count) of them, \(tenths(start)) s", was == now && was.count > 300, difference(was, now))
        check("\(what): all steps are told, nothing stays open or on this Mac", steps == KeepStep.allCases && openFiles() == files && desk.isEmpty, "\(steps) \(desk.left) \(openFiles()) instead of \(files)")
        let garbage = everyName(mount(i)).filter(isMadeByMac)
        check("\(what): no «._» files but those with tags", garbage.count == (purpose == .mac ? 0 : tagged), "\(garbage)")
    }

    // One partition of two: its neighbour must not notice anything.
    let i = Image(folder, "2g")
    i.layout("MBR", "ExFAT", "FIRST", "900m", "ExFAT", "SECOND", "R")
    fill(mount(i))
    fill(mount(i, 1))
    let was = (told(mount(i)), told(mount(i, 1)))
    let trouble = desk.attempt(i, .format(i.disk.partitions[0], .tv, "NEW"))
    let formats = i.disk.partitions.map(\.format)
    check("one partition of two gets another format: its files and those beside it are there", trouble == nil && formats == [.fat32, .exFAT] && told(mount(i)) == was.0 && told(mount(i, 1)) == was.1, "\(String(describing: trouble)) \(formats) \(difference(was.0, told(mount(i)))) \(difference(was.1, told(mount(i, 1))))")
}

private func checkRefused(_ folder: String, _ desk: Desk) {
    print("What stands in the way: the disk stays as it was")
    func refused(_ what: String, _ i: Image, _ p: Purpose, tools: Tools = ownTools, stop: Stop = Stop(), moved: @escaping Moved = { _, _ in }, _ good: (Error?) -> Bool) {
        let was = told(mount(i))
        let trouble = desk.attempt(i, p, tools: tools, stop: stop, moved: moved)
        check(what, good(trouble) && told(mount(i)) == was && writable(i) && desk.isEmpty, "\(String(describing: trouble)) \(difference(was, told(mount(i))))")
    }
    let i = Image(folder, "6g")
    i.layout("GPT", "Case-sensitive APFS", "OLD", "R")
    var root: String { mount(i) }  // another disk with this name may make it «OLD 2» next time
    func one(_ what: String, _ name: String, _ why: Obstacle.Why, _ p: Purpose = .both, _ make: (String) -> Void) {
        make(root + "/" + name)
        refused(what, i, p) { obstacles($0) == [Obstacle(path: name, why: why)] }
        chmod(root + "/" + name, 0o755)
        try! FileManager.default.removeItem(atPath: root + "/" + name)
    }
    write("1", root + "/Aa.txt")
    write("2", root + "/aA.txt")
    refused("two names that become one", i, .both) { obstacles($0).map(\.path).sorted() == ["Aa.txt", "aA.txt"] && obstacles($0).allSatisfy { $0.why == .sameName } }
    unlink(root + "/aA.txt")
    one("a file that is not a file", "pipe", .special) { mkfifo($0, 0o600) }
    one("a file nobody may read", "secret.txt", .unreadable) { write("1", $0); chmod($0, 0) }
    one("a folder nobody may read", "closed", .unreadable) { mkdir($0, 0) }
    one("a file of 4 GB for FAT32", "film.mov", .tooLarge, .tv) { write("", $0); truncate($0, 4 << 30) }
    one("a tag on a file with a very long name", String(repeating: "я", count: 254), .attributes) { write("1", $0); tag($0, "1") }
    one("a tag on a file «._name»", "._alone", .attributes) { write("1", $0); tag($0, "1") }
    write("1", root + "/basket")
    one("a folder «._name» beside «name»", "._basket", .sameName) { mkdir($0, 0o755) }
    one("a folder too full for FAT32", "many", .tooMany, .tv) { path in
        mkdir(path, 0o755)
        for n in 0..<16_500 { close(open("\(path)/IMG_20250101_\(100_000 + n)_photo.jpg", O_CREAT | O_WRONLY, 0o644)) }
    }
    var tight = ownTools
    tight.free = { 1 << 30 }
    refused("no room on this Mac", i, .both, tools: tight) { if case .noRoomHere(let n) = $0 as? KeepTrouble { n > 0 } else { false } }
    var secret = ownTools
    secret.encrypted = { _ in true }
    refused("a disk locked with a password", i, .both, tools: secret) { $0 as? KeepTrouble == .encrypted }
    var broken = ownTools
    broken.diskutil = { arguments, line in
        if arguments.prefix(2) == ["mount", "readOnly"] { throw Trouble.failed(-69842) }
        try runDiskutil(arguments, line)
    }
    refused("macOS does not connect the disk for reading: it is not said that files are lost", i, .both, tools: broken) { $0 as? Trouble == .unchanged(-69842) }
    refused("the copy has changed before the disk is formatted", i, .both, moved: at(.check) { flip(desk.copied("Aa.txt"), 0) }) { $0 as? KeepTrouble == .badCopy }
    for step in [KeepStep.list, .copy, .check, .format] {
        let stop = Stop()
        refused("stopped at «\(step)»", i, .tv, stop: stop, moved: at(step) { stop.ask() }) { $0 as? KeepTrouble == .stopped }
    }
    run("/usr/sbin/diskutil", "apfs", "addVolume", i.disk.partitions[0].container, "APFS", "SECOND")
    let second = i.disk.partitions[0].volumes.last!
    run("/usr/sbin/diskutil", "unmount", second)
    check("a second volume, though it is not connected: the files are not promised to stay", i.disk.partitions[0].everything == 2 && Job.erase(.both, "NEW").source(i.disk) == nil, "\(i.disk.partitions)")

    let crowded = Image(folder, "300m")
    crowded.layout("GPT", "APFS", "OLD", "R")
    for n in 0..<9500 {
        let fd = open(mount(crowded) + "/\(n)", O_CREAT | O_WRONLY, 0o644)
        Darwin.write(fd, "x", 1)
        close(fd)
    }
    refused("small files that will not fit in large blocks", crowded, .both) { if case .noRoomThere(let n) = $0 as? KeepTrouble { n > 0 } else { false } }
}

private func checkBreaks(_ folder: String, _ desk: Desk) {
    print("Killed, taken out, broken")
    let i = Image(folder, "1g")
    i.layout("MBR", "ExFAT", "OLD", "R")
    fill(mount(i))
    let was = told(mount(i))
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
        let now = told(mount(i))
        check(
            "killed at «\(step)»: \(expected == 0 ? "the disk has not been touched" : "the files are returned later")",
            died && waiting == expected && trouble == nil && now == was && desk.isEmpty,
            "\(died) \(waiting) \(String(describing: trouble)) \(desk.left) \(difference(was, now))")
        desk.clear()
    }

    var trouble = desk.attempt(i, .mac, moved: at(.back, 0.3) { i.pull() })
    check("taken out while the files go back: they are on this Mac", problem(trouble) == .other && desk.kept.count == 1, "\(String(describing: trouble))")
    i.attach([])
    run("/usr/sbin/diskutil", "mountDisk", i.bsd)
    var why = desk.back(i)
    check("connected again: every file is back", why == nil && told(mount(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(mount(i))))")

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
    run("/usr/sbin/diskutil", "eraseDisk", "ExFAT", "AGAIN", "MBR", i.bsd)
    why = desk.back(i)
    check("formatted by hand: every file is back", why == nil && told(mount(i)) == was && desk.isEmpty, "\(String(describing: why)) \(difference(was, told(mount(i))))")
}

private func checkReturns(_ folder: String, _ desk: Desk) {
    print("What is wrong is noticed")
    let i = Image(folder, "1g")
    i.layout("MBR", "ExFAT", "OLD", "R")
    fill(mount(i))
    write("as it was", mount(i) + "/.DS_Store")
    /// Without the file of Finder: macOS itself throws it away when a disk is connected again (seen 25.12.2026).
    func files() -> [String: String] { told(mount(i)).filter { $0.key != ".DS_Store" } }
    let was = files()
    let bad = "Папка/12.bin"
    func whole() -> Bool { files() == was && desk.isEmpty }

    var trouble = desk.attempt(i, .both, moved: at(.back, 0.5) { write("Finder was here", mount(i) + "/.DS_Store") })
    check("Finder has opened the disk meanwhile: it is no trouble", trouble == nil && whole(), "\(String(describing: trouble))")

    trouble = desk.attempt(i, .both, moved: at(.last) { flip(mount(i) + "/" + bad) })
    check("a byte has changed on the new disk: the file is named, the copy stays", problem(trouble) == .changed(bad) && desk.kept.count == 1, "\(String(describing: trouble))")
    unlink(mount(i) + "/" + bad)
    check("the bad file is removed: all is well", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.back) { write("чужой", mount(i) + "/фото.bin") })
    check("somebody's other file with this name: it is named and not written over", problem(trouble) == .changed("фото.bin") && (try? String(contentsOfFile: mount(i) + "/фото.bin", encoding: .utf8)) == "чужой", "\(String(describing: trouble))")
    check("the other files are on the disk all the same", files().count == was.count, difference(was, files()))
    unlink(mount(i) + "/фото.bin")
    check("it is taken away: all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    trouble = desk.attempt(i, .both, moved: at(.format) { flip(desk.copied(bad)) })
    check("a byte has changed on this Mac: the file is named, the copy stays, the others are on the disk", problem(trouble) == .damaged(bad) && desk.kept.count == 1 && files().count == was.count - 1, "\(String(describing: trouble)) \(files().count)")
    flip(desk.copied(bad))

    let other = Image(folder, "1g")
    other.layout("MBR", "ExFAT", "OTHER", "R")
    write("holiday", mount(other) + "/holiday.jpg")
    check("another disk of the same kind with somebody's files: nothing is written to it", desk.back(other) == .stranger("holiday.jpg") && Set(told(mount(other)).keys) == ["holiday.jpg"], "\(told(mount(other)).keys)")
    let note = desk.kept[0].folder.appending(path: "about.plist")
    let good = try! Data(contentsOf: note)
    try! Data("not a note".utf8).write(to: note)
    check("the note cannot be read: the only copy is not thrown away", desk.kept.isEmpty && !desk.isEmpty)
    try! good.write(to: note)
    check("with the byte as it was all files are back", desk.back(i) == nil && whole(), difference(was, files()))

    let rest = desk.home.appending(path: UUID().uuidString)
    try! FileManager.default.createDirectory(at: rest.appending(path: "files"), withIntermediateDirectories: true)
    check("what is left of a copy without its note is not offered and goes away", desk.kept.isEmpty && desk.isEmpty)
}

/// Started by the check to be killed in the middle.
func keepAndDie(_ bsd: String, _ home: String, _ step: Int) {
    try? performKeepingInChecks(
        .erase(.both, "NEW"), readDisks().first { $0.bsd == bsd && $0.image }!,
        moved: { s, part in if s.rawValue == step, part > 0.4 || [.list, .format].contains(s) || s == .last { kill(getpid(), SIGKILL) } },
        tools: ownTools, home: URL(fileURLWithPath: home))
}

private let tagged = 3
private func tag(_ path: String, _ value: String) {
    precondition(setxattr(path, "com.apple.metadata:_kMDItemUserTags", value, value.utf8.count, 0, 0) == 0, "no tag on \(path)")
}
private func tenths(_ d: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(d)) }
private func flip(_ path: String, _ at: off_t = 5) {
    let fd = open(path, O_RDWR)
    var b: UInt8 = 0
    pread(fd, &b, 1, at)
    b ^= 1
    check("the byte is changed", pwrite(fd, &b, 1, at) == 1, quiet: true)
    fsync(fd)
    close(fd)
}

private func fill(_ root: String) {
    let f = FileManager.default
    func put(_ path: String, _ size: Int) {
        try! f.createDirectory(atPath: ((root + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! Data((0..<size).map { _ in UInt8.random(in: 0...255) }).write(to: URL(fileURLWithPath: root + "/" + path))
    }
    put("фото.bin", 3_000_000)
    put("пустой.txt", 0)
    for n in 0..<300 { put("Папка/\(n).bin", 100 + n * 97) }
    put("Папка/Ёжик и Йод/глубже/ещё/имя с пробелом .txt", 10)
    put("🎉.txt", 10)
    put("CON", 3)
    put("." + String(repeating: "я", count: 120), 5)
    put("Recycler/не корзина.txt", 9)
    // Names as macOS gives to files with attributes, but these are files of the person.
    put("._корзинка/внутри.txt", 7)
    put("._один", 11)
    let twice = open(root + "/._пара.txt", O_CREAT | O_WRONLY | O_TRUNC, 0o644)
    precondition(Darwin.write(twice, "text", 4) == 4)
    close(twice)
    let pair = open(root + "/пара.txt", O_CREAT | O_WRONLY, 0o644)
    precondition(Darwin.write(pair, "pair", 4) == 4)
    close(pair)
    try! f.createDirectory(atPath: root + "/Пустая папка", withIntermediateDirectories: true)
    symlink("Папка/1.bin", root + "/ссылка")
    symlink("нет такого", root + "/в никуда")
    for (n, path) in ["фото.bin", "Папка/7.bin", "Пустая папка"].enumerated() { tag(root + "/" + path, "метка \(n)") }
    chmod(root + "/Папка/8.bin", 0o755)
    chmod(root + "/Папка/9.bin", 0o444)
    lchflags(root + "/CON", UInt32(UF_HIDDEN))
    // From the deepest: what is done inside a folder changes its date.
    for path in ["фото.bin", "Папка/7.bin", "Папка/Ёжик и Йод", "Папка"] {
        try! f.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: root + "/" + path)
    }
}

/// All names there are, those that FileManager leaves out as well.
private func everyName(_ root: String) -> [String] {
    autoreleasepool { run("/usr/bin/find", root, "-mindepth", "1").out.split(separator: "\n").map(String.init) }
}
/// A file «._name» with the attributes of «name», and not a file of the person.
private func isMadeByMac(_ path: String) -> Bool {
    guard (path as NSString).lastPathComponent.hasPrefix("._"), let f = FileHandle(forReadingAtPath: path) else { return false }
    defer { try? f.close() }
    return (try? f.read(upToCount: 4)) == Data([0, 5, 0x16, 7])
}

/// What a person would lose: content, tags, links, marks, dates to two seconds.
private func told(_ root: String, modes: Bool = false) -> [String: String] {
    var all: [String: String] = [:]
    let service = [".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100"]
    for path in everyName(root) {
        let name = String(path.dropFirst(root.count + 1)).precomposedStringWithCanonicalMapping
        if service.contains(String(name.split(separator: "/")[0])) || isMadeByMac(path) { continue }
        var s = stat()
        lstat(path, &s)
        // On FAT macOS calls every name with a dot in front hidden.
        var words = ["\(s.st_mode & S_IFMT)", name.contains("/.") || name.hasPrefix(".") ? "" : "\(s.st_flags & UInt32(UF_HIDDEN))"]
        if modes { words.append(String(s.st_mode & 0o777, radix: 8)) }
        if s.st_mode & S_IFMT == S_IFREG {
            words.append(((try? Data(contentsOf: URL(fileURLWithPath: path))).map { SHA256.hash(data: $0).description }) ?? "not read")
        }
        if s.st_mode & S_IFMT == S_IFLNK { words.append((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?") } else {
            var tag = [UInt8](repeating: 0, count: 100)
            let n = getxattr(path, "com.apple.metadata:_kMDItemUserTags", &tag, tag.count, 0, XATTR_NOFOLLOW)
            words.append(String(decoding: tag.prefix(max(0, n)), as: UTF8.self))
            // Only those that were set: the others are of this very minute.
            if s.st_mtimespec.tv_sec / 10 == 150_000_000 { words.append("the date is kept") }
        }
        all[name] = words.joined(separator: " ")
    }
    return all
}
private func difference(_ a: [String: String], _ b: [String: String]) -> String {
    Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted().prefix(6).map { "\($0): \(a[$0] ?? "-") | \(b[$0] ?? "-")" }.joined(separator: "; ")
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
        let extra = there.subtracting(made.keys.map(plain)).filter { $0 != "Потоки/._файл.txt" }
        check("NTFS → \(purpose.format.name): and nothing else", extra.isEmpty, "\(extra.sorted().prefix(5))")
    }

    let (i, made) = disk("hard")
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
