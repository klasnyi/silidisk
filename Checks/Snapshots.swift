import AppKit

func agreement(_ name: String) -> String { L("I understand that all files on the disk “\(name)” will be deleted") }

func takeSnapshots(to folder: String) {
    Stage(folder, sampleDisks.filter(\.locked)).shot("01_no-disks")

    let first = Stage(folder)
    first.shot("02_flash-drive")
    first.pick(archive)
    first.shot("03_two-partitions-NTFS")
    first.pick(mac)
    first.shot("04_disk-of-the-Mac")
    first.pick(movies)
    first.press(L("Eject"))
    first.shot("05_disk-in-use")
    first.press(L("Try Again"))
    first.shot("06_can-be-disconnected")

    let second = Stage(folder)
    second.pick(untitled)
    second.shot("07_not-recognised")
    second.pick(movies)
    second.press(L("Format Disk…"))
    second.shot("08_what-for")
    second.press("\(Purpose.tv.title), FAT32")
    second.type(movies.lowercased())
    second.press(L("Details"))
    second.shot("09_details")
    second.type("")
    second.shot("09_no-name")
    second.type("KINO")
    second.press(L("Next"))
    second.shot("10_now-after")
    second.press(agreement(movies))
    second.shot("11_erasing-allowed")
    second.press(L("Erase Disk"))
    second.shot("12_formatting")
    _ = second.wait(for: L("The disk “\("KINO")” is ready"))
    second.shot("13_ready")
    second.pick(untitled)
    second.press(L("Format Disk…"))
    second.press(L("Next"))
    second.shot("14_erasing-not-recognised")
    second.press(agreement(untitled))
    second.press(L("Erase Disk"))
    _ = second.wait(for: L("The disk could not be formatted"))
    second.shot("15_failure")
    second.pick(archive)
    second.press(L("Format Disk…"))
    second.press("\(Purpose.windows.title), NTFS")
    second.press(L("Next"))
    second.shot("16_NTFS-password")

    let third = Stage(
        folder, [crowded, protected],
        sampleWork([crowded, protected], held: [Holder(name: L("Spotlight, the search on this Mac"), brief: true)]))
    third.shot("17_six-partitions")
    let scroll = third.all(NSScrollView.self, in: third.browser.splitViewItems[1].viewController.view)[0]
    let page = scroll.documentView!
    page.scroll(NSPoint(x: 0, y: page.bounds.height))
    third.shot("18_six-partitions-end")
    third.press(L("Eject"))
    third.shot("19_in-use-by-macOS")
    third.press(L("Format Disk…"))
    third.shot("20_unsuitable-formats")
    third.press(L("Next"))
    third.shot("21_now-after-six")
    third.pick("CAMERA")
    third.shot("22_write-protected")
    third.press(L("Open"))
    third.shot("23_cannot-open")

    let fourth = Stage(folder)
    fourth.pick(archive)
    fourth.press(L("Create Partition…"))
    fourth.shot("27_new-partition")
    let size = fourth.all(NameField.self)[0]
    size.stringValue = "120"
    size.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    fourth.type("VIDEO", 1)
    fourth.press(L("Next"))
    fourth.shot("28_create-now-after")
    fourth.press(L("Create Partition"))
    _ = fourth.wait(for: L("The partition “\("VIDEO")” is ready"))
    fourth.shot("29_partition-ready")
    fourth.press(L("Done"))
    fourth.press(L("Delete…"), 1)
    fourth.shot("30_delete-now-after")
    fourth.press(partitionAgreement(exchange))
    fourth.shot("31_deleting-allowed")
    fourth.press(L("Cancel"))
    fourth.press(L("Format…"), 0)
    fourth.press("\(Purpose.windows.title), NTFS")
    fourth.shot("32_partition-what-for")
    fourth.press(L("Next"))
    fourth.shot("33_partition-now-after")
    fourth.press(L("Cancel"))
    fourth.press(L("Rename…"), 0)
    fourth.shot("34_new-name")
    let keeping = Stage(folder, [fromWindows], sampleWork([fromWindows]))
    keeping.press(L("Format Disk…"))
    keeping.press(L("Next"))
    keeping.shot("36_files-stay")
    keeping.press(L("Keep the files"))
    keeping.shot("37_files-do-not-stay")
    keeping.press(L("Keep the files"))
    keeping.press(L("Change Format"))
    keeping.wait(0.5)
    keeping.shot("38_files-are-copied")
    _ = keeping.wait(for: L("The disk “\(movies)” is ready"))
    keeping.shot("39_files-are-back")
    var refusing = sampleWork([fromWindows])
    let why = [
        Obstacle(path: russian ? "Программы/Проводник.exe" : "Programs/Explorer.exe", why: .packed),
        Obstacle(path: russian ? "Документы/Договор.docx" : "Documents/Contract.docx", why: .encrypted),
        Obstacle(path: russian ? "Фото/IMG_12.jpg" : "Photos/IMG_12.jpg", why: .sameName),
        Obstacle(path: russian ? "Фото/img_12.jpg" : "Photos/img_12.jpg", why: .sameName),
    ]
    refusing.keep = { _, _, _, _, _, done in done(KeepTrouble.obstacles(why, 4), [fromWindows]) }
    let refused = Stage(folder, [fromWindows], refusing)
    refused.press(L("Format Disk…"))
    refused.press(L("Next"))
    refused.press(L("Change Format"))
    refused.shot("40_not-all-files")
    var interrupted = sampleWork([sampleDisks[0]])
    var asked = 0
    interrupted.waiting = {
        asked += 1
        return asked == 1 ? [left] : []
    }
    let returning = Stage(folder, [sampleDisks[0]], interrupted)
    returning.shot("41_files-on-this-Mac")
    returning.press(L("Return to the Disk"))
    returning.shot("42_files-go-back")
    _ = returning.wait(for: L("All files are back on the disk"))
    returning.shot("43_files-are-returned")
    let photo = russian ? "Фото/Лето 2026/IMG_20260712_183045.jpg" : "Photos/Summer 2026/IMG_20260712_183045.jpg"
    var unknown = Kept(serial: "", size: 0, start: nil, name: L("Untitled"))
    unknown.folder = URL(fileURLWithPath: "/nowhere")
    var bare = sampleDisks[0]
    bare.partitions[0].format = nil
    for (name, k, disk, problem) in [
        ("44_not-all-are-back", left, sampleDisks[0], KeepTrouble.Problem.files([Unreturned(path: photo, why: .changed), Unreturned(path: photo + ".tif", why: .damaged), Unreturned(path: "CON", why: .refused)], 14)),
        ("45_files-on-the-disk", left, sampleDisks[0], .stranger(photo)), ("46_closed", left, sampleDisks[0], .closed),
        ("47_no-room", left, sampleDisks[0], .noRoom), ("48_not-formatted", left, bare, nil), ("49_note-is-lost", unknown, sampleDisks[0], nil),
    ] as [(String, Kept, Disk, KeepTrouble.Problem?)] {
        var work = sampleWork([disk])
        work.waiting = { [k] }
        work.back = { _, _, _, done in done(KeepTrouble.waiting(k, problem!), [disk]) }
        let s = Stage(folder, [disk], work)
        if problem != nil { s.press(L("Return to the Disk")) }
        s.shot(name)
    }
    let empty = Stage(folder, [divided])
    empty.shot("35_no-partitions")
    takeFilesSnapshots(folder)

    let secret = Stage(folder, sampleDisks, sampleWork(sampleDisks, 2))
    secret.pick(untitled)
    secret.press(L("Open with a Password…"))
    secret.shot("71_password-of-BitLocker")
    secret.write("wrong")
    secret.press(L("Open"))
    secret.shot("72_opening")
    _ = secret.wait(for: L("This password or key does not fit."))
    secret.shot("73_wrong-password")
    secret.press(L("Show"))
    secret.write("293414-112233-445566-123453-551100-220011-330022-440033")
    secret.shot("74_recovery-key")
    secret.press(L("Open"))
    _ = secret.wait(for: reports)
    secret.shot("75_unlocked-NTFS")
    secret.press(L("Lock"))
    secret.shot("76_in-use-not-locked")
    var full = sampleDisks[0]
    (full.partitions[0].label, full.partitions[0].format, full.partitions[0].used, full.partitions[0].isDisguised) = ("NO NAME", .fat32, full.partitions[0].size, true)
    Stage(folder, [full, sampleDisks[1]]).shot("77_disguised-as-FAT32")

    let dark = Stage(folder, dark: true)
    dark.pick(archive)
    dark.shot("24_dark_two-partitions")
    dark.pick(movies)
    dark.press(L("Format Disk…"))
    dark.press("\(Purpose.tv.title), FAT32")
    dark.type("KINO")
    dark.shot("25_dark_what-for")
    dark.press(L("Next"))
    dark.press(agreement(movies))
    dark.shot("26_dark_erasing-allowed")

    let sizing = Stage(folder)
    sizing.pick(archive)
    sizing.press(L("Change Size…"))
    sizing.shot("63_size")
    sizing.type("400")
    sizing.press(L("Important files are copied to another place"))
    sizing.shot("64_smaller")
    sizing.press(L("Change Size"))
    sizing.shot("65_files-are-moving")
    _ = sizing.wait(for: L("“\(archive)” is \(bytes(400_000_000_000 / Gap.step * Gap.step)) now"))
    sizing.shot("66_size-is-changed")
    var walled = sampleWork([toResize])
    walled.change = { _, _, _, _, done in done(.tooSmall(330_000_000_000, .system), [toResize]) }
    let wall = Stage(folder, [toResize], walled)
    wall.press(L("Change Size…"), 0)
    wall.type("320")
    wall.press(L("Important files are copied to another place"))
    wall.press(L("Change Size"))
    wall.shot("67_cannot-be-so-small")
    wall.press(L("Choose Another Size"))
    wall.shot("68_another-size")
    wall.press(L("Cancel"))
    wall.press(L("Change Size…"), 1)
    wall.type("400")
    wall.shot("69_larger-exFAT")
    wall.press(L("Change Size"))
    wall.wait(0.5)
    wall.shot("70_exFAT-is-copied")
}

