import Foundation

private struct Key: Decodable { var name: String, fs: String, method: String, password: String, recovery: String, sha256: String, disguised: Bool?, paused: Bool? }

/// Disks Windows has locked with BitLocker, in the folder SILIDISK_LOCKED. Files written here are judged by Windows afterwards, if there is a folder
/// for the results in SILIDISK_RESULTS.
func checkLocked(_ folder: String) {
    let all = ProcessInfo.processInfo.environment
    guard let from = all["SILIDISK_LOCKED"], var data = try? Data(contentsOf: URL(fileURLWithPath: from + "/keys.json")) else {
        return check("SILIDISK_LOCKED: the folder with locked disks from Windows", false)
    }
    if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
    let keys = try! JSONDecoder().decode([Key].self, from: data)
    check("there are disks with every kind of lock", Set(keys.map { $0.method.lowercased() }).count >= 4 && Set(keys.map { $0.fs.lowercased() }).count == 3, "\(keys.map(\.name))")
    // To take a protection out of the code, one disk of a kind is enough.
    let only = all["SILIDISK_LOCKED_ONLY"]?.split(separator: " ").map(String.init)
    for k in keys where only?.contains(k.name) != false {
        autoreleasepool { do { try checkLock(folder, from, k, all["SILIDISK_RESULTS"]) } catch { check("\(k.name): the work goes on to the end", false, "\(error)") } }
        if k.fs.lowercased() != "ntfs", k.disguised != true {
            autoreleasepool { do { try checkPulledOut(folder, from, k) } catch { check("\(k.name), pulled out: the work goes on to the end", false, "\(error)") } }
        }
    }
    let one = keys.first { $0.fs.lowercased() == "ntfs" }!
    do { try checkLockTroubles(folder, "\(from)/\(one.name).vhd", one.password) } catch { check("the work goes on to the end", false, "\(error)") }
    check("nothing stays open", Opened.everything.isEmpty)
}

private func sum(_ file: String) -> String { run("/usr/bin/shasum", "-a", "256", file).out.split(separator: " ").first.map(String.init) ?? "" }
private func shownDisk(_ i: Image) -> Disk { Opened.fill([i.disk], readDisks())[0] }
private func seen(_ i: Image) -> Partition { shownDisk(i).partitions[0] }
private func images() -> [String] {
    run("/usr/bin/hdiutil", "info").out.split(separator: "\n").filter { $0.hasPrefix("image-path") && $0.contains("http://127.0.0.1:") }.map { String($0.split(separator: " ").last!) }
}

