import AppKit

private let GB: Int64 = 1_000_000_000
private func open(_ f: OpenFiles, _ disks: [Disk] = sampleDisks) -> Stage {
    var work = sampleWork(disks)
    work.files = { _, _, done in done(.success(f), disks) }
    let s = Stage("", disks, work)
    s.pick(archive)
    s.press(L("Change Files…"))
    s.wait(0.2)
    return s
}
extension Stage {
    fileprivate var page: FilesPage { browser.filesPage! }
    fileprivate func select(_ rows: Int...) {
        page.table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        wait(0.05)
    }
    fileprivate func may(_ title: String) -> Bool { find(title)?.isEnabled == true }
    fileprivate func says(_ words: String) -> Bool { texts.contains { $0.contains(words) } }
    fileprivate func until(_ seconds: Double = 30, _ good: () -> Bool) -> Bool {
        let end = Date() + seconds
        while Date() < end {
            wait(0.05)
            if good() { return true }
        }
        return false
    }
}

/// The page of files with an invented disk: what the person sees and what the buttons do.
func checkFilesPages() {
    print("The page of files on NTFS")
    let (add, take, new, rename, delete) = (L("Add…"), L("Copy to This Mac…"), L("New Folder"), L("Rename…"), L("Delete…"))
    let sorted = sampleThings.sorted { shown($0.name).localizedStandardCompare(shown($1.name)) == .orderedAscending }
    let folder = sorted.firstIndex { $0.isFolder }!, locked = sorted.firstIndex { $0.why != nil }!
    var asked: [Errand] = []
    let there = FileManager.default.temporaryDirectory.appending(path: "finder-\(UUID())")
    try! FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: there) }
    let s = open(sampleFiles { e, _, done in
        asked.append(e)
        if case .take(let t, let to) = e, t[0].name != "lost" { FileManager.default.createFile(atPath: to + "/" + t[0].name, contents: nil) }
        done(nil)
    })
    check("nothing is chosen: only what needs no choice", s.may(add) && s.may(new) && !s.may(take) && !s.may(rename) && !s.may(delete))
    s.select(1)
    check("one is chosen", s.may(take) && s.may(rename) && s.may(delete))
    s.select(0, 1)
    check("two are chosen: there is no one name to change", s.may(take) && !s.may(rename) && s.may(delete))
    s.press(delete)
    check("before deleting it is asked, and it is told how many files go", s.texts.contains(L("Delete the selected objects, \(2) of them?")) && s.says(L("Files in all: \(214).")) && asked.isEmpty && s.page.table.selectedRowIndexes.count == 2, "\(s.texts)")
    check("not deleted by Return", s.find(L("Delete"))?.keyEquivalent.isEmpty == true)
    check("nor does Return leave the page while something is asked", s.find(L("Done"))?.keyEquivalent.isEmpty == true)
    s.press(L("Cancel"))
    check("not agreed: nothing is deleted", asked.isEmpty && !s.says(L("Files in all: \(214).")))
    s.press(delete)
    s.press(L("Delete"))
    check("agreed: those two are deleted", { if case .remove(let t, let f)? = asked.last { t == Array(sorted[0...1]) && f == DiskPlace.root } else { false } }(), "\(asked)")
    s.select(folder)
    s.page.table.enter()
    s.wait(0.1)
    check("into a folder and back", s.page.way.count == 2 && s.may(L("Back")) && s.page.folder == sorted[folder])
    s.press(L("Back"))
    check("the folder we have come from is chosen", s.page.way.count == 1 && s.page.table.selectedRow == folder && !s.may(L("Back")))
    s.press(new)
    s.type("  a/b ")
    s.press(L("Create"))
    check("a new folder; «/» as Finder takes it", { if case .folder("a:b", DiskPlace.root)? = asked.last { true } else { false } }(), "\(asked.last as Any)")
    s.select(1)
    let count = asked.count
    s.press(rename)
    s.press(L("Rename"))
    check("the same name: nothing to do", asked.count == count)
    check("what cannot be carried does not go to Finder, the others do", s.page.tableView(s.page.table, pasteboardWriterForRow: locked) == nil && s.page.tableView(s.page.table, pasteboardWriterForRow: folder) != nil)
    let promise = NSFilePromiseProvider(fileType: "public.data", delegate: s.page)
    promise.userInfo = Thing(name: "12:30.txt", path: "", id: 5)
    check("Finder is given a name with «:» as it is", s.page.filePromiseProvider(promise, fileNameForType: "") == "12:30.txt")
    var given: Error?? = nil
    s.page.filePromiseProvider(promise, writePromiseTo: there.appending(path: "12:30 2.txt")) { given = .some($0) }
    check("the file goes where Finder wants it, under the name it has given", s.until { given != nil } && given! == nil && { if case .take(let t, there.path)? = asked.last { t.map(\.name) == ["12:30 2.txt"] && t[0].id == 5 } else { false } }(), "\(asked.last as Any)")
    given = nil
    s.page.filePromiseProvider(promise, writePromiseTo: there.appending(path: "lost")) { given = .some($0) }
    check("a file that has not come is not promised as done", s.until { given != nil } && given! != nil)

    for why in [NTFS.OnlyRead.notClosed, .asleep, .damaged, .smallBlocks] {
        let r = open(sampleFiles(why))
        r.select(1)
        check("only for reading, \(why): files can be taken, nothing can be changed", r.texts.contains(L("Files on this disk can only be copied from it")) && r.may(take) && ![add, new, rename, delete].contains(where: r.may) && r.page.table.registeredDraggedTypes.isEmpty, "\(r.texts)")
        r.page.table.remove()
        check("nor by the keys", r.find(L("Delete")) == nil, quiet: true)
    }
    let part = open(sampleFiles(whole: false))
    part.select(1)
    check("a damaged folder: it is said that not all is shown, and nothing can be changed", part.texts.contains(L("Not all files are shown")) && part.may(take) && ![add, new, rename, delete].contains(where: part.may))

    func ended(_ error: Error?, _ set: @escaping (Carrier) -> Void = { _ in }) -> Stage {
        let s = open(sampleFiles { _, c, done in set(c); done(error) })
        s.page.put(["/nowhere"])
        s.wait(0.2)
        return s
    }
    for (error, words) in [
        (CarryTrouble.noRoom(5 * GB), L("Not enough room: free up \(bytes(5 * GB)) more and start again.")), (.noRoom(nil), L("There is no room left.")), (.damaged("x"), L("The list of files in this folder is damaged, and nothing can be put there.")),
        (.noPermission, L("macOS does not let the app write to this folder. Choose another one.")),
    ] { check("\(error): it is said why", ended(error).says(words)) }
    check("all is done: no words are needed", !ended(nil).texts.contains(L("Not everything has been copied")))
    let lost = ended(CarryTrouble.gone)
    check("the disk is gone in the middle: it is said so", lost.texts.contains(L("The disk has stopped responding")) && lost.browser.filesPage == nil)

    // A name that is taken: the box stays, with what was typed.
    let taken = open(sampleFiles { _, _, done in done(CarryTrouble.taken) })
    taken.press(new)
    taken.type("Бали")
    taken.press(L("Create"))
    check("the name is taken: it can be changed at once", taken.texts.contains(L("This name is taken")) && taken.all(NameField.self).first?.stringValue == "Бали", "\(taken.texts)")

    // Finder asks for three files at once.
    var going = 0, most = 0, same: [ObjectIdentifier] = []
    let three = open(sampleFiles { _, c, done in
        (going, most, same) = (going + 1, max(most, going + 1), same + [ObjectIdentifier(c)])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { going -= 1; done(nil) }
    })
    var got = 0
    for n in 0..<3 { three.page.take([sampleThings[n]], "/там") { _ in got += 1 } }
    check("three files Finder has asked for go one after another, as one piece of work", three.until { got == 3 && three.page.carrier == nil } && most == 1 && Set(same).count == 1 && three.texts.contains(L("Files on “\(archive)”")), "\(got) \(most)")

    // One of them fails: whoever waits for the others is told at once.
    let failing = open(sampleFiles { _, _, done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { done(CarryTrouble.noRoom(nil)) } })
    var answers: [Error?] = []
    for n in 0..<3 { failing.page.take([sampleThings[n]], "/там") { answers.append($0) } }
    check("one fails: the others are not begun, and it is said so", failing.until { answers.count == 3 } && answers.allSatisfy { $0 != nil } && failing.until { failing.says(L("Not begun: \(2).")) }, "\(answers) \(failing.texts)")

    // A folder that is read slowly: until it is there, everything is about the one that is seen. Answers come when the check wants it.
    var held: [() -> Void] = [], holds = false
    func answer() { let all = held; held = []; all.forEach { $0() } }
    var slow = sampleFiles { e, _, done in
        asked.append(e)
        if holds { held.append { done(nil) } } else { done(nil) }
    }
    let read = slow.look
    slow.look = { t, done in if holds { held.append { read(t, done) } } else { read(t, done) } }
    let late = open(slow)
    late.page.go(into: sorted[folder])
    late.select(1)
    late.press(delete)
    holds = true
    late.page.back()
    late.press(L("Delete"))
    check("«back» is pressed, and the question answered: the files of the folder that is seen go", { if case .remove(_, let f)? = asked.last { f == sorted[folder] } else { false } }(), "\(asked.last as Any)")
    held.removeFirst()()  // the list of the folder above comes now
    late.wait(0.1)
    check("the list that comes late does not hide the work", late.page.carrier != nil && late.find(L("Stop")) != nil)
    holds = false
    answer()
    _ = late.until { late.page.carrier == nil && late.texts.contains(L("Files on “\(archive)”")) }
    holds = true
    let before = asked.count
    late.select(1)
    late.press(rename)
    late.type("другое имя")
    let button = late.find(L("Rename"))!
    button.performClick(nil)
    button.performClick(nil)
    for _ in 0..<4 { answer(); late.wait(0.1) }
    holds = false
    check("pressed twice, it is done once", asked.count == before + 1)

    let halfway = open(sampleFiles { _, c, done in DispatchQueue.global().async { c.moved(.init(name: "x", files: 0, all: 9)); while (try? c.stop.check()) != nil { usleep(10_000) }; DispatchQueue.main.async { done(KeepTrouble.stopped) } } })
    halfway.page.put(["/nowhere"])
    halfway.wait(0.2)
    halfway.page.fallAsleep()
    let slept = L("The Mac fell asleep, and the work was stopped so that the disk could be closed. Start it again.")
    check("after sleep it is said that the work was stopped", halfway.until { halfway.says(slept) })
    halfway.browser.wakeUp()
    halfway.wait(0.3)
    check("and it is still said when the Mac wakes up", halfway.says(slept), "\(halfway.texts)")

    // Finder asks for the next file when the list is there again: what was said about the last one stays.
    var turn = 0
    let slowly = open(sampleFiles { _, c, done in turn += 1; done(turn == 1 ? CarryTrouble.noPermission : nil) })
    slowly.page.take([sampleThings[0]], "/там") { _ in }
    _ = slowly.until { slowly.page.told != nil && slowly.page.carrier == nil }
    slowly.page.take([sampleThings[1]], "/там") { _ in }
    slowly.wait(0.2)
    let refused = L("macOS does not let the app write to this folder. Choose another one.")
    check("two files from Finder, one after another: the trouble with the first is not hidden by the second", turn == 2 && slowly.says(refused), "\(slowly.texts)")
    slowly.browser.update(sampleDisks.filter { $0.id != 2 })
    check("the disk is taken out before it has been read: it is still said", slowly.says(refused) && slowly.browser.filesPage == nil, "\(slowly.texts)")
    // «Done» while a large folder is being read.
    var lazy = sampleFiles()
    let quick = lazy.look
    lazy.look = { t, done in if holds { held.append { quick(t, done) } } else { quick(t, done) } }
    lazy.close = { done in if holds { held.append { done(nil, sampleDisks) } } else { done(nil, sampleDisks) } }
    let going2 = open(lazy)
    holds = true
    going2.page.go(into: sorted[folder])
    going2.press(L("Done"))
    held.removeFirst()()  // the folder has been read, the partition is not back yet
    going2.wait(0.1)
    check("«Done» while a folder is read: the list does not come back", !going2.texts.contains(L("Files on “\(archive)”")), "\(going2.texts)")
    holds = false
    answer()
    // Alike is not the same.
    let german = open(sampleFiles(nil, [Thing(name: "Masse.txt", path: "", id: 1), Thing(name: "Maße.txt", path: "", id: 2)]))
    german.select(0)
    german.press(delete)
    german.press(L("Cancel"))
    check("one was chosen, and one is chosen after «Cancel»", german.page.table.selectedRowIndexes.count == 1)

    // Leaving.
    var closed = 0
    var idle = sampleFiles()
    idle.close = { done in closed += 1; done(nil, sampleDisks) }
    let q = open(idle)
    var replied: Bool?
    check("quit from the list: the partition goes back first", q.browser.leave { replied = $0 } == .terminateLater && replied == true && closed == 1 && q.browser.filesPage == nil)
    check("nothing is open: it quits at once", Stage().browser.leave { _ in } == .terminateNow)
    let other = open(idle)
    other.browser.sidebar.picked(sampleDisks[0])
    other.wait(0.2)
    check("another disk is chosen: the partition goes back, and that disk is shown", closed == 2 && other.browser.filesPage == nil && other.browser.shown?.id == sampleDisks[0].id)
    let out = open(idle)
    out.browser.update(sampleDisks.filter { $0.id != 2 })
    check("taken out while nothing is done: the page goes", out.browser.filesPage == nil && closed == 3)
    var busy = idle
    busy.run = { _, c, done in
        DispatchQueue.global().async {
            while (try? c.stop.check()) != nil { usleep(10_000) }
            DispatchQueue.main.async { done(KeepTrouble.stopped) }
        }
    }
    let w = open(busy)
    w.page.put(["/nowhere"])
    w.wait(0.1)
    (replied, w.browser.asked) = (nil, { $0(false) })
    check("quit in the middle of the work: it is asked, and the work goes on if the person wants so", w.browser.leave { replied = $0 } == .terminateLater && replied == false && w.page.carrier != nil && closed == 3)
    w.browser.asked = { $0(true) }
    check("or it stops, and the partition goes back", w.browser.leave { replied = $0 } == .terminateLater && w.until { replied == true } && closed == 4 && w.browser.filesPage == nil)

    // The disk is there, and it has not been closed: whoever leaves has to know.
    var stubborn = sampleFiles()
    stubborn.close = { done in done(CarryTrouble.gone, sampleDisks) }
    let u = open(stubborn)
    replied = nil
    _ = u.browser.leave { replied = $0 }
    check("quit, but the disk is not closed: the app stays and says so", replied == false && u.texts.contains(L("The disk could not be closed properly")), "\(String(describing: replied)) \(u.texts)")
    check("and its window is there to say it", u.window.isCalled)
    let x = open(stubborn)
    x.browser.sidebar.picked(sampleDisks[0])
    check("so it is when another disk is chosen", x.browser.shown?.id != sampleDisks[0].id && x.texts.contains(L("The disk could not be closed properly")), "\(x.texts)")

    // While the Mac slept Windows has fallen asleep on the disk.
    var why: NTFS.OnlyRead?
    var abroad = sampleFiles()
    abroad.look = { _, done in done(.success(.init(things: sampleThings, whole: true, free: 0, onlyRead: why))) }
    let back = open(abroad)
    let could = back.may(add)
    back.page.fallAsleep()
    why = .asleep
    back.browser.wakeUp()
    check("after sleep the disk may have become one that is only read", could && back.until { !back.may(add) && back.texts.contains(L("Files on this disk can only be copied from it")) }, "\(back.texts)")

    // Or it has been put right there.
    why = .notClosed
    let healed = open(abroad)
    let couldNot = healed.page.table.registeredDraggedTypes.isEmpty
    healed.page.fallAsleep()
    why = nil
    healed.browser.wakeUp()
    check("or one that takes files, dragged ones too", couldNot && healed.until { healed.may(add) && !healed.page.table.registeredDraggedTypes.isEmpty })

    // Ten folders, and in each of them a file with this name.
    let many = open(sampleFiles { _, c, done in
        DispatchQueue.global().async {
            _ = try? c.ask(.init(new: Thing(name: "1.jpg", path: "Фото/Лето/1.jpg"), old: Thing(name: "1.jpg", path: "/Фото/Лето/1.jpg", id: 9)))
            DispatchQueue.main.async { done(nil) }
        }
    })
    many.page.put(["/nowhere"])
    check("it is told in which folder the name is taken", many.until { many.says(L("In the folder “\("Фото › Лето")”.")) }, "\(many.texts)")
    many.press(L("Skip"))
    _ = many.until { many.page.carrier == nil }

    // The disk goes while the question is there.
    var dying = sampleFiles { _, _, done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done(CarryTrouble.gone) } }
    dying.close = { done in done(CarryTrouble.gone, []) }
    let z = open(dying)
    z.page.put(["/nowhere"])
    var later: ((Bool) -> Void)?
    (replied, z.browser.asked) = (nil, { later = $0 })
    _ = z.browser.leave { replied = $0 }
    _ = z.until { z.browser.filesPage == nil }
    later?(true)
    check("the disk is gone before the answer: the app quits all the same", replied == true)

    // Opening.
    func opening(_ error: Error) -> Stage {
        var work = sampleWork()
        work.files = { _, _, done in done(.failure(error), sampleDisks) }
        let s = Stage("", sampleDisks, work)
        s.pick(archive)
        s.press(L("Change Files…"))
        return s
    }
    check("without the password: it is said so", opening(Trouble.password).texts.contains(L("The files have not been opened")))
    check("a program holds the partition: it is named", opening(Trouble.busy([1])).texts.contains(L("The disk is in use, it cannot be changed yet")))
    let guarded = Stage("", [protected], sampleWork([protected]))
    check("only NTFS that can be written to has the button", guarded.find(L("Change Files…")) == nil)
    var switched = sampleDisks.first { $0.partitions.contains { $0.name == archive } }!
    switched.writable = false
    let card = Stage("", [switched], sampleWork([switched]))
    check("NTFS on a disk with a switch: no button, and nobody is told there that files can be added", card.find(L("Change Files…")) == nil && card.texts.contains(L("Format: NTFS. macOS only reads such disks.")), "\(card.texts)")
}

