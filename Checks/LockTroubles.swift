import AppKit

/// The system opens things of its own now and then, so only disks count.
private func openDisks() -> Int {
    (Int32(0)..<256).filter { n in
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(n, F_GETPATH, &path) == 0 && String(cString: path).hasPrefix("/dev/rdisk")
    }.count
}

/// What can go wrong with an unlocked disk. `vhd`: an NTFS disk locked by Windows.
func checkLockTroubles(_ folder: String, _ vhd: String, _ password: String) throws {
    print("An unlocked disk in trouble")
    func image() -> Image { Image(folder, copyOf: vhd) }
    /// macOS makes the node anew after every change.
    func mine(_ i: Image) { for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) } }
    func unlocked(_ i: Image) throws -> Opened {
        mine(i)
        let lock = try openLocked(i.disk, i.disk.partitions[0], ownTools, images: true)
        try lock.unlock(password)
        let o = Opened(i.disk.partitions[0], lock)
        try o.show()
        return o
    }
    func seen(_ i: Image) -> Partition { Opened.fill([i.disk], readDisks())[0].partitions[0] }
    func addresses() -> Int { run("/usr/bin/hdiutil", "info").out.components(separatedBy: "http://127.0.0.1:").count - 1 }
    /// How long it takes; the work is left alone after `most` seconds.
    func timed(_ most: Double = 30, _ work: @escaping () -> Void) -> Double {
        let (begun, done) = (Date(), DispatchSemaphore(value: 0))
        DispatchQueue.global().async { work(); done.signal() }
        return done.wait(timeout: .now() + most) == .success ? Date().timeIntervalSince(begun) : .infinity
    }

    let i = image(), d = i.disk, p = d.partitions[0], others = addresses()
    let trial = try unlocked(i), files = openDisks() - 1
    try trial.close()
    check("a disk that is open is counted", files == 0 && openDisks() == 0, "\(files)")
    func refused(_ t: Tools, _ d: Disk = i.disk) -> Trouble? { mine(i); do { _ = try openLocked(d, p, t, images: true); return nil } catch { return error as? Trouble } }
    var (t, other) = (ownTools, d)
    t.open = { _ in throw Trouble.password }
    other.serial = "другой"
    check("no password of macOS, another disk: not opened", refused(t) == .password && refused(ownTools, other) == .changed)
    var (asked, why) = (false, nil as Trouble?)
    t.open = { asked = true; return try ownTools.open($0) }
    t.disks = { readDisks().map { d in var d = d; if asked, d.id == i.id { d.partitions[0].start += 1 << 20 }; return d } }
    check("another partition is there by the time of the password: it is not read, and nothing stays open", { why = refused(t); return why == .changed && openDisks() == files }(), "\(String(describing: why)) \(openDisks()) \(files)")
    mine(i)
    let held = open("/dev/r" + p.bsd, O_RDONLY)
    let busy = refused(ownTools)
    check("another program holds it: it is said so", { if case .busy? = busy { true } else { false } }(), "\(String(describing: busy)) \(held)")
    close(held)

    var o: Opened! = try unlocked(i)
    check("opened twice: it is the same one", Opened.of(p) === o && Opened.everything.count == 1)
    do {
        let s = try Shelf(d, seen(i), o, ownTools, images: true)
        try s.work { v in _ = try Carrier.makeFolder("до сна", in: DiskPlace.root, v) }
        try s.place.volume.forget()
        try s.work { v in _ = try Carrier.makeFolder("после сна", in: DiskPlace.root, v) }
        // Windows has had the disk meanwhile, has begun to unlock it and stopped.
        try s.place.volume.forget()
        var was = [UInt8](repeating: 0, count: 512)
        pread(o.lock.fd, &was, 512, 0)
        let half = was[..<160] + [0x3B, 0x4D, 0xA8, 0x92, 0x80, 0xDD, 0x0E, 0x4D, 0x9E, 0x4E, 0xB1, 0xE3, 0x28, 0x4E, 0xAE, 0xD8] + was[176...]
        pwrite(o.lock.fd, Array(half), 512, 0)
        check("the lock is not what it was before sleep: nothing is written", (try? s.work { v in _ = try Carrier.makeFolder("зря", in: DiskPlace.root, v) }) == nil)
        check("the lock is not what it was: Finder does not get the disk", { do { try o.show(); return false } catch { return error as? BitLocker.Problem == .changed } }() && addresses() == others)
        pwrite(o.lock.fd, was, 512, 0)
        try s.close()
    }
    check("the Mac has slept in the middle: the work goes on", ["до сна", "после сна"].allSatisfy { FileManager.default.fileExists(atPath: seen(i).mounts[0] + "/" + $0) })
    var broken = ownTools
    broken.disks = { [] }
    check("the disk is not there when its files are asked for: Finder keeps it", { do { _ = try Shelf(d, seen(i), o, broken, images: true); return false } catch { return error as? Trouble == .gone } }() && !seen(i).mounts.isEmpty)
    var ends: Trouble?
    let done = DispatchSemaphore(value: 0)
    Work.real.eject(Opened.fill([i.disk], readDisks())[0]) { trouble, _ in ends = trouble; done.signal() }
    while done.wait(timeout: .now()) != .success { RunLoop.main.run(until: Date() + 0.05) }
    o = nil
    check("ejected while it is open: it is locked first", ends == nil && i.connected == nil && Opened.everything.isEmpty && addresses() == others && openDisks() == files, "\(String(describing: ends)) \(openDisks()) \(files)")

    try checkNumbers(folder, image, unlocked, addresses)
    try checkOddOnes(folder, vhd, password, image, unlocked)

    // Taken out while a file is read, and then while files are written.
    for writes in [false, true] {
        autoreleasepool {
            do {
                let i = image()
                var o: Opened! = try unlocked(i)
                let root = seen(i).mounts[0], big = folder + "/big-\(writes)"
                FileManager.default.createFile(atPath: big, contents: Data(repeating: 7, count: 60 << 20))
                var error: Error?
                if writes {
                    let s = try Shelf(i.disk, seen(i), o, ownTools, images: true)
                    let c = Carrier()
                    c.isThere = s.isThere
                    check("the image has somebody to be taken from", !i.keepers.isEmpty)  // on a busy Mac they are not found at once
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { i.pull() }
                    let time = timed { do { while true { try s.work { _ in try c.carry(MacPlace.things([big]), from: MacPlace(), to: s.place, DiskPlace.root); try Carrier().remove(s.place.inside(DiskPlace.root).0.filter { $0.name.hasPrefix("big") }, in: DiskPlace.root, s.place.volume) } } } catch let e { error = e } }
                    let after = timed { try? s.close() }
                    check("and macOS does not get what is not there", addresses() == others, "\(addresses())")
                    check("taken out while files are written: it is said, and nothing hangs", error != nil && time < 20 && after < 20, "\(time) \(after) \(String(describing: error)) still there: \(i.connected != nil) \(i.keepers)")
                } else {
                    i.pull()
                    let time = timed {
                        let f = open(root + "/Folder/three.bin", O_RDONLY)
                        _ = fcntl(f, F_NOCACHE, 1)
                        var b = [UInt8](repeating: 0, count: 1 << 20)
                        if f < 0 || read(f, &b, b.count) < 0 { error = POSIXError(.EIO) }
                        close(f)
                    }
                    check("taken out: whoever reads gets an error at once", time < 10 && error != nil, "\(time) \(String(describing: error))")
                }
                let time = timed { o.drop() }
                o = nil
                check("and nothing of it is left on the Mac", time < 20 && Opened.everything.isEmpty && addresses() == others, "\(time) \(addresses())")
            } catch { check("the work goes on to the end", false, "\(error)") }
        }
    }

    // The same through the window.
    let w = image(), all = { Opened.fill(readDisks().filter { $0.id == w.id && $0.image }, readDisks()) }
    var work = sampleWork()
    var t2 = ownTools
    t2.open = { mine(w); return try ownTools.open($0) }
    work.unlock = Work.unlocking(t2, images: true, all)
    let s = Stage("", all(), work)
    _ = DiskWatcher(all) { s.browser.update($0) }
    func until(_ good: () -> Bool) -> Bool { (0..<400).contains { _ in good() || { s.wait(0.05); return false }() } }
    s.press(L("Open with a Password…"))
    s.write("не тот")
    s.press(L("Open"))
    check("the window: a wrong password", until { s.texts.contains(L("This password or key does not fit.")) })
    Opened.isLost = true
    s.write(password)
    s.press(L("Open"))
    check("the window: the password fits, and macOS has not taken the disk", until { s.texts.contains(BitLocker.Problem.notShown.words) } && s.browser.lock != nil && addresses() == others, "\(s.texts)")
    Opened.isLost = false
    s.press(L("Open"))
    check("the window: the disk is open, and has its name", until { s.texts.contains("LOCKED") && s.find(L("Lock")) != nil }, "\(s.texts)")
    check("the window: Finder has it", until { all().first?.partitions[0].mounts.isEmpty == false })  // on a busy Mac it takes longer
    // The person quits while another app reads a file there.
    let root = all()[0].partitions[0].mounts[0], reader = Process()
    (reader.executableURL, reader.arguments) = (URL(fileURLWithPath: "/usr/bin/tail"), ["-f", root + "/one.txt"])
    reader.standardOutput = FileHandle.nullDevice
    try reader.run()
    _ = until { Opened.everything.first?.isInUse == true }
    var (answer, questions, replied) = (false, 0, nil as Bool?)
    s.browser.asked = { questions += 1; $0(answer) }
    check("the window: a file is read there and the person quits: it is asked, and «no» changes nothing", s.browser.leave { replied = $0 } == .terminateLater && replied == false && questions == 1 && !s.browser.busy && Opened.everything.count == 1 && !all()[0].partitions[0].mounts.isEmpty && s.find(L("Lock")) != nil)
    s.browser.filesPage = FilesPage(all()[0], all()[0].partitions[0], sampleFiles(), s.browser)
    replied = nil
    check("the same with the files of a disk open", s.browser.leave { replied = $0 } == .terminateLater && replied == false && questions == 2 && !s.browser.busy && s.browser.filesPage != nil)
    s.browser.filesPage = nil
    (answer, replied) = (true, nil)
    check("«yes»: it is locked, and the app quits", s.browser.leave { replied = $0 } == .terminateLater && until { replied == true } && Opened.everything.isEmpty && addresses() == others, "\(String(describing: replied))")
    reader.terminate()
    s.browser.showDisk(all()[0])
    // The list is as it was before until macOS tells of the change.
    check("the window: locked, and it may be opened again", until { s.find(L("Open with a Password…")) != nil }, "\(s.texts)")
    s.press(L("Open with a Password…"))
    s.write(password)
    s.press(L("Open"))
    _ = until { s.find(L("Lock")) != nil }
    w.pull()
    check("the window: taken out, and nothing is left", until { s.browser.page == .empty && Opened.everything.isEmpty && addresses() == others }, "\(s.browser.page) \(Opened.everything.count) \(addresses())")
    // Another work has taken the new list already, and the disk is not in it.
    let late = image()
    _ = try unlocked(late)
    s.browser.disks = []
    s.browser.update([])
    check("the window: gone from the list before, and it is locked all the same", until { Opened.everything.isEmpty && addresses() == others }, "\(Opened.everything.count) \(addresses())")
}

