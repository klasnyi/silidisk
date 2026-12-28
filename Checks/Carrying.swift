import Foundation

/// Files carried between this Mac and NTFS as the page does it, without the window. The judge is the driver of macOS.
func checkCarrying(_ folder: String) {
    do { try checkBothWays(folder); try checkTaken(folder); try checkTroubles(folder); try checkOpening(folder); try checkRemoving(folder); try checkAfterReview(folder); try checkSecondLook(folder) } catch { check("the work goes on to the end", false, "\(error)") }
}

func shelf(_ i: Image) throws -> Shelf {
    for bsd in i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
    return try Shelf(i.disk, i.disk.partitions[0], ownTools, images: true)
}
func ntfs(_ folder: String, _ size: String) throws -> Image {
    let i = Image(folder, size)
    try performInChecks(.erase(.windows, "ПОЛКА"), i.disk, tools: ownTools, images: true)
    return i
}
private func hidden(_ root: String) -> [String] { everyName(root).filter { $0.contains("/.silidisk") } }
/// What the driver of macOS sees on the disk; `folder` is that of the image.
func byMac(_ i: Image, _ inner: String = "") -> [String: String] {
    if rootOf(i) == "/nowhere" { insist("mount", i.disk.partitions[0].bsd) }
    return told(rootOf(i) + inner)
}
func put(_ s: Shelf, _ paths: [String], _ into: Thing = DiskPlace.root, _ set: (Carrier) -> Void = { _ in }) -> (Carrier, Error?) {
    let c = Carrier()
    c.isThere = s.isThere
    set(c)
    var error: Error?
    do { try s.work { _ in try c.carry(MacPlace.things(paths), from: MacPlace(), to: s.place, into) } } catch let e { error = e }
    return (c, error)
}
func take(_ s: Shelf, _ names: [String], _ to: String, _ set: (Carrier) -> Void = { _ in }) -> (Carrier, Error?) {
    let c = Carrier()
    c.isThere = s.isThere
    set(c)
    var error: Error?
    do {
        try s.work { _ in
            let all = try s.place.inside(DiskPlace.root).0.filter { names.isEmpty || names.contains($0.name) }
            try c.carry(all, from: s.place, to: MacPlace(cleans: true), Thing(name: "", path: "", isFolder: true, at: to))
        }
    } catch let e { error = e }
    return (c, error)
}
func find(_ s: Shelf, _ path: String...) throws -> Thing {
    try path.reduce(DiskPlace.root) { at, name in
        guard let t = try s.place.inside(at).0.first(where: { $0.name == name }) else { throw CarryTrouble.damaged("no \(name)") }
        return t
    }
}

/// Everything the page does with files, and once the disk is pulled out in the middle. Gives what has to be there after that.
func workOnThePage(_ folder: String, _ i: Image) throws -> [String: String] {
    let f = FileManager.default
    let mine = folder + "/страница"
    try f.createDirectory(atPath: mine, withIntermediateDirectories: true)
    fill(mine)
    var want: [String: String] = [:]
    func note(_ from: String, _ to: String) throws {
        for path in everyName(from) where !isMadeByMac(path) {
            var s = stat()
            guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { continue }
            want[(to + path.dropFirst(from.count + 1)).precomposedStringWithCanonicalMapping] = try sum(Data(contentsOf: URL(fileURLWithPath: path)))
        }
    }
    var s: Shelf? = try shelf(i)
    let all = try names(in: mine).filter { !isService($0) }.map { mine + "/" + $0 }
    check("the first time", put(s!, all).1 == nil, quiet: true)
    try note(mine, "")
    want = want.filter { !isService(String($0.key.split(separator: "/")[0])) }
    // Every second of them has changed since.
    for n in stride(from: 0, to: 300, by: 2) { f.createFile(atPath: mine + "/Папка/\(n).bin", contents: Data(repeating: UInt8(n % 251), count: 90 * n)) }
    var n = 0
    check("the second time", put(s!, [mine + "/Папка"]) { $0.ask = { q in n += 1; return (n % 3 == 0 ? .both : .replace, false) } }.1 == nil && n > 300, quiet: true)
    // Beside «7 2.bin» stays the old «7.bin», any other is the new one.
    let there = Set(try s!.place.inside(find(s!, "Папка")).0.filter { !$0.isFolder }.map(\.name))
    for name in there where name.hasSuffix(" 2.bin") || !there.contains(name.replacing(".bin", with: " 2.bin")) {
        want["Папка/" + name] = try sum(Data(contentsOf: URL(fileURLWithPath: mine + "/Папка/" + name.replacing(" 2.bin", with: ".bin"))))
    }
    let made = try s!.work { try Carrier.makeFolder("Новая", in: DiskPlace.root, $0) }
    check("into the new folder", put(s!, [mine + "/фото.bin"], Thing(name: "Новая", path: "Новая", isFolder: true, id: made)).1 == nil, quiet: true)
    want["Новая/фото.bin"] = want["фото.bin"]
    try s!.work { try Carrier.rename(find(s!, "Новая"), to: "Переименованная й", in: DiskPlace.root, $0) }
    want["Переименованная й/фото.bin"] = want.removeValue(forKey: "Новая/фото.bin")
    let gone = Carrier()
    try s!.work { try gone.remove([find(s!, "Recycler"), find(s!, "фото.bin")], in: DiskPlace.root, $0) }
    want = want.filter { !$0.key.hasPrefix("Recycler/") && $0.key != "фото.bin" }
    // Pulled out in the middle of a long file.
    i.keepers = i.findKeepers()
    f.createFile(atPath: mine + "/длинный.mov", contents: Data(count: 60 << 20))
    check("pulled out", put(s!, [mine + "/длинный.mov"]) { $0.moved = { if $0.bytes > 20 << 20 { i.pull() } } }.1 as? CarryTrouble == .gone, quiet: true)
    try? s!.close()
    s = nil
    i.attach([])
    s = try shelf(i)
    try s!.close()
    return want
}

