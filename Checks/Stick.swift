import AppKit

/// Real erasing of one real flash drive, by the buttons of the window; nothing of the app is replaced.
/// Everything on it is lost: the serial number is given by the person who runs the check.
func checkStick(_ serial: String) {
    func stick() -> Disk? {
        let d = realDisks().filter { !serial.isEmpty && $0.serial == serial && !$0.locked }
        return d.count == 1 ? d[0] : nil
    }
    // While the screen is locked, macOS does not let external disks be closed.
    guard (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] == nil else {
        return check("the screen is not locked", false)
    }
    guard let first = stick() else { return check("one external disk with this serial number", false) }
    let s = Stage("", realDisks(), .real)
    _ = DiskWatcher { s.browser.update($0) }
    let others = { realDisks().filter { $0.id != first.id }.map(\.contents) }
    let before = others()

    for (p, typed, name, kind, table) in [
        (Purpose.tv, "kino 1", "KINO 1", "msdos", "FDisk_partition_scheme"),
        (.mac, "Диск «Архив»", "Диск «Архив»", "apfs", "GUID_partition_scheme"),
        (.both, "Йод и Ёж", "Йод и Ёж", "exfat", "FDisk_partition_scheme"),
    ] {
        let was = stick()!
        let start = Date()
        s.browser.showDisk(was)
        s.wait(0.1)
        s.press(L("Format Disk…"))
        s.press("\(p.title), \(p.format.name)")
        s.type(typed)
        s.press(L("Next"))
        s.press(agreement(was.whole))
        s.press(L("Erase Disk"))
        let ready = s.wait(for: L("The disk “\(name)” is ready"), 180)
        let took = Date().timeIntervalSince(start)
        check("\(p.format.name): the window says it is ready, \(Int(took)) s", ready, "\(s.texts)")
        guard let d = stick() else { return check("\(p.format.name): the disk is still here", false) }
        let info = plist("info", "-plist", d.partitions[0].volumes.first ?? "")
        check(
            "\(p.format.name): macOS sees the right format, name and table",
            info["FilesystemType"] as? String == kind && (info["VolumeName"] as? String)?.precomposedStringWithCanonicalMapping == name
                && plist("info", "-plist", d.bsd)["Content"] as? String == table && d.partitions.count == 1,
            "\(info["FilesystemType"] ?? "-") \(info["VolumeName"] ?? "-") \(d.partitions.count)")
        check(
            "\(p.format.name): the record in IOKit is the same", d.id == first.id && d.serial == first.serial && d.size == first.size,
            "\(first.id) \(d.id)")
        let path = (d.partitions[0].mounts.first ?? "/nowhere") + "/Файл Ёж.txt"
        var why = ""
        var back: String?
        do {
            try "файл".write(toFile: path, atomically: false, encoding: .utf8)
            // For a moment macOS itself looks at the new disk and holds it.
            for n in 1... {
                why = "unmountDisk"
                do {
                    try runDiskutil([why, d.bsd]) { _ in }
                    break
                } catch {
                    if n == 5 { throw error }
                    sleep(1)
                }
            }
            why = "mountDisk"
            try runDiskutil([why, d.bsd]) { _ in }
            why = "reading"
            back = try String(contentsOfFile: path, encoding: .utf8)
        } catch { why += " \(error)" }
        check("\(p.format.name): a file is there after the disk was closed and opened", back == "файл", why)
        s.press(L("Done"))
    }

    let d = stick()!
    let file = FileHandle(forReadingAtPath: d.partitions[0].mounts[0] + "/Файл Ёж.txt")!
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/bin/sleep")
    reader.arguments = ["600"]
    reader.standardInput = file
    try! reader.run()
    try! file.close()
    var trouble: Trouble?
    do { try perform(.erase(.tv, "KINO"), d) { _ in } } catch { trouble = error as? Trouble }
    check(
        "in use: nothing is erased, the holder is named", trouble == .busy([reader.processIdentifier]) && stick()?.contents == d.contents,
        "\(String(describing: trouble))")
    reader.terminate()
    reader.waitUntilExit()

    // As far as the password: the disk is found again after erasing, its new partition is closed and would be opened now.
    var asked = ""
    trouble = nil
    do {
        try performInChecks(
            .erase(.windows, "Фильмы и сериалы"), stick()!,
            tools: Tools(open: {
                asked = $0
                throw Trouble.password
            }), images: false)
    } catch { trouble = error as? Trouble }
    let left = stick()?.partitions[0]
    check(
        "NTFS without the password: an empty exFAT disk stays",
        trouble == .password && asked == "/dev/r" + (left?.bsd ?? "-") && left?.format == .exFAT && left?.mounts.isEmpty == false,
        "\(String(describing: trouble)) \(asked)")
    check("the other disks are the same", others() == before)
}
