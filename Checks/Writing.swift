import CryptoKit
import Foundation

/// Files written to NTFS from Swift, past macOS. The judge is the driver of macOS, and Windows for the disks of Checks/Disks.swift.

/// What has to be on the disk: the content and the date of every file, by its path.
struct Written {
    var files: [String: (data: [UInt8], made: Int64, changed: Int64)] = [:], folders: Set<String> = []
}
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ state >> 29
    }
    mutating func bytes(_ n: Int) -> [UInt8] {
        var all = [UInt8](repeating: 0, count: n)
        all.withUnsafeMutableBytes { b in for i in b.indices { if i % 8 == 0 { state = next() }; b[i] = UInt8(truncatingIfNeeded: state >> (UInt64(i % 8) * 8)) } }
        return all
    }
}

func openToWrite(_ i: Image) throws -> NTFS {
    let d = i.disk
    let p = d.partitions[0]
    if !p.mounts.isEmpty { autoreleasepool { _ = run("/usr/sbin/diskutil", "unmount", p.bsd) } }
    chmod("/dev/r" + p.bsd, 0o600)
    return try NTFS(ownTools.open("/dev/r" + p.bsd), p.size, d.sector, writable: true)
}

/// Everything a person does with files in a window: a thousand of them, renamed, moved, replaced, changed inside and removed.
func writeFiles(_ v: NTFS, _ count: Int = 1100, film: Int = 40_000_000) throws -> Written {
    var all = Written()
    var dice = Dice(state: 7)
    func put(_ name: String, _ folder: String, _ id: UInt64, _ data: [UInt8]) throws -> UInt64 {
        // In two pieces a Mac would give; it has to become one letter on the disk.
        let file = try v.create(name.decomposedStringWithCanonicalMapping, in: id)
        let day = Int64(1_600_000_000 + dice.next() % 90_000_000) * 1_000_000_000 + 123_456_700
        try data.withUnsafeBytes { b in
            for at in stride(from: 0, to: b.count, by: 100_001) {
                try v.write(file, at: Int64(at), UnsafeRawBufferPointer(rebasing: b[at..<min(at + 100_001, b.count)]))
            }
        }
        try v.setDates(file, made: day - 1_000_000_000, changed: day)
        all.files[folder + "/" + name] = (data, day - 1_000_000_000, day)
        return file
    }
    var ids: [(name: String, id: UInt64)] = []
    for n in 0..<20 {
        let name = "Папка Ёж и Йод \(n)"
        ids.append((name, try v.create(name.decomposedStringWithCanonicalMapping, in: NTFS.root, isFolder: true)))
        all.folders.insert(name)
    }
    let deep = try v.create("Внутри", in: ids[0].id, isFolder: true)
    all.folders.insert(ids[0].name + "/Внутри")
    _ = try put("на дне.txt", ids[0].name + "/Внутри", deep, dice.bytes(10))
    let sizes = [0, 1, 699, 4096, 65_536, 65_537]
    for n in 0..<count {
        let (folder, id) = ids[n % 20]
        let data = dice.bytes(n % 7 == 6 ? Int(dice.next() % 60_000) : sizes[n % 7])
        let file = try put("Файл Й \(n).bin", folder, id, data)
        let path = folder + "/Файл Й \(n).bin"
        if n % 25 == 3 {  // more at the end, and a change inside of a file that is there
            let more = dice.bytes(5000)
            try more.withUnsafeBytes { try v.write(file, at: Int64(data.count), $0) }
            if data.count > 100 { try more.withUnsafeBytes { try v.write(file, at: 50, UnsafeRawBufferPointer(rebasing: $0[..<50])) } }
            all.files[path]!.data = data + more
            if data.count > 100 { all.files[path]!.data.replaceSubrange(50..<100, with: more[..<50]) }
            all.files[path]!.made = 1_000_000_000
            try v.setDates(file, made: 1_000_000_000, changed: all.files[path]!.changed)
        }
    }
    func moved(_ name: String, _ from: Int, _ to: Int, _ new: String, replacing: Bool = false) throws {
        // The name as `list` gives it.
        try v.move(name.precomposedStringWithCanonicalMapping, in: ids[from].id, to: ids[to].id, as: new, replacing: replacing)
        all.files[ids[to].name + "/" + new] = all.files.removeValue(forKey: ids[from].name + "/" + name)!
    }
    for n in 0..<50 { try moved("Файл Й \(n).bin", n % 20, n % 20, "Другое имя \(n) й.bin") }
    for n in 100..<150 { try moved("Файл Й \(n).bin", n % 20, (n + 1) % 20, "Файл Й \(n).bin") }
    for n in 200..<230 { try moved("Файл Й \(n).bin", n % 20, n % 20, "Файл Й \(n + 40).bin", replacing: true) }
    for n in 300..<340 {
        try v.remove("Файл Й \(n).bin".precomposedStringWithCanonicalMapping, in: ids[n % 20].id)
        all.files[ids[n % 20].name + "/Файл Й \(n).bin"] = nil
    }
    // A whole folder goes, as the window will do it: by what `list` tells.
    for i in try v.list(ids[19].id) { try v.remove(i.name, in: ids[19].id) }
    try v.remove(ids[19].name.precomposedStringWithCanonicalMapping, in: NTFS.root)
    all.files = all.files.filter { !$0.key.hasPrefix(ids[19].name + "/") }
    all.folders.remove(ids[19].name)
    // macOS shows no name longer than 255 bytes; the engine takes 255 letters, see its own tests.
    // The list of such a folder was once left as an empty block, and macOS did not open it.
    let empty = try v.create("Опустевшая", in: NTFS.root, isFolder: true)
    all.folders.insert("Опустевшая")
    for n in 0..<40 { _ = try v.create("Файл с именем подлиннее \(n)", in: empty) }
    for i in try v.list(empty) { try v.remove(i.name, in: empty) }
    for name in ["время 12:30?.txt", "🎉👨‍👩‍👧.txt", "точка в конце.", String(repeating: "я", count: 125) + ".txt"] { _ = try put(name, ids[1].name, ids[1].id, dice.bytes(300)) }
    _ = try put("фильм.mkv", ids[2].name, ids[2].id, dice.bytes(film))
    return all
}

