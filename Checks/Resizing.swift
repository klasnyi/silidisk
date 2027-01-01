import Foundation

/// Another size with the files on the partition. macOS is the judge, and the partition beside must not notice anything.
func checkSizes(_ folder: String, _ part: String) {
    print("The size of a partition, \(part)")
    switch part {
    case "copy": ["MBR", "GPT"].forEach { checkSizeThroughThisMac(folder, $0) }
    case "mac":
        checkSizeByMac(folder)
        checkMacToTheEnd(folder)
        checkBesideMac(folder)
    case "table":
        checkTableInterrupted(folder)
        checkTableOfSmallerDisk(folder)
    default:
        checkSizeOfNTFS(folder, part.uppercased())
        if part == "gpt" { checkUnreadable(folder) }
    }
}

private func attempt(_ i: Image, _ size: Int64, _ tools: Tools = ownTools, stop: Stop = Stop(), _ said: (String) -> Void = { _ in }) -> Trouble? {
    autoreleasepool {
        let d = i.disk
        chmod("/dev/r" + d.bsd, 0o600)
        do {
            try performInChecks(.resize(d.partitions[0], size), d, said: said, tools: tools, images: true, stop: stop)
            return nil
        } catch { return error as? Trouble ?? .failed(0) }
    }
}
private let MB: Int64 = 1 << 20

/// Files that lie behind so many megabytes: a film is there first, and goes when they are written.
func writeFarFiles(_ v: NTFS, _ count: Int) throws -> Written {
    let film = try v.create("film", in: NTFS.root)
    let block = [UInt8](repeating: 7, count: 1 << 20)
    for n in 0..<count { try block.withUnsafeBytes { try v.write(film, at: Int64(n) << 20, $0) } }
    let all = try writeFiles(v, 600, film: 90_000_000)
    try v.remove("film", in: NTFS.root)
    return all
}