/// The Mac falls asleep in the middle of the work, another computer has the disk until it wakes up. The judge is macOS.
/// `slow`: it wakes up before the list has been shown.
private func checkAbroad(_ folder: String, slow: Bool) throws {
    let i = Image(folder, "400m")
    try performInChecks(.erase(.windows, "СОН"), i.disk, tools: ownTools, images: true)
    let ours = { readDisks().filter { $0.id == i.id && $0.image } }
    var spare: Int32 = -1, t = ownTools
    t.open = { let fd = try ownTools.open($0); spare = dup(fd); return fd }
    var work = sampleWork()
    var holds = false, held: (() -> Void)?
    work.files = { d, p, done in
        let shelf = Result { try Shelf(d, p, t, images: true) }
        done(
            shelf.map {
                var o = OpenFiles($0, ours)
                let look = o.look
                o.look = { t, done in look(t) { l in if holds { held = { done(l) } } else { done(l) } } }
                return o
            }, ours())
    }
    chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
    let s = Stage("", ours(), work), f = FileManager.default, here = folder + "/сон \(slow)"
    for n in 0..<300 {
        try f.createDirectory(atPath: here + "/Мои", withIntermediateDirectories: true)
        f.createFile(atPath: here + "/Мои/\(n).bin", contents: Data(repeating: UInt8(n % 100), count: 60_000))
    }
    f.createFile(atPath: here + "/длинный.mov", contents: Data(repeating: 3, count: 150_000_000))
    s.press(L("Change Files…"))
    _ = s.until { s.browser.filesPage != nil }
    s.page.put([here + "/длинный.mov"])
    _ = s.until { (s.page.carrier?.now.bytes ?? 0) > 5_000_000 || s.page.carrier == nil }
    holds = slow
    s.page.fallAsleep()
    _ = s.until { slow ? held != nil : s.texts.contains(L("Not everything has been copied")) }
    let other = try NTFS(spare, i.disk.partitions[0].size, 512, writable: true)
    let theirs = try other.create("Из Windows", in: NTFS.root, isFolder: true)
    for n in 0..<300 {
        let id = try other.create("\(n).bin", in: theirs)
        try [UInt8](repeating: UInt8(n % 100 + 100), count: 60_000).withUnsafeBytes { try other.write(id, at: 0, $0) }
    }
    try other.close()
    s.browser.wakeUp()
    holds = false
    held?()
    let seen = s.until(10) { s.browser.filesPage?.look.things.map(\.name) == ["Из Windows"] }
    s.page.put([here + "/Мои"])
    _ = s.until { s.page.carrier == nil && s.page.look.things.count == 2 }
    s.press(L("Done"))
    _ = s.until { s.browser.filesPage == nil }
    func whole(_ name: String, _ plus: Int) -> Int { (0..<300).filter { f.contents(atPath: rootOf(i) + "/\(name)/\($0).bin") == Data(repeating: UInt8($0 % 100 + plus), count: 60_000) }.count }
    check("fallen asleep in the middle of the work\(slow ? ", and the list is slow" : ""): what another computer has written is seen, and all files are whole", seen && whole("Из Windows", 100) == 300 && whole("Мои", 0) == 300, "\(seen) \(whole("Из Windows", 100)) \(whole("Мои", 0)) \(s.texts)")
}