/// What the engine itself tells of the disk must be the same; its own word alone proves nothing.
private func checkByEngine(_ v: NTFS, _ w: Written, _ what: String) throws {
    var left = [("", NTFS.root)]
    var bad: [String] = []
    var seen = 0
    var buffer = [UInt8](repeating: 0, count: 77_777)
    while let (path, id) = left.popLast() {
        for i in try v.list(id) {
            let own = path + i.name
            if Array(i.name.unicodeScalars) != Array(i.name.precomposedStringWithCanonicalMapping.unicodeScalars) { bad.append("two pieces: \(own)") }
            if i.isFolder {
                left.append((own + "/", i.id))
                continue
            }
            seen += 1
            var data: [UInt8] = []
            while true {
                let n = try buffer.withUnsafeMutableBytes { try v.read(i.id, at: Int64(data.count), into: $0) }
                if n == 0 { break }
                data += buffer[..<n]
            }
            if let f = w.files[own], f.data == data, f.changed == i.changed, f.made == i.made, Int(i.size) == data.count { continue }
            bad.append(own)
        }
    }
    check("\(what): the engine reads \(w.files.count) files back", seen == w.files.count && bad.isEmpty, "\(seen), \(bad.prefix(5))")
}

/// The driver of macOS reads everything again.
private func checkByMac(_ i: Image, _ w: Written, _ what: String) {
    if rootOf(i) == "/nowhere" { run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].bsd) }
    let root = rootOf(i)
    var files: [String: String] = [:]
    var folders: Set<String> = []
    for path in everyName(root) {
        let name = String(path.dropFirst(root.count + 1)).precomposedStringWithCanonicalMapping
        var s = stat()
        guard lstat(path, &s) == 0, !isService(String(name.split(separator: "/")[0])) else { continue }
        if s.st_mode & S_IFMT == S_IFDIR { folders.insert(name) } else { files[name] = "\((try? Data(contentsOf: URL(fileURLWithPath: path))).map(sum) ?? "-") \(nanoseconds(s.st_birthtimespec)) \(nanoseconds(s.st_mtimespec))" }
    }
    let want = Dictionary(uniqueKeysWithValues: w.files.map { ($0.key.precomposedStringWithCanonicalMapping, "\(sum(Data($0.value.data))) \($0.value.made) \($0.value.changed)") })
    let wrong = want.filter { files[$0.key] != $0.value }.map { "\($0.key): \($0.value) | \(files[$0.key] ?? "-")" }
    check("\(what): macOS reads the same \(want.count) files, content and dates", root != "/nowhere" && wrong.isEmpty && files.count == want.count, "\(files.count), \(wrong.prefix(4))")
    let closed = folders.filter { (try? names(in: root + "/" + $0)) == nil }
    check("\(what): and opens every folder", closed.isEmpty, "\(closed)")
    check("\(what): and the same folders", folders == Set(w.folders.map(\.precomposedStringWithCanonicalMapping)), "\(folders)")
}
func sum(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

/// The mark Windows and the engine leave on a disk they work with, read here without the engine; nil: it is not where it always is.
/// `turned`: and it is changed, as if somebody else had left the disk so. `held`: who works with the disk lets nobody else open it.
@discardableResult
private func isMarked(_ i: Image, turned: Bool = false, held: Int32? = nil) -> Bool? {
    let path = "/dev/r" + i.disk.partitions[0].bsd
    chmod(path, 0o600)
    let fd = held ?? open(path, turned ? O_RDWR : O_RDONLY)
    defer { if held == nil { close(fd) } }
    var b = [UInt8](repeating: 0, count: 4096)
    func number(_ at: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 | Int(b[at + $1]) << ($1 * 8) } }
    guard fd >= 0, pread(fd, &b, 4096, 0) == 4096, number(3, 4) == 0x5346_544E else { return nil }
    let record = number(48, 8) * number(11, 2) * number(13, 1) + 3 * 1024  // $Volume, with records of 1 KB as Windows and we make them
    guard pread(fd, &b, 4096, off_t(record / 4096 * 4096)) == 4096 else { return nil }
    let start = record % 4096
    var at = start + number(start + 20, 2)
    while at < start + 900, number(at, 4) != 0x70, number(at + 4, 4) > 0 { at += number(at + 4, 4) }
    guard at < start + 900, number(at, 4) == 0x70 else { return nil }
    let mark = at + number(at + 20, 2) + 10
    if turned {
        b[mark] ^= 1
        guard pwrite(fd, b, 4096, off_t(record / 4096 * 4096)) == 4096 else { return nil }
    }
    return b[mark] & 1 != 0
}