private func checkSizeOfNTFS(_ folder: String, _ table: String) {
    let i = Image(folder, "2g")
    i.layout(table, "ExFAT", "FIRST", "900m", "ExFAT", "SECOND", "R")
    fill(rootOf(i, 1))
    do {
        chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
        try performInChecks(.format(i.disk.partitions[0], .windows, "Том"), i.disk, tools: ownTools, images: true)
        let v = try openToWrite(i)
        _ = try writeFarFiles(v, 500)
        try v.close()
    } catch { return check("an NTFS partition with files is made", false, "\(error)") }
    func mounted() { run("/usr/sbin/diskutil", "mountDisk", i.disk.bsd) }
    mounted()
    let was = (told(rootOf(i)), told(rootOf(i, 1)))
    let size = i.disk.partitions[0].size
    func same() -> Bool { told(rootOf(i)) == was.0 && told(rootOf(i, 1)) == was.1 }
    check("hundreds of files are on NTFS", was.0.count > 500 && was.1.count > 300, "\(was.0.count) \(was.1.count)")

    let stop = Stop()
    var trouble = attempt(i, 400 * MB, stop: stop) { if $0.contains(L("Moving the files: \(bytes(0)) of \(bytes(0))").prefix(8)) { stop.ask() } }
    check("stopped by the person: the size and the files are what they were", trouble == .stopped && i.disk.partitions[0].size == size && same(), "\(String(describing: trouble)) \(i.disk.partitions[0].size)")

    var words: [String] = []
    trouble = attempt(i, 400 * MB) { words.append($0) }
    check("smaller: every file is there, beside too", trouble == nil && i.disk.partitions[0].size == 400 * MB && same(), "\(String(describing: trouble)) \(difference(was.0, told(rootOf(i))))")
    check("it is told what moves", words.contains { $0.hasPrefix(L("Moving the files: \(bytes(0)) of \(bytes(0))").prefix(8)) }, "\(words.suffix(4))")
    check("the place behind it is free, and may be taken again", i.disk.gaps.count == 1 && i.disk.most(i.disk.partitions[0]) >= size - MB, "\(i.disk.gaps)")
    trouble = attempt(i, i.disk.most(i.disk.partitions[0]))
    check("larger, all that is free: every file is there", trouble == nil && abs(i.disk.partitions[0].size - size) <= MB && i.disk.gaps.isEmpty && same(), "\(String(describing: trouble)) \(i.disk.partitions)")

    let full = i.disk
    trouble = attempt(i, 256 * MB)
    let isRoom = trouble == nil
    if isRoom { trouble = attempt(i, i.disk.most(i.disk.partitions[0])) }
    check("as small as the app offers", isRoom && trouble == nil && same(), "\(String(describing: trouble))")

    // The power goes between the volume and the table; then the same is asked for once more.
    var torn = ownTools
    torn.inTable = { _, _, _, _ in { throw Trouble.failed(nil) } }
    trouble = attempt(i, 500 * MB, torn)
    check("the table was not written: the files are there, the partition is as long as it was", trouble == .failed(nil) && i.disk.partitions[0].size == full.partitions[0].size && same(), "\(String(describing: trouble))")
    trouble = attempt(i, 500 * MB)
    check("done again, it is done", trouble == nil && i.disk.partitions[0].size == 500 * MB && same(), "\(String(describing: trouble))")

    // The other way round: the table tells of more than the volume has. The page offers the same size once more.
    var short = i.disk.partitions[0]
    check("a volume as long as its partition is not called short", !short.isShort && short.length != nil && short.block == 4096, "\(short)")
    let most = i.disk.most(short)
    torn = ownTools
    torn.inTable = { fd, d, start, size in
        let write = try resizeInTable(fd, d, start, size)
        return {
            try write()
            throw Trouble.failed(nil)
        }
    }
    trouble = attempt(i, most, torn)
    mounted()
    short = i.disk.partitions[0]
    check("the table is written and the volume is not larger yet: it is seen", trouble == .failed(nil) && short.size == most && short.isShort && same(), "\(String(describing: trouble)) \(short)")
    trouble = attempt(i, most)
    mounted()
    check("the same size once more finishes it", trouble == nil && !i.disk.partitions[0].isShort && i.disk.partitions[0].size == most && same(), "\(String(describing: trouble)) \(i.disk.partitions[0])")
    trouble = attempt(i, 500 * MB)
    check("and smaller again", trouble == nil && i.disk.partitions[0].size == 500 * MB && same(), "\(String(describing: trouble)) \(i.disk.partitions) \(difference(was.0, told(rootOf(i)))) \(difference(was.1, told(rootOf(i, 1))))")

    torn.inTable = { _, _, _, _ in throw Trouble.odd }
    trouble = attempt(i, 300 * MB, torn)
    mounted()
    check("a table the app does not change: it is known before the files move", trouble == .odd && !i.disk.partitions[0].isShort && i.disk.partitions[0].size == 500 * MB && same(), "\(String(describing: trouble)) \(i.disk.partitions[0])")

    let halt = Stop()
    trouble = attempt(i, 600 * MB, stop: halt) { if $0 == L("Reading the list of files") { halt.ask() } }
    check("stopped before anything is written, larger too: the size is what it was", trouble == .stopped && i.disk.partitions[0].size == 500 * MB && same(), "\(String(describing: trouble))")

    // Spotlight holds the disk, and while the app waits another one takes its number.
    var other = ownTools, closing = 0, isGone = false
    other.diskutil = { arguments, _ in
        closing += 1
        isGone = true
        if arguments[0] == "unmountDisk" { throw Trouble.busy([]) }
    }
    other.disks = { isGone ? [] : readDisks() }
    trouble = attempt(i, 300 * MB, other)
    check("taken out while the app waits for others: the disk that comes instead is not closed", trouble == .gone && closing == 1, "\(String(describing: trouble)) \(closing)")
    let tired = Stop()
    other.disks = readDisks
    other.diskutil = { arguments, _ in if arguments[0] == "unmountDisk" { closing += 1; if closing == 4 { tired.ask() }; throw Trouble.busy([]) } }
    trouble = attempt(i, 300 * MB, other, stop: tired)
    check("nobody says who holds the disk: the person may stop waiting", trouble == .stopped && closing == 4, "\(String(describing: trouble)) \(closing)")

    // Another disk has come while the window with the password was open.
    var late = ownTools, asked = false
    late.open = { path in
        asked = true
        return try ownTools.open(path)
    }
    late.disks = { asked ? [] : readDisks() }
    trouble = attempt(i, 300 * MB, late)
    mounted()
    check("the disk is not there any more after the password: nothing is written", trouble == .gone && asked && i.disk.partitions[0].size == 500 * MB && !i.disk.partitions[0].isShort && same(), "\(String(describing: trouble)) \(i.disk.partitions[0])")

    // Windows has not closed it: neither the volume nor the table may change, whatever the size.
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    isMarked(i, turned: true)
    for size in [300 * MB, i.disk.most(i.disk.partitions[0])] {
        trouble = attempt(i, size)
        check("not closed by Windows: another size is refused, \(size / MB) MB", trouble == .notClosed && i.disk.partitions[0].size == 500 * MB, "\(String(describing: trouble)) \(i.disk.partitions[0])")
    }
    run("/usr/sbin/diskutil", "unmountDisk", i.disk.bsd)
    isMarked(i, turned: true)
    mounted()

    var busy = ownTools
    busy.diskutil = { arguments, line in if arguments[0] == "unmountDisk" { throw Trouble.busy([getpid()]) } else { try runDiskutil(arguments, line) } }
    trouble = attempt(i, 300 * MB, busy)
    check("the disk is in use: it is said so, and nothing changes", trouble == .busy([getpid()]) && i.disk.partitions[0].size == 500 * MB && same(), "\(String(describing: trouble))")

    do {
        let v = try openToWrite(i)
        let block = [UInt8](repeating: 9, count: 1 << 20)
        let film = try v.create("large", in: NTFS.root)
        for n in 0..<330 { try block.withUnsafeBytes { try v.write(film, at: Int64(n) * MB, $0) } }
        try v.close()
        trouble = attempt(i, 300 * MB)
        if case .tooSmall(let least, let wall) = trouble {
            check("smaller than its files: it is said how small it may be, and nothing changes", least > 330 * MB && least < 500 * MB && wall == .files && i.disk.partitions[0].size == 500 * MB, "\(least)")
        } else { check("smaller than its files: it is said how small it may be, and nothing changes", false, "\(String(describing: trouble))") }
        let again = try openToWrite(i)
        try again.remove("large", in: NTFS.root)
        try again.close()
        mounted()
        check("every file is there", same(), difference(was.0, told(rootOf(i))))
    } catch { check("a large file is written", false, "\(error)") }

    var dirty = i.disk
    run("/usr/sbin/diskutil", "unmountDisk", dirty.bsd)
    chmod("/dev/r" + dirty.partitions[0].bsd, 0o600)
    do {
        let v = try NTFS(ownTools.open("/dev/r" + dirty.partitions[0].bsd), dirty.partitions[0].size, 512, writable: true)
        _ = try v.create("open", in: NTFS.root)
        try v.sync()
        let copy = try FileManager.default.contentsOfDirectory(atPath: folder)  // the image is left as a power cut leaves it
        check("the image is there", !copy.isEmpty, quiet: true)
        i.pull()
        i.attachAgain()
    } catch { check("a disk not closed", false, "\(error)") }
    dirty = i.disk
    trouble = attempt(i, 300 * MB)
    check("after a power cut of our own work the app mends the disk and goes on", trouble == nil && i.disk.partitions[0].size == 300 * MB && was.0.allSatisfy { told(rootOf(i))[$0.key] == $0.value }, "\(String(describing: trouble))")
}

