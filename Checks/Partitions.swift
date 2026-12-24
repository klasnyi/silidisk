import AppKit
import CryptoKit

/// Real changes of partitions on own images; macOS itself is the judge, and files on the partitions beside tell whether they were touched.
private final class Bench {
    let image: Image, name: String, one: String, two: String, three: String
    private var files: [String: String] = [:]  // the name of a partition and what lies on it
    var disk: Disk { image.disk }

    /// Checks go at the same time, and two disks with one name get in each other's way: every bench has names of its own.
    init(_ folder: String, _ table: String, _ size: String = "3g", _ options: [String] = [], as tag: String) {
        (one, two, three) = (tag + "1", tag + "2", tag + "3")
        name = table + (options.last.map { ", sectors of \($0)" } ?? "")
        image = Image(folder, size, options)
        image.layout(table, "ExFAT", one, "700m", "MS-DOS FAT32", two, "700m", "ExFAT", three, "R")
        for label in [one, two, three] { put(label) }
    }

    func partition(_ label: String) -> Partition {
        disk.partitions.first { $0.label.precomposedStringWithCanonicalMapping == label } ?? Partition(label: "no \(label)", size: 0, used: nil, format: nil)
    }
    private func path(_ label: String) -> String { (partition(label).mounts.first ?? "/nowhere") + "/Файл Ёж.txt" }
    func put(_ label: String) {
        let text = "\(label) \(UUID())" + String(repeating: "й", count: 300_000)
        files[label] = (try? text.write(toFile: path(label), atomically: false, encoding: .utf8)) == nil ? "not written" : text
    }
    var gap: Gap { disk.gaps.first ?? Gap(start: 0, size: 0) }
    /// Partitions whose file is not what was put there.
    var spoiled: [String] { files.filter { (try? String(contentsOfFile: path($0.key), encoding: .utf8)) != $0.value }.map(\.key) }

    /// What plays the part of authopen has taken them away; the real one gives nothing in the first place.
    private func giveRights() { for bsd in [image.bsd] + disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) } }

    @discardableResult
    func act(_ what: String, _ job: Job, tools: Tools = ownTools) -> Trouble? {
        giveRights()
        let was = disk
        guard job.on(was) != nil else {
            check("\(name): \(what)", false, "there is no such place on the disk: \(was.partitions) \(was.gaps)")
            return .gone
        }
        let open = openFiles()
        var trouble: Trouble?
        var steps: [String] = []
        let start = Date()
        autoreleasepool {
            do { try performInChecks(job, was, said: { steps.append($0) }, tools: tools, images: true) } catch { trouble = error as? Trouble ?? .failed(0) }
        }
        let left = openFiles()
        if trouble == nil {
            if let p = job.lost { files[p.label.precomposedStringWithCanonicalMapping] = nil }
            if case .rename(let p, _) = job { (files[job.name], files[p.label.precomposedStringWithCanonicalMapping]) = (files[p.label.precomposedStringWithCanonicalMapping], nil) }
            if case .erase = job { files = [:] }
        }
        let (now, hoped) = (disk, job.result(was))
        // diskutil rounds the start and the size in its own way.
        let near = now.partitions.count == hoped.partitions.count
            && zip(now.partitions, hoped.partitions).allSatisfy {
                abs($0.start - $1.start) <= 2 * Gap.step && abs($0.size - $1.size) <= 5 * Gap.step && $0.format == $1.format
                    && $0.label.precomposedStringWithCanonicalMapping == $1.label.precomposedStringWithCanonicalMapping
            } && now.gaps.count == hoped.gaps.count
            && zip(now.gaps, hoped.gaps).allSatisfy { abs($0.start - $1.start) <= 5 * Gap.step && abs($0.size - $1.size) <= 5 * Gap.step }
        // What diskutil itself tells of the same disk.
        let list = (plist("list", "-plist", now.bsd)["AllDisksAndPartitions"] as? [[String: Any]])?.first?["Partitions"] as? [[String: Any]] ?? []
        let judge = Set(list.filter { $0["Content"] as? String != "EFI" }.compactMap { $0["Size"] as? Int64 }) == Set(now.partitions.map(\.size))
        check(
            "\(name): \(what), \(String(format: "%.1f", Date().timeIntervalSince(start))) s",
            trouble == nil && near && judge && spoiled.isEmpty && left == open && !steps.isEmpty
                && now.partitions.allSatisfy { !$0.mounts.isEmpty },
            "\(String(describing: trouble)), spoiled \(spoiled), files \(left - open), diskutil \(judge)\n    is \(now.partitions) \(now.gaps)\n    hoped \(hoped.partitions) \(hoped.gaps)"
        )
        return trouble
    }
    /// What is read comes from the disk then, and not from the memory of the Mac.
    func reopen() {
        let closed = (0..<8).contains { _ in run("/usr/sbin/diskutil", "unmountDisk", image.bsd).code == 0 || sleep(1) != 0 }
        run("/usr/sbin/diskutil", "mountDisk", image.bsd)
        check("\(name): the files are there after the disk was closed and opened", closed && spoiled.isEmpty && files.count > 0, "\(closed) \(spoiled)")
    }
    /// The disk has to stay as it is, and every file with it.
    func refused(_ what: String, _ job: Job, _ why: (Trouble?) -> Bool, tools: Tools = ownTools) {
        giveRights()
        let was = disk
        var trouble: Trouble?
        do { try performInChecks(job, was, tools: tools, images: true) } catch { trouble = error as? Trouble ?? .failed(0) }
        let now = disk
        check(
            "\(name): \(what)",
            why(trouble) && now.contents == was.contents && now.gaps == was.gaps && spoiled.isEmpty && now.partitions.allSatisfy { !$0.mounts.isEmpty },
            "\(String(describing: trouble)), spoiled \(spoiled), \(now.partitions)")
    }
}

