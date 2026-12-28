import AppKit

/// What a look from outside has found before 0.4 went out (28.12.2026). The judge is the driver of macOS.
func checkSecondLook(_ folder: String) throws {
    print("Another computer, packages, files that are not here")
    let f = FileManager.default
    let mine = folder + "/второй взгляд"
    func save(_ path: String, _ data: Data) {
        let at = mine + "/" + path
        try? f.createDirectory(atPath: (at as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        f.createFile(atPath: at, contents: data)
    }
    func text(_ s: String) -> Data { Data(s.utf8) }
    let always: (Carrier) -> Void = { $0.ask = { _ in (.replace, true) } }

    // The Mac sleeps, and the disk goes to another computer and back: the same descriptor, other files.
    let i = try ntfs(folder, "300m")
    var t = ownTools, spare: Int32 = -1
    t.open = { let fd = try ownTools.open($0); spare = dup(fd); return fd }
    for bsd in i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
    var s: Shelf? = try Shelf(i.disk, i.disk.partitions[0], t, images: true)
    for n in 0..<40 { save("Мои/\(n).bin", Data(repeating: UInt8(n), count: 70_000)) }
    check("the first files", put(s!, [mine + "/Мои"]).1 == nil, quiet: true)
    OpenFiles(s!).sleep()
    let other = try NTFS(spare, i.disk.partitions[0].size, 512, writable: true)
    let theirs = try other.create("Чужие", in: NTFS.root, isFolder: true)
    for n in 0..<300 {
        let id = try other.create("\(n).bin", in: theirs)
        try [UInt8](repeating: UInt8(n % 200 + 50), count: 50_000).withUnsafeBytes { try other.write(id, at: 0, $0) }
    }
    try other.close()
    let seen = try s!.place.inside(DiskPlace.root).0.map(\.name).sorted()
    for n in 40..<400 { save("Ещё/\(n).bin", Data(repeating: UInt8(n % 50), count: 60_000)) }
    let (c, error) = put(s!, [mine + "/Ещё"])
    try? s!.close()
    s = nil
    _ = byMac(i)
    let root = rootOf(i)
    let whole = (0..<300).filter { f.contents(atPath: root + "/Чужие/\($0).bin") == Data(repeating: UInt8($0 % 200 + 50), count: 50_000) }.count
    let ours = (40..<400).filter { f.contents(atPath: root + "/Ещё/\($0).bin") == Data(repeating: UInt8($0 % 50), count: 60_000) }.count
    check("after sleep the disk is read anew: files of another computer and ours are whole", error == nil && c.safe == 360 && seen == ["Мои", "Чужие"] && whole == 300 && ours == 360, "\(String(describing: error)) \(seen) \(whole) of 300, \(ours) of 360")

    s = try shelf(i)
    // For the person a package is one file.
    save("одна/Заметки.rtfd/TXT.rtf", text("old"))
    save("одна/Заметки.rtfd/старое.png", text("old"))
    save("другая/Заметки.rtfd/TXT.rtf", text("new"))
    save("другая/Заметки.rtfd/новое.png", text("new"))
    check("a package", put(s!, [mine + "/одна/Заметки.rtfd"]).1 == nil, quiet: true)
    var asked: [Carrier.Question] = []
    let (d, _) = put(s!, [mine + "/другая/Заметки.rtfd", mine + "/Мои/1.bin"]) { $0.ask = { q in asked.append(q); return (.skip, false) } }
    let after = try s!.place.inside(find(s!, "Заметки.rtfd")).0.map(\.name).sorted()
    check("a package does not become one with another: it is asked about the whole of it", asked.count == 1 && asked[0].new.name == "Заметки.rtfd" && !asked[0].mayReplace && after == ["TXT.rtf", "старое.png"] && d.skipped == 1, "\(asked) \(after)")
    check("what is skipped is not waited for", d.now.files == 1 && d.now.all == 1 && d.now.bytes == d.now.allBytes, "\(d.now)")
    _ = put(s!, [mine + "/другая/Заметки.rtfd"]) { $0.ask = { _ in (.both, false) } }
    check("or it lies beside, and stays a package", (try? s!.place.inside(find(s!, "Заметки 2.rtfd")).0.map(\.name).sorted()) == ["TXT.rtf", "новое.png"])

    // Two packages with one name at once, and an answer that is only for packages.
    save("третья/Заметки.rtfd/TXT.rtf", text("third"))
    save("третья/Мои/1.bin", text("fresh"))
    var about: [String] = []
    let (m, _) = put(s!, [mine + "/третья/Мои", mine + "/другая/Заметки.rtfd", mine + "/одна/Заметки.rtfd", mine + "/третья/Заметки.rtfd", mine + "/третья/Мои/1.bin"]) {
        $0.ask = { q in about.append(q.new.name); return q.mayReplace ? (.replace, false) : (.skip, true) }
    }
    check("«for the others» about packages is not about files", about == ["1.bin", "Заметки.rtfd", "1.bin"] && m.skipped == 3 && m.replaced == 2, "\(about) \(m.skipped) \(m.replaced)")
    save("Новый.rtfd/TXT.rtf", text("one"))
    save("одна/Новый.rtfd/TXT.rtf", text("two"))
    _ = put(s!, [mine + "/Новый.rtfd", mine + "/одна/Новый.rtfd"]) { $0.ask = { _ in (.skip, true) } }
    check("two packages with one name at once: both are there", (try? find(s!, "Новый 2.rtfd")) != nil)

    // All of it lies beside an empty file.
    let v = s!.place.volume
    let font = try v.create("шрифт", in: NTFS.root), tagged = try v.create("с меткой", in: NTFS.root)
    try v.setAttribute("com.apple.ResourceFork", of: font, text("all of it"))
    // Tags, and what other programs leave beside an empty file.
    for n in ["com.apple.metadata:_kMDItemUserTags", "com.apple.quarantine", "com.dropbox.attributes"] { try v.setAttribute(n, of: tagged, text("tag")) }
    let here = folder + "/сюда снова"
    try f.createDirectory(atPath: here, withIntermediateDirectories: true)
    // Left there when a disk was pulled out in the middle, and a file of the person with a name almost like ours.
    // The other two: of the person, and the mark by which files kept on this Mac find their disk again.
    let left = here + "/.silidisk-part-" + UUID().uuidString, own = here + "/.silidisk-part-мой", mark = here + "/.silidisk-" + UUID().uuidString
    for p in [left, own, mark] { f.createFile(atPath: p, contents: text("half")) }
    _ = put(s!, [here]) { $0.ask = { _ in (.skip, true) } }
    check("nothing is thrown away where files come from", f.fileExists(atPath: left))
    let (e, _) = take(s!, ["шрифт", "с меткой"], here)
    check("a file whose content lies beside it does not come out empty, and one with other things beside it does", e.left == [Obstacle(path: "шрифт", why: .attributes)] && e.safe == 1 && f.fileExists(atPath: here + "/с меткой"), "\(e.left) \(e.safe)")
    check("what was left half done on this Mac goes, a file of the person stays, and so does our mark", !f.fileExists(atPath: left) && f.fileExists(atPath: own) && f.fileExists(atPath: mark))
    var st = stat()
    check("programs from the disk can be started, as when Finder copies them", lstat(here + "/с меткой", &st) == 0 && st.st_mode & 0o111 == 0o111)

    // It is known how many of the old files may be gone.
    let (g, _) = put(s!, [mine + "/Мои"], DiskPlace.root, always)
    check("how many files have been replaced", g.replaced == 40 && put(s!, [mine + "/Мои/1.bin"]).0.replaced == 0, "\(g.replaced)")
    check("and it is said when the disk is gone", Browser.lost(g).contains(L("Of the files being replaced \(40) at most are new already. The others are not touched.")) && Browser.lost(Carrier()).contains(L("The files that were there before are not touched.")))

    let none = v.hasAttribute("нет такого", of: font)
    // A damaged size: one file must not keep the others from being saved.
    save("размер.bin", Data(repeating: 1, count: 1_234_577))
    check("one with a size of its own", put(s!, [mine + "/размер.bin"]).1 == nil, quiet: true)
    try s!.close()
    s = nil
    check("its size is spoiled", rewrite(i, number(1_234_577), number(1 << 60)) > 0, quiet: true)
    s = try shelf(i)
    let third = folder + "/спасти"
    try f.createDirectory(atPath: third, withIntermediateDirectories: true)
    let (h, trouble) = take(s!, ["размер.bin", "с меткой"], third)
    check("a file larger than the disk is named, the others are saved", trouble == nil && h.safe == 1 && h.left == [Obstacle(path: "размер.bin", why: .unreadable)], "\(String(describing: trouble)) \(h.left)")
    // «Done» and at once «Quit», and the disk is not closed.
    i.keepers = i.findKeepers()
    _ = try s!.place.volume.create("последний", in: NTFS.root)
    i.pull()
    let twice = [0, 1].map { _ in (try? s!.close()) == nil }
    check("what cannot be read, there is something", !none && s!.place.volume.hasAttribute("нет такого", of: font))
    check("closed twice, it tells twice that it is not closed", twice == [true, true], "\(twice)")

    // A file that is only in iCloud: nobody waits for it.
    var away = stat()
    (away.st_mode, away.st_size, away.st_flags) = (S_IFREG, 100, UInt32(SF_DATALESS))
    let file = MacPlace.trouble(away, mine)
    (away.st_mode, away.st_size) = (S_IFDIR, 0)
    check("a file or a folder that is only in a cloud is named", file == .cloud && MacPlace.trouble(away, mine) == .cloud)
    let more = try URL(fileURLWithPath: folder).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
    let room = try MacPlace().free(Thing(name: "", path: "", isFolder: true, at: folder), for: .max)
    check("there is as much room as Finder says", more > 0 && room > more - 64 << 20, "\(room) \(more)")
}
private func number(_ n: Int64) -> Data { withUnsafeBytes(of: n.littleEndian) { Data($0) } }

/// Finder shows files packed by Windows on NTFS as zeros.
func checkPacked(_ root: String) {
    func why(_ p: String) -> Obstacle.Why? { MacPlace.thing(root + "/" + p, p).why }
    check("dragged from another NTFS disk: what macOS gives as zeros is named, the others go", why("Программы/lzx.txt") == .packed && why("Программы/xpress4k.txt") == .packed && ["Обычные/фото.bin", "Обычные/маленький.txt", "Сжатые/текст.txt", "Сжатые/шум.bin"].allSatisfy { FileManager.default.fileExists(atPath: root + "/" + $0) && why($0) == nil })
}

/// A folder OneDrive keeps in step has a mark, as a junction has, and it is a folder all the same. The mark of a junction Windows has made is changed into that one.
func checkCloud(_ folder: String, _ image: String) throws {
    let i = Image(folder, copyOf: image)
    check("a mark of OneDrive in place of that of a junction", rewrite(i, Data([3, 0, 0, 0xA0]), Data([0x1A, 0x60, 0, 0x90])) > 1, quiet: true)
    var s = try shelf(i)
    let inside = try s.place.inside(find(s, "Ссылки")).0
    let cloud = inside.first { $0.name == "соединение" }, link = inside.first { $0.name == "символьная-папка" }
    check("a folder of OneDrive is a folder, a link is a link", cloud?.isFolder == true && cloud?.why == nil && link?.why == .link, "\(inside.map { ($0.name, $0.why) })")
    let mine = folder + "/в облако.txt"
    FileManager.default.createFile(atPath: mine, contents: Data("cloud".utf8))
    let (c, error) = try put(s, [mine], cloud ?? find(s, "Ссылки"))
    let (d, _) = take(s, ["Ссылки"], folder)
    try s.close()
    _ = byMac(i, "/Ссылки")
    let here = "/Ссылки/соединение/в облако.txt"
    check("files go into it and from it, and macOS sees them", error == nil && c.safe == 1 && d.safe > 1 && [folder, rootOf(i)].allSatisfy { FileManager.default.contents(atPath: $0 + here) == Data("cloud".utf8) }, "\(String(describing: error)) \(c.left) \(d.left)")

    // Another format, and the files stay: nothing in that folder may be lost. What cannot be carried at all goes first.
    s = try shelf(i)
    let stays = ["Ссылки", "Обычные"]
    let gone = Carrier()
    try s.work { try gone.remove(s.place.inside(DiskPlace.root).0.filter { !stays.contains($0.name) }, in: DiskPlace.root, $0) }
    let links = try find(s, "Ссылки")
    try s.work { try gone.remove(s.place.inside(links).0.filter { $0.why != nil }, in: links, $0) }
    try s.close()
    let was = byMac(i)
    var trouble: Error?
    for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
    do { try performKeepingInChecks(.erase(.both, "NEW"), i.disk, tools: ownTools, home: URL(fileURLWithPath: folder + "/home cloud")) } catch { trouble = error }
    let now = byMac(i)
    let lost = was.keys.filter { now[$0] == nil && !isService(String($0.split(separator: "/")[0])) }
    check("another format, and the files in a folder of OneDrive stay", trouble == nil && was.count > 5 && lost.isEmpty && i.disk.partitions[0].format == .exFAT && FileManager.default.contents(atPath: rootOf(i) + here) == Data("cloud".utf8), "\(String(describing: trouble)) \(gone.left) \(was.count) \(lost)")
}

/// Disks pulled out of Windows. At once: a part of the files is only in the log of Windows, and neither macOS nor the engine sees them.
/// After a while: all files are there, but the engine cannot always be sure of that, and that computer may be asleep and come back to
/// what it remembers of the disk.
func checkPulled(_ folder: String, _ from: String) throws {
    let want = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: from + "/pulled.json")))
    for name in ["pulled", "rest"] {
        let i = Image(folder, copyOf: "\(from)/\(name).vhd")
        run("/usr/sbin/diskutil", "mountDisk", i.bsd)
        let s = try shelf(i)
        let why = s.onlyRead
        try s.close()
        check("\(name) out of Windows: nothing is written there", why == .notClosed, "\(String(describing: why))")
        for bsd in i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        var refused: Trouble?
        do { try performInChecks(.rename(i.disk.partitions[0], "NEW"), i.disk, tools: ownTools, images: true) } catch { refused = error as? Trouble }
        check("\(name) out of Windows: nor another name, and it is said why", refused == .notClosed, "\(String(describing: refused))")
        run("/usr/sbin/diskutil", "mountDisk", i.bsd)
        for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        var trouble: Error?
        do { try performKeepingInChecks(.erase(.both, "NEW"), i.disk, tools: ownTools, home: URL(fileURLWithPath: folder + "/home " + name)) } catch { trouble = error }
        let root = i.disk.partitions[0].mounts.first ?? "/nowhere"
        let there = want.filter { FileManager.default.fileExists(atPath: root + "/" + $0) }.count
        let isRefused = trouble as? KeepTrouble == .unseen(.notClosed) && i.disk.partitions[0].format == .ntfs
        check("\(name) out of Windows: no file Windows knows of is lost without a word", want.count == 250 && (isRefused || trouble == nil && there == want.count), "\(String(describing: trouble)) \(there) of \(want.count)")
    }
}