/// The end of the image is cut off: whatever lay there cannot be read, as on a failing disk.
private func checkUnreadable(_ folder: String) {
    let raw = folder + "/raw"
    FileManager.default.createFile(atPath: raw, contents: nil)
    truncate(raw, off_t(1200 * MB))
    let i = Image(folder, copyOf: raw)
    i.layout("MBR", "ExFAT", "ONE", "R")
    do {
        chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
        try performInChecks(.format(i.disk.partitions[0], .windows, "Том"), i.disk, tools: ownTools, images: true)
        let v = try openToWrite(i)
        let block = [UInt8](repeating: 7, count: 1 << 20)
        for (name, size) in [("first", 600), ("film", 300)] {
            let file = try v.create(name, in: NTFS.root)
            for n in 0..<size { try block.withUnsafeBytes { try v.write(file, at: Int64(n) * MB, $0) } }
        }
        try v.remove("first", in: NTFS.root)
        try v.close()
    } catch { return check("an NTFS partition with files is made", false, "\(error)") }
    run("/usr/sbin/diskutil", "mountDisk", i.disk.bsd)
    let (was, size) = (told(rootOf(i)), i.disk.partitions[0].size)
    // The copy of the table of files lies in the middle, at 600 MB, and stays there: moved, it would be told of in the last sector, and the
    // image would grow back and read as zeros.
    truncate(i.file, off_t(700 * MB))
    let trouble = attempt(i, 640 * MB)
    guard case .unread(let path) = trouble else { return check("a place cannot be read: the file is named", false, "\(String(describing: trouble))") }
    check("a place cannot be read: the file is named, and the size is what it was", path == "/film" && was["film"] != nil && i.disk.partitions[0].size == size && !i.disk.partitions[0].isShort, "\(path) \(i.disk.partitions[0])")
}

