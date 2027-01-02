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
        let isOnly = was.pieces.count == 1
        s.press(isOnly && was.partitions.first?.format != nil ? L("Change Format…") : isOnly ? L("Erase All Files…") : L("Erase Whole Disk…"))
        s.press(p.format.name)
        s.type(typed)
        if s.find(L("Keep files"))?.state == .on { s.press(L("Keep files")) }
        s.press(L("Next"))
        s.all(ActionButton.self).first { $0.title.hasPrefix(L("I understand that all files on the disk “\("|")” will be deleted").components(separatedBy: "|")[0]) || (2...3).contains(was.partitions.count) && $0.title.contains(was.partitions[1].name) }!.performClick(nil)
        s.wait(0.1)
        s.press(L("Erase Disk"))
        let ready = s.wait(for: L("The disk “\(name)” is ready to use"), 180)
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

/// Partitions of the same real flash drive, by the function the window calls. Nothing here needs a password.
func checkStickPartitions(_ serial: String) {
    func stick() -> Disk? {
        let d = realDisks().filter { !serial.isEmpty && $0.serial == serial && !$0.locked }
        return d.count == 1 ? d[0] : nil
    }
    guard (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] == nil else {
        return check("the screen is not locked", false)
    }
    guard let first = stick() else { return check("one external disk with this serial number", false) }
    let others = { realDisks().filter { $0.id != first.id }.map(\.contents) }
    let before = others()
    var files: [String: String] = [:]
    func part(_ label: String) -> Partition? { stick()?.partitions.first { $0.label.precomposedStringWithCanonicalMapping == label } }
    func path(_ label: String) -> String { (part(label)?.mounts.first ?? "/nowhere") + "/Файл Ёж.txt" }
    func put(_ label: String) {
        files[label] = "\(label) \(UUID())" + String(repeating: "й", count: 3_000_000)
        try? files[label]!.write(toFile: path(label), atomically: false, encoding: .utf8)
    }
    func act(_ what: String, _ job: Job?) {
        guard let job, let was = stick() else { return check(what, false, "no such place: \(String(describing: stick()))") }
        let start = Date()
        var trouble: Trouble?
        // For a moment macOS itself looks at a new partition and holds it; the person is told to wait and to try again.
        for n in 1...5 {
            trouble = nil
            do { try perform(job, was) { _ in } } catch { trouble = error as? Trouble }
            guard case .busy = trouble, n < 5 else { break }
            print("        in use: \(holders(was, []).map(\.name)), once more")
            sleep(2)
        }
        let took = Date().timeIntervalSince(start)
        if trouble == nil {
            if let p = job.lost { files[p.label.precomposedStringWithCanonicalMapping] = nil }
            if case .rename(let p, _) = job { files[job.name] = files.removeValue(forKey: p.label.precomposedStringWithCanonicalMapping) }
            if case .erase = job { files = [:] }
        }
        let now = stick()
        let spoiled = files.filter { (try? String(contentsOfFile: path($0.key), encoding: .utf8)) != $0.value }.map(\.key)
        check(
            "\(what), \(String(format: "%.1f", took)) s",
            trouble == nil && spoiled.isEmpty && now?.id == first.id && now?.partitions.count == job.result(was).partitions.count
                && now?.partitions.allSatisfy { !$0.mounts.isEmpty } == true && others() == before,
            "\(String(describing: trouble)) \(spoiled) \(String(describing: now?.partitions))")
    }
    let half: Int64 = 20_000 << 20
    act("GPT: the whole disk for a Mac", .erase(.mac, "Мак"))
    act("APFS is deleted", part("Мак").map { .delete($0) })
    act("exFAT is created", stick()?.gaps.first.map { .create($0, half, .both, "Один") })
    put("Один")
    act("FAT32 is created after it", stick()?.gaps.first.map { .create($0, half, .tv, "TWO") })
    put("TWO")
    act("APFS is created in the rest", stick()?.gaps.first.map { .create($0, $0.size, .mac, "Три") })
    put("Три")
    act("renamed", part("Один").map { .rename($0, "Йод и Ёж") })
    act("FAT32 becomes exFAT", part("TWO").map { .format($0, .both, "Два") })
    put("Два")
    act("APFS is deleted, two others stay", part("Три").map { .delete($0) })
    let closed = (0..<8).contains { _ in (try? runDiskutil(["unmountDisk", first.bsd]) { _ in }) != nil || sleep(1) != 0 }
    try? runDiskutil(["mountDisk", first.bsd]) { _ in }
    check("the files are there after the disk was closed and opened", closed && files.count == 2 && files.allSatisfy { (try? String(contentsOfFile: path($0.key), encoding: .utf8)) == $0.value })
    act("MBR: the whole disk for Windows and Mac", .erase(.both, "Весь"))
    act("the only partition is deleted", part("Весь").map { .delete($0) })
    act("the first half is created in the empty table", stick()?.gaps.first.map { .create($0, half, .both, "Половина") })
    put("Половина")
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let asking = windows.compactMap { $0[kCGWindowOwnerName as String] as? String }.filter { ["UserNotificationCenter", "CoreServicesUIAgent", "Disk Utility"].contains($0) }
    check("macOS did not offer to initialise the disk", asking.isEmpty, "\(asking)")
}

