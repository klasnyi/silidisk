import AppKit

/// The page of the size: where it is offered, what it lets through, and that files are never at risk by a click.
func checkSizeGuards() {
    print("The size of a partition")
    let GB: Int64 = 1_000_000_000
    let disk = toResize
    let (first, second) = (disk.partitions[0], disk.partitions[1])
    func offers(_ d: Disk) -> Int {
        let s = Stage("", [d], sampleWork([d]))
        s.browser.showDisk(d)  // that of the Mac is not shown by itself
        return d.partitions.indices.filter { n in
            s.choose(n)
            return s.count(L("Change Partition Size…")) + s.count(L("Divide Disk…")) > 0
        }.count
    }
    func with(_ change: (inout Disk) -> Void) -> Disk {
        var d = disk
        change(&d)
        return d
    }
    check("it is offered for NTFS and exFAT", offers(disk) == 2)
    let only = with { d in
        d.partitions.removeLast()
        d.partitions[0].size = 999 * GB / Gap.step * Gap.step
        d.gaps = []
    }
    var s = Stage("", [only], sampleWork([only]))
    s.press(L("Divide Disk…"))
    check("the only partition: one divides the disk, and half of it is offered", s.count(L("Change Partition Size…")) == 0 && s.all(NameField.self)[0].stringValue.hasPrefix("499") && s.texts.contains(L("Divide the disk “\(archive)”")) && s.find(L("Divide Disk")) != nil && s.find(L("Change Size")) == nil, s.all(NameField.self)[0].stringValue)
    check("not on the disk of the Mac, on one that is write-protected, and on one with logical partitions", [with { $0.kind = .builtIn }, with { $0.writable = false }, with { $0.logical = true }].allSatisfy { offers($0) == 0 })
    check("not for exFAT that is not connected: its files could not be kept", offers(with { $0.partitions[1].mounts = [] }) == 1)
    check("not for NTFS on sectors of 4096 bytes", offers(with { $0.sector = 4096 }) == 1)
    check("not for a format nobody knows, and not for old FAT", offers(with { $0.partitions[0].format = nil; $0.partitions[1].format = .fat }) == 0)
    check("not where there is nothing to choose", offers(with { $0.partitions[0].used = $0.partitions[0].size; $0.partitions[1].used = 300 * GB; $0.gaps = [] }) == 0)

    check("the free place right behind it can be added, and no other", disk.most(first) == first.size && disk.most(second) > second.size && disk.most(second) <= 1000 * GB - second.start)
    func suits(_ p: Partition, _ size: Int64) -> Bool { Job.resize(p, size / Gap.step * Gap.step).suits(disk) }
    check("a size that fits", suits(first, 400 * GB) && suits(second, 450 * GB))
    check("not larger than there is place, not nothing, not the same", !suits(first, 501 * GB) && !suits(second, 600 * GB) && !suits(first, 0) && !Job.resize(first, first.size).suits(disk))
    check("only whole megabytes", !Job.resize(first, 400 * GB + 512).suits(disk))
    let smaller = Job.resize(first, 400 * GB / Gap.step * Gap.step).result(disk)
    check("the disk afterwards: the free place is there, and the partition beside is the same", smaller.partitions[0].size < first.size && smaller.partitions[1] == second && smaller.gaps.count == 2)

    // Without a copy exFAT must not get to the part of the work that empties it.
    var asked: [String] = []
    func work(_ d: Disk, _ trouble: Trouble? = nil) -> Work {
        var w = sampleWork([d])
        w.change = { _, job, stop, _, done in
            asked.append("change")
            done(trouble, [d])
        }
        w.keep = { _, _, _, _, _, _ in asked.append("keep") }
        return w
    }
    s = Stage("", [disk], work(disk))
    s.press(L("Change Partition Size…"), of: 1)
    s.type("400")
    s.press(L("Change Size"))
    check("exFAT: its files go to this Mac first", asked == ["keep"], "\(asked)")
    asked = []
    s = Stage("", [disk], work(disk))
    s.press(L("Change Partition Size…"), of: 0)
    check("nothing is chosen yet: there is nothing to press", s.find(L("Change Size"))?.isEnabled == false)
    s.type("400")
    check("NTFS: not before the person has said that important files are copied", s.find(L("Change Size"))?.isEnabled == false)
    s.press(L("Important files have been copied to another location"))
    check("now it can be done", s.find(L("Change Size"))?.isEnabled == true)
    s.type("100")
    check("smaller than the files: it is said so, and cannot be pressed", s.find(L("Change Size"))?.isEnabled == false && s.texts.contains(L("Allowed size: from \(bytes(s.browser.least(first))) to \(bytes(first.size)).")), "\(s.texts)")
    s.type("abc")
    check("not a number", s.find(L("Change Size"))?.isEnabled == false)
    s.type("400")
    s.press(L("Change Size"))
    check("NTFS: the work is done on the disk itself", asked == ["change"], "\(asked)")

    asked = []
    s = Stage("", [disk], work(disk, .tooSmall(350 * GB, .snapshots)))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("330")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    check("the exact size is known only now: it is said how small it may be, and why", s.texts.contains(Trouble.tooSmall(350 * GB, .snapshots).words(.resize(first, 330 * GB))), "\(s.texts)")
    s.press(L("Choose Another Size"))
    s.type("345")
    check("and the page knows it from now on", s.texts.contains(L("Allowed size: from \(bytes(350 * GB)) to \(bytes(first.size)).")), "\(s.texts)")

    // The power went between the volume and the table: the same size has to be offered again, whichever of them is shorter.
    let short = with { d in
        d.partitions[0].length = 350 * GB
        d.partitions[0].used = 100 * GB
        d.gaps = []
    }
    let half = short.partitions[0]
    check("a volume shorter than its partition: the size may be the same, or that of the volume", Job.resize(half, half.size).suits(short) && Job.resize(half, 350 * GB / Gap.step * Gap.step).suits(short) && short.most(half) == half.size)
    check("a volume a block shorter than its partition is an ordinary one", !with { $0.partitions[0].length = first.size - 4096 }.partitions[0].isShort)
    s = Stage("", [short], work(short))
    check("a change that was not finished is seen on the page of the disk", s.texts.contains(L("Only \(bytes(350 * GB)) of this partition is available in Windows and macOS: a size change wasn’t completed or was made by another app. The files have been kept. To get the rest back, click “Change Partition Size…”.")), "\(s.texts)")
    let shut = Stage("", [{ var d = short; d.writable = false; return d }()], work(short))
    check("and not where the size cannot be changed", !shut.texts.contains { $0.contains("“Change Partition Size…”") || $0.contains("«Изменить размер раздела…»") }, "\(shut.texts)")
    check("free is what the volume has free, not the partition", s.texts.contains(L("\(bytes(100 * GB)) used, \(bytes(250 * GB)) available")), "\(s.texts)")
    s.press(L("Change Partition Size…"), of: 0)
    check("it is said that the last change was not finished", s.texts.contains(L("Only \(bytes(350 * GB)) of this partition is available in Windows and macOS: a size change wasn’t completed or was made by another app. The files have been kept. Choose a size.")), "\(s.texts)")
    check("nothing is to be moved for that, and nothing else is said", s.texts.contains { $0.hasPrefix(L("The files stay in place. In case of a power failure, connect the disk to this Mac first, not to a Windows computer.")) }, "\(s.texts)")
    s.press(L("Important files have been copied to another location"))
    asked = []
    s.press(L("Change Size"))
    check("and it can be finished with the size it has", asked == ["change"], "\(asked)")

    let huge = with { d in
        d.size = 40_000 * GB
        d.table = .gpt
        d.partitions[0].block = 4096
        d.partitions.removeLast()
        d.gaps = [Gap(start: first.start + first.size, size: 39_000 * GB)]
    }
    check("NTFS with blocks of 4 KB: no larger than Windows takes", huge.most(huge.partitions[0]) == 4096 * Int64(UInt32.max) / Gap.step * Gap.step)

    s = Stage("", [disk], work(disk))
    s.press(L("Change Partition Size…"), of: 0)
    check("smaller: files are moved, and it is said so", s.texts.contains { $0.hasPrefix(L("The files stay on the disk. The files in the part being freed will be moved and verified. In case of a power failure, connect the disk to this Mac first, not to a Windows computer.")) })
    let lonely = with { $0.gaps = [Gap(start: first.start + first.size, size: 100 * GB)] }
    s = Stage("", [lonely], work(lonely))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("550")
    check("larger: nothing is moved, and nothing else is said", s.texts.contains { $0.hasPrefix(L("The files stay in place. In case of a power failure, connect the disk to this Mac first, not to a Windows computer.")) }, "\(s.texts)")
    s = Stage("", [disk], work(disk))
    s.press(L("Change Partition Size…"), of: 1)
    check("exFAT: it is said beforehand what does not come back", s.texts.contains { $0.hasPrefix(L("Not kept: the Trash and previous versions of documents.")) })
    let odd = with { $0.partitions[1].format = .fat32; $0.partitions[1].label = "ФИЛЬМЫ" }
    s = Stage("", [odd], work(odd))
    s.press(L("Change Partition Size…"), of: 1)
    check("FAT32 with a name macOS cannot give: it is said beforehand which it will be", s.texts.contains { $0.contains(L("The name will change to “\("NEW VOLUME")”: macOS doesn’t support the current name.")) }, "\(s.texts)")
    s = Stage("", [disk], work(disk, .unread("/Фото/1.jpg")))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    check("a file that cannot be read is named", s.texts.contains { $0.contains("/Фото/1.jpg") }, "\(s.texts)")
    var ended = false
    var slow = work(disk)
    slow.change = { _, _, stop, _, done in
        DispatchQueue.global().async {
            while !stop.isAsked { usleep(1000) }
            usleep(500_000)
            ended = true
            stop.over.signal()
            DispatchQueue.main.async { done(.stopped, [disk]) }
        }
    }
    s = Stage("", [disk], slow)
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    s.browser.fallAsleep()
    check("the Mac falls asleep: the work has ended before that", ended)
    s.wait(0.2)
    check("and it is said why, and that the size is what it was", s.texts.contains(L("The operation was stopped because the Mac went to sleep. All files have been kept.")) && s.browser.moving == nil, "\(s.texts)")
    ended = false
    s = Stage("", [disk], slow)
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    s.press(L("Stop"))
    check("stopped by the person: the button has heard it", s.find(L("Stop"))?.isEnabled == false)
    s.wait(0.8)
    check("and it is said so", ended && s.texts.contains(Trouble.stopped.words(.resize(first, 400 * GB))), "\(s.texts)")
    var last = work(disk), go: (() -> Void)?
    last.change = { _, _, stop, said, _ in go = { stop.refuse(); said("x") } }
    s = Stage("", [disk], last)
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    check("until the last step the work can be stopped", s.find(L("Stop"))?.isHidden == false)
    go?()
    check("and then the button goes away", s.find(L("Stop"))?.isHidden ?? true)
    let answers: [(Trouble, Trouble)] = [
        (.refused(.notClosed), .notClosed), (.refused(.asleep), .onlyRead(.asleep)), (.refused(.damaged), .onlyRead(.damaged)),
        (.before(.init(code: EPERM, why: "")), .unfit), (.before(.init(code: EIO, why: "")), .unfit), (.before(.init(code: ENOMEM, why: "")), .unchanged(Int(ENOMEM))),
        (.moving(.init(code: ECANCELED, why: "")), .stopped), (.moving(.init(code: EBADMSG, why: "/a")), .unread("/a")), (.moving(.init(code: EILSEQ, why: "")), .spoils),
        (.moving(.init(code: EIO, why: "")), .failed(nil)),
    ]
    check("every answer of the engine has its own words", answers.allSatisfy { $0.0 == $0.1 }, "\(answers.filter { $0.0 != $0.1 })")
    s = Stage("", [disk], work(disk, .between(200 * GB, 450 * GB)))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    check("just this size cannot be made: another one can be chosen at once", s.find(L("Choose Another Size")) != nil && s.texts.contains { $0.contains(bytes(450 * GB)) && $0.contains(bytes(200 * GB)) }, "\(s.texts)")
    let new = with { $0.partitions[0].used = 100_000_000 }
    s = Stage("", [new], work(new))
    s.press(L("Change Partition Size…"), of: 0)
    check("a nearly empty NTFS: the smallest size is told as not certain", s.texts.contains { $0.hasPrefix(L("Minimum size: about \(bytes(s.browser.least(new.partitions[0]))) (required for the files). The exact value will be known after the password is entered, before any changes are made.")) }, "\(s.texts)")
    for why in [NTFS.OnlyRead.asleep, .damaged, .smallBlocks] {
        check("only for reading: the words are those of the page of files", Trouble.onlyRead(why).words(.resize(first, 400 * GB)).contains(why.words))
    }
    let away = with { $0.partitions[0].used = nil; $0.gaps = [Gap(start: first.start + first.size, size: 100 * GB)] }
    s = Stage("", [away], work(away))
    s.press(L("Change Partition Size…"), of: 0)
    check("not connected: it is not said how much the files need", s.texts.contains { $0.hasPrefix(L("The partition can’t be reduced: it isn’t mounted, the size of its files is unknown.")) }, "\(s.texts)")
    let empty = with { $0.partitions[1].used = 1_000_000 }
    s = Stage("", [empty], work(empty))
    s.press(L("Change Partition Size…"), of: 1)
    check("nearly empty: the smallest size is that of the app, not of the files", s.texts.contains { $0.hasPrefix(L("Minimum partition size in Silidisk: \(bytes(Gap.least)).")) }, "\(s.texts)")
    let taken = Trouble.lost.words(.resize(first, 330 * GB))
    check("NTFS taken out in the middle: nobody is told that the files are gone", taken != Trouble.lost.words(.format(first, .windows, "")) && Trouble.lost.words(.resize(odd.partitions[1], 330 * GB)) == Trouble.lost.words(.format(first, .windows, "")))
    checkNumbersOfTable()

    let full = with { $0.entries = 4 }
    s = Stage("", [full], work(full))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    check("four partitions on MBR: it is said beforehand that there can be no new one", s.texts.contains(L("A new partition can’t be created in the freed space: this disk can have up to four partitions.")))
    s.type("499.9")
    check("too little is set free: it is said beforehand", s.texts.contains(L("The freed space will be too small for a new partition (minimum: \(bytes(Gap.least))), and it can’t be joined back.")), "\(s.texts)")

    // macOS tells of its own formats, and it takes a moment.
    let mine = with { d in
        d.table = .gpt
        d.partitions[1].format = .apfs
        d.partitions[1].container = "disk99"
    }
    var mac = work(mine)
    var answer: ((Int64?) -> Void)?
    mac.least = { _, done in answer = done }
    s = Stage("", [mine], mac)
    s.press(L("Change Partition Size…"), of: 1)
    s.type("310")
    answer?(200 * GB)
    s.wait(0.1)
    check("APFS: how small it may be is told by macOS, and the size typed meanwhile stays", s.texts.contains { $0.contains(bytes(s.browser.least(second, 220 * GB))) } && s.all(NameField.self)[0].stringValue.hasPrefix("310"), "\(s.texts)")
}

