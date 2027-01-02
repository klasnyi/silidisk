import AppKit

func partitionAgreement(_ name: String) -> String { L("I understand that all files on the partition “\(name)” will be deleted") }

private let GB: Int64 = 1 << 30
private let first = Partition(label: "ONE", size: 20 * GB, used: 5, format: .exFAT, start: Gap.step, bsd: "disk77s1")
private let second = Partition(
    label: "TWO", size: 10 * GB, used: 5, format: .fat32, start: 21 * GB, bsd: "disk77s2", volumes: ["disk77s2"], mounts: ["/Volumes/TWO"], mounted: ["/Volumes/TWO"])
private let space = Gap(start: 31 * GB, size: 20 * GB, after: "disk77s2")
private let stick = Disk(
    id: 7, bsd: "disk77", kind: .stick, model: "Vela", serial: "A1", size: 60 * GB, partitions: [first, second], table: .mbr, gaps: [space],
    entries: 2)

/// Every condition of changing partitions, on invented disks. Nothing real can be touched: all the tools are replaced here.
func checkPartitionGuards() {
    func with(_ d: Disk = stick, _ change: (inout Disk) -> Void) -> Disk {
        var d = d
        change(&d)
        return d
    }
    let gpt = with {
        $0.table = .gpt
        $0.entries = 3
        $0.partitions[1].format = .apfs
        $0.partitions[1].container = "disk78"
        $0.partitions[1].volumes = ["disk78s1"]
    }
    let (one, two) = (stick.partitions[0], stick.partitions[1])
    var done: [String] = []
    /// `now`: what the system says about the disk at first; `meanwhile`: how it changes while the person types the password.
    func attempt(
        _ job: Job, _ asked: Disk = stick, now: Disk? = nil, gone: Bool = false, fails: String = "", with why: Trouble = .failed(-1),
        password: Bool = true, meanwhile: ((inout Disk) -> Void)? = nil, closing: ((inout Disk) -> Void)? = nil,
        spoils: ((inout Disk) -> Void)? = nil, slow: Int = 0, odd: Bool = false, known: Known = Known()
    ) -> Trouble? {
        var hurry = slow
        var late: Disk?
        var disk = now ?? asked
        done = []
        func apply() {
            guard let job = job.on(disk) else { return }
            disk = job.result(disk)
            for i in disk.partitions.indices where disk.partitions[i].bsd.isEmpty { disk.partitions[i].bsd = "disk77s9" }
            disk.entries = disk.partitions.count + (asked.entries - asked.partitions.count)
            // NTFS comes later than the exFAT before it.
            if job.purpose == .windows, let i = disk.partitions.firstIndex(where: { $0.start == job.place }) {
                disk.partitions[i].format = .exFAT
            }
            spoils?(&disk)
        }
        let tools = Tools(
            disks: {
                if hurry > 0, let late {
                    hurry -= 1
                    return [late]
                }
                return gone ? [] : [disk]
            },
            diskutil: { a, _ in
                done.append(a.joined(separator: " "))
                if a[0] == fails { throw why }
                switch a[0] {
                case "unmount", "unmountDisk":
                    for i in disk.partitions.indices { (disk.partitions[i].mounts, disk.partitions[i].mounted) = ([], []) }
                    closing?(&disk)
                case "eraseVolume", "apfs", "addPartition", "partitionDisk", "rename":
                    apply()
                    // For a moment the system does not know what is on the others.
                    late = disk
                    for i in disk.partitions.indices { late!.partitions[i].format = nil }
                default: break
                }
            },
            open: {
                done.append("open " + $0)
                if fails == "open" { throw why }
                guard password else { throw Trouble.password }
                meanwhile?(&disk)
                return Foundation.open("/dev/null", O_RDWR)
            },
            openToRead: {
                done.append("read " + $0)
                guard password else { throw Trouble.password }
                return Foundation.open("/dev/null", O_RDONLY)
            },
            ntfs: { _, at, size, _, n in
                if fails == "ntfs" { throw Trouble.ntfs("no") }
                done.append("ntfs \(at) \(size) \(n)")
                if let i = disk.partitions.firstIndex(where: { $0.bsd == "disk77s9" }) { disk.partitions[i].format = .ntfs }
            }, label: { _, size, _, n in
                done.append("label \(size) \(n)")
                apply()
                if fails == "label" { throw Trouble.ntfs("not closed") }
            }, table: { _, d, start, size, before in
                try before()
                done.append("table \(start) \(size)")
                apply()
                if job.purpose == .windows { disk.partitions[disk.partitions.count - 1].format = .ntfs }
            }, read: { _, _ in if odd { throw Trouble.odd } }, known: known, wait: {})
        do {
            try performInChecks(job, asked, tools: tools, images: false)
            return nil
        } catch { return error as? Trouble }
    }
    func works(_ what: String, _ job: Job, on d: Disk = stick, now: Disk? = nil, _ steps: String...) {
        let got = attempt(job, d, now: now)
        check(what, got == nil && done == steps, "\(String(describing: got)), done: \(done)")
    }
    func refused(_ what: String, _ job: Job, _ why: Trouble, _ d: Disk = stick, now: Disk? = nil) {
        let got = attempt(job, d, now: now)
        check(what, got == why && done.isEmpty, "\(String(describing: got)), done: \(done)")
    }

    print("Partitions: what is allowed")
    works("deleted: closed first, without force", .delete(two), "unmount disk77s2", "eraseVolume free free disk77s2")
    works("deleted, not connected", .delete(one), "eraseVolume free free disk77s1")
    works(
        "APFS is deleted together with its container", .delete(gpt.partitions[1]), on: gpt, "unmountDisk disk78",
        "apfs deleteContainer disk77s2 free free 0")
    works(
        "formatted, the name in capital letters", .format(one, .tv, "kino"), "eraseVolume MS-DOS FAT32 KINO disk77s1")
    works(
        "APFS is formatted by a command of its own", .format(gpt.partitions[1], .both, "KINO"), on: gpt, "unmountDisk disk78",
        "apfs deleteContainer disk77s2 ExFAT KINO 0")
    let bareAPFS = with(gpt) {
        $0.partitions[1].volumes = []
        ($0.partitions[1].mounts, $0.partitions[1].mounted) = ([], [])
    }
    works(
        "APFS with nothing connected that we show: closed all the same", .delete(bareAPFS.partitions[1]), on: bareAPFS, "unmountDisk disk78",
        "apfs deleteContainer disk77s2 free free 0")
    let joined = Job.format(gpt.partitions[1], .both, "KINO").result(gpt)
    check(
        "APFS is formatted: the free place after it joins it, and this is shown", joined.gaps.isEmpty && joined.partitions[1].size == 30 * GB,
        "\(joined)")
    works(
        "GPT: created after the last one, the hidden ones count", .create(space, 5 * GB, .mac, "Кино"), on: gpt,
        "addPartition disk77s2 APFS Кино \(5 * GB)B")
    works("GPT: all of the free place", .create(space, space.size, .both, "KINO"), on: gpt, "addPartition disk77s2 ExFAT KINO 0")
    works(
        "MBR: the disk is closed, the table is changed by the app", .create(space, 5 * GB, .both, "KINO"), "unmountDisk disk77",
        "open /dev/rdisk77", "table \(31 * GB) \(5 * GB)", "eraseVolume ExFAT KINO disk77s9", "mountDisk disk77")
    works(
        "MBR, NTFS: one password, the partition is ready before the system sees it", .create(space, 5 * GB, .windows, "Кино и сериалы"),
        "unmountDisk disk77", "open /dev/rdisk77", "ntfs \(31 * GB) \(5 * GB) Кино и сериалы", "table \(31 * GB) \(5 * GB)",
        "mountDisk disk77")
    let empty = with {
        $0.partitions = []
        $0.entries = 0
        $0.gaps = [Gap(start: Gap.step, size: 59 * GB)]
    }
    let half = Job.create(empty.gaps[0], 5 * GB, .both, "KINO")
    works(
        "an empty MBR the app has not seen before: read before it is written", half, on: empty, "unmountDisk disk77", "open /dev/rdisk77",
        "table \(Gap.step) \(5 * GB)", "eraseVolume ExFAT KINO disk77s9", "mountDisk disk77")
    let left = Known()
    left.add(empty)
    check(
        "an empty MBR left by the app itself is made anew without a password, the rest stays free",
        attempt(half, empty, known: left) == nil && done == ["partitionDisk disk77 2 MBR ExFAT KINO \(5 * GB)B free free 0"], "\(done)")
    let bare = with(empty) { $0.table = .gpt }
    works("an empty GPT", half, on: bare, "partitionDisk disk77 2 GPT ExFAT KINO \(5 * GB)B free free 0")
    let holes = with { $0.holes = true }
    for (job, last) in [(Job.delete(two), "free free"), (.format(two, .both, "KINO"), "ExFAT KINO")] {
        works(
            "free space on MBR: the table is read first, the disk stays connected", job, on: holes, "read /dev/rdisk77", "unmount disk77s2",
            "eraseVolume \(last) disk77s2")
        let known = Known()
        known.add(holes)
        check("the table is known: no password", attempt(job, holes, known: known) == nil && !done.contains { $0.hasPrefix("read") }, "\(done)")
        check(
            "something hidden in the table: nothing is touched", attempt(job, holes, odd: true) == .odd && done == ["read /dev/rdisk77", "mountDisk disk77"],
            "\(done)")
        check(
            "no password to read the table: nothing is touched",
            attempt(job, holes, password: false) == .noAccess && done == ["read /dev/rdisk77", "mountDisk disk77"], "\(done)")
        let after = Known()
        _ = attempt(job, stick, known: after)
        check("after its own work the app knows the table", after.has(with(job.result(stick)) { $0.entries = $0.partitions.count }))
    }
    let renamed = Known()
    check(
        "renamed: the table has not been read, and it is not taken for a known one",
        attempt(.rename(one, "KINO"), holes, known: renamed) == nil && !renamed.has(holes))
    let failed = Known()
    failed.add(holes)
    _ = attempt(.delete(two), holes, fails: "eraseVolume", known: failed)
    check("diskutil failed on the way: the table is not known any more", !failed.has(holes))
    let written = Known()
    written.add(holes)
    check("somebody has written to the table, macOS has made new records: it is not known any more", !written.has(with(holes) { $0.partitions[0].id = 99 }))
    check("the system needs time to look at the partitions: not taken for a failure", attempt(.delete(two), slow: 5) == nil)
    works("renamed", .rename(one, "KINO"), "mount disk77s1", "rename disk77s1 KINO")
    let ntfs = with { $0.partitions[1].format = .ntfs }
    works(
        "NTFS is renamed by the engine", .rename(ntfs.partitions[1], "Кино"), on: ntfs, "unmount disk77s2", "open /dev/rdisk77s2",
        "label \(10 * GB) Кино", "mount disk77s2")
    works(
        "the numbers have changed places: the partition is found by where it lies", .delete(one),
        now: with { ($0.partitions[0].bsd, $0.partitions[1].bsd) = ("disk77s2", "disk77s1") },
        "eraseVolume free free disk77s2")

    // macOS puts APFS right after the partition before, not at a round number.
    check(
        "a partition a little before the free place is recognised as the new one",
        attempt(.create(space, 5 * GB, .mac, "KINO"), gpt, spoils: { $0.partitions[2].start -= Gap.step - 512 }) == nil)

    print("Partitions: what is refused before anything is touched")
    let create = Job.create(space, 5 * GB, .both, "KINO")
    check("no such disk", attempt(.delete(one), stick, gone: true) == .gone && done.isEmpty, "\(done)")
    refused("another serial number", .delete(one), .changed, now: with { $0.serial = "A2" })
    refused("the partition is not there", .delete(two), .changed, now: with { $0.partitions.removeLast() })
    refused("the partition has another size", .delete(two), .changed, now: with { $0.partitions[1].size -= 512 })
    refused("the partition lies elsewhere", .delete(two), .changed, now: with { $0.partitions[1].start += 512 })
    refused("one more partition", .delete(two), .changed, now: with { $0.partitions.append(Partition(label: "", size: 9, used: nil, format: nil, start: 40 * GB)) })
    refused("one more partition, a hidden one", create, .changed, now: with { $0.entries = 3 })
    refused("the free place is not what it was", create, .changed, now: with { $0.gaps[0].size -= Gap.step })
    refused("another table", create, .changed, now: with { $0.table = .gpt })
    for (what, change) in [
        ("the built-in disk", { $0.kind = .builtIn }), ("the disk macOS has started from", { $0.running = true }),
        ("a part of a RAID set", { $0.partitions[0].format = .raid }),
    ] as [(String, (inout Disk) -> Void)] {
        for job in [Job.delete(two), .format(two, .both, "KINO"), create, .rename(two, "KINO")] {
            refused("\(what): \(job.name.prefix(4)) \(job.purpose.map { "\($0)" } ?? "")", job, .locked, with(stick, change))
        }
    }
    refused("an image of a disk", .delete(two), .image, with { $0.image = true })
    refused("write-protected", .delete(two), .readOnly, with { $0.writable = false })
    let logical = with { $0.logical = true }
    refused("a disk with logical partitions: deleting", .delete(two), .unsuitable, logical)
    refused("a disk with logical partitions: formatting", .format(two, .both, "KINO"), .unsuitable, logical)
    refused("a disk with logical partitions: creating", create, .unsuitable, logical)
    refused("no partition table", .format(one, .both, "KINO"), .unsuitable, with { $0.table = .none })
    refused("APFS on one partition of MBR: diskutil loses such a partition", .format(two, .mac, "KINO"), .unsuitable)
    refused("APFS in the free place of MBR", .create(space, 5 * GB, .mac, "KINO"), .unsuitable)
    refused("a fifth partition on MBR", create, .unsuitable, with { $0.entries = 4 })
    let head = with(gpt) { $0.gaps = [Gap(start: Gap.step, size: 5 * GB)] }
    refused("GPT, before the first partition", .create(head.gaps[0], 5 * GB, .both, "KINO"), .unsuitable, head)
    refused("larger than the free place", .create(space, 21 * GB, .both, "KINO"), .unsuitable)
    refused("too small", .create(space, Gap.step, .both, "KINO"), .unsuitable)
    refused("a name FAT32 does not take", .format(two, .tv, "КИНО"), .unsuitable)
    let tiny = with { $0.partitions[1].size = 20 << 20 }
    refused("FAT32 on a partition that is too small", .format(tiny.partitions[1], .tv, "KINO"), .unsuitable, tiny)
    let huge = with(gpt) {
        $0.size = 3000 * GB
        $0.partitions[1].size = 1500 * GB
        $0.gaps = [Gap(start: 1521 * GB, size: 1000 * GB, after: "disk77s2")]
    }
    refused("APFS becomes FAT32 and together with the free place is over 2 TB", .format(huge.partitions[1], .tv, "KINO"), .unsuitable, huge)
    refused("a new name FAT32 does not take", .rename(two, "КИНО"), .unsuitable)
    refused("NTFS on sectors of 4096 bytes", .format(two, .windows, "KINO"), .unsuitable, with { $0.sector = 4096 })

    print("Partitions: what goes wrong on the way")
    for job in [Job.delete(two), .format(two, .both, "KINO"), .rename(ntfs.partitions[1], "Кино")] {
        let got = attempt(job, job.purpose == nil && job.lost == nil ? ntfs : stick, fails: "unmount", with: .busy([1]))
        check(
            "in use: nothing is touched, the holder is named", got == .busy([1]) && done == ["unmount disk77s2", "mountDisk disk77"],
            "\(String(describing: got)), \(done)")
    }
    check(
        "in use when a partition is created: the disk is opened again",
        attempt(create, fails: "unmountDisk", with: .busy([1])) == .busy([1]) && done == ["unmountDisk disk77", "mountDisk disk77"], "\(done)")
    check(
        "no password for the table: nothing has changed, and that is what is said",
        attempt(create, password: false) == .noAccess && done == ["unmountDisk disk77", "open /dev/rdisk77", "mountDisk disk77"], "\(done)")
    let got = attempt(create, meanwhile: { $0.serial = "A2" })
    check(
        "another disk while the window with the password is open: the table is not touched",
        got == .changed && !done.contains { $0.hasPrefix("table") }, "\(String(describing: got)), \(done)")
    for (what, change) in [
        ("another disk", { $0.serial = "A2" }), ("connected again", { $0.partitions[1].mounted = ["/Volumes/TWO"] }),
        ("a partition is gone", { $0.partitions.removeFirst() }),
    ] as [(String, (inout Disk) -> Void)] {
        for job in [Job.delete(two), .format(two, .both, "KINO")] {
            let got = attempt(job, closing: change)
            check(
                "\(what) while the partition was being closed: not erased", got == .changed && !done.contains { $0.hasPrefix("eraseVolume") },
                "\(String(describing: got)) \(done)")
        }
    }
    check(
        "the numbers have changed places while it was being closed: the right partition is deleted",
        attempt(.delete(two), closing: { ($0.partitions[0].bsd, $0.partitions[1].bsd) = ("disk77s2", "disk77s1") }) == nil
            && done.last == "eraseVolume free free disk77s1", "\(done)")
    var told = attempt(.create(space, 5 * GB, .windows, "Кино"), gpt, fails: "ntfs")
    check(
        "created, but NTFS did not come out: it is not said that files have been erased",
        told == .ntfs("no") && told!.words(.create(space, 5 * GB, .windows, "Кино")) != told!.words(.erase(.windows, "Кино")), "\(String(describing: told))")
    told = attempt(.rename(ntfs.partitions[1], "Кино"), ntfs, fails: "label")
    check("the engine has begun to rename and failed: it is not said that nothing has changed", told == .failed(nil), "\(String(describing: told))")
    // The files are gone here, though the partition looks just as it did.
    let same = with { $0.partitions[0].label = "USB DISK" }
    let held = attempt(.format(same.partitions[0], .windows, "USB DISK"), same, fails: "open", with: .busy([]))
    check("in use when NTFS is to be created: it is said that NTFS did not come out, and the files are erased", held == .ntfs("in use"), "\(String(describing: held))")
    let after = attempt(.format(same.partitions[0], .windows, "USB DISK"), same, password: false)
    check("NTFS without the password: it is not said that nothing has changed", after == .password, "\(String(describing: after))")
    for job in [Job.delete(two), .format(two, .both, "KINO")] {
        let got = attempt(job, fails: "eraseVolume", with: .failed(-69874))
        check("diskutil fails: it is not said that nothing has changed", got == .failed(-69874), "\(String(describing: got))")
        let text = got?.words(job) ?? ""
        check("the partition is named in the words about the failure", text.contains("TWO") && text.contains("69874"), text)
    }
    check("diskutil could not create, the disk is as it was", attempt(.create(space, 5 * GB, .both, "KINO"), gpt, fails: "addPartition") == .unchanged(-1))
    for (what, change) in [
        ("the partition beside is gone", { $0.partitions.removeFirst() }), ("the partition beside has another size", { $0.partitions[0].size += 512 }),
        ("the partition beside has another format", { $0.partitions[0].format = nil }), ("a hidden partition is gone", { $0.entries -= 1 }),
    ] as [(String, (inout Disk) -> Void)] {
        for job in [Job.delete(two), .format(two, .both, "KINO"), create, .rename(two, "KINO")] {
            let got = attempt(job, spoils: change)
            check("\(what) afterwards: it is not called done", got != nil && got != .unchanged(nil), "\(job) \(String(describing: got))")
        }
    }
    check("another format than asked for is not called done", attempt(.format(two, .both, "KINO"), spoils: { $0.partitions[1].format = nil }) == .failed(nil))
    check("the name has not changed: it is not called done", attempt(.rename(one, "KINO"), spoils: { $0.partitions[0].label = "ONE" }) == .failed(nil))

    checkTables()
    checkPartitionPages()
}