/// As Windows leaves a disk that was pulled out.
func markNotClosed(_ i: Image) { isMarked(i, turned: true) }

private func refusal(_ work: () throws -> Void) -> Int32? {
    do { try work() } catch let e as NTFS.Refused { return e.code } catch { return -1 }
    return nil
}

func checkWriting(_ folder: String, pulled: Bool) {
    do {
        if pulled { return try checkPulled(folder) }
        try checkWritten(folder)
        try checkResting(folder)
    } catch { check("the work goes on to the end", false, "\(error)") }
}

private func checkWritten(_ folder: String) throws {
    let i = Image(folder, "400m")
    try performInChecks(.erase(.windows, "ЗАПИСЬ"), i.disk, tools: ownTools, images: true)
    let files = openFiles()

    print("Files go to NTFS from Swift")
    // Straight, with the rights: authopen says only that it has failed.
    let raw = "/dev/r" + i.disk.partitions[0].bsd
    chmod(raw, 0o600)
    let taken = open(raw, O_RDWR | O_EXLOCK | O_NONBLOCK)
    check("a connected disk is not opened for writing", taken < 0 && errno == EBUSY && !i.disk.partitions[0].mounts.isEmpty, "\(taken) \(errno)")
    var v: NTFS? = try openToWrite(i)
    check("nobody connects it meanwhile", autoreleasepool { run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].bsd).code != 0 } && i.disk.partitions[0].mounts.isEmpty)
    let start = Date()
    let w = try writeFiles(v!)
    try v!.sync()
    print("         \(w.files.count) files, \(tenths(start)) s")
    try checkByEngine(v!, w, "at once")
    let free = try v!.free()
    try v!.close()
    check("closed, it does nothing more", refusal { try v!.sync() } == EBADF)
    v = nil
    check("the disk is marked as closed", isMarked(i) == false, "\(String(describing: isMarked(i)))")
    check("nothing stays open", openFiles() == files, "\(openFiles()) instead of \(files)")
    checkByMac(i, w, "after closing")
    var s = statfs()
    statfs(rootOf(i), &s)
    // The engine takes the bits behind the last cluster for clusters in use: it may name up to 7 fewer than there are, never more.
    let fewer = Int64(s.f_bfree) - free / Int64(s.f_bsize)
    check("macOS counts the same free room", (0...7).contains(fewer), "\(fewer) clusters more")

    print("What the disk does not take")
    v = try openToWrite(i)
    try checkByEngine(v!, w, "opened again")
    let one = try v!.list(NTFS.root).first { $0.name == "Папка Ёж и Йод 1".precomposedStringWithCanonicalMapping }!
    let inside = try v!.list(one.id)[0]
    check("a name that is taken, in large letters too", refusal { _ = try v!.create(inside.name.uppercased(), in: one.id) } == EEXIST)
    check("a file in the way is not replaced unasked", refusal { try v!.move(inside.name, in: one.id, to: one.id, as: try v!.list(one.id)[1].name) } == EEXIST)
    check("a folder with files does not go", refusal { try v!.remove(one.name, in: NTFS.root) } == ENOTEMPTY)
    check("a folder is not a file", refusal { try [1].withUnsafeBytes { try v!.write(one.id, at: 0, $0) } } == ENOENT)
    check("a name nobody has", refusal { try v!.remove("нет такого", in: NTFS.root) } == ENOENT)
    let gone = try v!.create("на минуту", in: one.id)
    try v!.remove("на минуту", in: one.id)
    check("a file that is gone", refusal { try [1].withUnsafeBytes { try v!.write(gone, at: 0, $0) } } == ENOENT)
    // The disk fills up in the middle of a file.
    let much = [UInt8](repeating: 5, count: 1 << 20)
    let last = try v!.create("не влезет", in: NTFS.root)
    var at: Int64 = 0
    let full = refusal { while true { try much.withUnsafeBytes { try v!.write(last, at: at, $0) }; at += 1 << 20 } }
    check("a full disk says so, after \(at >> 20) MB", full == ENOSPC && at > 200 << 20, "\(String(describing: full))")
    try v!.remove("не влезет", in: NTFS.root)
    try v!.sync()
    let now = try v!.free()
    check("the room is there again", abs(now - free) < 1 << 20, "\(now) and \(free)")
    try v!.close()
    v = nil
    checkByMac(i, w, "after refusals")
    let p = i.disk.partitions[0]
    do {
        chmod("/dev/r" + p.bsd, 0o600)
        let reader = try NTFS(ownTools.openToRead("/dev/r" + p.bsd), p.size, i.disk.sector, writable: false)
        check("opened for reading it takes nothing", refusal { _ = try reader.create("a", in: NTFS.root) } == EPERM && refusal { try reader.close() } == nil)
    }
    autoreleasepool { _ = run("/usr/sbin/diskutil", "unmount", p.bsd) }
    isMarked(i, turned: true)
    let held = openFiles()
    do {
        let v = try openToWrite(i)
        check("a disk Windows has not closed is opened only for reading, and it is told why", v.onlyRead == .notClosed && refusal { _ = try v.create("a", in: NTFS.root) } == EPERM, "\(String(describing: v.onlyRead))")
        try checkByEngine(v, w, "such a disk may be read")
        try v.close()
    }
    check("it stays marked, and nothing stays open", isMarked(i) == true && openFiles() == held)
}