private func checkOddOnes(_ folder: String, _ vhd: String, _ password: String, _ image: () -> Image, _ unlocked: (Image) throws -> Opened) throws {
    func disk(_ i: Image) -> Disk { Opened.fill([i.disk], readDisks())[0] }
    try autoreleasepool {
        let i = Image(folder, copyOf: vhd, ["-readonly"]), o = try? unlocked(i), s = Stage("", [disk(i)], sampleWork())
        check("a card with its switch on: its files are seen, and nothing is offered but that", o != nil && !i.disk.writable && disk(i).partitions[0].mounts.count == 1 && s.find(L("Open")) != nil && s.find(L("Change Files…")) == nil && s.texts.contains { $0.contains(L("It is write-protected and can only be read, as long as this app is open. If the card or the drive has a switch, move it and connect the disk again.")) }, "\(s.texts)")
        try o?.close()
    }
    try autoreleasepool {
        let (a, b) = (image(), image()), (one, two) = (try unlocked(a), try unlocked(b))
        check("two disks at once: both are there", Opened.everything.count == 2 && disk(a).partitions[0].mounts.count == 1 && disk(b).partitions[0].mounts.count == 1 && disk(a).partitions[0].mounts != disk(b).partitions[0].mounts)
        try one.close()
        check("one of them is locked, the other stays", disk(a).partitions[0].format == nil && disk(b).partitions[0].format == .ntfs && disk(b).partitions[0].mounts.count == 1)
        try two.close()
    }
    try autoreleasepool {
        // The first sectors of the volume lie elsewhere; damaged there, nobody can tell what was behind the lock.
        let i = Image(folder, copyOf: vhd) { f in
            func number(_ at: UInt64) throws -> UInt64 { try f.seek(toOffset: at); return try f.read(upToCount: 8)!.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) } }
            let start = try number(454) & 0xFFFF_FFFF * 512, records = try start + number(start + 176)
            try f.seek(toOffset: start + number(records + 56))
            try f.write(contentsOf: Data(repeating: 9, count: 8192))
        }
        let o = try? unlocked(i), s = Stage("", [disk(i)], sampleWork())
        check("unlocked, and macOS cannot read it: the password is not blamed", o != nil && disk(i).partitions[0].isOpened && s.texts.contains(L("It is unlocked, but macOS cannot read its format")) && s.find(L("Lock")) != nil && s.find(L("Open with a Password…")) == nil, "\(s.texts)")
        try o?.close()
    }
    autoreleasepool {
        // As Windows leaves a disk it has stopped half way with: the rest of its records tells of a finished one.
        let i = Image(folder, copyOf: vhd) { f in
            try f.seek(toOffset: 454)
            let start = UInt64(try f.read(upToCount: 4)!.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) * 512
            try f.seek(toOffset: start + 160)
            try f.write(contentsOf: Data([0x3B, 0x4D, 0xA8, 0x92, 0x80, 0xDD, 0x0E, 0x4D, 0x9E, 0x4E, 0xB1, 0xE3, 0x28, 0x4E, 0xAE, 0xD8]))
        }
        var why: Error?
        do { _ = try unlocked(i) } catch { why = error }
        check("Windows has stopped half way: the disk is not opened, and it is said why", why as? BitLocker.Problem == .unfinished && Opened.everything.isEmpty, "\(String(describing: why))")
    }
    try autoreleasepool {
        // A locked partition beside another one that Finder has open all the time.
        let from = FileHandle(forReadingAtPath: vhd)!
        try from.seek(toOffset: 454)
        let (start, count) = try from.read(upToCount: 8)!.withUnsafeBytes { (UInt64($0.loadUnaligned(as: UInt32.self)), UInt64($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        try from.seek(toOffset: start * 512)
        let locked = try from.read(upToCount: Int(count * 512))!
        let i = Image(folder, "600m")
        i.layout("MBR", "ExFAT", "NEIGHBOUR", "200m", "ExFAT", "PLACE", "\(count * 512)b", "Free Space", "x", "R")
        let place = i.disk.partitions[1]
        check("there is a place of the same size", place.size == Int64(count * 512), "\(place.size) \(count * 512)")
        insist("unmount", place.bsd)
        chmod("/dev/r" + place.bsd, 0o600)
        let to = FileHandle(forWritingAtPath: "/dev/r" + place.bsd)!
        try to.write(contentsOf: locked)
        try to.close()
        // Until it is connected again, macOS remembers what was there.
        i.detach()
        i.attachAgain()
        let root = i.disk.partitions[0].mounts[0]
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: root + "/before.txt"))
        for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        let p = i.disk.partitions[1], lock = try openLocked(i.disk, p, ownTools, images: true)
        try lock.unlock(password)
        let o = Opened(p, lock)
        try o.show()
        let now = disk(i).partitions
        check("a locked partition beside an open one: each is where it was", now.count == 2 && now[0].label == "NEIGHBOUR" && now[0].mounts == [root] && !now[0].isOpened && now[1].label == "LOCKED" && now[1].isOpened && now[1].mounts.count == 1, "\(now)")
        let s = try Shelf(i.disk, now[1], o, ownTools, images: true)
        try s.work { v in _ = try Carrier.makeFolder("рядом", in: DiskPlace.root, v) }
        try s.close()
        try Data([4]).write(to: URL(fileURLWithPath: root + "/after.txt"))
        check("files are changed there, and the neighbour does not notice", FileManager.default.fileExists(atPath: disk(i).partitions[1].mounts[0] + "/рядом") && (try? Data(contentsOf: URL(fileURLWithPath: root + "/before.txt"))) == Data([1, 2, 3]))
        try o.close()
    }
    check("nothing of them is left", Opened.everything.isEmpty)

    // Large disks often have sectors of 4096 bytes. Windows has not locked such a one for us here, so what is behind the lock is a plain image.
    for (kind, tool, options) in [("exFAT", "/sbin/newfs_exfat", ["-v", "LARGE"]), ("FAT32", "/sbin/newfs_msdos", ["-F", "32", "-v", "LARGE"])] {
        let file = folder + "/large-\(kind).img", raw = ["-nomount", "-blocksize", "4096", "-imagekey", "diskimage-class=CRawDiskImage"]
        FileManager.default.createFile(atPath: file, contents: nil)
        truncate(file, 600 << 20)
        func own(_ words: [String]) throws -> String { try String(output("/usr/bin/hdiutil", ["attach"] + words).firstMatch(of: #/disk[0-9]+/#)!.output) }
        let made = try own(raw + [file])
        _ = try output(tool, options + ["/dev/r" + made])
        run("/usr/sbin/diskutil", "mount", made)
        let bytes = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        try bytes.write(to: URL(fileURLWithPath: readDisks().first { $0.bsd == made }!.partitions[0].mounts[0] + "/film.bin"))
        run("/usr/sbin/diskutil", "eject", made)
        let free = try FileHandle(forWritingTo: URL(fileURLWithPath: file))
        try free.seek(toOffset: 500 << 20)
        try free.write(contentsOf: bytes)
        try free.close()
        let lock = BitLocker(open(file, O_RDONLY), 600 << 20, 4096)
        lock.isPlain = true
        let others = Set(readDisks().map(\.id)), o = Opened(Partition(label: "", size: 600 << 20, used: nil, format: nil, id: 1), lock)
        try o.show()
        let d = readDisks().first { $0.image && !others.contains($0.id) }, name = d?.bsd ?? "none"
        let address = run("/usr/bin/hdiutil", "info").out.split(separator: "\n").first { $0.hasPrefix("image-path") && $0.contains("127.0.0.1") }.map { String($0.split(separator: " ").last!) } ?? "none"
        check("\(kind) on sectors of 4096 bytes: macOS reads it", d?.sector == 4096 && (try? Data(contentsOf: URL(fileURLWithPath: (d?.partitions.first?.mounts.first ?? "/nowhere") + "/film.bin"))) == bytes, "\(String(describing: d))")
        // After a long silence the connection may be gone: here both ends are in reach, and it is cut.
        let port = UInt16(address.split(separator: ":").last!.prefix { $0.isNumber }) ?? 0
        var cut = 0
        for c in Int32(3)..<256 {
            var (here, there) = (sockaddr_in(), sockaddr_in()), (n, m) = (socklen_t(MemoryLayout<sockaddr_in>.size), socklen_t(MemoryLayout<sockaddr_in>.size))
            let mine = withUnsafeMutablePointer(to: &here) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(c, $0, &n) == 0 } }
                && withUnsafeMutablePointer(to: &there) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(c, $0, &m) == 0 } }
            if mine, UInt16(bigEndian: here.sin_port) == port, shutdown(c, SHUT_RDWR) == 0 { cut += 1 }
        }
        let from = FileHandle(forReadingAtPath: "/dev/r" + name)
        try? from?.seek(toOffset: 500 << 20)  // what was read before, macOS would have in memory
        let again = try? from?.read(upToCount: 4096 * 700)
        try? from?.close()
        check("\(kind) on sectors of 4096 bytes: the connection is cut, and macOS comes in again", cut > 0 && again == bytes.prefix(4096 * 700), "\(cut) \(again?.count ?? -1)")
        // For this very address hdiutil tells of the disk that is there already, and makes no other one.
        let disks = readDisks().count, stranger = run("/usr/bin/hdiutil", "attach", "-readonly", "-nomount", "-imagekey", "diskimage-class=CRawDiskImage", address)
        check("\(kind) on sectors of 4096 bytes: others are not let in", run("/usr/bin/curl", "-s", "-r", "0-511", address).code != 0 && readDisks().count == disks && (stranger.code != 0 || stranger.out.contains("/dev/\(name) ")), stranger.out)
        try o.close()
    }
}