private func checkSizeThroughThisMac(_ folder: String, _ table: String) {
    let desk = Desk(home: URL(fileURLWithPath: folder + "/home \(UUID().uuidString.prefix(4))"))
    for (kind, name) in [("ExFAT", "FIRST"), ("MS-DOS FAT32", "FIRST")] {
        let i = Image(folder, "2g")
        i.layout(table, kind, name, "900m", "ExFAT", "SECOND", "R")
        fill(rootOf(i))
        fill(rootOf(i, 1))
        let was = (told(rootOf(i)), told(rootOf(i, 1)))
        let (format, start) = (i.disk.partitions[0].format, i.disk.partitions[0].start)
        func same() -> Bool { told(rootOf(i)) == was.0 && told(rootOf(i, 1)) == was.1 && desk.isEmpty }
        func partition() -> Partition { i.disk.partitions[0] }
        chmod("/dev/r" + i.disk.bsd, 0o600)
        let bare = attempt(i, 400 * MB)
        check("\(kind), without a copy of the files: refused before anything is written", bare == .unsuitable && same(), "\(String(describing: bare))")
        var held = ownTools
        held.diskutil = { arguments, line in if arguments[0] == "unmountDisk" { throw Trouble.busy([getpid()]) } else { try runDiskutil(arguments, line) } }
        let early = desk.attempt(i, .resize(partition(), 400 * MB), tools: held)
        check("\(kind), a partition beside is in use: it is known before anything is copied", early as? Trouble == .busy([getpid()]) && partition().mounts.count == 1 && same(), "\(String(describing: early)) \(i.disk.partitions)")
        // macOS writes small files to FAT32 slowly: there one size is enough.
        for size in kind == "ExFAT" ? [400 * MB, 800 * MB] : [400 * MB] {
            var words = "", copying = ""
            let trouble = desk.attempt(i, .resize(partition(), size), said: { words = $0 }, moved: { step, _ in
                if step == .copy { copying = words }
                if step == .format { chmod("/dev/r" + i.disk.bsd, 0o600) }
            })
            check("\(kind), \(size / MB) MB: while the files are copied nobody is told to look for a window with the password", copying != L("Waiting for the password in the macOS window"), copying)
            check("\(kind), \(size / MB) MB: the format, the name and every file are there", trouble == nil && partition().size == size && partition().format == format && partition().start == start && partition().label == name && same(), "\(String(describing: trouble)) \(difference(was.0, told(rootOf(i)))) \(partition())")
        }
        // The power goes when the partition is empty already.
        var torn = ownTools
        torn.diskutil = { arguments, line in
            if arguments[0] == "eraseVolume" { throw Trouble.failed(-69832) }
            try runDiskutil(arguments, line)
        }
        let trouble = desk.attempt(i, .resize(partition(), 500 * MB), tools: torn, moved: at(.format) { chmod("/dev/r" + i.disk.bsd, 0o600) })
        check("\(kind): the work stops when the files are only on this Mac: they are told of", problem(trouble) == .other && desk.kept.count == 1 && told(rootOf(i, 1)) == was.1, "\(String(describing: trouble))")
        let way = desk.kept.first?.room(on: i.disk)
        check("the way back is that very partition", way?.target == .partition(partition()) && partition().size == 500 * MB && partition().format == nil, "\(String(describing: way)) \(partition())")
        _ = (1...3).contains { _ in run("/usr/sbin/diskutil", "eraseVolume", kind, name, partition().bsd).code == 0 }
        check("formatted, it gets every file back", desk.back(i) == nil && same(), difference(was.0, told(rootOf(i))))
        guard kind == "ExFAT" else { continue }
        let small = desk.attempt(i, .resize(partition(), 256 * MB), moved: at(.format) { chmod("/dev/r" + i.disk.bsd, 0o600) })
        check("\(kind): the smallest size the app makes", small == nil && same(), "\(String(describing: small))")
    }
}