func checkPartitions(_ folder: String, _ table: String) {
    print("Partitions on \(table)")
    let b = Bench(folder, table, as: table)
    check("\(table): the app sees the table", b.disk.table == (table == "GPT" ? .gpt : .mbr) && b.disk.gaps.isEmpty && b.disk.divisible, "\(b.disk)")
    b.act("renamed", .rename(b.partition(b.one), table + " Йод"))
    b.act("the middle one is deleted", .delete(b.partition(b.two)))
    b.act("exFAT is created in its place", .create(b.gap, 300 << 20, .both, table + " NEW"))
    b.put(table + " NEW")
    b.act("NTFS is created in all that is left", .create(b.gap, b.gap.size, .windows, "Фильмы и сериалы"))
    b.act("NTFS is renamed by the engine", .rename(b.partition("Фильмы и сериалы"), "Кино, имя подлиннее"))
    b.reopen()
    if table == "MBR" {
        b.refused("four partitions, no place for more", .create(Gap(start: 1 << 30, size: Gap.least), Gap.least, .both, "FIVE"), { $0 == .changed })
        b.refused("APFS on one partition", .format(b.partition(table + " NEW"), .mac, "MAC"), { $0 == .unsuitable })
    }
    b.act("exFAT becomes FAT32", .format(b.partition(table + " NEW"), .tv, "movies" + table))
    b.put("MOVIES" + table)
    b.act("NTFS becomes exFAT", .format(b.partition("Кино, имя подлиннее"), .both, table + "PLAIN"))
    b.put(table + "PLAIN")
    b.act("exFAT becomes NTFS", .format(b.partition(table + "PLAIN"), .windows, table + " Ёж"))
    if table == "GPT" {
        b.act("FAT32 becomes APFS", .format(b.partition("MOVIES" + table), .mac, table + " Яблоко"))
        b.put(table + " Яблоко")
        b.act("the one after it is deleted", .delete(b.partition(table + " Ёж")))
        b.act("APFS becomes exFAT and takes the free place after it", .format(b.partition(table + " Яблоко"), .both, table + " BACK"))
        b.put(table + " BACK")
        b.act("the first one is deleted, the others stay", .delete(b.partition(table + " Йод")))
        b.act("APFS is created", .create(b.gap, 300 << 20, .mac, "Второе яблоко"))
        b.act("APFS is renamed", .rename(b.partition("Второе яблоко"), "Третье"))
        b.act("APFS is deleted", .delete(b.partition("Третье")))
        b.act("deleted", .delete(b.partition(table + " BACK")))
    } else {
        b.act("NTFS is deleted", .delete(b.partition(table + " Ёж")))
        b.act("FAT32 is deleted", .delete(b.partition("MOVIES" + table)))
    }
    b.reopen()
    if table == "MBR" { b.act("the first one is deleted", .delete(b.partition(table + " Йод"))) }
    b.act("the last one is deleted", .delete(b.partition(b.three)))
    check("\(table): nothing is left, and it is not called unrecognised", b.disk.partitions.isEmpty && b.disk.gaps.count == 1, "\(b.disk)")
    b.act("a disk is divided in two: the first half", .create(b.gap, 1 << 30, .both, table + " HALF"))
    b.put(table + " HALF")
    b.act("the second half", .create(b.gap, b.gap.size, .windows, "Вторая"))
    b.act("the whole disk is erased", .erase(.both, "WHOLE"))
}