/// The table itself, byte for byte.
private func checkTables() {
    print("The partition table")
    func line(_ type: UInt8, _ start: UInt32, _ count: UInt32) -> [UInt8] {
        [0x80, 1, 2, 3, type, 4, 5, 6] + [start, count].flatMap { n in (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
    }
    func sector(_ lines: [[UInt8]], _ length: Int = 512) -> [UInt8] {
        var s = (0..<length).map { UInt8(truncatingIfNeeded: $0 &* 7) }  // the code that starts old computers
        s.replaceSubrange(446..<512, with: lines.flatMap { $0 } + [UInt8](repeating: 0, count: 64 - 16 * lines.count) + [0x55, 0xAA])
        return s
    }
    func added(_ s: [UInt8], _ start: Int64 = 1 << 30, _ size: Int64 = 1 << 30) -> [UInt8]? {
        guard var t = MBR(s) else { return nil }
        return (try? t.add(start, size)) == nil ? nil : t.sector
    }
    let none = [UInt8](repeating: 0, count: 16)
    let (a, b) = (line(7, 2048, 1 << 20), line(0x0B, 5 << 20, 1 << 20))
    for (length, lines, place) in [(512, [a, b], 2), (512, [a, none, b], 1), (4096, [none], 0)] {
        let was = sector(lines, length)
        let now = added(was)
        let changed = zip(was, now ?? []).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
        let new = now.flatMap(MBR.init)?.lines.first { $0.start == 1 << 30 }
        check(
            "sectors of \(length): only the free line \(place + 1) is written",
            now != nil && !changed.isEmpty && changed.allSatisfy { (446 + 16 * place..<462 + 16 * place).contains($0) }
                && new == MBR.Line(type: 7, start: 1 << 30, size: 1 << 30), "\(changed) \(String(describing: new))")
    }
    check("no free line", added(sector([a, b, line(7, 9 << 20, 9), line(7, 10 << 20, 9)])) == nil)
    check("over a partition", added(sector([a, b]), 5 << 29, 1 << 30) == nil && added(sector([a]), 0, 4 << 30) == nil)
    check("an extended partition", [5, 0x0F, 0x85].allSatisfy { added(sector([a, line($0, 5 << 20, 9)])) == nil })
    check("the table that guards a GPT", added(sector([line(0xEE, 1, 9)])) == nil)
    // As on a flash drive written with an image of Linux: macOS shows nothing of the first line, and the system lies there.
    check("a line of type 0 with a size", added(sector([line(0, 9 << 20, 9)])) == nil)
    var garbage = none
    garbage[0] = 0x80
    check("a line with neither type nor size is free, whatever else is in it", added(sector([a, garbage, b])) != nil)
    check("not a table", MBR([UInt8](repeating: 0, count: 512)) == nil)

    // The disk the person has seen against the table read from the disk at the last moment.
    let file = FileManager.default.temporaryDirectory.path + "/\(UUID()).table"
    let lines = [line(7, 2048, UInt32(20 * GB / 512)), line(0x0B, UInt32(21 * GB / 512), UInt32(10 * GB / 512))]
    func written(_ lines: [[UInt8]], _ d: Disk) -> Bool {
        FileManager.default.createFile(atPath: file, contents: Data(sector(lines)))
        let fd = open(file, O_RDWR)
        defer {
            close(fd)
            unlink(file)
        }
        let done = (try? addToTable(fd, d, 31 * GB, 1 * GB, {})) != nil
        var now = [UInt8](repeating: 0, count: 512)
        pread(fd, &now, 512, 0)
        return done || now != sector(lines)
    }
    var more = stick
    more.entries = 3
    check("the table is what the person has seen: written", written(lines, stick))
    check("one more partition in the table: not touched", !written(lines + [line(0x83, UInt32(40 * GB / 512), 9)], stick))
    check("a partition is not in the table: not touched", !written([lines[0]], stick) && !written([lines[0], line(7, 9 << 20, 9)], stick))
    check("a hidden partition is not in the table: not touched", !written(lines, more))
    check("a line of type 0 with a size: not touched", !written(lines + [line(0, UInt32(40 * GB / 512), 9)], stick))
    check("an extended partition: not touched", !written(lines + [line(0x0F, UInt32(40 * GB / 512), 9)], more))

    print("Free places")
    let MB: Int64 = 1 << 20
    func gaps(_ table: Disk.Table, _ size: Int64, _ taken: [(Int64, Int64, String)], _ sector: Int = 512) -> [Gap] {
        Gap.all(table, size, sector, taken.map { ($0.0, $0.1, $0.2) })
    }
    var got = gaps(.gpt, 10_000 * MB, [(20480, 200 * MB, "s1"), (201 * MB, 1000 * MB, "s2"), (3000 * MB, 1000 * MB, "s3")])
    check(
        "between and after, a hidden partition counts",
        got == [Gap(start: 1201 * MB, size: 1799 * MB, after: "s2"), Gap(start: 4000 * MB, size: 5999 * MB, after: "s3")], "\(got)")
    got = gaps(.mbr, 10_000 * MB, [(63 * 512, 1000 * MB, "s1")])
    check("old partitions from sector 63: the next one starts at a round number", got == [Gap(start: 1001 * MB, size: 8999 * MB, after: "s1")], "\(got)")
    check("small holes are not shown", gaps(.gpt, 1000 * MB, [(MB, 600 * MB, "s1"), (800 * MB, 199 * MB, "s2")]).isEmpty)
    got = gaps(.mbr, 3 << 40, [(MB, 1 << 40, "s1")])
    check("MBR does not reach further than 2 TB", got.count == 1 && got[0].start + got[0].size == 2 << 40, "\(got)")
    check("no table, no free places", gaps(.none, 10_000 * MB, []).isEmpty)
    got = gaps(.mbr, 10_000 * MB, [(5000 * MB, 1000 * MB, "s2"), (MB, 7000 * MB, "s1")])
    check("partitions one over the other", got == [Gap(start: 7001 * MB, size: 2999 * MB, after: "s1")], "\(got)")
}

private func checkPartitionPages() {
    print("Partitions: what the person sees")
    let s = Stage()
    func go(_ title: String) -> ActionButton { s.find(title)! }
    s.pick(mac)
    check(
        "the disk of the Mac: no way to change it",
        s.menus.isEmpty && [L("Create Partition…"), L("New name of the partition “\(mac)”")].allSatisfy { s.find($0) == nil })
    s.pick(movies)
    check("the only partition: nothing is said of partitions, and the disk is not erased as a whole by another item", s.count(L("Erase All Files…")) == 1 && [L("Delete Partition…"), L("Erase Partition Files…"), L("Erase Whole Disk…")].allSatisfy { s.count($0) == 0 }, "\(s.menus.map(\.title))")
    s.press(L("Change Format…"))
    check("the only partition: the whole disk is formatted, with the right table", s.browser.target == .disk)
    s.press(L("Cancel"))
    check("what takes the files away is never beside what opens them", s.all(ActionButton.self).allSatisfy { ![L("Erase All Files…"), L("Delete Partition…"), L("Erase Whole Disk…")].contains($0.title) })
    s.pick(archive)
    let pieces = s.all(PieceButton.self)
    check("free space is shown", pieces.count == 3 && pieces[2].accessibilityLabel() == L("Free space") + ", " + bytes(200_000_143_360), "\(pieces.map { $0.accessibilityLabel() ?? "" })")
    s.choose(L("Free space"))
    check("free space is chosen: a partition can be made there, and nothing else is offered but the whole disk", s.find(L("Create Partition…")) != nil && s.menus.map(\.title) == [L("Erase Whole Disk…")] && s.texts.contains(L("Free space, \(bytes(200_000_143_360))")), "\(s.texts)")
    s.choose(exchange)
    check("another partition is chosen: the page is about it", s.texts.contains { $0.contains(bytes(48_600_000_000)) } && !s.texts.contains { $0.contains(bytes(312_000_000_000)) }, "\(s.texts)")
    var moved = sampleDisks
    moved[1].partitions[1].used = 50_000_000_000
    s.browser.update(moved)
    s.wait(0.1)
    check("something has happened to the disk: the same partition stays chosen", s.texts.contains { $0.contains(bytes(50_000_000_000)) }, "\(s.texts)")
    s.browser.update(sampleDisks)
    s.wait(0.1)
    s.choose(0)
    s.press(L("Rename…"))
    s.type("")
    check("another name: an empty one is no name", s.find(L("Rename"))?.isEnabled == false && s.texts.contains(L("Enter a name.")), "\(s.texts)")
    s.pick(archive)
    s.press(L("Delete Partition…"), of: 1)
    let bars = s.all(DiskBar.self).map { $0.accessibilityLabel() ?? "" }
    check(
        "deleting: now and after, the partition beside stays",
        bars.count == 2 && bars[0].contains(exchange) && !bars[1].contains(exchange) && bars[1].contains(archive), "\(bars)")
    check(
        "deleting: the partition is named, the files on the others are not threatened",
        s.texts.contains(L("Delete the partition “\(exchange)”?")) && s.texts.contains(L("The other partitions and their files won’t change."))
            && s.find(partitionAgreement(exchange)) != nil, "\(s.texts)")
    check("no tick — no deleting, and never by Return", !go(L("Delete Partition")).isEnabled && go(L("Delete Partition")).keyEquivalent.isEmpty)
    s.press(partitionAgreement(exchange))
    check("the tick opens the button", go(L("Delete Partition")).isEnabled)
    var fuller = sampleDisks
    fuller[1].partitions[1].used = 299_000_000_000
    s.browser.update(fuller)
    s.wait(0.1)
    check(
        "more files on it: the page is new, without the tick",
        !go(L("Delete Partition")).isEnabled && s.texts.contains { $0.contains(bytes(299_000_000_000)) }, "\(s.texts)")
    var less = sampleDisks
    less[1] = Job.delete(less[1].partitions[1]).result(less[1])
    s.browser.update(less)
    s.wait(0.1)
    check("the partition has gone meanwhile: the page is closed", s.find(L("Delete Partition")) == nil && s.find(L("Eject")) != nil)

    let t = Stage()
    t.pick(archive)
    t.choose(L("Free space"))
    t.press(L("Create Partition…"))
    check("a Mac partition on this table is not offered", t.find("APFS")?.isEnabled == false)
    let sizes = t.all(NameField.self)
    sizes[0].stringValue = "5000"
    sizes[0].controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    check("more than there is: the way is closed", t.find(L("Create Partition"))?.isEnabled == false)
    for word in ["nan", "-nan", "inf", "-inf", "-9999999999", "1e999"] {
        sizes[0].stringValue = word
        sizes[0].controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        check("a size nobody can mean, «\(word)»: the way is closed", t.find(L("Create Partition"))?.isEnabled == false)
    }
    sizes[0].stringValue = "120"
    sizes[0].controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    sizes[1].stringValue = "VIDEO"
    sizes[1].controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    t.wait(0.1)
    check("creating destroys nothing: no tick", t.find(L("Create Partition"))?.isEnabled == true && !t.all(ActionButton.self).contains { $0.title.contains("VIDEO") })
    check("the password is announced", t.texts.contains(L("Administrator password required")), "\(t.texts)")
    t.press(L("Create Partition"))
    check("created", t.wait(for: L("The partition “\("VIDEO")” is ready to use"), 5), "\(t.texts)")
    t.press(L("Done"))
    let after = t.all(PieceButton.self).map { $0.accessibilityLabel()! }
    check("created: the size that was typed, the rest is free, and the new one is chosen", after.contains { $0.hasPrefix("VIDEO, \(bytes(119_999_037_440))") } && after.last!.hasPrefix(L("Free space")) && t.browser.place == sampleDisks[1].gaps[0].start, "\(after)")
    t.choose(0)
    t.press(L("New name of the partition “\(archive)”"))
    check("the same name: nothing to do", t.find(L("Rename"))?.isEnabled == false)
    t.type("NEW")
    t.press(L("Rename"))
    check("renamed, the disk is shown again", t.wait(for: "NEW", 5) && t.find(L("Eject")) != nil, "\(t.texts)")
    // A page for a new format is open, and meanwhile files are put on the partition.
    let choosing = Stage()
    choosing.pick(archive)
    choosing.press(L("Change Format…"), of: 1)
    choosing.browser.update(fuller)
    choosing.wait(0.1)
    choosing.press(L("Next"))
    check(
        "files put on the partition while its new format was being chosen are seen",
        choosing.texts.contains { $0.contains(bytes(299_000_000_000)) && $0.contains(exchange) }, "\(choosing.texts)")
    var held = sampleWork()
    var asked: [Partition] = []
    held.change = { _, _, _, _, done in done(.busy([]), sampleDisks) }
    held.holders = { d, _ in
        asked = d.partitions
        return []
    }
    let busy = Stage("", sampleDisks, held)
    busy.pick(archive)
    busy.press(L("Delete Partition…"), of: 1)
    busy.press(partitionAgreement(exchange))
    busy.press(L("Delete Partition"))
    check(
        "in use: only those who hold this partition are looked for",
        asked.map(\.label) == [exchange] && busy.texts.contains(L("The disk is in use and can’t be changed now")), "\(asked) \(busy.texts)")

    var four = sampleDisks[1]
    four.entries = 4
    let full = Stage("", [four])
    full.choose(L("Free space"))
    check("four partitions on MBR: a reason in place of the button", full.find(L("Create Partition…")) == nil && full.texts.contains(four.problem(four.gaps[0])!))
    var logical = sampleDisks[1]
    logical.logical = true
    let closed = Stage("", [logical])
    check(
        "logical partitions: only the whole disk can be formatted",
        (0...2).allSatisfy { n in
            closed.all(PieceButton.self)[n].fire()
            return [L("Delete Partition…"), L("Change Format…"), L("Erase Partition Files…"), L("Create Partition…")].allSatisfy { closed.count($0) == 0 } && closed.count(L("Erase Whole Disk…")) == 1
        } && closed.texts.contains(L("Individual partitions can’t be changed: the disk has logical partitions.")))
    let none = Stage("", [divided])
    check("no partitions: the disk has a name, a partition can be created", none.texts.contains("Vela Mini") && none.find(L("Create Partition…")) != nil, "\(none.texts)")
    none.press(L("Erase Whole Disk…"))
    none.press(L("Next"))
    check("formatting a disk without partitions", none.texts.contains(L("macOS found no partitions on this disk.")), "\(none.texts)")
}