/// macOS puts «._name» with tags, icons and old fonts beside every file it writes to exFAT and FAT32: it goes where the file goes.
private func checkCompanions(_ folder: String, _ k: Key, _ s: Shelf) throws {
    let mine = folder + "/beside-" + k.name, f = FileManager.default, v = s.place.volume
    try f.createDirectory(atPath: mine + "/D", withIntermediateDirectories: true)
    for n in ["a.txt", "b.txt", "c.txt", "D/d.txt"] { f.createFile(atPath: mine + "/" + n, contents: Data(n.utf8)) }
    f.createFile(atPath: mine + "/old font", contents: nil)
    let fork = [UInt8](repeating: 7, count: 5000)
    setxattr(mine + "/old font", XATTR_RESOURCEFORK_NAME, fork, fork.count, 0, 0)
    copyfile(mine + "/old font", mine + "/packed", nil, copyfile_flags_t(1 << 2 | 1 << 22))  // COPYFILE_XATTR, COPYFILE_PACK: as macOS does it
    removexattr(mine + "/old font", XATTR_RESOURCEFORK_NAME, 0)
    let first = put(s, ["a.txt", "b.txt", "c.txt", "D", "old font"].map { mine + "/" + $0 }).1
    let packed = try Data(contentsOf: URL(fileURLWithPath: mine + "/packed"))
    try s.work { v in
        for n in ["a.txt", "b.txt", "c.txt", "D", "old font", "Папка: й"] {
            let id = try v.create("._" + n, in: NTFS.root)
            try packed.withUnsafeBytes { try v.write(id, at: 0, $0) }
        }
    }
    func shown() throws -> [Thing] { try s.place.inside(DiskPlace.root).0 }
    func one(_ n: String) throws -> Thing { try shown().first { $0.name == n }! }
    let font = try one("old font")
    check("\(k.name): what macOS has put beside files is not shown, and an old font is not taken for an empty file", try first == nil && packed.count > 5000 && !shown().contains { $0.name.hasPrefix("._") } && font.why == .attributes, "\(String(describing: first)) \(packed.count) \(font)")
    try s.work { try Carrier.rename(one("a.txt"), to: "a:?.txt", in: DiskPlace.root, $0) }
    f.createFile(atPath: mine + "/b.txt", contents: Data("new".utf8))
    let second = put(s, [mine + "/b.txt"]) { $0.ask = { _ in (.replace, false) } }.1
    try s.work { try Carrier().remove([one("c.txt"), one("D")], in: DiskPlace.root, $0) }
    let made = try s.work { try Carrier.makeFolder("Папка: й", in: DiskPlace.root, $0) }
    let third = put(s, [mine + "/b.txt"], Thing(name: "Папка: й", path: "Папка: й", isFolder: true, id: made)).1
    let names = Set(try v.list(NTFS.root).map(\.name).filter { $0.hasPrefix("._") })
    check("it goes with the file: renamed, replaced, deleted", second == nil && third == nil && names == ["._a:?.txt", "._old font"], "\(names) \(String(describing: second)) \(String(describing: third))")
    let to = folder + "/taken-" + k.name
    try f.createDirectory(atPath: to, withIntermediateDirectories: true)
    let (c, wrong) = take(s, ["a:?.txt", "b.txt", "Папка: й", "old font"], to)
    check("and they are copied to the Mac with such names too", wrong == nil && c.left.map(\.why) == [.attributes] && (try? String(contentsOfFile: to + "/a:?.txt", encoding: .utf8)) == "a.txt"
        && ["b.txt", "Папка: й/b.txt"].allSatisfy { (try? String(contentsOfFile: to + "/" + $0, encoding: .utf8)) == "new" }, "\(String(describing: wrong)) \(c.left) \((try? f.contentsOfDirectory(atPath: to)) ?? [])")
}

/// exFAT and FAT32 have no log by which a disk could be put in order: ours does it.
private func checkPulledOut(_ folder: String, _ from: String, _ k: Key) throws {
    let i = Image(folder, copyOf: "\(from)/\(k.name).vhd"), f = FileManager.default, mine = folder + "/pulled-" + k.name
    try f.createDirectory(atPath: mine + "/Снимки й", withIntermediateDirectories: true)
    for n in 0..<120 { f.createFile(atPath: "\(mine)/Снимки й/\(n).jpg", contents: Data(repeating: UInt8(n), count: 9000 + n * 100)) }
    f.createFile(atPath: mine + "/film.mkv", contents: Data((0..<(40 << 20)).map { UInt8(truncatingIfNeeded: $0 >> 9) }))
    func opened() throws -> (Opened, Shelf) {
        let p = i.disk.partitions[0]
        for bsd in [i.disk.bsd, p.bsd] { chmod("/dev/r" + bsd, 0o600) }
        let lock = try openLocked(i.disk, p, ownTools, images: true)
        try lock.unlock(k.password)
        let o = Opened(p, lock)
        try o.show()
        return (o, try Shelf(i.disk, seen(i), o, ownTools, images: true))
    }
    var (o, s) = try opened()
    let first = put(s, [mine + "/Снимки й"]).1
    i.keepers = i.findKeepers()
    let lost = put(s, [mine + "/film.mkv"]) { $0.moved = { if $0.bytes > 12 << 20 { i.pull() } } }.1 as? CarryTrouble
    try? s.close()
    o.drop()
    i.attach(["-imagekey", "diskimage-class=CRawDiskImage"])
    (o, s) = try opened()
    let root = try s.place.inside(DiskPlace.root).0.map(\.name), free = try s.place.volume.free()
    check("\(k.name), pulled out while a film was written: it is in order again and can be written to", first == nil && lost == .gone && s.onlyRead == nil && !root.contains("film.mkv") && free > 40 << 20 && put(s, [mine + "/film.mkv"]).1 == nil, "\(String(describing: first)) \(String(describing: lost)) \(String(describing: s.onlyRead)) \(root) \(free)")
    try s.close()
    let now = seen(i).mounts.first ?? "/nowhere"
    check("every file is there, and nothing of ours", told(now + "/Снимки й") == told(mine + "/Снимки й") && sum(now + "/film.mkv") == sum(mine + "/film.mkv") && sum(now + "/Folder/three.bin").uppercased() == k.sha256
        && (try? f.contentsOfDirectory(atPath: now))?.contains { $0.contains("silidisk") } == false, "\((try? f.contentsOfDirectory(atPath: now)) ?? [])")
    try o.close()
    i.detach(force: true)
}