private func checkBothWays(_ folder: String) throws {
    print("Files go to NTFS and back")
    let i = try ntfs(folder, "600m")
    let mine = folder + "/мои"
    let f = FileManager.default
    try f.createDirectory(atPath: mine, withIntermediateDirectories: true)
    fill(mine)
    // What the page does not carry: links, attributes other than tags, the service files of macOS.
    for n in ["ссылка", "в никуда", ".Trashes"] { try f.removeItem(atPath: mine + "/" + n) }
    for (n, name) in [(11, XATTR_RESOURCEFORK_NAME), (14, "com.apple.quarantine")] { removexattr(mine + "/Папка/\(n).bin", name, 0) }
    removexattr(mine + "/CON", XATTR_FINDERINFO_NAME, 0)
    lchflags(mine + "/CON", 0)
    f.createFile(atPath: mine + "/.DS_Store", contents: Data("look".utf8))
    f.createFile(atPath: mine + "/фильм.mkv", contents: Data((0..<40_000_000).map { UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 13) }))
    let want = told(mine).filter { $0.key != ".DS_Store" }
    let files = openFiles()

    var s: Shelf? = try shelf(i)
    check("nothing stands in the way of changes, and macOS has let the partition go", s!.onlyRead == nil && i.disk.partitions[0].mounts.isEmpty)
    var last = Carrier.Progress()
    var steady = true
    let start = Date()
    let (c, error) = put(s!, try names(in: mine).map { mine + "/" + $0 }) {
        $0.moved = { p in
            steady = steady && p.files >= last.files && p.bytes >= last.bytes && p.files <= p.all && p.bytes <= p.allBytes
            last = p
        }
    }
    let all = want.values.filter { $0.hasPrefix("\(S_IFREG)") }.count
    check("\(all) files go to the disk, \(tenths(start)) s", error == nil && c.safe == all && c.left.isEmpty && c.skipped == 0, "\(String(describing: error)) \(c.safe) \(c.left.prefix(3))")
    check("it is told how much is done, and at the end it is all", steady && c.now.files == all && c.now.all == all && c.now.bytes == c.now.allBytes && c.now.bytes > 40_000_000, "\(last)")
    try s!.close()
    s = nil
    let there = byMac(i)
    check("macOS sees every file, tag and date there", there == want, difference(want, there))
    check("nothing of ours is left on the disk, and nothing stays open", hidden(rootOf(i)).isEmpty && openFiles() == files, "\(hidden(rootOf(i))) \(openFiles()) \(files)")

    s = try shelf(i)
    let back = folder + "/обратно"
    try f.createDirectory(atPath: back, withIntermediateDirectories: true)
    let (d, trouble) = take(s!, [], back)
    check("and back to this Mac", trouble == nil && d.safe == all && d.left.isEmpty && told(back) == want && hidden(back).isEmpty, "\(String(describing: trouble)) \(d.left.prefix(3)) \(difference(want, told(back)))")
    try s!.close()
    s = nil
    // A disk Windows has not closed: its files can still be taken.
    insist("unmount", i.disk.partitions[0].bsd)
    markNotClosed(i)
    s = try shelf(i)
    let third = folder + "/третий"
    try f.createDirectory(atPath: third, withIntermediateDirectories: true)
    check("a disk that is not closed gives its files", s!.onlyRead == .notClosed && take(s!, ["Папка"], third).1 == nil && told(third + "/Папка").count == told(mine + "/Папка").count)
    f.createFile(atPath: folder + "/новый", contents: Data("new".utf8))
    let (none, _) = put(s!, [folder + "/новый"])
    check("and takes none", none.safe == 0 && none.left == [Obstacle(path: "новый", why: .unwritten)], "\(none.left)")
    try s!.close()
}