/// The same page with a real disk, by its real buttons.
func checkFilesWindow(_ folder: String) {
    print("The page of files with a real disk, no window on the screen")
    do { for slow in [false, true] { try checkAbroad(folder, slow: slow) } } catch { check("the work goes on to the end", false, "\(error)") }
    let i = Image(folder, "300m")
    do { try performInChecks(.erase(.windows, "СТРАНИЦА"), i.disk, tools: ownTools, images: true) } catch { return check("NTFS for the page", false, "\(error)") }
    let mine = { readDisks().filter { $0.id == i.id && $0.image } }
    var work = sampleWork()
    work.files = { d, p, done in
        DispatchQueue.global().async {
            let shelf = Result { try Shelf(d, p, ownTools, images: true) }
            DispatchQueue.main.async { done(shelf.map { OpenFiles($0, mine) }, mine()) }
        }
    }
    let f = FileManager.default
    let here = folder + "/откуда"
    func save(_ path: String, _ size: Int, _ byte: UInt8) {
        try! f.createDirectory(atPath: ((here + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        f.createFile(atPath: here + "/" + path, contents: Data(repeating: byte, count: size))
    }
    for n in 0..<30 { save("Фото/\(n).jpg", 50_000, 1) }
    chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
    let s = Stage("", mine(), work)
    _ = DiskWatcher(mine) { s.browser.update($0) }
    let title = L("Files on “\("СТРАНИЦА")”")
    func open() -> Bool {
        chmod("/dev/r" + i.disk.partitions[0].bsd, 0o600)
        s.press(L("Change Files…"))
        return s.until { s.texts.contains(title) && s.browser.filesPage != nil }
    }
    check("opened by the button, and the partition is not in Finder", open() && i.disk.partitions[0].mounts.isEmpty, "\(s.texts)")
    s.press(L("New Folder"))
    s.type("Бали 12/30")
    s.press(L("Create"))
    check("a new folder is made and chosen", s.until { s.page.look.things.map(\.name) == ["Бали 12:30"] && s.page.table.selectedRow == 0 })
    s.page.table.enter()
    _ = s.until { s.page.way.count == 2 }
    s.page.put([here + "/Фото"])
    check("files go into it", s.until { s.page.look.things.map(\.name) == ["Фото"] && s.page.carrier == nil }, "\(s.texts)")
    for n in 0..<30 { save("Фото/\(n).jpg", 60_000, 2) }
    s.page.put([here + "/Фото"])
    check("the names are taken: it is asked", s.until { s.texts.contains(L("“\("0.jpg")” is there already")) }, "\(s.texts)")
    s.press(L("Skip"))
    check("and asked about the next one", s.until { s.texts.contains(L("“\("1.jpg")” is there already")) })
    s.all(NSButton.self).first { $0.title == L("The same for the others") }!.performClick(nil)
    s.press(L("Replace"))
    check("«the same for the others»: no more questions", s.until { s.texts.contains(title) && s.page.carrier == nil })
    s.page.table.selectRowIndexes([0], byExtendingSelection: false)
    s.press(L("Rename…"))
    s.type("Закаты")
    s.press(L("Rename"))
    check("renamed", s.until { s.page.look.things.map(\.name) == ["Закаты"] })
    let there = folder + "/куда"
    try! f.createDirectory(atPath: there, withIntermediateDirectories: true)
    s.page.take(s.page.look.things, there)
    let sizes = { (0..<30).map { (try? f.attributesOfItem(atPath: there + "/Закаты/\($0).jpg"))?[.size] as? Int } }
    check("and copied back to this Mac", s.until { s.texts.contains(title) && s.page.carrier == nil } && sizes() == [50_000] + Array(repeating: 60_000, count: 29), "\(sizes())")

    // The Mac falls asleep in the middle of a long file.
    save("длинный.mov", 200_000_000, 3)
    s.page.put([here + "/длинный.mov"])
    _ = s.until { (s.page.carrier?.now.bytes ?? 0) > 5_000_000 || s.page.carrier == nil }
    let asleep = Date()
    s.page.fallAsleep()
    check("before sleep the work stops at once and the disk is closed", Date().timeIntervalSince(asleep) < 10)
    check("after it: it is said what is done", s.until { s.texts.contains(L("Not everything has been copied")) } && s.page.look.things.map(\.name) == ["Закаты"], "\(s.texts)")
    s.browser.wakeUp()
    s.wait(0.3)
    s.page.table.selectRowIndexes([0], byExtendingSelection: false)
    s.press(L("Delete…"))
    _ = s.until { s.find(L("Delete"))?.isEnabled == true }
    s.press(L("Delete"))
    check("deleted with all that is in it", s.until { s.page.look.things.isEmpty && s.page.carrier == nil })
    s.press(L("Done"))
    check("done: the partition is in Finder again", s.until { s.browser.filesPage == nil && s.find(L("Change Files…")) != nil } && !i.disk.partitions[0].mounts.isEmpty && rootOf(i) != "/nowhere" && (try? names(in: rootOf(i)))?.contains("Бали 12:30") == true, "\(s.texts)")

    // Pulled out in the middle of the work, then while nothing is done.
    i.keepers = i.findKeepers()
    _ = open()
    s.page.put([here + "/Фото", here + "/длинный.mov"])
    _ = s.until { (s.page.carrier?.now.bytes ?? 0) > 5_000_000 || s.page.carrier == nil }
    i.pull()
    check("pulled out in the middle of the work: it is said so, and how much is done", s.until(60) { s.texts.contains(L("The disk has stopped responding")) } && s.says(L("Files done: \(30) of \(31).")), "\(s.texts)")
    i.attachAgain()
    check("connected again: it is shown", s.until { s.find(L("Change Files…")) != nil }, "\(s.texts)")
    check("the files that were whole are there, and nothing else", open() && s.until { s.page.look.things.map(\.name).sorted() == ["Бали 12:30", "Фото"] }, "\(s.browser.filesPage?.look.things.map(\.name) ?? [])")
    i.pull()
    check("pulled out while nothing is done: the page goes", s.until(60) { s.browser.filesPage == nil }, "\(s.texts)")
}