private func checkLock(_ folder: String, _ from: String, _ k: Key, _ results: String?) throws {
    print("Locked with BitLocker: \(k.name)")
    let i = Image(folder, copyOf: "\(from)/\(k.name).vhd"), others = images(), looks = k.disguised == true && k.fs.lowercased() == "fat32"  // exFAT so locked macOS does not take for FAT32
    if looks { run("/usr/sbin/diskutil", "mount", "readOnly", i.disk.partitions[0].bsd) }
    let before = sum(i.file), d = i.disk, p = d.partitions[0]
    for bsd in [d.bsd, p.bsd] { chmod("/dev/r" + bsd, 0o600) }
    check(looks ? "it looks like a full FAT32, and it is known for what it is" : "macOS does not know what it is", looks ? p.isDisguised && p.format == .fat32 && !p.canBeRenamed : p.format == nil && p.mounts.isEmpty && !p.isDisguised, "\(p)")
    var lock: BitLocker! = try openLocked(d, p, ownTools, images: true)
    func refusal(_ secret: String) -> BitLocker.Problem? { do { try lock.unlock(secret); return nil } catch { return error as? BitLocker.Problem } }
    if k.paused == true {
        check("the lock is paused: it opens without a password, as in Windows", refusal("") == nil && refusal("что угодно") == nil)
    } else { check("another password does not open it", refusal("") == .secret && refusal(k.password + "1") == .secret && refusal(String(k.recovery.dropLast(6)) + "000011") == .secret) }
    check("the recovery key opens it, also without dashes", refusal(k.recovery) == nil && refusal(k.recovery.filter(\.isNumber)) == nil)
    check("«й» typed as two characters is the same", refusal(k.password.decomposedStringWithCanonicalMapping) == nil)
    try lock.unlock(k.password)

    var o: Opened! = Opened(p, lock)
    lock = nil
    try o.show()
    let there = shownDisk(i).partitions[0], root = there.mounts.first ?? "/nowhere"
    check("the name, the format and the space are those of what was locked", there.label == "LOCKED" && there.format?.name.lowercased() == k.fs.lowercased() && there.used != nil && there.isOpened && there.size == p.size && there.id == p.id, "\(there)")
    check("the files are those Windows wrote", sum(root + "/Folder/three.bin").uppercased() == k.sha256)
    check("macOS cannot write to it", !FileManager.default.createFile(atPath: root + "/new.txt", contents: Data([1])) && errno == EROFS)
    let address = images().first { !others.contains($0) } ?? ""
    check("another program does not get in, though it knows the address", !address.isEmpty && run("/usr/bin/curl", "-s", "-r", "0-511", address).code != 0 && run("/usr/sbin/diskutil", "image", "attach", "--readOnly", address).code != 0, address)

    var left: [String: String] = [:]
    if k.fs.lowercased() != "ntfs", !looks { check("not a byte of the disk has changed", sum(i.file) == before) }
    do {
        let s = try Shelf(d, there, o, ownTools, images: true)
        check("while the files are changed here, Finder does not have it", images() == others && s.onlyRead == nil && (seen(i) as Partition).mounts.isEmpty && seen(i).isOpened)
        let mine = folder + "/files-" + k.name
        try FileManager.default.createDirectory(atPath: mine + "/Ёлки и йод", withIntermediateDirectories: true)
        for n in 0..<40 { try (0..<(n * 1777)).map { UInt8(truncatingIfNeeded: $0 * 7 + n) }.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: "\(mine)/Ёлки и йод/\(n) й.bin")) }
        try Data(count: 20_000_000).write(to: URL(fileURLWithPath: mine + "/film.mkv"))
        // exFAT and FAT32 have no place for a tag, and that is no reason not to take the file.
        let tag = Array("bplist".utf8)
        setxattr(mine + "/film.mkv", "com.apple.metadata:_kMDItemUserTags", tag, tag.count, 0, 0)
        // Of it only the length matters: FAT32 takes no such file, and for the others there is no room.
        let isFAT = there.format == .fat32
        if isFAT {
            FileManager.default.createFile(atPath: mine + "/long.mkv", contents: nil)
            truncate(mine + "/long.mkv", 4 << 30)
        }
        let (c, wrong) = put(s, [mine + "/Ёлки и йод", mine + "/film.mkv"] + (isFAT ? [mine + "/long.mkv"] : []))
        if isFAT { check("a file too long for FAT32 is named, and the others are there", c.left.map(\.why) == [.tooLarge] && c.left.first?.path == "long.mkv" && c.now.files == 41 && c.now.all == 41, "\(c.left) \(c.now)") }
        let one = try s.place.inside(DiskPlace.root).0.first { $0.name == "one.txt" }!
        try s.work { v in try Carrier().remove([one], in: DiskPlace.root, v) }
        if !s.place.volume.keepsTags { try checkCompanions(folder, k, s) }
        check("the folders BitLocker needs are not shown", try !s.place.inside(DiskPlace.root).0.contains { $0.name.hasPrefix("System") })
        try s.close()
        let now = shownDisk(i).partitions[0].mounts.first ?? "/nowhere"
        for f in run("/usr/bin/find", now, "-type", "f", "-not", "-path", "*/System Volume Information/*").out.split(separator: "\n").map(String.init) { left[String(f.dropFirst(now.count + 1)).precomposedStringWithCanonicalMapping.replacing(":", with: "\u{F022}").replacing("?", with: "\u{F025}")] = sum(f).uppercased() }
        check("files are written and deleted, and Finder has it again", wrong == nil && told(now + "/Ёлки и йод") == told(mine + "/Ёлки и йод") && sum(now + "/film.mkv") == sum(mine + "/film.mkv")
            && !FileManager.default.fileExists(atPath: now + "/one.txt") && sum(now + "/Folder/three.bin").uppercased() == k.sha256, "\(String(describing: wrong))")
    }
    let held = FileHandle(forReadingAtPath: (shownDisk(i).partitions[0].mounts.first ?? "") + "/Folder/three.bin")
    do { try o.close(); check("a file is open there: it is not locked", false) } catch { check("a file is open there: it is not locked", { if case Trouble.busy = error { true } else { false } }() && Opened.of(p) != nil && !(shownDisk(i).partitions[0].mounts.isEmpty), "\(error)") }
    try held?.close()
    // As macOS itself does now and then, to look what is on a disk.
    let look = open("/dev/r" + (readDisks().first { $0.image && $0.partitions.first?.label == "LOCKED" }?.bsd ?? ""), O_RDONLY)
    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { Darwin.close(look) }
    var hides: Error?
    do { try o.close() } catch { hides = error }
    check("somebody has held the open disk for a second: it is locked all the same", look >= 0 && hides == nil && Opened.of(p) == nil, "\(look) \(String(describing: hides))")
    o = nil
    if looks {
        for way in ["eject", "eject", "Finder", "rename", "quit", "quit at the password"] {
            try autoreleasepool {
                if way == "rename" {
                    // Nobody has seen it connected, so it looks like any other FAT32.
                    let i = Image(folder, copyOf: "\(from)/\(k.name).vhd", ["-nomount"]), d = i.disk
                    var trouble: Error?
                    let unseen = d.partitions[0].mounts.isEmpty && !d.partitions[0].isDisguised && d.partitions[0].canBeRenamed
                    do { try performInChecks(.rename(d.partitions[0], "OTHER"), d, tools: ownTools, images: true) } catch { trouble = error }
                    check("a disguised disk does not get another name", unseen && trouble as? Trouble == .unsuitable && i.disk.partitions[0].label != "OTHER", "\(unseen) \(String(describing: trouble)) \(i.disk.partitions[0])")
                    return
                }
                let i = Image(folder, copyOf: "\(from)/\(k.name).vhd")
                run("/usr/sbin/diskutil", "mount", i.disk.partitions[0].bsd)
                for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
                let p = i.disk.partitions[0]
                var lock: BitLocker! = try openLocked(i.disk, p, ownTools, images: true)
                try lock.unlock(k.password)
                var came = false
                let after = lock.after
                lock.after = { came = true; after?() }
                if way.hasPrefix("quit") {
                    let s = Stage("", [shownDisk(i)], sampleWork())
                    if way == "quit" { try Opened(p, lock).show() } else { s.browser.lock = lock }
                    lock = nil
                    var replied: Bool?
                    let answer = s.browser.leave { replied = $0 }
                    while answer == .terminateLater, replied == nil { RunLoop.main.run(until: Date() + 0.02) }
                    check("the app quits: what macOS saw before is there again (\(way))", replied == true && i.disk.partitions[0].mounts.count == 1 && i.disk.partitions[0].isDisguised, "\(answer) \(i.disk.partitions[0])")
                    return
                }
                try Opened(p, lock).show()
                lock = nil
                if way == "Finder" {
                    run("/usr/sbin/diskutil", "eject", readDisks().first { $0.image && $0.partitions.first?.label == "LOCKED" }!.bsd)
                    for _ in 0..<100 where !Opened.everything.isEmpty { _ = shownDisk(i); usleep(50_000) }
                    sleep(2)
                    let now = shownDisk(i).partitions[0]
                    check("ejected in Finder: what macOS saw before does not come back, and the disk is still known for what it is", Opened.everything.isEmpty && now.mounts.isEmpty && now.isDisguised && !now.isOpened && !now.canBeRenamed, "\(now)")
                    return
                }
                // Ejected while it is open, what macOS saw before does not come back in the middle of that.
                var trouble: Trouble?, done = false
                Work.real.eject(shownDisk(i)) { (trouble, done) = ($0, true); _ = $1 }
                while !done { RunLoop.main.run(until: Date() + 0.05) }
                check("ejected at once, and nothing comes back", !came && trouble == nil && i.connected == nil && Opened.everything.isEmpty, "\(String(describing: trouble))")
            }
        }
    }
    for _ in 0..<50 where looks && i.disk.partitions[0].mounts.isEmpty { usleep(100_000) }
    check("locked again: it is what it was", shownDisk(i).partitions[0].format == p.format && i.disk.partitions[0].isDisguised == looks && images() == others && Opened.of(p) == nil)
    run("/usr/bin/hdiutil", "detach", i.bsd)
    if let results {
        try FileManager.default.copyItem(atPath: i.file, toPath: "\(results)/\(k.name).vhd")
        try JSONEncoder().encode(left).write(to: URL(fileURLWithPath: "\(results)/\(k.name).json"))
    }
}