/// Another format with the files kept, on the same real flash drive: nothing of the app is replaced, and the whole disk is changed by
/// the buttons of the window.
func checkStickKeeping(_ serial: String) {
    func stick() -> Disk? {
        let d = realDisks().filter { !serial.isEmpty && $0.serial == serial && !$0.locked }
        return d.count == 1 ? d[0] : nil
    }
    guard (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] == nil else {
        return check("the screen is not locked", false)
    }
    guard let first = stick() else { return check("one external disk with this serial number", false) }
    let others = { realDisks().filter { $0.id != first.id }.map(\.contents) }
    let before = others()
    let waiting = Kept.waiting().count
    func root(_ n: Int = 0) -> String { stick()?.partitions.dropFirst(n).first?.mounts.first ?? "/nowhere" }
    func fillMore(_ n: Int = 0, film: Int) {
        fill(root(n))
        let megabyte = Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255) })
        FileManager.default.createFile(atPath: root(n) + "/фильм.mov", contents: nil)
        let f = FileHandle(forWritingAtPath: root(n) + "/фильм.mov")!
        for i in 0..<film {
            f.write(withUnsafeBytes(of: i) { Data($0) })
            f.write(megabyte)
        }
        try! f.close()
    }
    do { try perform(.erase(.both, "ФАЙЛЫ"), first) { _ in } } catch { return check("the disk is prepared", false, "\(error)") }
    fillMore(film: 500)
    let was = told(root())
    let s = Stage("", realDisks(), .real)
    _ = DiskWatcher { s.browser.update($0) }
    for (from, p, name) in [("exFAT", Purpose.tv, "FAILY"), ("FAT32", .mac, "Файлы"), ("APFS", .both, "Файлы 2")] {
        let start = Date()
        s.browser.showDisk(stick()!)
        s.wait(0.1)
        s.press(L("Change Format…"))
        s.press(p.format.name)
        s.type(name)
        s.press(L("Change Format"))
        let ready = s.wait(for: L("The disk “\(name)” is ready to use"), 600)
        let took = Date().timeIntervalSince(start)
        let now = told(root())
        check(
            "\(from) → \(p.format.name): every file is there, \(was.count) of them, 0.5 GB, \(Int(took)) s",
            ready && now == was && stick()?.partitions.first?.format == p.format, "\(s.texts) \(difference(was, now))")
        s.press(L("Done"))
    }

    do {
        try perform(.erase(.both, "Первый"), stick()!) { _ in }
        // The second partition of an MBR needs the password, so it is made by diskutil.
        for left in (0..<5).reversed() {  // Spotlight holds a disk for a moment after it is formatted
            do {
                try runDiskutil(["partitionDisk", stick()!.bsd, "2", "MBR", "ExFAT", "Первый", "10g", "ExFAT", "Второй", "R"]) { _ in }
                break
            } catch { if left == 0 { throw error } else { sleep(2) } }
        }
    } catch { return check("two partitions", false, "\(error)") }
    fillMore(film: 100)
    fillMore(1, film: 100)
    let two = [told(root()), told(root(1))]
    let start = Date()
    var trouble: Error?
    do { try performKeeping(.format(stick()!.partitions[1], .tv, "SECOND"), stick()!, said: { _ in }, moved: { _, _ in }, stop: Stop()) } catch { trouble = error }
    let now = [told(root()), told(root(1))]
    check(
        "one partition of two: its files and those beside it are there, \(Int(Date().timeIntervalSince(start))) s",
        trouble == nil && now == two && stick()?.partitions.map(\.format) == [.exFAT, .fat32], "\(String(describing: trouble)) \(difference(two[0], now[0])) \(difference(two[1], now[1]))")
    check("nothing is left on this Mac", Kept.waiting().count == waiting)
    check("the other disks are the same", others() == before)
}

/// Puts the disk Windows has made (Checks/ntfs.py, `clean`) on the real flash drive, so that the person can change its format in the
/// app itself. macOS asks for the password: only the whole device is written.
func putNTFSOnStick(_ serial: String) {
    func stick() -> Disk? {
        let d = realDisks().filter { !serial.isEmpty && $0.serial == serial && !$0.locked }
        return d.count == 1 ? d[0] : nil
    }
    guard let first = stick() else { return check("one external disk with this serial number", false) }
    guard let from = ProcessInfo.processInfo.environment["SILIDISK_NTFS"], let image = try? Data(contentsOf: URL(fileURLWithPath: from + "/clean.vhd"), options: .alwaysMapped)
    else { return check("SILIDISK_NTFS: the folder with disks from Windows", false) }
    do {
        try runDiskutil(["unmountDisk", first.bsd]) { _ in }
        let fd = try openWithPassword("/dev/r" + first.bsd)
        defer { close(fd) }
        guard let now = stick(), now.id == first.id, now.bsd == first.bsd, now.size == first.size else { return check("the same disk after the password", false) }
        let whole = image.count / 512 * 512 - 512  // the last sector is about the file with the disk, not a part of it
        var at = 0
        while at < whole {
            let part = image.subdata(in: at..<min(at + 1 << 20, whole))
            let n = part.withUnsafeBytes { pwrite(fd, $0.baseAddress, part.count, off_t(at)) }
            guard n == part.count else { return check("written", false, "\(errno) at \(at)") }
            at += n
        }
        check("written, \(at >> 20) MB", fsync(fd) == 0 || errno == ENOTTY)
    } catch { return check("the disk is open for writing", false, "\(error)") }
    try? runDiskutil(["mountDisk", first.bsd]) { _ in }
    check("macOS sees NTFS on it", stick()?.partitions.first?.format == .ntfs, "\(String(describing: stick()?.partitions))")
}