private func checkSizeByMac(_ folder: String) {
    for kind in ["APFS", "JHFS+"] {
        let i = Image(folder, "2g")
        i.layout("GPT", kind, "First", "1g", "ExFAT", "SECOND", "R")
        fill(rootOf(i))
        fill(rootOf(i, 1))
        let was = (told(rootOf(i)), told(rootOf(i, 1)))
        let size = i.disk.partitions[0].size
        func same() -> Bool { told(rootOf(i)) == was.0 && told(rootOf(i, 1)) == was.1 }
        var trouble = attempt(i, 600 * MB)
        check("\(kind), smaller: every file is there", trouble == nil && abs(i.disk.partitions[0].size - 600 * MB) <= MB && same(), "\(String(describing: trouble)) \(i.disk.partitions)")
        trouble = attempt(i, i.disk.most(i.disk.partitions[0]))
        check("\(kind), larger again: every file is there", trouble == nil && abs(i.disk.partitions[0].size - size) <= MB && same(), "\(String(describing: trouble)) \(i.disk.partitions)")
    }
}

/// APFS alone on the disk gets all that is free: macOS takes it to the last sector, more than whole megabytes.
private func checkMacToTheEnd(_ folder: String) {
    let i = Image(folder, "3g")
    i.layout("GPT", "APFS", "First", "R")
    fill(rootOf(i))
    let was = told(rootOf(i))
    var trouble = attempt(i, 1200 * MB)
    check("APFS alone, smaller: every file is there", trouble == nil && told(rootOf(i)) == was, "\(String(describing: trouble)) \(i.disk.partitions)")
    trouble = attempt(i, i.disk.most(i.disk.partitions[0]))
    let now = told(rootOf(i))
    check("APFS alone, larger up to the end of the disk: it is done, and it is said so", trouble == nil && i.disk.gaps.isEmpty && now == was, "\(String(describing: trouble)) \(difference(was, now)) \(i.disk.partitions) \(i.disk.gaps)")
}

/// A container of APFS beside is a disk of its own for macOS, and it has to let go of this one too.
private func checkBesideMac(_ folder: String) {
    let i = Image(folder, "3g")
    i.layout("GPT", "ExFAT", "FIRST", "900m", "APFS", "Second", "R")
    fill(rootOf(i))
    fill(rootOf(i, 1))
    let was = (told(rootOf(i)), told(rootOf(i, 1)))
    let desk = Desk(home: URL(fileURLWithPath: folder + "/home beside"))
    var trouble = desk.attempt(i, .resize(i.disk.partitions[0], 400 * MB), moved: at(.format) { chmod("/dev/r" + i.disk.bsd, 0o600) }) as? Trouble
    check("exFAT beside APFS: every file is there, on both", trouble == nil && i.disk.partitions[0].size == 400 * MB && told(rootOf(i)) == was.0 && told(rootOf(i, 1)) == was.1, "\(String(describing: trouble)) \(i.disk.partitions)")
    chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
    do { try performInChecks(.format(i.disk.partitions[0], .windows, "Том"), i.disk, tools: ownTools, images: true) } catch { check("NTFS beside APFS", false, "\(error)") }
    trouble = attempt(i, 300 * MB)
    check("NTFS beside APFS: the size is changed, the files beside are there", trouble == nil && i.disk.partitions[0].size == 300 * MB && told(rootOf(i, 1)) == was.1, "\(String(describing: trouble)) \(i.disk.partitions)")
}