/// The page of files on NTFS.
private func takeFilesSnapshots(_ folder: String) {
    func open(_ f: OpenFiles, dark: Bool = false) -> Stage {
        var work = sampleWork()
        work.files = { _, _, done in done(.success(f), sampleDisks) }
        let s = Stage(folder, sampleDisks, work, dark: dark)
        s.pick(archive)
        s.press(L("Change Files…"))
        s.wait(0.2)
        return s
    }
    func select(_ s: Stage, _ rows: IndexSet) {
        s.browser.filesPage!.table.selectRowIndexes(rows, byExtendingSelection: false)
        s.wait(0.1)
    }
    var pending = sampleWork()
    pending.files = { _, _, _ in }
    let asking = Stage(folder, sampleDisks, pending)
    asking.pick(archive)
    asking.press(L("Change Files…"))
    asking.shot("50_password-for-files")

    let list = open(sampleFiles())
    list.browser.filesPage!.go(into: Thing(name: russian ? "Бали" : "Bali", path: "", isFolder: true, id: 9))
    select(list, [2])
    list.shot("51_files")
    list.press(L("Rename…"))
    list.shot("52_new-name")
    list.press(L("Cancel"))
    list.press(L("New Folder"))
    list.shot("53_new-folder")
    list.press(L("Cancel"))
    select(list, [0, 1, 3])
    list.press(L("Delete…"))
    list.shot("54_delete-files")

    var answer: (Carrier.Answer, Bool)?
    let copying = open(sampleFiles { errand, c, done in
        DispatchQueue.global().async {
            c.moved(.init(name: russian ? "Водопад 2.mov" : "Waterfall 2.mov", files: 214, all: 320, bytes: 2_600_000_000, allBytes: 4_100_000_000))
            let old = Thing(name: "IMG_0412.jpg", path: "", size: 4_100_000, changed: 1_797_200_000_000_000_000, id: 2)
            let new = Thing(name: "IMG_0412.jpg", path: "", size: 4_300_000, changed: 1_797_700_000_000_000_000, at: "/")
            answer = try? c.ask(.init(new: new, old: old))
            DispatchQueue.main.async { done(KeepTrouble.stopped) }
        }
    })
    copying.browser.filesPage!.put(["/nowhere"])
    copying.wait(0.5)
    copying.shot("55_copying-name-is-taken")
    copying.press(L("Keep Both"))
    copying.wait(0.3)
    check("the answer comes to the work", answer?.0 == .both && answer?.1 == false, quiet: true)

    for (name, f) in [
        ("56_only-for-reading", sampleFiles(.notClosed)), ("57_Windows-sleeps", sampleFiles(.asleep)), ("58_damaged-folder", sampleFiles(whole: false)), ("59_nothing-here", sampleFiles(nil, [])),
    ] { open(f).shot(name) }
    let trouble = open(sampleFiles { _, _, done in done(CarryTrouble.noRoom(12_300_000_000)) })
    trouble.browser.filesPage!.put(["/nowhere"])
    trouble.wait(0.2)
    trouble.shot("60_no-room")
    let gone = open(sampleFiles { _, _, done in done(CarryTrouble.gone) })
    gone.browser.filesPage!.put(["/nowhere"])
    gone.wait(0.2)
    gone.shot("61_stopped-responding")
    let dark = open(sampleFiles(), dark: true)
    select(dark, [3])
    dark.shot("62_dark_files")
}
