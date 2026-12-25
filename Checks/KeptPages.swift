import Foundation

private let GB: Int64 = 1_000_000_000

/// What the person reads when the files stay, and when they are waiting on this Mac. All disks are invented.
func checkKeptPages() {
    print("Another format with the files kept: what the person sees")
    let nothing = L("Nothing on the disk has changed.")
    func ended(_ error: Error, _ after: [Disk]? = nil) -> Stage {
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
        ("no room there", .noRoomThere(3 * GB), bytes(3 * GB)), ("no permission", .noPermission, "Silidisk"), ("encrypted", .encrypted, L("The format has not been changed")),
        ("a bad copy", .badCopy, L("The format has not been changed")), ("cannot be read", .unread, L("The format has not been changed")),
    ] {
        let s = ended(error)
        check("\(what): it is said why, and that nothing has changed", s.texts.contains { $0.contains(words) } && s.texts.contains { $0.contains(nothing) }, "\(s.texts)")
    }
    let all: [Obstacle.Why] = [.packed, .link, .encrypted, .unreadable, .unseen, .special, .sameName, .tooLarge, .tooDeep, .tooMany, .attributes, .name]
    let many = ended(KeepTrouble.obstacles(all.enumerated().map { Obstacle(path: "file \($0).bin", why: $1) }, 250))
    check("every file in the way is named, and how many more there are", all.indices.allSatisfy { many.texts.contains("file \($0).bin") } && many.texts.contains(L("And \(250 - all.count) more.")), "\(many.texts)")
    check("stopped: back to the disk", ended(KeepTrouble.stopped).find(L("Format Disk…")) != nil)
    let lost = Trouble.lost.words(.erase(.both, "X"))
    check("taken out while the files are copied: it is not said that they may be gone", !ended(Trouble.gone, []).texts.contains(lost) && ended(Trouble.gone, []).texts.contains(Trouble.gone.words(.erase(.both, "X"))))

    var card = fromWindows
    card.partitions[0].format = .exFAT
    card.holes = true
    let far = Stage("", [card], sampleWork([card]))
    far.press(L("Format Disk…"))
    far.press(L("Next"))
    check("a place before the partition that macOS does not explain: the files can stay, and the password is spoken of", far.find(L("Keep the files")) != nil && far.texts.contains(L("macOS will ask for a password")), "\(far.texts)")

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
        ("changed", KeepTrouble.Problem.changed("a.txt"), L("“\("a.txt")” on the disk is not the same as here: somebody has changed it, or the disk is failing. Move it to another place and try again.")),
        ("damaged", .damaged("a.txt"), L("“\("a.txt")” cannot be returned: its copy on this Mac has been damaged since it was checked. The other files are on the disk.")),
        ("refused", .refused("a.txt"), L("macOS does not let the app write “\("a.txt")” to the disk. The other files are there. Take this one from the folder yourself.")),
        ("something else on the disk", .stranger("a.txt"), L("There is something else on the disk, “\("a.txt")”. If this is the right disk, move it away and try again.")),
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
    let closed = page(head, [gpt])
    check("a place where macOS makes no partition: it is said, and there is nothing to press", buttons(closed).isEmpty && closed.texts.contains { $0.contains(gpt.problem(gpt.gaps[0])!) }, "\(closed.texts)")
    check("the disk was erased as a whole meanwhile: the whole disk", page(one, [with(two) { $0.table = .none; $0.partitions = [Partition(label: "", size: two.size, used: nil, format: nil)]; $0.gaps = [] }]).find(L("Format Disk…"))?.isEnabled == true)

    var unknown = Kept(serial: "", size: 0, start: nil, name: L("Untitled"))
    unknown.folder = URL(fileURLWithPath: "/nowhere")
    let silent = page(unknown, [stick, with(stick) { ($0.id, $0.serial, $0.size) = (79, "", 0) }])
    check("the note cannot be read: the files are spoken of all the same", buttons(silent).isEmpty && silent.texts.contains { $0.contains(L("The note about these files cannot be read, and the app does not know which disk they are from. Copy them from the folder yourself.")) }, "\(silent.texts)")
    pressed = []
    silent.press(L("Show in Finder"))
    check("and shown in Finder", pressed == [unknown.inside], "\(pressed)")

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