/// The whole disk for nobody else. Just connected, it is held by macOS for a moment.
private func openWhole(_ i: Image) -> Int32 {
    for _ in 0..<50 {
        run("/usr/sbin/diskutil", "unmountDisk", i.bsd)
        chmod("/dev/r" + i.bsd, 0o600)
        let fd = open("/dev/r" + i.bsd, O_RDWR | O_EXLOCK | O_NONBLOCK)
        if fd >= 0 { return fd }
        usleep(200_000)
    }
    check("the whole disk is open", false, String(cString: strerror(errno)))
    return -1
}

/// The power goes after each of the writes to GPT, and then once more when the work is done again.
private func checkTableInterrupted(_ folder: String) {
    struct Cut: Error {}
    let i = Image(folder, "2g")
    i.layout("GPT", "ExFAT", "FIRST", "900m", "ExFAT", "SECOND", "R")
    let (first, second) = (i.disk.partitions[0], i.disk.partitions[1])
    func write(_ size: Int64, _ count: Int) {
        let fd = openWhole(i)
        defer { close(fd) }
        var left = count
        do {
            var table = try GPT(fd, 512, i.disk.size)
            try table.resize(first.start, size)
            try table.write(fd) { b, at in
                if left == 0 { throw Cut() }
                left -= 1
                check("written", pwrite(fd, b, b.count, off_t(at) * 512) == b.count, quiet: true)
            }
        } catch is Cut {} catch { check("the table is read", false, "\(error)") }
    }
    func seen() -> [Int64] {
        i.attachAgain()
        return i.disk.partitions.map(\.size)
    }
    for (once, twice) in [(1, 0), (2, 0), (3, 0), (4, 0), (1, 1), (2, 1), (3, 1), (3, 2), (3, 4), (4, 1), (4, 2), (4, 5), (5, 5)] {
        write(400 * MB, once)
        write(500 * MB, twice)
        let now = seen()
        check("GPT, the power went after write \(once) and then after \(twice): both partitions are there", now.count == 2 && now[1] == second.size && [first.size, 400 * MB, 500 * MB].contains(now[0]), "\(now)")
    }
    write(first.size, 99)
    check("the size is what it was", seen() == [first.size, second.size])
}

/// A disk copied to a larger one: its table ends where the smaller one did.
private func checkTableOfSmallerDisk(_ folder: String) {
    let i = Image(folder, "2g")
    i.layout("GPT", "ExFAT", "ONE", "900m", "free", "none", "R")
    fill(rootOf(i))
    let was = told(rootOf(i))
    let p = i.disk.partitions[0]
    let fd = openWhole(i)
    func read(_ at: Int64, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        pread(fd, &b, count, off_t(at) * 512)
        return b
    }
    func put(_ b: inout [UInt8], _ at: Int, _ n: Int64, _ count: Int = 8) { for k in 0..<count { b[at + k] = UInt8(truncatingIfNeeded: n >> (8 * k)) } }
    let back = (p.start + p.size) / 512 + 2047  // the last sector of the smaller disk
    let list = read(2, 128 * 128)
    for (at, other, place) in [(Int64(1), back, Int64(2)), (back, 1, back - 32)] {
        var h = read(1, 512)
        for (field, n) in [(24, at), (32, other), (48, back - 33), (72, place)] { put(&h, field, n) }
        put(&h, 16, 0, 4)
        put(&h, 16, Int64(crc32(h[..<92])), 4)
        pwrite(fd, list, list.count, off_t(place) * 512)
        pwrite(fd, h, 512, off_t(at) * 512)
    }
    close(fd)
    i.attachAgain()
    let d = i.disk
    let desk = Desk(home: URL(fileURLWithPath: folder + "/home small"))
    check("macOS shows a free place behind the end of the table", d.partitions.count == 1 && d.most(d.partitions[0]) > d.partitions[0].size + 500 * MB, "\(d.partitions) \(d.gaps)")
    var steps: Set<KeepStep> = []
    let trouble = desk.attempt(i, .resize(d.partitions[0], d.most(d.partitions[0]))) { step, _ in steps.insert(step) }
    let most = (back - 34 + 1) * 512 - d.partitions[0].start
    check("the table is for a smaller disk: it is said before the files are copied, and how large it may be", trouble as? Trouble == .smallTable(most / Gap.step * Gap.step) && steps == [.list] && told(rootOf(i)) == was && desk.isEmpty, "\(String(describing: trouble)) \(steps)")
}