private func checkTaken(_ folder: String) throws {
    print("Names that are taken")
    let i = try ntfs(folder, "200m")
    let f = FileManager.default
    let mine = folder + "/имена"
    func save(_ path: String, _ text: String) throws {
        try f.createDirectory(atPath: ((mine + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        f.createFile(atPath: mine + "/" + path, contents: Data(text.utf8))
    }
    func texts(_ root: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: everyName(root).compactMap { p in
            let n = String(p.dropFirst(root.count + 1)).precomposedStringWithCanonicalMapping
            return isService(String(n.split(separator: "/")[0])) ? nil : f.contents(atPath: p).map { (n, String(decoding: $0, as: UTF8.self)) }
        })
    }
    for (n, t) in [("Фото/лето.txt", "old"), ("Фото/Зима й.txt", "old"), ("Фото/осень.txt", "old"), ("Фото/только там.txt", "old"), ("папка или файл", "old")] { try save(n, t) }
    let s = try shelf(i)
    check("the first files", put(s, [mine + "/Фото", mine + "/папка или файл"]).1 == nil, quiet: true)
    try f.removeItem(atPath: mine)
    // The same names in other letters and with «й» in two pieces.
    for (n, t) in [("Фото/ЛЕТО.txt", "new"), ("Фото/Зима й.txt".decomposedStringWithCanonicalMapping, "new"), ("Фото/осень.txt", "new"), ("Фото/весна.txt", "new"), ("папка или файл/внутри.txt", "new")] { try save(n, t) }
    var asked: [String] = []
    let (c, error) = put(s, [mine + "/Фото", mine + "/папка или файл"]) {
        $0.ask = { q in
            asked.append(q.new.name.precomposedStringWithCanonicalMapping + (q.mayReplace ? "" : " only beside"))
            return (q.new.name.hasPrefix("ЛЕТО") ? .replace : q.new.name.hasPrefix("Зима") ? .both : q.new.name.hasPrefix("осень") ? .skip : .both, false)
        }
    }
    check("folders with one name become one, and it is asked about every file", error == nil && asked.sorted() == ["Зима й.txt", "ЛЕТО.txt", "осень.txt", "папка или файл only beside"].sorted() && c.skipped == 1, "\(String(describing: error)) \(asked)")
    let want = ["Фото/ЛЕТО.txt": "new", "Фото/Зима й.txt": "old", "Фото/Зима й 2.txt": "new", "Фото/осень.txt": "old", "Фото/весна.txt": "new", "Фото/только там.txt": "old", "папка или файл": "old", "папка или файл 2/внутри.txt": "new"]
    try s.close()
    _ = byMac(i)
    check("replaced, kept beside and skipped as it was answered", texts(rootOf(i)) == want, "\(texts(rootOf(i)))")

    let again = try shelf(i)
    asked = []
    var (d, e) = put(again, [mine + "/Фото"]) { $0.ask = { q in asked.append(q.new.name); return (.replace, true) } }
    check("«for the others too» asks once", e == nil && asked.count == 1 && d.safe == 4, "\(asked) \(d.safe)")
    (d, e) = put(again, [mine + "/Фото"]) { $0.ask = { _ in throw KeepTrouble.stopped } }
    check("the question may stop the work", e as? KeepTrouble == .stopped && d.safe == 0)
    // The other way: onto this Mac.
    let here = folder + "/сюда"
    try f.createDirectory(atPath: here + "/Фото", withIntermediateDirectories: true)
    for (n, t) in [("Фото/ЛЕТО.txt", "mine"), ("Фото/весна.txt", "mine"), ("Фото/мой.txt", "mine")] { f.createFile(atPath: here + "/" + n, contents: Data(t.utf8)) }
    (d, e) = take(again, ["Фото"], here) { $0.ask = { q in (q.new.name == "ЛЕТО.txt" ? .replace : .both, false) } }
    let got = texts(here)
    check("the same on this Mac", e == nil && got["Фото/ЛЕТО.txt"] == "new" && got["Фото/весна.txt"] == "mine" && got["Фото/весна 2.txt"] == "new" && got["Фото/мой.txt"] == "mine" && got["Фото/только там.txt"] == "old" && hidden(here).isEmpty, "\(String(describing: e)) \(got)")
    try again.close()
    let long = String(repeating: "я", count: 251) + ".txt"
    check("a second name", Carrier.another("a.txt", false) { $0 == "a 2.txt" } == "a 3.txt" && Carrier.another("a.b", true) { _ in false } == "a.b 2" && Carrier.another(".x", false) { _ in false } == ".x 2" && Carrier.another(long, false) { _ in false }.utf16.count == 255)
}

private func checkTroubles(_ folder: String) throws {
    print("What goes wrong on the way")
    let i = try ntfs(folder, "120m")
    let f = FileManager.default
    let mine = folder + "/беды"
    try f.createDirectory(atPath: mine + "/разное", withIntermediateDirectories: true)
    symlink("a.txt", mine + "/разное/ссылка")
    mkfifo(mine + "/разное/труба", 0o600)
    f.createFile(atPath: mine + "/разное/a.txt", contents: Data("a".utf8))
    f.createFile(atPath: mine + "/разное/closed.txt", contents: Data("b".utf8))
    chmod(mine + "/разное/closed.txt", 0)
    var s: Shelf? = try shelf(i)
    let (c, error) = put(s!, [mine + "/разное"])
    check("what cannot be carried is named, the others are there", error == nil && c.safe == 1 && c.left.sorted { $0.path < $1.path } == [Obstacle(path: "разное/closed.txt", why: .unreadable), Obstacle(path: "разное/ссылка", why: .link), Obstacle(path: "разное/труба", why: .special)], "\(String(describing: error)) \(c.left)")
    // No room: before anything is written, and in the middle.
    f.createFile(atPath: mine + "/большой", contents: nil)
    truncate(mine + "/большой", 200 << 20)
    let (d, full) = put(s!, [mine + "/разное/a.txt", mine + "/большой"])
    check("too large a file is refused before the work", { if case .noRoom(let n?) = full as? CarryTrouble { n > 80 << 20 } else { false } }() && d.safe == 0 && d.now.bytes == 0, "\(String(describing: full))")
    truncate(mine + "/большой", 60 << 20)
    check("one of them fits", put(s!, [mine + "/большой"]).1 == nil)
    let (e, again) = put(s!, [mine + "/большой"]) { $0.ask = { _ in (.replace, true) } }
    check("a file is not replaced when there is no room for both, and it stays", { if case .noRoom(let n?) = again as? CarryTrouble { n > 0 } else { false } }() && e.safe == 0 && (try? find(s!, "большой").size) == 60 << 20, "\(String(describing: again))")
    // Stopped in the middle of a file.
    f.createFile(atPath: mine + "/средний", contents: Data(count: 30 << 20))
    f.createFile(atPath: mine + "/a.txt", contents: Data("a".utf8))
    let (g, stopped) = put(s!, [mine + "/a.txt", mine + "/средний"]) { c in c.moved = { if $0.bytes > 10 << 20 { c.stop.ask() } } }
    let names = try s!.place.volume.list(NTFS.root).map(\.name)
    check("stopped: what is whole stays, nothing half done is left", stopped as? KeepTrouble == .stopped && g.safe == 1 && names.contains("a.txt") && !names.contains("средний") && !names.contains { $0.hasPrefix(".silidisk") }, "\(String(describing: stopped)) \(g.safe) \(names)")
    // The source goes away in the middle of the work.
    try f.createDirectory(atPath: mine + "/уйдёт", withIntermediateDirectories: true)
    for n in 0..<5 { f.createFile(atPath: mine + "/уйдёт/\(n)", contents: Data(count: 100)) }
    let (h, odd) = put(s!, [mine + "/уйдёт"]) { $0.moved = { if $0.files == 2 { try? f.removeItem(atPath: mine + "/уйдёт/4") } } }
    check("a file thrown away meanwhile is named", odd == nil && h.safe == 4 && h.left == [Obstacle(path: "уйдёт/4", why: .unreadable)], "\(String(describing: odd)) \(h.left)")
    try s!.close()
    s = nil
    let was = byMac(i)

    // The disk is pulled out in the middle of a file.
    for n in 0..<2 {
        i.keepers = i.findKeepers()
        precondition(!i.keepers.isEmpty, "nobody to stop")
        s = try shelf(i)
        let (p, gone) = put(s!, [mine + "/разное/a.txt", mine + "/средний"]) { c in
            c.ask = { _ in (.both, true) }
            c.moved = { if $0.bytes > 10 << 20 { i.pull() } }
        }
        check("pull \(n): it is told that the disk is gone", gone as? CarryTrouble == .gone, "\(String(describing: gone)) \(p.safe)")
        try? s!.close()
        s = nil
        i.attach([])
        // The layer writes everything that was sent; what was not whole lies aside and goes when the page is opened again.
        s = try shelf(i)
        let left = try s!.place.volume.list(NTFS.root).map(\.name)
        check("pull \(n): opened again, nothing half done is left", !left.contains { $0.hasPrefix(".silidisk") } && !left.contains("средний"), "\(left)")
        try s!.close()
        s = nil
    }
    let now = byMac(i)
    check("after two pulls all files are as they were", was.allSatisfy { now[$0.key] == $0.value }, difference(was, now))
    // A folder of the person with a name like ours is not touched.
    s = try shelf(i)
    let v = s!.place.volume
    for name in ["моя", UUID().uuidString] { _ = try v.create("1", in: v.create(".silidisk-files-" + name, in: NTFS.root, isFolder: true)) }
    try s!.close()
    s = try shelf(i)
    let kept = try s!.place.volume.list(NTFS.root).filter { $0.name.hasPrefix(".silidisk") }
    check("a folder of the person with a name like ours stays", try kept.count == 2 && kept.allSatisfy { try s!.place.volume.list($0.id).count == 1 })
    // Our folder, and the person has put a file of theirs into it.
    let ours = UUID().uuidString
    let mixed = try s!.place.volume.create(".silidisk-files-" + ours, in: NTFS.root, isFolder: true)
    for name in [ours, "1", "важное.txt"] { _ = try s!.place.volume.create(name, in: mixed) }
    try s!.close()
    s = try shelf(i)
    check("nor one with a file of theirs beside our mark", (try? s!.place.volume.list(mixed))?.count == 3)
    // The size in the folder is what the person sees; a shorter content is not all of it.
    let whole = try find(s!, "a.txt")
    var longer = whole
    longer.size += 5
    check("a file shorter than its folder says cannot be read", { do { try s!.place.read(longer) { _ in }; return false } catch { return error is Unread } }())
    try s!.close()
}

private func checkOpening(_ folder: String) throws {
    print("The partition is taken from macOS")
    let i = try ntfs(folder, "64m")
    func refused(_ t: Tools) -> Trouble? {
        for bsd in i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        do { _ = try Shelf(i.disk, i.disk.partitions[0], t, images: true) } catch { return error as? Trouble }
        return nil
    }
    var t = ownTools
    t.open = { _ in throw Trouble.password }
    check("without the password macOS has it back", refused(t) == .password && !i.disk.partitions[0].mounts.isEmpty)
    let files = openFiles()
    var asked = false
    t.open = { asked = true; return try ownTools.open($0) }
    t.disks = {
        readDisks().map { d in
            var d = d
            if asked, d.id == i.id { d.partitions[0].start += 1 << 20 }
            return d
        }
    }
    check("another partition is in its place by the time of the password: it is not touched", refused(t) == .changed && openFiles() == files, "\(openFiles()) \(files)")
    (t.disks, t.open) = (readDisks, ownTools.open)
    t.diskutil = { a, line in if a[0] == "unmount" { throw Trouble.busy([]) } else { try ownTools.diskutil(a, line) } }
    if i.disk.partitions[0].mounts.isEmpty { insist("mount", i.disk.partitions[0].bsd) }
    check("a program holds it: it stays where it was", { if case .busy = refused(t) { true } else { false } }() && !i.disk.partitions[0].mounts.isEmpty)
    var d = i.disk
    d.serial = "другой"
    check("not the disk that was shown", { do { _ = try Shelf(d, d.partitions[0], ownTools, images: true); return false } catch { return error as? Trouble == .changed } }())
}

private func checkRemoving(_ folder: String) throws {
    print("Folders and names on the disk")
    let i = try ntfs(folder, "120m")
    let s = try shelf(i)
    let v = s.place.volume
    let a = try s.work { try Carrier.makeFolder("Архив й".decomposedStringWithCanonicalMapping, in: DiskPlace.root, $0) }
    check("a name that is taken, in other letters", { do { _ = try Carrier.makeFolder("АРХИВ Й", in: DiskPlace.root, v); return false } catch { return error as? CarryTrouble == .taken } }())
    for bad in ["", "a/b", "..", String(repeating: "a", count: 256)] {
        check("a bad name \(bad.prefix(5))", { do { _ = try Carrier.makeFolder(bad, in: DiskPlace.root, v); return false } catch { return error as? CarryTrouble == .badName } }(), quiet: true)
    }
    let b = try v.create("внутри", in: a, isFolder: true)
    for n in 0..<30 { _ = try v.create("\(n)", in: n % 2 == 0 ? a : b) }
    _ = try v.create("._скрытый", in: b)
    _ = try v.create("останется.txt", in: NTFS.root)
    try s.work { try Carrier.rename(find(s, "Архив й"), to: "архив й", in: DiskPlace.root, $0) }
    try s.work { try Carrier.rename(find(s, "архив й"), to: "Время 12:30", in: DiskPlace.root, $0) }
    check("renamed in the size of letters, and to a name Windows does not take", (try? find(s, "Время 12:30", "внутри")) != nil)
    let all = [try find(s, "Время 12:30")]
    check("it is told how many files go", (try? Carrier.countAll(all, v, Stop())) == 31)
    let stopping = Carrier()
    stopping.moved = { if $0.files == 5 { stopping.stop.ask() } }
    check("removing may be stopped", { do { try s.work { try stopping.remove(all, in: DiskPlace.root, $0) }; return false } catch { return error as? KeepTrouble == .stopped } }() && (try? Carrier.countAll(all, v, Stop())) == 26)
    let c = Carrier()
    try s.work { try c.remove(all, in: DiskPlace.root, $0) }
    check("a folder goes with all that is in it", try c.safe == 26 && c.left.isEmpty && s.place.inside(DiskPlace.root).0.map(\.name) == ["останется.txt"], "\(c.safe) \(c.left)")
    try s.close()
    let now = byMac(i)
    check("macOS sees the same", Array(now.keys) == ["останется.txt"], "\(now.keys)")
}

/// What an independent look at the code has found (28.12.2026).
private func checkAfterReview(_ folder: String) throws {
    print("Names, disks and moments nobody thinks of")
    let i = try ntfs(folder, "200m")
    let f = FileManager.default
    let mine = folder + "/разбор"
    func save(_ path: String, _ text: String, _ root: String? = nil) {
        let at = (root ?? mine) + "/" + path
        try? f.createDirectory(atPath: (at as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        f.createFile(atPath: at, contents: Data(text.utf8))
    }
    func text(_ t: Thing, _ p: Place) -> String {
        var d = Data()
        try? p.read(t) { d.append(contentsOf: $0) }
        return String(decoding: d, as: UTF8.self)
    }
    var s: Shelf? = try shelf(i)
    let always: (Carrier) -> Void = { $0.ask = { _ in (.replace, true) } }

    save("растёт.bin", String(repeating: "a", count: 3_000_000))
    check("the first time", put(s!, [mine + "/растёт.bin"]).1 == nil, quiet: true)
    let (c, e) = put(s!, [mine + "/растёт.bin"]) { c in
        always(c)
        var once = true
        c.moved = { p in
            guard once, p.bytes > 0 else { return }
            once = false
            let h = FileHandle(forWritingAtPath: mine + "/растёт.bin")!
            h.seekToEndOfFile()
            h.write(Data("more".utf8))
            try? h.close()
        }
    }
    check("a file that is being written meanwhile is named, and the old one stays", e == nil && c.safe == 0 && c.left == [Obstacle(path: "растёт.bin", why: .changing)] && (try? find(s!, "растёт.bin").size) == 3_000_000, "\(String(describing: e)) \(c.left)")

    save("одна/IMG_1.jpg", "first")
    save("другая/IMG_1.jpg", "second")
    save("одна/Общая/x.txt", "first")
    save("другая/Общая/x.txt", "second")
    save("IMG_1.jpg", "old")
    check("the old one", put(s!, [mine + "/IMG_1.jpg"]).1 == nil, quiet: true)
    let (d, _) = put(s!, [mine + "/одна/IMG_1.jpg", mine + "/другая/IMG_1.jpg", mine + "/одна/Общая", mine + "/другая/Общая"], DiskPlace.root, always)
    let two = ["IMG_1.jpg", "IMG_1 2.jpg"].map { (try? find(s!, $0)).map { text($0, s!.place) } } + ["x.txt", "x 2.txt"].map { (try? find(s!, "Общая", $0)).map { text($0, s!.place) } }
    check("two files with one name at once: neither goes because of the other", d.safe == 4 && two == ["first", "second", "first", "second"], "\(two)")
    for (n, t) in [("одна/a.jpg", "old a"), ("одна/b.jpg", "old b"), ("другая/a.jpg", "new a"), ("другая/b.jpg", "new b"), ("другая/a 2.jpg", "own")] { save(n, t) }
    check("two of them", put(s!, [mine + "/одна/a.jpg", mine + "/одна/b.jpg"]).1 == nil, quiet: true)
    _ = put(s!, ["a.jpg", "b.jpg", "a 2.jpg"].map { mine + "/другая/" + $0 }) { $0.ask = { q in q.new.name == "a.jpg" ? (.both, false) : (.replace, true) } }
    let five = ["a.jpg", "a 2.jpg", "a 2 2.jpg", "b.jpg"].map { (try? find(s!, $0)).map { text($0, s!.place) } }
    check("a name made up by «keep both» is not taken away by a file with that very name", five == ["old a", "new a", "own", "new b"], "\(five)")
    save("Maße.txt", "mass")
    save("другая/Masse.txt", "other")
    let (g, _) = put(s!, [mine + "/Maße.txt"])
    let (h, _) = put(s!, [mine + "/другая/Masse.txt"], DiskPlace.root, always)
    check("«ß» is not «ss»: they are two files", g.safe == 1 && h.safe == 1 && (try? find(s!, "Maße.txt")).map { text($0, s!.place) } == "mass" && (try? find(s!, "Masse.txt")).map { text($0, s!.place) } == "other")

    save("шрифт", "")
    setxattr(mine + "/шрифт", XATTR_RESOURCEFORK_NAME, "all of it", 9, 0, 0)
    let (k, _) = put(s!, [mine + "/шрифт"])
    check("a file that lies in its resource fork is not made empty", k.left == [Obstacle(path: "шрифт", why: .attributes)])

    // Another disk as a whole.
    let other = Image(folder, "100m")
    other.layout("MBR", "ExFAT", "ДРУГОЙ", "R")
    save("фото.txt", "photo", rootOf(other))
    save("$RECYCLE.BIN/тайна.txt", "thrown away", rootOf(other))
    let (m, _) = put(s!, [rootOf(other)])
    let whole = try find(s!, (rootOf(other) as NSString).lastPathComponent)
    check("another disk dragged as a whole comes without its trash", try m.left.isEmpty && s!.place.inside(whole).0.map(\.name) == ["фото.txt"], "\(m.left)")

    // To disks of other kinds: the same rules, and the old file goes.
    for format in ["ExFAT", "MS-DOS FAT32", "Case-sensitive APFS", "APFS"] {
        let there = Image(folder, format.contains("APFS") ? "100m" : "64m")
        there.layout("GPT", format, "TARGET", "R")
        let root = rootOf(there)
        save("пусто.txt", "", mine + "/разные")
        save("Photo.jpg", "new", mine + "/разные")
        if format == "ExFAT" { check("two more", put(s!, [mine + "/разные/пусто.txt", mine + "/разные/Photo.jpg"]).1 == nil, quiet: true) }
        save("пусто.txt", "was not", root)
        save("photo.jpg", "old", root)
        let (n, why) = take(s!, ["пусто.txt", "Photo.jpg"], root, always)
        let names = try MacPlace().inside(Thing(name: "", path: "", isFolder: true, at: root)).0.map(\.name)
        check("replaced on \(format): the new ones are there, the old ones are not", why == nil && n.safe == 2 && names.count == 2 && f.contents(atPath: root + "/пусто.txt")?.count == 0 && f.contents(atPath: root + "/Photo.jpg") == Data("new".utf8), "\(String(describing: why)) \(names)")
        guard format == "APFS" else { continue }
        lchflags(root + "/Photo.jpg", UInt32(UF_IMMUTABLE))
        let (l, locked) = take(s!, ["Photo.jpg", "пусто.txt"], root, always)
        check("a locked file does not stop the others", locked == nil && l.safe == 1 && l.left == [Obstacle(path: "Photo.jpg", why: .unwritten)], "\(String(describing: locked)) \(l.left)")
        lchflags(root + "/Photo.jpg", 0)
    }
    let strict = Image(folder, "100m")
    strict.layout("GPT", "Case-sensitive APFS", "STRICT", "R")
    save("Архив/Photos/1.jpg", "large", rootOf(strict))
    save("Архив/photos/1.jpg", "small", rootOf(strict))
    let (q, _) = put(s!, [rootOf(strict) + "/Архив"], DiskPlace.root, always)
    let both = try s!.place.inside(find(s!, "Архив")).0
    let inner = try both.flatMap { try s!.place.inside($0).0 }.map { text($0, s!.place) }.sorted()
    check("two folders that become one, deep inside: no file goes because of the other", both.count == 1 && q.safe == 2 && inner == ["large", "small"], "\(both.map(\.name)) \(inner)")
    save("Readme", "one", rootOf(strict))
    save("readme", "other", rootOf(strict))
    save("readme", "new")
    check("one more", put(s!, [mine + "/readme"]).1 == nil, quiet: true)
    var about: [String] = []
    let (r, _) = take(s!, ["readme"], rootOf(strict)) { $0.ask = { about.append($0.old.name); return (.replace, false) } }
    check("«Readme» and «readme» are both there: the very same one is replaced", r.safe == 1 && about == ["readme"] && f.contents(atPath: rootOf(strict) + "/Readme") == Data("one".utf8) && f.contents(atPath: rootOf(strict) + "/readme") == Data("new".utf8), "\(about)")
    try f.createDirectory(atPath: folder + "/под замком", withIntermediateDirectories: true)
    lchflags(folder + "/под замком", UInt32(UF_IMMUTABLE))
    check("the whole folder is locked: it is said about the folder", take(s!, ["readme", "Photo.jpg"], folder + "/под замком").1 as? CarryTrouble == .noPermission)
    lchflags(folder + "/под замком", 0)
    // The disk the files go to from NTFS is pulled out.
    save("долгий.bin", String(repeating: "b", count: 60 << 20))
    check("a long one", put(s!, [mine + "/долгий.bin"]).1 == nil, quiet: true)
    let pulled = Image(folder, "200m")
    pulled.layout("MBR", "ExFAT", "PULLED", "R")
    pulled.keepers = pulled.findKeepers()
    let target = rootOf(pulled)
    let (t, lost) = take(s!, ["readme", "долгий.bin"], target) { $0.moved = { if $0.bytes > 10 << 20 { pulled.pull() } } }
    check("the disk they go to is pulled out: not all is called done, and NTFS is not blamed", lost as? CarryTrouble == .noPlace && t.safe < 2, "\(String(describing: lost)) \(t.safe) \(t.left)")
    let (_, none) = take(s!, ["Photo.jpg"], folder + "/нет такой папки")
    check("the folder on this Mac is gone: it is not the disk that is blamed", none as? CarryTrouble == .noPlace, "\(String(describing: none))")

    // Deleting that is stopped has deleted something.
    let stopping = Carrier()
    stopping.moved = { if $0.files == 1 { stopping.stop.ask() } }
    try? s!.work { try stopping.remove([find(s!, "Общая")], in: DiskPlace.root, $0) }
    check("stopped deleting: it is known how many are gone", stopping.safe == 1 && stopping.removes)

    // A name no system lets one make.
    _ = try s!.work { try $0.create("..!evil.txt", in: NTFS.root) }
    try s!.close()
    s = nil
    check("the name is spoiled", rewrite(i, "..!evil.txt", "../evil.txt") > 1, quiet: true)
    s = try shelf(i)
    let bad = try s!.place.inside(DiskPlace.root).0.first { $0.name == "../evil.txt" }
    f.createFile(atPath: folder + "/evil.txt", contents: Data("mine".utf8))
    try f.createDirectory(atPath: folder + "/чужое", withIntermediateDirectories: true)
    let (o, _) = take(s!, ["../evil.txt"], folder + "/чужое", always)
    check("a name that leads out of the folder goes nowhere", bad?.why == .name && o.left == [Obstacle(path: "../evil.txt", why: .name)] && f.contents(atPath: folder + "/evil.txt") == Data("mine".utf8), "\(String(describing: bad)) \(o.left)")
    // The list of the root itself is damaged.
    for n in 0..<150 { _ = try s!.place.volume.create("имя подлиннее, чтобы блоков было много \(n)", in: NTFS.root) }
    try s!.close()
    s = nil
    check("a block of the root is spoiled", (60..<100).contains { spoilList(i, "имя подлиннее, чтобы блоков было много \($0)") }, quiet: true)
    s = try shelf(i)
    let (root, all) = try s!.place.inside(DiskPlace.root)
    check("the list of the disk itself is damaged: the page opens, shows what is left, and nothing can be changed", !all && root.count > 50 && s!.onlyRead == .damaged, "\(root.count)")
    try s!.close()
}
