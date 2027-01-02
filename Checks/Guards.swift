import AppKit

var red = 0
/// `quiet`: asked many times, so only a failure is printed.
func check(_ what: String, _ good: Bool, _ got: String = "", quiet: Bool = false) {
    if quiet, good { return }
    print(good ? "  ok    " : "  ERROR ", what, good ? "" : got)
    if !good { red += 1 }
}

/// Every condition of erasing, on invented disks. Nothing real can be touched: all four tools are replaced here.
func checkGuards() {
    let stick = Disk(
        id: 7, bsd: "disk77", kind: .stick, model: "Vela", serial: "A1", size: 64_000_000_000,
        partitions: [Partition(label: "OLD", size: 63_999_000_000, used: 5, format: .fat32, bsd: "disk77s1")])
    func with(_ change: (inout Disk) -> Void) -> Disk {
        var d = stick
        change(&d)
        return d
    }
    var done: [String] = []
    var waits = 0
    /// `found` is what the system answers: one list for each question, the last one stays.
    func attempt(
        _ found: [[Disk]], _ p: Purpose = .both, _ name: String = "KINO", _ d: Disk? = nil, password: Bool = true, diskutil: Trouble? = nil,
        late: Trouble? = nil, seen: Bool = true, times: Int = .max
    ) -> Trouble? {
        var answers = found
        var refusals = times
        (done, waits) = ([], 0)
        var made = false  // NTFS: the system sees it afterwards
        let tools = Tools(
            disks: {
                var now = answers.count > 1 ? answers.removeFirst() : answers[0]
                if made, !now.isEmpty { now[0].partitions[0].format = .ntfs }
                return now
            },
            diskutil: { a, line in
                done.append(a.joined(separator: " "))
                if let diskutil, a[0] == "eraseDisk", refusals > 0 {
                    refusals -= 1
                    throw diskutil
                }
                if let late, a[0] == "eraseDisk" {
                    line("Creating the partition map")
                    throw late
                }
                if a[0] == "mount" { throw Trouble.failed(nil) }  // the person can still connect it
            },
            open: {
                done.append("open " + $0)
                if password { return Foundation.open("/dev/null", O_RDWR) }
                throw Trouble.password
            },
            ntfs: { _, at, size, _, n in
                done.append("ntfs \(at) \(size) \(n)")
                made = seen
            }, wait: { waits += 1 })
        do {
            try performInChecks(.erase(p, name), d ?? stick, tools: tools, images: false)
            return nil
        } catch { return error as? Trouble }
    }
    func refused(_ what: String, _ now: [Disk], _ why: Trouble, _ p: Purpose = .both, _ name: String = "KINO", _ d: Disk = stick) {
        let got = attempt([now], p, name, d)
        check(what, got == why && done.isEmpty, "\(String(describing: got)), done: \(done)")
    }

    print("What is allowed")
    check("exFAT", attempt([[stick]]) == nil && done == ["eraseDisk ExFAT KINO MBR disk77"], "\(done)")
    check(
        "FAT32, the name in capital letters", attempt([[stick]], .tv, "kino") == nil && done == ["eraseDisk MS-DOS FAT32 KINO MBR disk77"],
        "\(done)")
    check("APFS", attempt([[stick]], .mac) == nil && done == ["eraseDisk APFS KINO GPT disk77"], "\(done)")
    check(
        "NTFS",
        attempt([[stick]], .windows, "Кино") == nil
            && done == [
                "eraseDisk ExFAT Кино MBR disk77", "unmount force disk77s1", "open /dev/rdisk77s1", "ntfs 0 63999000000 Кино", "mount disk77s1",
            ], "\(done)")
    let two = with { $0.size = 512 << 32 }
    let three = with { $0.size = 3_000_000_000_000 }
    check("2 TB: MBR", attempt([[two]], .both, "KINO", two) == nil && done[0].contains(" MBR "), "\(done)")
    check("3 TB: GPT", attempt([[three]], .both, "KINO", three) == nil && done[0].contains(" GPT "), "\(done)")
    check(
        "the number of the disk has changed, the disk is the same: the new number is erased",
        attempt([[with { $0.bsd = "disk5" }]]) == nil && done == ["eraseDisk ExFAT KINO MBR disk5"], "\(done)")

    print("What is refused before anything is touched")
    refused("no such disk", [], .gone)
    refused("connected again, another record in IOKit", [with { $0.id = 8 }], .gone)
    refused("another serial number", [with { $0.serial = "A2" }], .changed)
    refused("another size", [with { $0.size += 512 }], .changed)
    refused("the built-in disk", [with { $0.kind = .builtIn }], .locked)
    refused("the disk macOS has started from", [with { $0.running = true }], .locked)
    refused("an image of a disk", [with { $0.image = true }], .image)
    for bsd in ["disk77s1", "/Volumes/OLD", "//server/share", ""] {
        refused("not a whole disk: «\(bsd)»", [with { $0.bsd = bsd }], .notWhole)
    }
    refused("a part of a RAID set", [with { $0.partitions[0].format = .raid }], .locked)
    refused("write-protected", [with { $0.writable = false }], .readOnly)
    refused("FAT32 on 3 TB", [three], .unsuitable, .tv, "KINO", three)
    let tiny = with { $0.size = 32 << 20 }
    refused("FAT32 on a card of 32 MB", [tiny], .unsuitable, .tv, "KINO", tiny)
    let big = with { $0.sector = 4096 }
    refused("NTFS on sectors of 4096 bytes", [big], .unsuitable, .windows, "KINO", big)
    refused("a name FAT32 does not take", [stick], .unsuitable, .tv, "КИНО")

    print("The number of a disk that has gone")
    for (what, lower, fails) in [("it is the lowest free one", 0, 0), ("ten lower ones are free", 10, 0), ("many are", 70, 0), ("macOS refuses at first", 3, 20)] {
        var (made, refusals) = (0, fails)
        let all = take(isFree: { made <= lower }) {
            if made == lower, refusals > 0 {
                refusals -= 1
                return nil
            }
            made += 1
            return Decoy(name: "", node: "")
        }
        check("\(what): it is taken", made == lower + 1 && all.count == made)
    }
    check("macOS makes no such disks: the work does not wait for ever", take(isFree: { true }) { nil }.isEmpty)

    print("What goes wrong on the way")
    func asked() -> Int { done.count { $0.hasPrefix("eraseDisk") } }
    check("macOS itself holds the disk for a moment: it is asked again", attempt([[stick]], diskutil: .failed(-69877), times: 9) == nil && asked() == 10 && waits == 90, "\(done) \(waits)")
    check("a program that is gone already held it: it is asked again", attempt([[stick]], diskutil: .busy([99_999_999]), times: 1) == nil && asked() == 2, "\(done)")
    check("an app of the person holds it: that is said at once", attempt([[stick]], diskutil: .busy([1]), times: 1) == .busy([1]) && asked() == 1, "\(done)")
    check(
        "another disk in its place while macOS was asked again: nothing is touched",
        attempt([[stick], [stick], [with { $0.serial = "A2" }]], diskutil: .failed(-69877), times: 1) == .changed && asked() == 1, "\(done)")
    let open = with { $0.partitions[0].mounts = ["/Volumes/OLD"] }
    for (what, now) in [("while macOS was asked again", [[stick], [stick], [open]]), ("while diskutil was refusing", [[stick], [open]])] {
        check(
            "connected \(what): its files stay",
            attempt(now, diskutil: .failed(-69877), times: 1) == .busy([]) && asked() == 1 && done.last == "mountDisk disk77", "\(done)")
    }
    for (what, now) in [
        ("divided", with { $0.partitions.append(Partition(label: "NEW", size: 1, used: nil, format: nil, start: 63_999_500_000)) }),
        ("another table", with { $0.table = .gpt }), ("one more hidden partition", with { $0.entries += 1 }),
        ("a volume that is not shown is connected", with { $0.partitions[0].mounted = ["/Volumes/Data"] }),
    ] {
        check(
            "\(what) while macOS was asked again: it is not erased", attempt([[stick], [stick], [now]], diskutil: .failed(-69877), times: 1) == .busy([]) && asked() == 1,
            "\(done)")
    }
    let moved = with { $0.bsd = "disk5" }
    check(
        "another number of the disk while macOS was asked again: the new one is erased",
        attempt([[stick], [stick], [moved]], diskutil: .failed(-69877), times: 1) == nil && done.last == "eraseDisk ExFAT KINO MBR disk5", "\(done)")
    check(
        "in use: the disk is as it was, its partitions are opened again",
        attempt([[stick]], diskutil: .busy([1])) == .busy([1]) && done.last == "mountDisk disk77", "\(done)")
    check(
        "another program keeps the disk itself open: it is in use, its partitions are opened again",
        attempt([[stick]], diskutil: .failed(-69877)) == .busy([]) && asked() == 11 && done.last == "mountDisk disk77", "\(done)")
    for early in [-69760, nil] {
        check(
            "another failure, though the partition table has not been reached: nothing is promised (\(early.map(String.init) ?? "no number"))",
            attempt([[stick]], diskutil: .failed(early)) == .failed(early) && asked() == 1, "\(done)")
    }
    for late in [Trouble.busy([1]), .readOnly, .failed(-69877)] {
        let got = attempt([[stick]], late: late)
        check(
            "a failure after the partition table is written: the person is not told that nothing has been erased (\(late))",
            got.map { if case .failed = $0 { true } else { false } } == true && asked() == 1, "\(String(describing: got)) \(done)")
    }
    check(
        "NTFS that macOS does not see is not called ready", attempt([[stick]], .windows, seen: false) == .ntfs("macOS does not see it"),
        "\(done)")
    check("taken out while diskutil works", attempt([[stick], []], diskutil: .failed(-69877)) == .lost)
    check(
        "no password: nothing is written, the disk is opened again",
        attempt([[stick]], .windows, "Фильмы и сериалы", password: false) == .password && !done.contains { $0.hasPrefix("ntfs") }
            && done.first == "eraseDisk ExFAT \(L("New Volume")) MBR disk77" && done.last == "mountDisk disk77", "\(done)")
    for (what, now) in [
        ("taken out", []), ("replaced", [with { $0.serial = "A2" }]), ("connected", [with { $0.partitions[0].mounts = ["/Volumes/OLD"] }]),
    ] {
        let got = attempt([[stick], [stick], now], .windows)
        check(
            "\(what) while the window with the password is open: nothing is written",
            got != nil && done.contains("open /dev/rdisk77s1") && !done.contains { $0.hasPrefix("ntfs") },
            "\(String(describing: got)), \(done)")
        check(
            "\(what): the person is not told that nothing has been erased", got.map { ![.gone, .changed].contains($0) } == true,
            "\(String(describing: got))")
    }

    print("What the person sees")
    let s = Stage()
    let unknown = L("Unrecognized format. There may be files on the disk")
    s.pick(mac)
    check("the built-in disk: no buttons to erase or eject", s.menus.isEmpty && s.find(L("Eject")) == nil && s.count(L("Open")) == 1, "\(s.menus.map(\.title))")
    s.pick(unnamed)
    check("an unknown format is called so", s.texts.contains(unknown), "\(s.texts)")
    check("an unknown format: nobody is told that its files can stay", s.count(L("Change Format…")) == 0)
    s.press(L("Erase All Files…"))
    s.press(L("Next"))
    check("an unknown format before erasing", s.texts.contains(unknown + "."), "\(s.texts)")
    s.pick(movies)
    s.press(L("Change Format…"))
    s.press("FAT32")
    let name = s.all(NameField.self)[0]
    check("the name does not suit FAT32: it is changed for the person, and it is said", name.stringValue == (russian ? "KINO" : movies) && s.texts.contains(L("The name has been changed to “\("KINO")”: FAT32 allows only Latin letters and digits.")) == russian && s.find(L("Next"))?.isEnabled == true, "\(s.texts)")
    s.press("exFAT")
    check("another format after that: the old name is back", name.stringValue == movies)
    s.press("FAT32")
    s.type("КИНО")
    check("a wrong name that was typed closes the way at once, and stays as it was typed", s.find(L("Next"))?.isEnabled == false && name.stringValue == "КИНО" && s.texts.contains(L("In FAT32, a name can contain only Latin letters and digits, for example MOVIES.")))
    s.type("KINO")
    s.press(L("Next"))
    let bars = s.all(DiskBar.self).map { $0.accessibilityLabel() ?? "" }
    check(
        "now and after",
        bars.count == 2 && bars[0].contains("exFAT") && bars[0].contains(movies) && bars[1].contains("FAT32") && bars[1].contains("KINO"),
        "\(bars)")
    for (p, typed) in [(Purpose.both, ""), (.tv, "  "), (.windows, "")] {
        let empty = Stage()
        empty.press(L("Change Format…"))
        empty.press(p.format.name)
        empty.type(typed)
        check("no name is typed, \(p.format.name): the way is open", empty.find(L("Next"))?.isEnabled == true && !empty.texts.contains(L("Enter a name.")), "\(empty.texts)")
        guard empty.find(L("Next"))?.isEnabled == true else { continue }
        empty.press(L("Next"))
        let after = empty.all(DiskBar.self).last?.accessibilityLabel() ?? ""
        check("no name is typed, \(p.format.name): it is said before erasing how the disk will be called", after.contains(p.anyName), after)
    }
    let erase = { s.find(L("Erase Disk"))! }
    let agree = agreement(movies)
    check("no tick — no erasing, and never by Return", !erase().isEnabled && erase().keyEquivalent.isEmpty)
    s.press(agree)
    check("the tick opens the button", erase().isEnabled)
    s.press(agree)
    check("the tick is taken off", !erase().isEnabled)
    s.press(agree)
    var changed = sampleDisks
    changed[0].partitions[0].label = "NEW"
    s.browser.update(changed)
    s.wait(0.1)
    check(
        "the disk has changed: the page is new, without the tick",
        !erase().isEnabled && s.all(DiskBar.self)[0].accessibilityLabel()!.contains("NEW"))
    changed.removeFirst()
    s.browser.update(changed)
    s.wait(0.1)
    check("the disk has gone: the page is closed", s.find(L("Erase Disk")) == nil)
    var work = sampleWork()
    work.eject = { _, done in done(.busy([]), []) }
    let pulled = Stage("", sampleDisks, work)
    pulled.press(L("Eject"))
    check(
        "taken out without waiting: the window does not say that all is well",
        !pulled.texts.contains(L("The disk “\(movies)” can be disconnected")), "\(pulled.texts)")

    func consent(_ s: Stage, _ update: [Disk], _ name: String) -> [String] {
        s.browser.update(update)
        s.wait(0.1)
        s.press(L("Done"))
        s.press(L("Erase Whole Disk…"))
        s.press(L("Next"))
        return s.texts
    }
    func formatted(_ work: Work = sampleWork()) -> Stage {
        let s = Stage("", sampleDisks, work)
        s.press(L("Change Format…"))
        s.type("KINO")
        s.press(L("Next"))
        s.press(agreement(movies))
        s.press(L("Erase Disk"))
        s.wait(1)
        return s
    }
    var later = sampleDisks
    later[0].partitions = [
        Partition(label: "PHOTOS", size: 32_000_000_000, used: 30_000_000_000, format: .exFAT, start: Gap.step),
        Partition(label: "WORK", size: 31_900_000_000, used: 20_000_000_000, format: .exFAT, start: 32_001_048_576),
    ]
    let after = formatted()
    let said = consent(after, later, "PHOTOS")
    check(
        "files copied after formatting are seen before the next erasing",
        said.contains { $0.contains("PHOTOS") } && said.contains { $0.contains("WORK") }, "\(said)")
    check("a disk with several partitions: the person agrees to lose the files of each of them, not only of the first", after.find(L("I understand that all files on the partitions \("\(L("“\("PHOTOS")”")), \(L("“\("WORK")”"))") will be deleted")) != nil, "\(after.all(ActionButton.self).map(\.title))")
    let out = formatted()
    out.browser.update(Array(sampleDisks.dropFirst()))
    out.wait(0.1)
    out.press(L("Done"))
    check("taken out after formatting: its page is not shown", !out.texts.contains("KINO"), "\(out.texts)")
    var refusing = sampleWork()
    refusing.change = { _, _, _, _, done in done(.password, sampleDisks) }
    let repeated = formatted(refusing)
    repeated.browser.update(later)
    repeated.wait(0.1)
    repeated.press(L("Repeat"))
    check("repeated: the same is asked once more, and not begun", repeated.find(L("Erase Disk"))?.isEnabled == false)
    check(
        "files copied after a failure are seen when it is repeated",
        repeated.texts.contains { $0.contains("PHOTOS") } && repeated.texts.contains { $0.contains("WORK") }, "\(repeated.texts)")
    var raid = sampleDisks
    raid[0].partitions[0].format = .raid
    raid[0].partitions[0].used = nil
    let shared = Stage("", raid)
    check(
        "a part of a RAID set: no way to erase it",
        shared.menus.isEmpty && shared.find(L("Open")) == nil && shared.texts.contains(Format.raid.note), "\(shared.texts)")
    var vanished = sampleWork()
    vanished.change = { _, _, _, _, done in done(nil, []) }
    check(
        "the disk is not found after the work: the window does not say it is ready",
        !formatted(vanished).texts.contains { $0.contains(L("The disk “\(movies)” is ready to use")) })
    let fuller = Stage()
    fuller.press(L("Erase All Files…"))
    fuller.press(agreement(movies))
    var full = sampleDisks
    full[0].partitions[0].used = 60_000_000_000
    fuller.browser.update(full)
    fuller.wait(0.1)
    check(
        "more files on the disk: the page is new, without the tick",
        fuller.find(L("Erase Disk"))?.isEnabled == false && fuller.texts.contains { $0.contains(bytes(60_000_000_000)) }, "\(fuller.texts)")
    var stuck = sampleWork()
    stuck.eject = { d, done in done(.failed(-69877), sampleDisks) }
    let held = Stage("", sampleDisks, stuck)
    held.press(L("Eject"))
    check(
        "not ejected for an unknown reason: the window does not say the disk is in use",
        !held.texts.contains(L("The disk couldn’t be ejected because it’s in use")), "\(held.texts)")

    print("The strip with partitions")
    for (sizes, room) in [([700, 300], 590.0), ([1000, 1, 1, 1, 1, 1, 500], 590), ([1, 1, 1, 1, 1, 1, 1, 1, 1, 9], 590)]
        as [([Double], Double)]
    {
        let w = DiskBar.widths(sizes, room)
        check(
            "\(sizes.count) partitions", abs(w.reduce(0, +) - room) < 0.01 && w.min()! >= min(84, room / Double(sizes.count)) - 0.01, "\(w)"
        )
    }
}
