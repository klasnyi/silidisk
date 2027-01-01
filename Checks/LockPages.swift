import AppKit

/// The page of the password with an invented disk: what the person sees and what the buttons do.
func checkLockPages() {
    print("A disk locked with BitLocker")
    let (ask, open, lock) = (L("Open with a Password…"), L("Open"), L("Lock"))
    /// One of two partitions is locked: there are more things to do with such a disk.
    var divided = sampleDisks[1]
    (divided.partitions[0].label, divided.partitions[0].format, divided.partitions[0].used, divided.holes) = ("", nil, nil, false)
    func stage(_ all: [Disk] = sampleDisks) -> Stage {
        let s = Stage("", all, sampleWork(all, 0.05))
        if all.count > 1 { s.pick(untitled) }
        s.press(ask)
        return s
    }
    func answer(_ s: Stage, _ secret: String) {
        s.write(secret)
        s.press(open)
        _ = (0..<400).contains { _ in s.wait(0.05); return !s.browser.busy }
    }
    let first = Stage("")
    first.pick(movies)
    check("only a disk macOS does not know is asked about", first.find(ask) == nil)
    let s = stage()
    check("nothing is typed: a paused lock opens so", s.find(open)?.isEnabled == true && s.texts.contains(L("macOS will ask for a password")))
    s.write("wrong")
    s.press(L("Show"))
    check("what is typed can be looked at, and hidden again", s.all(NameField.self).first?.stringValue == "wrong" && s.all(SecretField.self).isEmpty)
    s.press(L("Hide"))
    check("and it is still there", s.all(SecretField.self).first?.stringValue == "wrong")
    answer(s, "wrong")
    check("a mistake: it is said, and macOS does not ask for its password again", s.texts.contains(L("This password or key does not fit.")) && !s.texts.contains(L("macOS will ask for a password")) && s.browser.lock != nil)
    s.press(L("Cancel"))
    check("not now: the disk is let go", s.browser.page == .disk && s.browser.lock == nil)
    for (secret, words) in [("other", BitLocker.Problem.plain.words), ("half", BitLocker.Problem.unfinished.words), ("no", L("macOS lets the app look at such a disk only with the password of an administrator of this Mac.")), ("busy", L("The disk is in use, it cannot be changed yet")), ("odd", BitLocker.Problem.unreadable.words), ("gone", BitLocker.Problem.changed.words)] {
        let s = stage()
        answer(s, secret)
        check("it is said why it is not open: \(secret)", s.browser.page == .disk && s.texts.contains(words) && s.find(ask) != nil && s.browser.lock == nil, "\(s.texts)")
    }
    for (secret, problem) in [("key", BitLocker.Problem.onlyKey), ("shown", .notShown)] {
        let s = stage()
        answer(s, secret)
        check("the disk stays open, and it is said what is wrong: \(secret)", s.browser.page == .secret && s.browser.lock != nil && s.texts.contains(problem.words) && s.all(SecretField.self).first?.stringValue == secret, "\(s.texts)")
        answer(s, "right")
        check("and after that it opens: \(secret)", s.texts.contains(reports))
    }
    var away = sampleDisks[0]
    (away.partitions[0].format, away.partitions[0].mounts, away.partitions[0].used) = (.fat32, [], nil)
    check("a FAT32 that is not connected may have a lock under it", Stage("", [away], sampleWork([away])).find(ask) != nil)
    let plain = Stage("", [away], sampleWork([away]))
    plain.press(ask)
    answer(plain, "other")
    check("it has none: the person is not sent away to another device", plain.texts.contains(BitLocker.Problem.ordinary.words) && !plain.texts.contains(BitLocker.Problem.plain.words) && plain.find(L("Open")) != nil, "\(plain.texts)")
    var broken = sampleWork()
    broken.files = { _, _, done in done(.failure(Trouble.failed(nil)), sampleDisks) }
    let files = Stage("", sampleDisks, broken)
    files.browser.openFiles(sampleDisks[0], sampleDisks[0].partitions[0])
    check("the files cannot be opened: a password is not blamed", files.browser.page == .disk && files.texts.contains(L("The files have not been opened")) && !files.texts.contains(L("macOS cannot open this partition")), "\(files.texts)")
    (away.partitions[0].mounts, away.partitions[0].used) = (["/Volumes/x"], 5)
    check("and one that is connected has shown that it has none", Stage("", [away], sampleWork([away])).find(ask) == nil)
    for (kind, all) in [("right", sampleDisks), ("exfat", sampleDisks), ("right", [divided]), ("exfat", [divided])] {
        let s = stage(all)
        answer(s, kind)
        let here = s.texts.contains(reports) && s.find(ask) == nil
        check("unlocked: files are changed only on NTFS", here && (s.find(L("Change Files…")) != nil) == (kind == "right"))
        check("unlocked: no other format, size or name for any partition of the disk, and it is said why", s.find(L("Format Disk…"))?.isEnabled == false && [L("Rename…"), L("Format…"), L("Delete…"), L("Change Size…"), L("Create Partition…")].allSatisfy { s.find($0) == nil } && s.texts.contains(L("While a partition is unlocked, the sizes, formats and names of the partitions cannot be changed. Lock it first.")), "\([L("Rename…"), L("Change Size…"), L("Format…"), L("Delete…")].map(s.count))")
        s.press(lock)
        s.wait(0.2)
        check("a file is open there: it is said, and there is nothing to eject by mistake", s.texts.contains(L("The disk is in use, it cannot be changed yet")) && s.find(L("Try Again")) == nil)
        s.press(lock)
        s.wait(0.2)
        check("locked again", s.find(ask) != nil)
    }
}