func checkPartitionTrouble(_ folder: String) {
    print("Partitions in use, refusals, the bytes of the disk")
    for table in ["MBR", "GPT"] {
        let b = Bench(folder, table, as: "H" + table)
        let held = Process()
        held.executableURL = URL(fileURLWithPath: "/bin/sleep")
        held.arguments = ["600"]
        held.currentDirectoryURL = URL(fileURLWithPath: b.partition(b.two).mounts[0])
        try! held.run()
        let busy = Trouble.busy([held.processIdentifier])
        b.refused("in use: not deleted, the holder is named", .delete(b.partition(b.two)), { $0 == busy })
        b.refused("in use: not formatted", .format(b.partition(b.two), .both, "KINO"), { $0 == busy })
        b.act("the one beside it is deleted all the same", .delete(b.partition(b.three)))
        let create = Job.create(b.gap, 1 << 30, .both, "NEW")
        if table == "MBR" {
            b.refused("in use: the table is not changed", create, { $0 == busy })
            held.terminate()
            held.waitUntilExit()
            b.refused("no password", create, { $0 == .noAccess }, tools: Tools(open: { _ in throw Trouble.password }))
            // Somebody else changes the table while the window with the password is open.
            var changed: [UInt8] = []
            var was = [UInt8](repeating: 0, count: 512)
            var fd: Int32 = -1
            let d = b.disk
            var trouble: Trouble?
            chmod("/dev/r" + d.bsd, 0o600)
            do {
                try performInChecks(
                    create, d,
                    tools: Tools(open: {
                        fd = dup(try ownTools.open($0))
                        pread(fd, &was, 512, 0)
                        changed = was
                        (changed[446 + 48 + 4], changed[446 + 48 + 9], changed[446 + 48 + 13]) = (0x83, 0x40, 1)
                        pwrite(fd, changed, 512, 0)
                        return dup(fd)
                    }), images: true)
            } catch { trouble = error as? Trouble }
            var left = [UInt8](repeating: 0, count: 512)
            pread(fd, &left, 512, 0)
            pwrite(fd, was, 512, 0)
            close(fd)
            check("MBR: the table has changed meanwhile: not a byte is written", trouble == .odd && left == changed, "\(String(describing: trouble))")
            run("/usr/sbin/diskutil", "mountDisk", d.bsd)
        } else {
            b.act("created, though another one is in use", create)
            held.terminate()
            held.waitUntilExit()
        }
    }

    let small = Bench(folder, "MBR", "3g", ["-blocksize", "4096"], as: "SECTOR")
    small.act("deleted", .delete(small.partition(small.two)))
    small.act("created", .create(small.gap, 300 << 20, .both, "NEW"))

    checkBytes(folder)
    checkLogical(folder)
    checkOdd(folder)
    checkOnlyExtended(folder)
    checkAPFS(folder)
    let pulled = Bench(folder, "MBR", as: "PULLED")
    pulled.act("deleted", .delete(pulled.partition(pulled.three)))
    var trouble: Trouble?
    do {
        try performInChecks(
            .create(pulled.gap, 1 << 30, .both, "NEW"), pulled.disk,
            tools: Tools(open: {
                let fd = try ownTools.open($0)
                pulled.image.pull()
                sleep(1)
                return fd
            }), images: true)
    } catch { trouble = error as? Trouble }
    check("taken out while the password is typed: nothing had been changed", trouble == .gone, "\(String(describing: trouble))")
}