/// The number of a disk and of a descriptor goes to the next one as soon as it is free, and whoever remembers only the number takes another one for it.
private func checkNumbers(_ folder: String, _ image: () -> Image, _ unlocked: (Image) throws -> Opened, _ addresses: () -> Int) throws {
    func behind() -> Disk? { readDisks().first { d in d.image && d.partitions.first?.label == "LOCKED" && d.partitions[0].mounts.first != nil } }
    func seen(_ i: Image) -> Partition { Opened.fill([i.disk], readDisks())[0].partitions[0] }
    let others = addresses()
    for way in ["drop", "close", "look"] {
        try autoreleasepool {
            let i = image(), o = try unlocked(i), number = behind()!.bsd
            run("/usr/sbin/diskutil", "eject", number)
            // Another disk is connected right after that, and macOS gives it the same number.
            let other = Image(folder, "40m")
            check("another disk has the number now", other.bsd == number, "\(other.bsd) \(number)")
            other.layout("MBR", "ExFAT", "OTHER", "R")
            let root = other.disk.partitions[0].mounts[0], f = FileHandle(forWritingAtPath: { FileManager.default.createFile(atPath: root + "/a", contents: nil); return root + "/a" }())!
            try f.write(contentsOf: Data(count: 1000))
            switch way {
            case "drop": o.drop()
            case "close": try o.close()
            default: check("nothing of another disk is shown in its place", seen(i).label != "OTHER" && !seen(i).isOpened)
            }
            let goes = (try? f.write(contentsOf: Data(count: 1000))) != nil && other.connected != nil && other.disk.partitions[0].mounts == [root]
            check("\(way): another disk with the same number is left alone", goes)
            try? f.close()
            for _ in 0..<100 where !Opened.everything.isEmpty { usleep(50_000) }
            check("\(way): ejected in Finder, it is locked again", Opened.everything.isEmpty && addresses() == others && i.connected?.partitions[0].format == nil)
            other.detach(force: true)
            i.detach(force: true)
        }
    }

    autoreleasepool {
        // macOS has taken the disk, and the app has not seen it: what nobody reads does not stay in Finder.
        let i = image()
        Opened.isLost = true
        let failed = (try? unlocked(i)) == nil
        Opened.isLost = false
        check("the disk was not shown: nothing of it stays", failed && addresses() == others && Opened.everything.isEmpty, "\(addresses())")
        i.detach(force: true)
    }

    try autoreleasepool {
        // The disk does not answer, and while the app waits for it, its number goes to another one.
        let i = image(), o = try unlocked(i), number = behind()!.bsd
        let gate = DispatchGroup()
        gate.enter()
        BitLocker.slow = { gate.wait() }
        let fd = open("/dev/r" + number, O_RDONLY)
        DispatchQueue.global().async { var b = [UInt8](repeating: 0, count: 1 << 20); _ = pread(fd, &b, b.count, 40 << 20); close(fd) }
        usleep(300_000)
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { o.drop() }
        usleep(500_000)
        for _ in 0..<20 where readDisks().contains(where: { $0.bsd == number }) { run("/usr/bin/hdiutil", "detach", "/dev/" + number, "-force") }
        let other = Image(folder, "40m")
        other.layout("MBR", "ExFAT", "OTHER", "R")
        let root = other.disk.partitions[0].mounts[0], early = done.wait(timeout: .now()) == .timedOut
        check("the app still waits, and another disk has the number", early && other.bsd == number, "\(early) \(other.bsd) \(number)")
        gate.leave()
        done.wait()
        BitLocker.slow = {}
        check("a disk that did not answer is dropped, and the other one is left alone", other.connected != nil && other.disk.partitions[0].mounts == [root] && Opened.everything.isEmpty && addresses() == others)
        other.detach(force: true)
        i.detach(force: true)
    }

    // The same with descriptors: the server is closed twice, and a file opened in between stays open.
    let bytes = Data(count: 1 << 20), o = try Outlet(1 << 20) { at, b in bytes.withUnsafeBytes { b.copyMemory(from: .init(rebasing: $0[Int(at)..<Int(at) + b.count])) } }
    /// What a program gets that asks for the first bytes over a connection of its own. The ten bytes come after the head, and what
    /// is left of them would look like an answer to the next question.
    func ask(_ c: Int32, _ head: String) -> String {
        _ = head.withCString { send(c, $0, strlen($0), 0) }
        var b = [UInt8](repeating: 0, count: 300), limit = timeval(tv_sec: 3, tv_usec: 0), got = Data()
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &limit, 16)
        while got.range(of: Data("\r\n\r\n".utf8)).map({ got.count - $0.upperBound < 10 }) ?? true {
            let n = recv(c, &b, b.count, 0)
            guard n > 0 else { break }
            got.append(contentsOf: b[..<n])
        }
        return String(decoding: got, as: UTF8.self)
    }
    func connected() -> Int32 {
        let c = socket(AF_INET, SOCK_STREAM, 0), port = UInt16(o.address.split(separator: ":").last!.prefix { $0.isNumber })!
        var (a, yes) = (sockaddr_in(), Int32(1))
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        (a.sin_family, a.sin_port, a.sin_addr.s_addr) = (sa_family_t(AF_INET), port.bigEndian, UInt32(0x7F00_0001).bigEndian)
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(c, $0, 16) } }
        return c
    }
    let path = "/" + o.address.split(separator: "/").last!, good = "GET \(path) HTTP/1.1\r\nRange: bytes=0-9\r\n\r\n"
    let early = connected()
    check("while the disk is being connected a program of this user is let in", ask(early, good).hasPrefix("HTTP/1.1 206"))
    for (what, head) in [("another address", "GET /other.img HTTP/1.1\r\n\r\n"), ("another question", "PUT \(path) HTTP/1.1\r\n\r\n"), ("past the end", "GET \(path) HTTP/1.1\r\nRange: bytes=99999999-\r\n\r\n"),
        ("a range that runs back", "GET \(path) HTTP/1.1\r\nRange: bytes=9-3\r\n\r\n"), ("not a number", "GET \(path) HTTP/1.1\r\nRange: bytes=-9223372036854775808-99999999999999999999\r\n\r\n"), ("a question without end", String(repeating: "x", count: 30_000))] {
        let c = connected(), got = ask(c, head)
        check("\(what): nothing of the disk", !got.contains("206") && !got.contains("200 OK"), got)
        Darwin.close(c)
    }
    o.settle()
    check("connected: who has come in before is turned out, and nobody else is let in", ask(early, good).isEmpty && ask(connected(), good).isEmpty)
    Darwin.close(early)
    o.close()
    usleep(200_000)
    let mine = (0..<20).map { _ in Darwin.open("/dev/null", O_RDONLY) }
    o.close()
    usleep(200_000)
    check("closed twice: descriptors that others have got meanwhile stay open", mine.allSatisfy { fcntl($0, F_GETFD) >= 0 })
    mine.forEach { Darwin.close($0) }

    // Somebody still reads while the key is being forgotten.
    try autoreleasepool {
        let i = image(), o = try unlocked(i), key = o.lock
        let (readers, gate, inside) = (DispatchGroup(), DispatchGroup(), DispatchSemaphore(value: 0))
        gate.enter()
        BitLocker.slow = { inside.signal(); gate.wait() }
        DispatchQueue.global().async(group: readers) { var b = [UInt8](repeating: 0, count: 512); try? b.withUnsafeMutableBytes { try key.read(0, $0) } }
        inside.wait()
        key.release()
        check("the key stays as long as somebody reads", key.key != nil)
        gate.leave()
        readers.wait()
        BitLocker.slow = {}
        for n in 0..<8 {
            DispatchQueue.global().async(group: readers) {
                var b = [UInt8](repeating: 0, count: 1 << 16)
                for k in 0..<400 { try? b.withUnsafeMutableBytes { try key.read(Int64((n * 400 + k) % 1000) << 16, $0) } }
            }
        }
        usleep(3000)
        o.drop()
        key.release()
        readers.wait()
        key.release()
        // The number of its descriptor has gone to somebody else.
        let taken = (0..<20).map { _ in Darwin.open("/dev/null", O_RDONLY) }
        defer { taken.forEach { Darwin.close($0) } }
        check("the key is forgotten when nobody reads any more, and then it opens nothing", key.key == nil && (try? key.share()) == nil && { var b = [UInt8](repeating: 0, count: 512); return (try? b.withUnsafeMutableBytes { try key.read(0, $0) }) == nil }())
        check("files are not asked for with a key that is gone", { do { _ = try Shelf(i.disk, i.disk.partitions[0], o, ownTools, images: true); return false } catch { return error as? Trouble == .gone } }())
    }

    // The app was killed: another one comes, and Finder does not keep a disk that nobody reads.
    let i = image()
    var left: Opened? = try unlocked(i)
    let alive = addresses()
    Browser.sweep()
    check("an app that is alive keeps its disk", addresses() == alive && alive == others + 1)
    left!.die()
    Browser.sweep()
    check("what a killed app has left is taken away", addresses() == others, "\(addresses())")
    left!.drop()
    left = nil
    i.detach(force: true)
}
extension Opened {
    /// As if the app was not there any more.
    fileprivate func die() { (Mirror(reflecting: self).children.first { $0.label == "outlet" }!.value as! Outlet?)!.close() }
}
