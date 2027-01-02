import AppKit

/// The page of a disk: a partition is chosen, one button opens it, and nothing that takes files away is done by a slip.
func checkDiskPages() {
    print("The page of a disk")
    let (movie, two, card) = (sampleDisks[0], sampleDisks[1], sampleDisks[2])
    func stage(_ d: Disk, _ change: (inout Work) -> Void = { _ in }) -> Stage {
        var w = sampleWork([d])
        change(&w)
        return Stage("", [d], w)
    }

    // Opening.
    var opened: [String] = []
    func opens(_ d: Disk) -> Stage {
        stage(d) { w in
            w.open = { p, _ in opened.append("Finder \(p.label)") }
            w.files = { _, p, _ in opened.append("here \(p.label)") }
        }
    }
    var s = opens(two)
    s.press(L("Open"))
    check("NTFS: the main button opens the files here, where they can be changed", opened == ["here \(archive)"], "\(opened)")
    opened = []
    s = opens(two)
    s.press(L("Open in Finder"))
    s.choose(exchange)
    s.press(L("Open"))
    check("NTFS in Finder by the other button; exFAT in Finder by the main one, and there is no other", opened == ["Finder \(archive)", "Finder \(exchange)"] && s.count(L("Open in Finder")) == 0, "\(opened)")
    opened = []
    s = opens(two)
    /// As the mouse does it, past everything the buttons are asked by the checks themselves.
    func click(_ s: Stage, _ n: Int, _ times: Int = 1) {
        let b = s.all(PieceButton.self)[n], at = b.convert(NSPoint(x: 20, y: 20), to: nil)
        b.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: times, pressure: 1)!)
        s.wait(0.05)
    }
    click(s, 1, 2)
    click(s, 2, 2)
    check("two clicks on a partition open it, on free space nothing", opened == ["Finder \(exchange)"], "\(opened)")
    click(s, 1)
    check("one click chooses it", s.browser.place == two.partitions[1].start && opened.count == 1)
    opened = []
    let leaving = stage(two) { w in
        w.eject = { _, _ in }
        w.open = { p, _ in opened.append(p.label) }
        w.files = { _, p, _ in opened.append("files of \(p.label)") }
    }
    leaving.press(L("Eject"))
    click(leaving, 1)
    click(leaving, 1, 2)
    check("while the disk is being ejected nothing on the page can be pressed", leaving.browser.busy && opened.isEmpty && leaving.browser.place == nil && leaving.all(PieceButton.self).allSatisfy { !$0.isEnabled }, "\(opened)")
    check("nor can files be let go there", leaving.all(DropPage.self).allSatisfy { $0.drop == nil })
    leaving.browser.openFiles(two, two.partitions[0], adding: ["/a"])
    check("and no other work begins", opened.isEmpty, "\(opened)")
    s = stage(two)
    check("the strip can be used without the mouse: every piece is a button with a name, and it is told which is chosen", s.all(PieceButton.self).allSatisfy { $0.acceptsFirstResponder && $0.accessibilityLabel()?.isEmpty == false } && s.all(PieceButton.self).map { $0.accessibilityValue() as? Bool } == [true, false, false])
    s.all(PieceButton.self)[1].performClick(nil)
    s.wait(0.05)
    check("chosen from the keyboard: it goes on from there", s.window.firstResponder === s.all(PieceButton.self)[1])

    // Files let go on the page.
    func drops(_ s: Stage) -> Bool { s.all(DropPage.self).contains { $0.drop != nil } }
    s = stage(two)
    check("files can be let go where they are opened here", drops(s) && s.texts.contains(L("To add files, drag them here.")))
    s.choose(exchange)
    check("and not where Finder takes them", !drops(s) && !s.texts.contains(L("To add files, drag them here.")))
    var still = two
    still.writable = false
    check("nor on a disk that is write-protected", !drops(stage(still)) && !drops(stage(card)))
    var put: [[String]] = []
    func taking(_ look: OpenFiles.Look) -> Stage {
        stage(two) { w in
            w.files = { _, _, done in
                var f = sampleFiles { errand, _, done in
                    if case .put(let all, _) = errand { put.append(all) }
                    done(nil)
                }
                f.look = { _, done in done(.success(look)) }
                done(.success(f), [two])
            }
        }
    }
    s = taking(.init(things: [], whole: true, free: 1, onlyRead: nil))
    s.all(DropPage.self)[0].drop!(["/film.mov"])
    s.wait(0.3)
    check("files let go are copied once the disk is open, and only once", put == [["/film.mov"]] && s.browser.filesPage != nil, "\(put)")
    put = []
    // The mouse over the strip: the chosen partition takes files, the others would only seem to.
    s = taking(.init(things: [], whole: true, free: 1, onlyRead: nil))
    let page = s.all(DropPage.self)[0], file = FileManager.default.temporaryDirectory.appending(path: "let go \(UUID().uuidString).txt")
    FileManager.default.createFile(atPath: file.path, contents: Data())
    func over(_ v: NSView) -> Dragged { Dragged(v.convert(NSPoint(x: 20, y: 20), to: nil), [file]) }
    let strip = s.all(PieceButton.self)
    check("files over the chosen partition and over the page are taken, over another partition and free space not", page.draggingEntered(over(strip[0])) == .copy && page.draggingUpdated(over(page)) == .copy && page.draggingUpdated(over(strip[1])) == [] && page.draggingUpdated(over(strip[2])) == [])
    check("let go over another partition: nothing happens", !page.performDragOperation(over(strip[1])))
    _ = page.performDragOperation(over(strip[0]))
    s.wait(0.3)
    check("let go over the chosen one: they are copied", put == [[file.path]], "\(put)")
    put = []
    let refused = stage(two) { w in w.files = { _, _, done in done(.failure(Trouble.password), [two]) } }
    refused.all(DropPage.self)[0].drop!(["/film.mov"])
    refused.wait(0.1)
    check("no password: it is said, and the page is as before", refused.browser.page == .disk && refused.texts.contains(L("The files couldn’t be opened")))
    for look in [OpenFiles.Look(things: [], whole: true, free: 1, onlyRead: .asleep), .init(things: [], whole: false, free: 1, onlyRead: nil)] {
        s = taking(look)
        s.all(DropPage.self)[0].drop!(["/film.mov"])
        s.wait(0.3)
    }
    check("a disk that is only read or damaged gets nothing", put.isEmpty, "\(put)")

    // Erasing.
    var done: [Job] = []
    func erases(_ d: Disk) -> Stage { stage(d) { w in w.change = { _, job, _, _, _ in done.append(job) } } }
    s = erases(movie)
    s.press(L("Erase All Files…"))
    check("erasing the files: the format and the name stay, and it is asked first", s.find(L("Erase Disk"))?.isEnabled == false && s.all(DiskBar.self).last?.accessibilityLabel()?.contains("\(movies), \(bytes(movie.size)), exFAT") == true && done.isEmpty, "\(s.all(DiskBar.self).map { $0.accessibilityLabel() ?? "" })")
    check("and no way back to a page that was not there", s.find(L("Back")) == nil)
    let inScroll = s.all(NSScrollView.self, in: s.browser.splitViewItems[1].viewController.view).flatMap { s.all(ActionButton.self, in: $0) }
    check("the tick is always in sight", s.find(agreement(movies)) != nil && !inScroll.contains { $0.title == agreement(movies) })
    s.press(agreement(movies))
    s.press(L("Erase Disk"))
    check("only then it is done", done == [.erase(.both, movies)], "\(done)")
    done = []
    s = erases(two)
    s.press(L("Erase Partition Files…"), of: 1)
    s.press(partitionAgreement(exchange))
    s.press(L("Erase Partition"))
    check("one partition of two: only its files go", done == [.format(two.partitions[1], .both, exchange)], "\(done)")
    s = erases(two)
    s.press(L("Erase Whole Disk…"))
    s.press(L("Next"))
    check("the whole disk: its format is chosen, and every partition is named before the tick", s.find(L("Back")) != nil && s.all(ActionButton.self).contains { $0.title.contains(archive) && $0.title.contains(exchange) }, "\(s.all(ActionButton.self).map(\.title))")
    var nameless = movie
    nameless.partitions[0].label = ""
    s = erases(nameless)
    s.press(L("Erase All Files…"))
    check("no name: one is given, as with a new disk", s.all(DiskBar.self).last?.accessibilityLabel()?.contains(Purpose.both.anyName) == true, "\(s.texts)")
    for old in [Format.hfs, .fat] {
        var d = movie
        d.partitions[0].format = old
        s = erases(d)
        s.press(L("Erase All Files…"))
        check("\(old.name), which the app does not make: nobody finds another format there without having chosen it", s.browser.page == .choice && s.find(L("Next")) != nil && s.find(L("Keep files")) == nil && s.find(old == .hfs ? "APFS" : "FAT32")?.state == .on)
    }
    var many = crowded
    many.partitions.removeLast()
    s = erases(many)
    s.press(L("Erase Whole Disk…"))
    s.press(L("Next"))
    check("many partitions: the disk is not called by the first of them", s.find(agreement(many.model)) != nil && s.texts.contains(L("Erase the disk “\(many.model)”?")), "\(s.texts)")
    s = erases(card)
    s.press(L("Erase All Files…"))
    check("a format macOS does not know cannot stay: the person chooses one", s.browser.page == .choice && s.find(L("Next")) != nil && s.find(L("Keep files")) == nil)

    s = stage(movie)
    s.browser.showChoice(two, .disk)
    let choosing = s.browser.page
    s.browser.eraseFiles(two, .disk)
    check("a disk that has gone: neither its format can be chosen nor its files erased", choosing == .disk && s.browser.page == .disk && s.browser.shown?.id == movie.id)

    // Another format with the files.
    var kept: [Job] = []
    func keeps(_ d: Disk) -> Stage { stage(d) { w in w.keep = { _, job, _, _, _, _ in kept.append(job) } } }
    s = keeps(fromWindows)
    s.press(L("Change Format…"))
    check("the files stay unless the person says otherwise, and the button does not say «next»", s.find(L("Keep files"))?.state == .on && s.find(L("Next")) == nil && s.find(L("Change Format"))?.keyEquivalent == "")
    s.press("NTFS")
    check("to NTFS they cannot be kept: it is said so, and the next page asks", s.find(L("Keep files")) == nil && s.texts.contains(L("Keeping files when changing to NTFS isn’t supported yet.")) && s.find(L("Change Format")) == nil && s.find(L("Next")) != nil)
    s.press("exFAT")
    var ready = fromWindows
    ready.partitions[0].format = .exFAT
    let same = keeps(ready)
    same.press(L("Change Format…"))
    check("the format it has is marked, and with the files kept there is nothing to begin", same.find(L("Change Format"))?.isEnabled == false && same.texts.filter { $0 == L("Current") }.count == 1)
    same.press("FAT32")
    check("another one: now there is", same.find(L("Change Format"))?.isEnabled == true)
    var away = fromWindows
    away.partitions[0].mounts = []
    let late = keeps(away)
    late.press(L("Change Format…"))
    check("not connected yet: it is said why the files cannot stay", late.find(L("Keep files")) == nil && late.find(L("Next")) != nil && late.texts.contains(L("The files can’t be kept: the partition isn’t mounted, or the disk has several partitions or volumes.")))
    late.browser.update([fromWindows])
    late.wait(0.1)
    check("connected meanwhile: now they can, on the same page", late.find(L("Keep files"))?.state == .on && late.find(L("Change Format")) != nil && late.find(L("Next")) == nil)
    s.press(L("Keep files"))
    s.press(L("Next"))
    check("the tick is taken off: nothing is begun, it is asked", kept.isEmpty && s.find(L("Erase Disk"))?.isEnabled == false)
    s.press(L("Back"))
    check("back: the tick is as the person has left it", s.find(L("Keep files"))?.state == .off)
    s.press("FAT32")
    s.press(L("Next"))
    s.press(L("Back"))
    s.press("exFAT")
    check("back: a name the app has changed is not taken for one that was typed", s.all(NameField.self)[0].stringValue == movies)
    s.press(L("Keep files"))
    s.press(L("Change Format"))
    check("the files stay: the work begins at once", kept == [.erase(.both, movies)], "\(kept)")
    let big = stage(fromWindows) { w in w.keep = { _, _, _, _, _, done in done(KeepTrouble.obstacles([Obstacle(path: "film.mov", why: .tooLarge)], 1), [fromWindows]) } }
    big.press(L("Change Format…"))
    big.press("FAT32")
    big.press(L("Change Format"))
    big.press(L("Choose Another Format"))
    check("a file too large for FAT32: another format can be chosen from there", big.browser.page == .choice && big.find("exFAT")?.state == .on)

    // The name, in its place.
    var named: [Job] = []
    s = stage(two) { w in w.change = { _, job, _, _, _ in named.append(job) } }
    s.press(L("New name of the partition “\(archive)”"))
    check("a click on the name: it is typed there, and nothing else is offered meanwhile", s.all(NameField.self).first?.stringValue == archive && s.menus.isEmpty && s.find(L("Eject")) == nil && s.texts.contains(L("Administrator password required")))
    s.press(L("Cancel"))
    check("given up", s.all(NameField.self).isEmpty && named.isEmpty && s.find(L("Eject")) != nil)
    s.choose(exchange)
    s.press(L("Rename…"))
    s.type("a/b")
    check("a name that is not possible: it is said at once", s.find(L("Rename"))?.isEnabled == false && s.texts.contains(L("The name can’t contain the character \("/")")), "\(s.texts)")
    s.type("WORK")
    s.press(L("Rename"))
    check("renamed is the partition that was chosen", named == [.rename(two.partitions[1], "WORK")], "\(named)")

    // What macOS does not know.
    func unknown(_ content: String) -> Stage {
        var d = card
        d.partitions[0].content = content
        return stage(d)
    }
    for c in ["Windows_NTFS", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"] {
        check("Windows has made the partition: a password is spoken of, and one can type it, \(c)", unknown(c).texts.contains(L("The partition may be protected by BitLocker")) && unknown(c).all(ActionButton.self).contains { $0.title == L("Unlock…") })
    }
    for c in ["Linux", "0FC63DAF-8483-4772-8E79-3D69D8477DE4"] {
        let l = unknown(c)
        check("Linux has made it: it is said so, and a password is not the first thing offered, \(c)", l.texts.contains(L("Linux partition")) && !l.all(ActionButton.self).contains { $0.title == L("Unlock…") } && l.count(L("Unlock…")) == 1)
    }
    check("nobody knows who: nothing is guessed", unknown("").texts.contains(L("Unrecognized format. There may be files on the disk")))
    check("two disks without a name are not called the same", card.name == card.model && Disk(id: 9, bsd: "", kind: .stick, model: "", serial: "", size: 1, partitions: []).name == L("Flash drive"))
    for (name, latin) in [("КИНО", "KINO"), ("Фото 2026", "FOTO 2026"), ("Йод и Ёж", "JOD I EZ"), ("日本", "RI BEN"), ("🎬", nil), ("Очень длинное имя", "OCEN DLINNO")] as [(String, String?)] {
        check("«\(name)» in letters of FAT32", Purpose.tv.fitting(name) == latin && latin.map { Purpose.tv.nameProblem($0) == nil } != false, "\(Purpose.tv.fitting(name) ?? "nil")")
    }

    // What comes after the work.
    s = Stage("", [movie], sampleWork([movie], 0.05))
    s.press(L("Erase All Files…"))
    s.press(agreement(movies))
    s.press(L("Erase Disk"))
    check("ready", s.wait(for: L("The disk “\(movies)” is ready to use"), 5))
    s.press(L("Eject"))
    s.press(L("Try Again"))  // the first time somebody holds it
    check("and it can be ejected from there", s.wait(for: L("The disk “\(movies)” can be disconnected"), 5), "\(s.texts)")
    s = stage(two)
    s.choose(L("Free space"))
    s.press(L("Create Partition…"))
    check("a partition is not created by Return: pressed twice, it would leave the page unread", s.find(L("Create Partition"))?.keyEquivalent == "")
    let half = toResize
    s = Stage("", [half], sampleWork([half], 0.05))
    s.press(L("Change Partition Size…"), of: 0)
    s.type("400")
    s.press(L("Important files have been copied to another location"))
    s.press(L("Change Size"))
    _ = (0..<100).contains { _ in s.wait(0.05); return s.browser.page == .result }
    s.press(L("Create Partition…"))
    check("made smaller: a new partition can be made in that place at once", { if case .gap(let g) = s.browser.target { g.start < half.partitions[1].start } else { false } }(), "\(s.browser.target)")
    var ejected = 0
    s = stage(two) { w in
        w.files = { _, _, done in done(.success(sampleFiles()), [two]) }
        w.eject = { _, done in ejected += 1; done(nil, []) }
    }
    s.press(L("Open"))
    s.wait(0.2)
    s.press(L("Eject"))
    s.wait(0.3)
    check("from the page of files: they are closed, then the disk is ejected", ejected == 1 && s.browser.filesPage == nil && s.texts.contains(L("The disk “\(archive)” can be disconnected")), "\(ejected) \(s.texts)")
}

/// Files held by the mouse over a point of the window.
private final class Dragged: NSObject, NSDraggingInfo {
    let draggingLocation: NSPoint, draggingPasteboard = NSPasteboard.withUniqueName()
    init(_ at: NSPoint, _ files: [URL]) {
        draggingLocation = at
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files.map { $0 as NSURL })
    }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    func slideDraggedImage(to _: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options _: NSDraggingItemEnumerationOptions, for _: NSView?, classes _: [AnyClass], searchOptions _: [NSPasteboard.ReadingOptionKey: Any], using _: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