private let tags = "com.apple.metadata:_kMDItemUserTags"

/// The window leaves the disk closed after everything it does, and goes on with the same descriptor.
private func checkResting(_ folder: String) throws {
    print("The disk is closed between two pieces of work")
    let i = Image(folder, "200m")
    try performInChecks(.erase(.windows, "ЗАПИСЬ"), i.disk, tools: ownTools, images: true)
    let p = i.disk.partitions[0]
    run("/usr/sbin/diskutil", "unmount", p.bsd)
    chmod("/dev/r" + p.bsd, 0o600)
    let fd = try ownTools.open("/dev/r" + p.bsd)
    var v: NTFS? = try NTFS(fd, p.size, i.disk.sector, writable: true)
    check("nothing stands in the way of writing", v!.onlyRead == nil)
    var data: [String: [UInt8]] = [:]
    var dice = Dice(state: 3)
    let tag = try PropertyListSerialization.data(fromPropertyList: ["Важное", "Красный\n6"], format: .binary, options: 0)
    var marks: [Bool?] = []
    for n in 0..<4 {
        let id = try v!.create("дело \(n)", in: NTFS.root, isFolder: n == 3)
        if n < 3 {
            data["дело \(n)"] = dice.bytes(200_000)
            try data["дело \(n)"]!.withUnsafeBytes { try v!.write(id, at: 0, $0) }
        }
        try v!.setAttribute(tags, of: id, tag)
        check("a tag comes back \(n)", try v!.attribute(tags, of: id) == tag && v!.attribute("test", of: id) == nil, quiet: true)
        try v!.sync()
        marks.append(isMarked(i, held: fd))
        try v!.rest()
        marks.append(isMarked(i, held: fd))
    }
    check("it is marked while files are written, and closed after each of them", marks == [true, false, true, false, true, false, true, false], "\(marks)")
    // Taken out while nothing is done.
    i.keepers = i.findKeepers()
    precondition(!i.keepers.isEmpty, "nobody to stop")
    i.pull()
    sleep(1)
    check("the disk is gone: it is told by the next piece of work", refusal { _ = try v!.create("поздно", in: NTFS.root) } == EIO)
    v = nil
    i.attach([])
    check("taken out while nothing was done, it is closed", isMarked(i) == false, "\(String(describing: isMarked(i)))")
    run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].bsd)
    let root = rootOf(i)
    let lost = data.filter { (try? Data(contentsOf: URL(fileURLWithPath: root + "/" + $0.key))) != Data($0.value) }.keys
    check("and macOS reads every file", root != "/nowhere" && lost.isEmpty && (try? names(in: root))?.contains("поздно") == false, "\(lost)")
    let seen = (0..<4).map { n in try? URL(fileURLWithPath: root + "/дело \(n)").resourceValues(forKeys: [.tagNamesKey]).tagNames }
    check("and its tags are those of Finder", seen == Array(repeating: ["Важное", "Красный"], count: 4), "\(seen)")

    // A block of the list of a folder is damaged: the rest is shown, but nobody may take it for all there is.
    v = try openToWrite(i)
    let many = try v!.create("много", in: NTFS.root, isFolder: true)
    for n in 0..<300 { _ = try v!.create("имя подлиннее, чтобы блоков было много \(n)", in: many) }
    try v!.close()
    v = nil
    check("a block of the list is spoiled", (150..<200).contains { spoilList(i, "имя подлиннее, чтобы блоков было много \($0)") }, quiet: true)
    v = try openToWrite(i)
    let (part, trouble) = v!.look(many)
    check("a damaged folder shows what can be read, and that it is not all", (1..<300).contains(part.count) && trouble != nil, "\(part.count) \(String(describing: trouble))")
    check("and a list of it is refused", refusal { _ = try v!.list(many) } == EIO)
    check("the other folders are whole", v!.look(NTFS.root).0.count == 5 && v!.look(NTFS.root).1 == nil)
    try v!.close()
}

