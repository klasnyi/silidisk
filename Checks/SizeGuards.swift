import AppKit

/// The page of the size: where it is offered, what it lets through, and that files are never at risk by a click.
func checkSizeGuards() {
    print("The size of a partition")
    let GB: Int64 = 1_000_000_000
    let disk = toResize
    let (first, second) = (disk.partitions[0], disk.partitions[1])
    func offers(_ d: Disk) -> Int { Stage("", [d], sampleWork([d])).count(L("Change Size…")) }
    func with(_ change: (inout Disk) -> Void) -> Disk {
        var d = disk
        change(&d)
        return d
    }
    check("it is offered for NTFS and exFAT", offers(disk) == 2)
    check("not on the disk of the Mac, on one that is write-protected, and on one with logical partitions", [with { $0.kind = .builtIn }, with { $0.writable = false }, with { $0.logical = true }].allSatisfy { offers($0) == 0 })
    check("not for exFAT that is not connected: its files could not be kept", offers(with { $0.partitions[1].mounts = [] }) == 1)
    check("not for NTFS on sectors of 4096 bytes", offers(with { $0.sector = 4096 }) == 1)
    check("not for a format nobody knows, and not for old FAT", offers(with { $0.partitions[0].format = nil; $0.partitions[1].format = .fat }) == 0)
    check("not where there is nothing to choose", offers(with { $0.partitions[0].used = $0.partitions[0].size; $0.partitions[1].used = 300 * GB; $0.gaps = [] }) == 0)

    check("the free place right behind it can be added, and no other", disk.most(first) == first.size && disk.most(second) > second.size && disk.most(second) <= 1000 * GB - second.start)
    func suits(_ p: Partition, _ size: Int64) -> Bool { Job.resize(p, size / Gap.step * Gap.step).suits(disk) }
    check("a size that fits", suits(first, 400 * GB) && suits(second, 450 * GB))
    check("not larger than there is place, not nothing, not the same", !suits(first, 501 * GB) && !suits(second, 600 * GB) && !suits(first, 0) && !Job.resize(first, first.size).suits(disk))
    check("only whole megabytes", !Job.resize(first, 400 * GB + 512).suits(disk))
    let smaller = Job.resize(first, 400 * GB / Gap.step * Gap.step).result(disk)
    check("the disk afterwards: the free place is there, and the partition beside is the same", smaller.partitions[0].size < first.size && smaller.partitions[1] == second && smaller.gaps.count == 2)

    // Without a copy exFAT must not get to the part of the work that empties it.
    var asked: [String] = []
    func work(_ d: Disk, _ trouble: Trouble? = nil) -> Work {
        var w = sampleWork([d])
        w.change = { _, job, stop, _, done in
            asked.append("change")
            done(trouble, [d])
        }
        w.keep = { _, _, _, _, _, _ in asked.append("keep") }
        return w
    }
    var s = Stage("", [disk], work(disk))
    s.press(L("Change Size…"), 1)
    s.type("400")
    s.press(L("Change Size"))
    check("exFAT: its files go to this Mac first", asked == ["keep"], "\(asked)")
    asked = []
    s = Stage("", [disk], work(disk))
    s.press(L("Change Size…"), 0)
    check("nothing is chosen yet: there is nothing to press", s.find(L("Change Size"))?.isEnabled == false)
    s.type("400")
    check("NTFS: not before the person has said that important files are copied", s.find(L("Change Size"))?.isEnabled == false)
    s.press(L("Important files are copied to another place"))
    check("now it can be done", s.find(L("Change Size"))?.isEnabled == true)
    s.type("100")
    check("smaller than the files: it is said so, and cannot be pressed", s.find(L("Change Size"))?.isEnabled == false && s.texts.contains(L("The size is from \(bytes(s.browser.least(first))) to \(bytes(first.size)).")), "\(s.texts)")
    s.type("abc")
    check("not a number", s.find(L("Change Size"))?.isEnabled == false)
    s.type("400")
    s.press(L("Change Size"))
    check("NTFS: the work is done on the disk itself", asked == ["change"], "\(asked)")

    asked = []
    s = Stage("", [disk], work(disk, .tooSmall(350 * GB, .snapshots)))
    s.press(L("Change Size…"), 0)
    s.type("330")
    s.press(L("Important files are copied to another place"))
    s.press(L("Change Size"))
    check("the exact size is known only now: it is said how small it may be, and why", s.texts.contains(Trouble.tooSmall(350 * GB, .snapshots).words(.resize(first, 330 * GB))), "\(s.texts)")
    s.press(L("Choose Another Size"))
    s.type("345")
    check("and the page knows it from now on", s.texts.contains(L("The size is from \(bytes(350 * GB)) to \(bytes(first.size)).")), "\(s.texts)")

    let full = with { $0.entries = 4 }
    s = Stage("", [full], work(full))
    s.press(L("Change Size…"), 0)
    s.type("400")
    check("four partitions on MBR: it is said beforehand that there can be no new one", s.texts.contains(L("There can be no new partition in the free place: the table of this disk takes four at most.")))
    s.type("499.9")
    check("too little is set free: it is said beforehand", s.texts.contains(L("The free place will be too small for a partition: the app shows them from \(bytes(Gap.least)).")), "\(s.texts)")

    // macOS tells of its own formats, and it takes a moment.
    let mine = with { d in
        d.table = .gpt
        d.partitions[1].format = .apfs
        d.partitions[1].container = "disk99"
    }
    var mac = work(mine)
    var answer: ((Int64?) -> Void)?
    mac.least = { _, done in answer = done }
    s = Stage("", [mine], mac)
    s.press(L("Change Size…"), 1)
    s.type("310")
    answer?(200 * GB)
    s.wait(0.1)
    check("APFS: how small it may be is told by macOS, and the size typed meanwhile stays", s.texts.contains { $0.contains(bytes(s.browser.least(second, 220 * GB))) } && s.all(NameField.self)[0].stringValue.hasPrefix("310"), "\(s.texts)")
}