/// A GPT whose sums are right and whose numbers are not: nothing may be reckoned from them, least of all a place to write to.
private func checkNumbersOfTable() {
    let path = NSTemporaryDirectory() + "table \(UUID().uuidString)", size: Int64 = 1 << 30, end = size / 512
    let fd = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
    defer {
        close(fd)
        unlink(path)
    }
    ftruncate(fd, size)
    func put(_ b: inout [UInt8], _ at: Int, _ n: Int64, _ count: Int = 8) { for k in 0..<count { b[at + k] = UInt8(truncatingIfNeeded: n >> (8 * k)) } }

    // The old table: two partitions, 1 to 101 MB and 201 to 301 MB.
    let MB: Int64 = 1 << 20
    func old(_ second: UInt8 = 7) -> Trouble? { odd {
        var b = [UInt8](repeating: 0, count: 512)
        for (n, kind, from) in [(0, UInt8(7), Int64(2048)), (1, second, 201 * 2048)] {
            b[446 + 16 * n + 4] = kind
            put(&b, 446 + 16 * n + 8, from, 4)
            put(&b, 446 + 16 * n + 12, 100 * 2048, 4)
        }
        (b[510], b[511]) = (0x55, 0xAA)
        pwrite(fd, b, 512, 0)
    } }
    var disk = sampleDisks[1]
    (disk.table, disk.size, disk.entries) = (.mbr, size, 2)
    for (n, start) in [MB, 201 * MB].enumerated() { (disk.partitions[n].start, disk.partitions[n].size) = (start, 100 * MB) }
    func odd(_ write: () -> Void = {}) -> Trouble? {
        write()
        do { _ = try resizeInTable(fd, disk, MB, 150 * MB) } catch { return error as? Trouble ?? .gone }
        return nil
    }
    check("MBR: the partition may grow up to its neighbour", old() == nil)
    check("MBR: not over it", { do { _ = try resizeInTable(fd, disk, MB, 250 * MB); return false } catch { return error as? Trouble == .odd } }())
    check("MBR: not where Windows has made logical partitions", old(0x0F) == .odd)
    disk.partitions[1].start += MB
    check("MBR: not if the table has changed since the person has seen it", old() == .odd)
    disk.partitions[1].start -= MB
    disk.entries = 1
    check("MBR: not if it tells of something macOS does not show", old() == .odd)

    /// Fields of the header, of its copy and of the first line, by where they are.
    func read(_ head: [Int: Int64] = [:], _ copy: [Int: Int64] = [:], _ line: [Int: Int64] = [:]) -> Trouble? {
        var list = [UInt8](repeating: 0, count: 128 * 128)
        for (at, n) in [0: 7, 32: 2048, 40: 409_600 - 1].merging(line, uniquingKeysWith: { $1 }) { put(&list, at, n) }
        for (at, other, place, fields) in [(Int64(1), end - 1, Int64(2), head), (end - 1, 1, end - 33, copy)] {
            var h = [UInt8](repeating: 0, count: 512)
            h.replaceSubrange(0..<8, with: Array("EFI PART".utf8))
            for (at, n, count) in [(8, 0x10000, 4), (12, 92, 4), (88, Int64(crc32(list[...])), 4), (80, 128, 4), (84, 128, 4)] { put(&h, at, n, count) }
            for (at, n) in [24: at, 32: other, 40: 34, 48: end - 34, 72: place].merging(fields, uniquingKeysWith: { $1 }) { put(&h, at, n) }
            put(&h, 16, Int64(crc32(h[..<92])), 4)
            // Where the header says, if there is such a place.
            pwrite(fd, list, list.count, off_t(fields[72].flatMap { $0 < end ? $0 : nil } ?? place) * 512)
            pwrite(fd, h, 512, off_t(at) * 512)
        }
        do {
            let t = try GPT(fd, 512, size)
            return t.lines.map(\.size) == [(409_600 - 2048) * 512] ? nil : .changed
        } catch { return error as? Trouble ?? .gone }
    }
    check("GPT: a table as it should be is read", read() == nil)
    (disk.table, disk.partitions) = (.gpt, [disk.partitions[0]])
    var sector = [UInt8](repeating: 0, count: 512)
    (sector[450], sector[510], sector[511]) = (0xEE, 0x55, 0xAA)
    pwrite(fd, sector, 512, 0)
    (disk.partitions[0].start, disk.partitions[0].size) = (2048 * 512, (409_600 - 2048) * 512)
    check("GPT: the table is the one the person has seen", odd() == nil)
    disk.entries = 2
    check("GPT: not if it tells of something macOS does not show", odd() == .odd)
    disk.entries = 1
    disk.partitions[0].size -= MB
    check("GPT: not if the table has changed since the person has seen it", odd() == .odd)
    sector[466] = 7
    pwrite(fd, sector, 512, 0)
    disk.partitions[0].size += MB
    check("GPT: not with a second list of partitions for old systems", odd() == .odd)
    sector[466] = 0
    pwrite(fd, sector, 512, 0)
    check("GPT: with the usual guard in its place", odd() == nil)
    for (what, at) in [("header", off_t(512 + 60)), ("list", 2 * 512 + 60), ("copy", off_t(end - 1) * 512 + 60)] {
        _ = read()
        var byte: UInt8 = 0
        pread(fd, &byte, 1, at)
        byte ^= 1
        pwrite(fd, &byte, 1, at)
        check("GPT: one wrong byte in the \(what)", { do { _ = try GPT(fd, 512, size); return false } catch { return error as? Trouble == .odd } }())
    }
    let far = Int64.max
    for (name, head, copy, line) in [
        ("a partition that ends before it begins", [:], [:], [40: 100]), ("where the copy is", [32: far], [:], [:]), ("where the copy is, a little less", [32: 1 << 51], [:], [:]), ("the end of the partitions", [48: far], [:], [:]),
        ("the beginning of the partitions", [40: far], [:], [:]), ("where the list of the copy is", [:], [72: far], [:]), ("where the list is", [72: 2048], [:], [:]),
        ("how many lines there are and how long they are", [80: -1], [80: -1], [:]), ("the end of a partition", [:], [:], [40: far]), ("a partition below nothing", [:], [:], [32: Int64.min]),
    ] as [(String, [Int: Int64], [Int: Int64], [Int: Int64])] {
        let trouble = read(head, copy, line)
        check("GPT, a wild number: \(name)", trouble == .odd, "\(String(describing: trouble))")
    }
}