/// Finds the block of a folder's list with this name in it and spoils its first letters; a name at the edge of a sector is not found. Older copies of the block may lie about.
func spoilList(_ i: Image, _ name: String) -> Bool {
    let path = "/dev/r" + i.disk.partitions[0].bsd
    chmod(path, 0o600)
    let fd = open(path, O_RDWR)
    defer { close(fd) }
    let want = Data(name.precomposedStringWithCanonicalMapping.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })
    var b = Data(count: 4096)
    var done = false
    for at in stride(from: off_t(0), to: off_t(i.disk.partitions[0].size), by: 4096) {
        guard b.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, 4096, at) }) == 4096 else { break }
        guard b.prefix(4) == Data("INDX".utf8), b.range(of: want) != nil else { continue }
        b[0] = 0
        guard b.withUnsafeBytes({ pwrite(fd, $0.baseAddress, 4096, at) }) == 4096 else { return false }
        done = true
    }
    return done
}

/// A disk Windows has made, with two files whose names differ only in the size of letters.
func checkWindowsDisk(_ folder: String, _ image: String) throws {
    print("Files go to a disk Windows has made")
    let i = Image(folder, copyOf: image)
    var v: NTFS? = try openToWrite(i)
    let twins = try v!.list(NTFS.root).first { $0.name == "Регистр" }!
    func inside() throws -> [String: (UInt64, String)] {
        try Dictionary(uniqueKeysWithValues: v!.list(twins.id).map { item in
            var b = [UInt8](repeating: 0, count: 100)
            let n = try b.withUnsafeMutableBytes { try v!.read(item.id, at: 0, into: $0) }
            return (item.name, (item.id, String(decoding: b[..<n], as: UTF8.self)))
        })
    }
    var want = ["Aa.txt": "first", "aA.txt": "second"]
    check("both are there", try inside().mapValues(\.1) == want, "\(try inside())")
    var done = 0
    for (name, id) in try inside().mapValues(\.0) {
        let code = refusal { try Array("12345".utf8).withUnsafeBytes { try v!.write(id, at: 0, $0) } }
        if code == nil { want[name]!.replaceSubrange(..<want[name]!.index(want[name]!.startIndex, offsetBy: 5), with: "12345"); done += 1 }
        check("a change to \(name) does not come to the other file", try (code == nil || code == EPERM) && inside().mapValues(\.1) == want, "\(String(describing: code)) \(try inside())")
    }
    check("one of them is changed", done == 1, "\(done)")
    let new = try writeFiles(v!, 400, film: 3_000_000)
    try v!.close()
    v = nil
    check("the disk is marked as closed", isMarked(i) == false)
    run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].bsd)
    let root = rootOf(i)
    let lost = new.files.filter { (try? Data(contentsOf: URL(fileURLWithPath: root + "/" + $0.key))) != Data($0.value.data) }
    check("macOS reads all \(new.files.count) new files", lost.isEmpty, "\(lost.keys.prefix(5))")
}

