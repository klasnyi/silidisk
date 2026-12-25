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
}
