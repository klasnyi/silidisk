import Foundation

private let GB: Int64 = 1_000_000_000

/// What the person reads when the files stay, and when they are waiting on this Mac. All disks are invented.
func checkKeptPages() {
    print("Another format with the files kept: what the person sees")
    let nothing = L("Nothing on the disk has changed.")
    func ended(_ error: Error?, _ after: [Disk]? = nil) -> Stage {
        var work = sampleWork([fromWindows])
        work.keep = { _, _, _, _, _, done in done(error, after ?? [fromWindows]) }
        let s = Stage("", [fromWindows], work)
        s.press(L("Format Disk…"))
        s.press(L("Next"))
        s.press(L("Change Format"))
        return s
    }
    for (what, error, words) in [
        ("no room here", KeepTrouble.noRoomHere(5 * GB), L("Free up \(bytes(5 * GB)) more and start again.")), ("no room here, though it seemed enough", .noRoomHere(0), L("Free up some room and start again.")),
        ("no room there", .noRoomThere(3 * GB), bytes(3 * GB)), ("no permission", .noPermission, "Silidisk"), ("encrypted", .encrypted, L("The format has not been changed")), ("locked by Windows", .bitLocker, "BitLocker"),
        ("snapshots", .snapshots, L("The format has not been changed")), ("a damaged list", .badList, "Windows"), ("a bad copy", .badCopy, L("The format has not been changed")), ("cannot be read", .unread, L("The format has not been changed")),
        ("pulled out of Windows", .unseen(.notClosed), NTFS.OnlyRead.notClosed.words), ("Windows sleeps on it", .unseen(.asleep), NTFS.OnlyRead.asleep.words),
    ] {
        let s = ended(error)
        check("\(what): it is said why, and that nothing has changed", s.texts.contains { $0.contains(words) } && s.texts.contains { $0.contains(nothing) }, "\(s.texts)")
    }
    let all: [Obstacle.Why] = [.packed, .link, .encrypted, .unreadable, .unseen, .special, .sameName, .tooLarge, .tooDeep, .tooMany, .attributes, .name]
    let many = ended(KeepTrouble.obstacles(all.enumerated().map { Obstacle(path: "file \($0).bin", why: $1) }, 250))
    check("every file in the way is named, and how many more there are", all.indices.allSatisfy { many.texts.contains("file \($0).bin") } && many.texts.contains(L("And \(250 - all.count) more.")), "\(many.texts)")
    let odd = ended(Trouble.odd)
    check("something hidden, the whole disk: it is not said to do what has just been asked for", odd.texts.contains { $0.contains(nothing) } && !odd.texts.contains(Trouble.odd.words(.erase(.both, "X"))), "\(odd.texts)")
    check("stopped: back to the disk", ended(KeepTrouble.stopped).find(L("Format Disk…")) != nil)
    let lost = Trouble.lost.words(.erase(.both, "X"))
    check("taken out while the files are copied: it is not said that they may be gone", !ended(Trouble.gone, []).texts.contains(lost) && ended(Trouble.gone, []).texts.contains(Trouble.gone.words(.erase(.both, "X"))))

    let gladly = ended(nil, [])
    check("taken out when all files were back and checked: it is said so, not that they may be gone", gladly.texts.contains(L("All files are back on the disk")) && !gladly.texts.contains(lost), "\(gladly.texts)")
    gladly.press(L("Done"))

    var card = fromWindows
    card.partitions[0].format = .exFAT
    card.holes = true
    let far = Stage("", [card], sampleWork([card]))
    far.press(L("Format Disk…"))
    far.press(L("Next"))
    check("a place before the partition that macOS does not explain: the files can stay, and the password is spoken of", far.find(L("Keep the files")) != nil && far.texts.contains(L("macOS will ask for a password")), "\(far.texts)")

    check("this page is not agreed to by Return", far.find(L("Change Format"))?.keyEquivalent.isEmpty == true)

    let boot = L("Not carried over: the trash, earlier versions of documents, hidden partitions. A computer will not start from this disk.")
    check("the whole disk: it is said that a computer will not start from it any more", far.texts.contains(boot), "\(far.texts)")
    var archive = sampleDisks[1]
    archive.partitions[0].mounts = ["/Volumes/sample"]
    let part = Stage("", [archive], sampleWork([archive]))
    part.press(L("Format…"))
    part.press(L("Next"))
    check("one partition: nothing is said of starting, all the others stay", part.find(L("Keep the files")) != nil && !part.texts.contains { $0.contains(boot) }, "\(part.texts)")

    print("Files waiting on this Mac")
    let whole = left
    var one = left
    one.start = sampleDisks[1].partitions[1].start
    (one.serial, one.size) = (sampleDisks[1].serial, sampleDisks[1].size)
    var pressed: [URL] = []
    func page(_ k: Kept, _ disks: [Disk], _ problem: KeepTrouble.Problem? = nil) -> Stage {
        var work = sampleWork(disks)
        work.waiting = { [k] }
        work.reveal = { pressed.append($0) }
        work.back = { _, _, _, done in done(problem.map { KeepTrouble.waiting(k, $0) }, disks) }
        let s = Stage("", disks, work)
        if problem != nil { s.press(L("Return to the Disk")) }
        return s
    }
    func buttons(_ s: Stage) -> [String] {
        [L("Return to the Disk"), L("Format Disk…"), L("Format…"), L("Create Partition…")].filter { s.find($0)?.isEnabled == true }
    }
    let stick = sampleDisks[0]
    let returned = [L("Return to the Disk")]
    check("the right disk is here", buttons(page(whole, [stick])) == returned)
    check("no disk: nothing to press but the folder", buttons(page(whole, [sampleDisks[1]])).isEmpty)
    var twin = stick
    twin.id = 77
    check("two disks look the same: nothing to press", buttons(page(whole, [stick, twin])).isEmpty && page(whole, [stick, twin]).texts.contains { $0.contains(L("Several connected disks look the same. Leave only the one these files are from.")) })
    for (what, problem, words) in [
        ("files on the disk", KeepTrouble.Problem.stranger("a.txt"), L("The disk has files already, and “\("a.txt")” is not among them or is not the same as here. Nothing has been written to it. If this is another disk, connect the right one. If it is the right one, first copy everything from it to another place: the files there may be newer than here. Then format it without the tick “Keep the files” and try again.")),
        ("another program holds the disk", .busy, L("Another program keeps the disk busy, and the app could not connect it once more to check the files. Close that program and try again.")),
        ("no permission", .noPermission, L("macOS did not let the app read some of the files. Allow Silidisk the removable volumes in System Settings → Privacy & Security → Files & Folders and start again.")),
        ("no room", .noRoom, L("The files do not fit on the disk: something else takes the room, or the new format needs more of it. Free up some room and try again.")),
    ] {
        let s = page(whole, [stick], problem)
        check("\(what): it is said, and one can try again", s.texts.contains { $0.contains(words) } && buttons(s) == returned, "\(s.texts)")
        var fuller = stick
        fuller.partitions[0].used = 7
        s.browser.update([fuller])
        s.wait(0.1)
        check("\(what): an event of the disk does not take the reason away", s.texts.contains { $0.contains(words) }, "\(s.texts)")
        var other = stick
        other.id = 78
        s.browser.update([other])
        s.wait(0.1)
        check("\(what): it is not said of another disk", !s.texts.contains { $0.contains(words) } && buttons(s) == returned, "\(s.texts)")
    }
    let three = [("a.txt", Unreturned.Why.changed), ("b.txt", .damaged), ("c.txt", .refused)].map { Unreturned(path: $0.0, why: $0.1) }
    let partly = page(whole, [stick], .files(three, 5))
    check(
        "some files are not back: they are named, it is said how many there are and that only the folder has them",
        ["a.txt", "b.txt", "c.txt", L("And \(2) more.")].allSatisfy { partly.texts.contains($0) } && partly.texts.contains { $0.contains(L("The others are there, and every one of them has been checked. These, \(5) in all, are only in the folder on this Mac: do not throw it away until you have taken them.")) }
            && partly.find(L("Try Again"))?.isEnabled == true && partly.find(L("Show in Finder")) != nil, "\(partly.texts)")
    partly.browser.update([sampleDisks[1]])
    partly.wait(0.1)
    check("the disk is taken out: it is asked for again", partly.find(L("Try Again")) == nil && buttons(partly).isEmpty && !partly.texts.contains("a.txt"), "\(partly.texts)")
    func with(_ d: Disk, _ change: (inout Disk) -> Void) -> Disk {
        var new = d
        change(&new)
        return new
    }
    let ntfs = with(stick) { $0.partitions[0].format = .ntfs }
    check("NTFS: all files may still be there", buttons(page(whole, [ntfs])) == returned)
    let useless = page(whole, [ntfs], .notFormatted)
    check("NTFS with nothing on it: it is to be formatted anew", buttons(useless) == [L("Format Disk…")] && useless.texts.contains { $0.contains("NTFS") }, "\(useless.texts)")
    useless.browser.update([stick])
    useless.wait(0.1)
    check("formatted by another program meanwhile: the files can go back", buttons(useless) == returned, "\(useless.texts)")
    let closed = page(whole, [stick], .closed)
    check("macOS does not connect it for writing: one can try again, and no button leads to formatting", buttons(closed) == returned && closed.texts.contains { $0.hasPrefix(L("macOS does not connect the disk for writing. It may still be checking it: wait a few minutes and try again. If this does not help, the disk is damaged, and formatting on its own page makes it good again, but first look whether there is anything new on it. All files are here, \(whole.files) of them.")) }, "\(closed.texts)")
    let blank = with(stick) { $0.partitions[0].format = nil }
    check("the disk is not recognised: it is to be formatted", buttons(page(whole, [blank])) == [L("Format Disk…")])

    // One partition of two: the other one has files of its own.
    let two = sampleDisks[1]
    check("one partition: the files can go back to it", buttons(page(one, [two])) == returned)
    let broken = page(one, [with(two) { $0.partitions[1].format = nil }])
    check("the partition is not recognised: only it is formatted, never the whole disk", buttons(broken) == [L("Format…")], "\(buttons(broken))")
    broken.press(L("Format…"))
    check("its own page is opened", broken.browser.target == .partition(with(two) { $0.partitions[1].format = nil }.partitions[1]))
    let gone = Job.delete(two.partitions[1]).result(two)
    let empty = page(one, [gone])
    check("the partition is gone: a new one is made in its place", buttons(empty) == [L("Create Partition…")], "\(buttons(empty))")
    empty.press(L("Create Partition…"))
    check("the page of that place is opened", empty.browser.target == .gap(gone.gaps[0]))
    // A new partition may begin a little aside, and it may take the free place before it as well.
    for start in [one.start! + 500_000, one.start! - 40 * GB] {
        check("made anew from \(start / GB) GB: it is found", buttons(page(one, [with(two) { $0.partitions[1].start = start }])) == returned)
    }
    let gpt = with(two) {
        $0.table = .gpt
        $0.partitions.removeFirst()
        $0.gaps = [Gap(start: Gap.step, size: 500 * GB)]
        $0.entries = 1
    }
    var head = one
    head.start = Gap.step
    let first = page(head, [gpt])
    check("a place where macOS makes no partition: it is said, and there is nothing to press", buttons(first).isEmpty && first.texts.contains { $0.contains(gpt.problem(gpt.gaps[0])!) }, "\(first.texts)")
    let small = page(one, [with(gone) { $0.gaps = [] }])
    check("the place is too small to be shown: no button is promised", buttons(small).isEmpty && small.texts.contains { $0.contains(L("There is no place left on the disk for these files. Take them from the folder yourself.")) }, "\(small.texts)")
    check("the disk was erased as a whole meanwhile: the whole disk", page(one, [with(two) { $0.table = .none; $0.partitions = [Partition(label: "", size: two.size, used: nil, format: nil)]; $0.gaps = [] }]).find(L("Format Disk…"))?.isEnabled == true)

    var unknown = Kept(serial: "", size: 0, start: nil, name: L("Untitled"))
    unknown.folder = URL(fileURLWithPath: "/nowhere")
    let silent = page(unknown, [stick, with(stick) { ($0.id, $0.serial, $0.size) = (79, "", 0) }])
    check("the note cannot be read: the files are spoken of all the same", buttons(silent).isEmpty && silent.texts.contains { $0.contains(L("The note about these files cannot be read, and the app does not know which disk they are from. Copy them from the folder yourself. When you need nothing more from here, throw the folder away in Finder.")) }, "\(silent.texts)")
    pressed = []
    silent.press(L("Show in Finder"))
    check("and shown in Finder", pressed == [unknown.inside], "\(pressed)")

    var quick = sampleWork([stick])
    quick.waiting = { [whole] }
    quick.back = { _, _, _, done in done(nil, []) }
    let taken = Stage("", [stick], quick)
    taken.press(L("Return to the Disk"))
    check("taken out right after the return: it is said that all files are back", taken.texts.contains(L("All files are back on the disk")), "\(taken.texts)")

    var asked = 0
    var thrown = sampleWork([stick])
    thrown.waiting = {
        asked += 1
        return asked == 1 ? [whole] : []
    }
    thrown.back = { _, _, _, done in done(KeepTrouble.waiting(whole, .other), [stick]) }
    let away = Stage("", [stick], thrown)
    away.press(L("Return to the Disk"))
    check("thrown away in Finder meanwhile: the page is closed", away.find(L("Return to the Disk")) == nil && away.find(L("Eject")) != nil, "\(away.texts)")
}