private func checkPulled(_ folder: String) throws {
    print("The disk is pulled out while files are written")
    let i = Image(folder, "400m")
    try performInChecks(.erase(.windows, "ЗАПИСЬ"), i.disk, tools: ownTools, images: true)
    var first: NTFS? = try openToWrite(i)
    let w = try writeFiles(first!, 400, film: 3_000_000)
    try first!.close()
    first = nil
    for n in 0..<3 {
        i.keepers = i.findKeepers()  // connected again, it has another one
        precondition(!i.keepers.isEmpty, "nobody to stop")
        var v: NTFS? = try openToWrite(i)
        var new: [String: [UInt8]] = [:]
        var dice = Dice(state: UInt64(n))
        let folder = try v!.create("Копия \(n)", in: NTFS.root, isFolder: true)
        var error: Error?
        var safe = 0
        let started = Date()
        do {
            for k in 0..<4000 {
                let data = dice.bytes(Int(dice.next() % 30_000))
                let file = try v!.create("\(k).bin", in: folder)
                try data.withUnsafeBytes { try v!.write(file, at: 0, $0) }
                new["Копия \(n)/\(k).bin"] = data
                if k % 20 == 19 {
                    try v!.sync()
                    safe = k + 1
                }
                if k == 95 + n * 7 { i.pull() }
                if Date().timeIntervalSince(started) > 30 { break }
            }
        } catch let e { error = e }
        check("pull \(n): it is told at once", (error as? NTFS.Refused)?.code == EIO && Date().timeIntervalSince(started) < 20, "\(String(describing: error))")
        check("pull \(n): and that the disk is not closed", refusal { try v!.close() } == EIO)
        v = nil
        i.attach([])
        check("pull \(n): the disk is marked for Windows to look at", isMarked(i) == true, "\(String(describing: isMarked(i)))")
        v = try openToWrite(i)
        let back = try v!.list(NTFS.root).first { $0.name == "Копия \(n)" }.map { try v!.list($0.id) } ?? []
        let whole = try back.filter { item in
            var b = [UInt8](repeating: 0, count: 40_000)
            let got = try b.withUnsafeMutableBytes { try v!.read(item.id, at: 0, into: $0) }
            return new["Копия \(n)/" + item.name].map { $0 == Array(b[..<got]) } == true
        }
        check("pull \(n): connected again, it takes files, and all \(safe) that were sent to the disk are whole", safe > 0 && whole.count >= safe && whole.count == back.count, "\(whole.count) of \(back.count)")
        for item in back { try v!.remove(item.name, in: v!.list(NTFS.root).first { $0.name == "Копия \(n)" }!.id) }
        try v!.remove("Копия \(n)", in: NTFS.root)
        try v!.close()
    }
    checkByMac(i, w, "after three pulls")
}

/// Puts another name of the same length in place of this one wherever it lies on the disk; tells how many times.
func rewrite(_ i: Image, _ name: String, _ new: String) -> Int {
    func bytes(_ s: String) -> Data { Data(s.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }) }
    return rewrite(i, bytes(name), bytes(new))
}
func rewrite(_ i: Image, _ old: Data, _ new: Data) -> Int {
    let path = "/dev/r" + i.disk.partitions[0].bsd
    if !i.disk.partitions[0].mounts.isEmpty { insist("unmount", i.disk.partitions[0].bsd) }
    chmod(path, 0o600)
    let fd = open(path, O_RDWR)
    defer { close(fd) }
    var b = Data(count: 4096)
    var count = 0
    for at in stride(from: off_t(0), to: off_t(i.disk.partitions[0].size), by: 4096) {
        guard b.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, 4096, at) }) == 4096 else { break }
        var found = false
        while let r = b.range(of: old) {
            b.replaceSubrange(r, with: new)
            (found, count) = (true, count + 1)
        }
        if found { guard b.withUnsafeBytes({ pwrite(fd, $0.baseAddress, 4096, at) }) == 4096 else { return 0 } }
    }
    return count
}