/// Everything on the disk but the new line and the new partition stays byte for byte.
private func checkBytes(_ folder: String) {
    let b = Bench(folder, "MBR", "2g", as: "BYTES")
    b.act("deleted", .delete(b.partition(b.two)))
    let d = b.disk
    run("/usr/sbin/diskutil", "unmountDisk", d.bsd)
    let fd = open("/dev/r" + d.bsd, O_RDWR | O_EXLOCK | O_NONBLOCK)
    defer { close(fd) }
    func sums() -> [String] {
        var block = [UInt8](repeating: 0, count: 1 << 20)
        return stride(from: Int64(0), to: d.size, by: 1 << 20).map {
            pread(fd, &block, block.count, $0)
            return Data(SHA256.hash(data: block)).base64EncodedString()
        }
    }
    func start() -> [UInt8] {
        var s = [UInt8](repeating: 0, count: 1 << 20)
        pread(fd, &s, s.count, 0)
        return s
    }
    let (before, head) = (sums(), start())
    let g = d.gaps[0]
    var trouble = ""
    do { try addToTable(fd, d, g.start, 300 << 20) { try formatNTFS(fd, g.start, 300 << 20, 512, "Диск") } } catch { trouble = "\(error)" }
    let (after, now) = (sums(), start())
    let blocks = zip(before, after).enumerated().filter { $1.0 != $1.1 }.map { Int64($0.offset) }
    let inside = (g.start >> 20)..<(g.start >> 20) + 300
    let bytes = zip(head, now).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
    check(
        "\(blocks.count) of \(before.count) megabytes have changed: the table and the new partition",
        trouble.isEmpty && blocks.count > 2 && blocks.allSatisfy { $0 == 0 || inside.contains($0) }, "\(trouble) \(blocks) \(inside)")
    check("in the first megabyte only one line of the table", !bytes.isEmpty && bytes.allSatisfy { (446..<510).contains($0) } && bytes.last! - bytes[0] < 16, "\(bytes)")
}

private func line(_ type: UInt8, _ start: UInt32, _ count: UInt32) -> [UInt8] {
    [0, 0xFE, 0xFF, 0xFF, type, 0xFE, 0xFF, 0xFF] + [start, count].flatMap { n in (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
}
private func sector(_ lines: [UInt8]...) -> [UInt8] {
    let all = lines.flatMap { $0 }
    return [UInt8](repeating: 0, count: 446) + all + [UInt8](repeating: 0, count: 64 - all.count) + [0x55, 0xAA]
}
private let MB: UInt32 = 2048  // sectors

/// Writes these sectors to the image, past the system.
private func put(_ i: Image, _ sectors: (UInt32, [UInt8])...) {
    run("/usr/sbin/diskutil", "unmountDisk", i.bsd)
    let fd = open("/dev/r" + i.bsd, O_RDWR | O_EXLOCK | O_NONBLOCK)
    for (at, bytes) in sectors.reversed() { pwrite(fd, bytes, 512, off_t(at) * 512) }
    close(fd)
    sleep(1)
}
private func firstSector(_ i: Image) -> [UInt8] {
    var s = [UInt8](repeating: 0, count: 512)
    chmod("/dev/r" + i.bsd, 0o600)
    let fd = open("/dev/r" + i.bsd, O_RDONLY)
    pread(fd, &s, 512, 0)
    close(fd)
    return s
}

private func checkLogical(_ folder: String) {
    let i = Image(folder, "1g")
    put(i, (0, sector(line(7, MB, 150 * MB), line(0x0F, 200 * MB, 400 * MB))), (200 * MB, sector(line(7, MB, 100 * MB))))
    let d = i.disk
    check("a logical partition: seen, and nothing but the whole disk can be changed", d.partitions.count == 2 && d.logical && !d.divisible, "\(d)")
}

/// Tables with something that macOS does not show. diskutil would spoil them, so not a byte may change.
private func checkOdd(_ folder: String) {
    let (a, b) = (line(7, MB, 300 * MB), line(7, 301 * MB, 300 * MB))
    for (what, table, inside) in [
        ("an empty extended partition", sector(a, b, line(0x0F, 601 * MB, 400 * MB)), sector()),
        ("a line of type 0 with a size, as in images of Linux", sector(line(0, 64, 500 * MB), line(0xEF, 501 * MB, 4 * MB)), []),
    ] {
        let i = Image(folder, "1200m")
        put(i, (0, table), (601 * MB, inside.isEmpty ? [UInt8](repeating: 0, count: 512) : inside))
        let d = i.disk
        var jobs = d.partitions.flatMap { [Job.delete($0), .format($0, .both, "KINO")] }
        if let g = d.gaps.first { jobs.append(.create(g, Gap.least, .both, "KINO")) }
        var got: [Trouble?] = []
        for job in jobs {
            chmod("/dev/r" + d.bsd, 0o600)
            do {
                try performInChecks(job, d, tools: ownTools, images: true)
                got.append(nil)
            } catch { got.append(error as? Trouble) }
        }
        check(
            "\(what): \(jobs.count) changes are refused, the table is the same",
            !jobs.isEmpty && got.allSatisfy { $0 == .odd } && firstSector(i) == table, "\(got) \(d.partitions) \(d.gaps)")
    }
}

/// macOS does not take such a table for one at all, so the disk is «not recognised» and not empty.
private func checkOnlyExtended(_ folder: String) {
    let i = Image(folder, "1200m")
    put(i, (0, sector(line(0x0F, 601 * MB, 400 * MB))), (601 * MB, sector()))
    let d = i.disk
    check(
        "only an extended partition: not called empty, no partitions to change",
        d.partitions.count == 1 && d.partitions[0].format == nil && d.gaps.isEmpty && !d.divisible, "\(d)")
}

private func checkAPFS(_ folder: String) {
    let i = Image(folder, "3g")
    i.layout("GPT", "APFS", "SHOWN", "2g", "ExFAT", "BESIDE", "R")
    let container = i.disk.partitions[0].container
    run("/usr/sbin/diskutil", "apfs", "addVolume", container, "APFS", "HIDDEN", "-role", "D")
    run("/usr/sbin/diskutil", "unmount", i.disk.partitions[0].volumes[0])
    run("/usr/sbin/diskutil", "apfs", "addVolume", container, "APFS", "FREE", "-role", "D")
    check("three volumes are there", FileManager.default.fileExists(atPath: "/Volumes/FREE"))
    // The window shows this partition as not connected: of a disk with macOS only the main volume is shown.
    let place = "/Volumes/HIDDEN"
    let held = Process()
    held.executableURL = URL(fileURLWithPath: "/bin/sleep")
    held.arguments = ["600"]
    held.currentDirectoryURL = URL(fileURLWithPath: place)
    guard FileManager.default.fileExists(atPath: place), (try? held.run()) != nil else {
        return check("a volume with the role of data is connected", false, "\(i.disk.partitions)")
    }
    let shown = i.disk.partitions[0]
    check("a volume we do not show is connected: it is not said that nothing is", shown.used != nil && shown.mounts.isEmpty, "\(shown)")
    var trouble: Trouble?
    do { try performInChecks(.delete(i.disk.partitions[0]), i.disk, tools: ownTools, images: true) } catch { trouble = error as? Trouble }
    check("the volume beside it, closed on the way, is open again", FileManager.default.fileExists(atPath: "/Volumes/FREE"))
    check(
        "a volume of APFS we do not show is in use: the partition is not deleted",
        trouble == .busy([held.processIdentifier]) && FileManager.default.fileExists(atPath: place) && i.disk.partitions.count == 2,
        "\(String(describing: trouble)) \(i.disk.partitions)")
    held.terminate()
    held.waitUntilExit()
    for v in ["HIDDEN", "FREE", "SHOWN"] { run("/usr/sbin/diskutil", "apfs", "deleteVolume", v) }
    check("APFS without volumes is still APFS", i.disk.partitions[0].format == .apfs && i.disk.partitions[0].volumes.isEmpty, "\(i.disk.partitions)")
    trouble = nil
    do { try performInChecks(.delete(i.disk.partitions[0]), i.disk, tools: ownTools, images: true) } catch { trouble = error as? Trouble }
    check("and can be deleted", trouble == nil && i.disk.partitions.map(\.name) == ["BESIDE"], "\(String(describing: trouble)) \(i.disk.partitions)")
}
