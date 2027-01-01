"""Takes the protections out of a copy of the code one by one: the check of each must turn red. `guards` has no access to real disks, `real` only reads them.
Run: ./build.sh guards [words]: with words, only those whose check has one of them in its name: 'words|other words'."""
import concurrent.futures as cf, glob, os, re, shutil, socket, subprocess as sp, sys, tempfile, threading, time
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE, HEADER = os.environ['SILIDISK_LIBRARY'], os.environ['SILIDISK_HEADER']
E, B, R, P, C, J, T, D, F, K, A, W, N, V, S, Q, H, Y, Z, O, G, X, U, I, L = (f'Sources/{n}.swift' for n in ('Eraser', 'Browser', 'Reader', 'Pages', 'Changer', 'Job', 'Table', 'Disk', 'Files', 'Keeper', 'Kept', 'KeepPages', 'NTFS', 'Views', 'System', 'Returner', 'Watch', 'Carrier', 'Shelf', 'OpenFiles', 'FilesPage', 'Places', 'FilesTable', 'Resizer', 'SizePage'))
CASES = [ # file, what is there, what instead, the check that must notice
    (B, '(format == .ntfs || p.isOpened)', 'format == .ntfs', 'unlocked: files can be changed, whatever the format is'),
    (E, 't.disks().first(where: { $0.id == d.id }) else { throw Trouble.gone }', 't.disks().first(where: { $0.bsd == d.bsd }) else { throw Trouble.gone }', 'connected again, another record in IOKit'),
    (E, '    guard now.serial == d.serial else { throw Trouble.changed }\n', '', 'another serial number'),
    (E, '    guard now.size == d.size else { throw Trouble.changed }\n', '', 'another size'),
    (E, '    guard now.kind != .builtIn else { throw Trouble.locked }\n', '', 'the built-in disk'),
    (E, '    guard !now.running else { throw Trouble.locked }\n', '', 'the disk macOS has started from'),
    (E, '    guard !now.image || images else { throw Trouble.image }\n', '', 'an image of a disk'),
    (E, 'guard now.bsd.wholeMatch(of: #/disk[0-9]+/#) != nil else { throw Trouble.notWhole }', '', 'not a whole disk: «//server/share»'),
    (E, '    guard now.writable else { throw Trouble.readOnly }\n', '', 'write-protected'),
    (E, 'guard p.problem(now) == nil, ', 'guard ', 'FAT32 on 3 TB'),
    (E, 'p.problem(now) == nil, p.nameProblem(name) == nil', 'p.problem(now) == nil', 'a name FAT32 does not take'),
    (E, '"GPT" : "MBR", now.bsd]', '"GPT" : "MBR", d.bsd]', 'the number of the disk has changed, the disk is the same: the new number is erased'),
    (E, '        let still = try partition().1\n        guard still.bsd == part.bsd, still.size == part.size, still.mounts.isEmpty else { throw Trouble.changed }\n', '', 'replaced while the window with the password is open: nothing is written'),
    (E, 'default: throw Trouble.ntfs("\\(error)")', 'default: throw error', 'replaced: the person is not told that nothing has been erased'),
    (P, 'return L("The format is not recognised, there may be files on the disk.")', 'return L("An empty disk. \\("")")', 'an unknown format before erasing'),
    (B, 'label(L("The format is not recognised, there may be files on the disk"), 13, .semibold)', 'label(L("An empty disk. \\("")"), 13, .semibold)', 'an unknown format is called so'),
    (P, 'L("Now"), d.pieces,', 'L("Now"), result.pieces,', 'now and after'),
    (B, '        if d.locked {', '        if false {', 'the built-in disk: no buttons to erase or eject'),
    (P, '            go.isEnabled = false\n', '', 'no tick — no erasing, and never by Return'),
    (E, '    guard !now.raid else { throw Trouble.locked }\n', '', 'a part of a RAID set'),
    (E, ', still.mounts.isEmpty', '', 'connected while the window with the password is open'),
    (P, 'guard let d = disks.first(where: { $0.id == asked.id }) else { return self.start() }', 'let d = asked', 'files copied after a failure are seen'),
    (E, '        if begun {', '        if false {', 'a failure after the partition table is written'),
    (E, 'error as? Trouble == .failed(-69877) ? Trouble.busy([]) : error', 'error', 'another program keeps the disk itself open'),
    (E, 'pids.allSatisfy(isBrief), tries > 0', 'false', 'macOS itself holds the disk for a moment'),
    (E, 'pids.allSatisfy(isBrief), tries > 0', 'pids.count < 99, tries > 0', 'an app of the person holds it: that is said at once'),
    (E, 'let again = try verified(d, t, images)', 'let again = t.disks()[0]', 'another disk in its place while macOS was asked again'),
    (E, 'if again.isUntouched(since: left) {', 'if true {', 'connected while macOS was asked again'),
    (E, ', left.isUntouched(since: now) {', ' {', 'connected while diskutil was refusing'),
    (E, 'return places == before.places && ', 'return ', 'divided while macOS was asked again'),
    (E, ' && table == before.table', '', 'another table while macOS was asked again'),
    (E, ' && entries == before.entries && open(self)', ' && open(self)', 'one more hidden partition while macOS was asked again'),
    (E, '$0.mounts + $0.mounted', '$0.mounts', 'a volume that is not shown is connected while macOS was asked again'),
    (E, '                    now = again\n', '', 'another number of the disk while macOS was asked again'),
    (E, 'for _ in 0..<10 { t.wait() }\n                let again', 'let again', 'macOS itself holds the disk for a moment'),
    (E, 'error as? Trouble == .failed(-69877) ? Trouble.busy([]) : error', '{ if case Trouble.failed = error { Trouble.busy([]) } else { error } }()', 'another failure, though the partition table has not been reached'),
    (B, 'guard let d = disks.first(where: { $0.id == old.id }) else { return start() }', 'let d = old', 'taken out after formatting: its page is not shown'),
    (P, 'return showFailed(old, job, trouble ?? .lost)', 'if let trouble { showFailed(old, job, trouble) } else { showDone(old, job, before: old, kept: kept) }; return', 'the disk is not found after the work'),
    (R, '"/dev/" + $0.bsd == root', '"/dev/" + $0.bsd == "/"', 'the disk macOS works from is locked'),
    (R, 'whole.yes(kDADiskDescriptionDeviceInternalKey) != false', 'whole.yes(kDADiskDescriptionDeviceInternalKey) == nil', 'the disk macOS works from is locked'),
    (B, 'page == .consent, now.partitions != shown?.partitions || now.gaps != shown?.gaps', 'page == .consent, false', 'the disk has changed: the page is new, without the tick'),
    (P, '.isEmpty ? chosen.anyName : field.stringValue', '.isEmpty ? field.stringValue : field.stringValue', 'did not come to the end'),
    (D, 'self == .tv ? "NEW VOLUME" : L("New Volume")', 'L("New Volume")', 'no name is typed, FAT32: the way is open'),
    (D, '        if size == nil, self == .tv || self == .mac, d.size < 36 << 20 { return L("The disk is too small for this.") }\n', '', 'FAT32 on a card of 32 MB'),
    (W, '        go.bezelColor = .controlAccentColor\n', '        _ = primary(go)\n', 'this page is not agreed to by Return'),
    (V, 'Int64(max(0, min($0, 1e6)) * 1e9)', 'Int64(min($0, 1e6) * 1e9)', 'did not come to the end'),
    (W, 'if error == nil, here == nil { return showBack(nil, L("Every one of them has been checked.")) }', '', 'taken out when all files were back and checked'),
    (H, 'failures < 50', 'failures < 5', 'macOS refuses at first: it is taken'),
    # Partitions
    (C, 'now.places == d.places, now.table', 'now.table', 'one more partition'),
    (C, 'now.entries == d.entries, let job', 'let job', 'one more partition, a hidden one'),
    (C, 'now.table == d.table, ', '', 'another table'),
    (C, '    guard job.suits(now) else { throw Trouble.unsuitable }\n', '', 'APFS on one partition of MBR'),
    (D, 'if self == .mac, size != nil, d.table == .mbr {', 'if false {', 'APFS on one partition of MBR'),
    (J, 'if table == .mbr, entries > 3 {', 'if false {', 'a fifth partition on MBR'),
    (J, 'if table == .gpt, g.after.isEmpty, entries > 0 {', 'if false {', 'GPT, before the first partition'),
    (D, 'table != .none && !logical', 'table != .none', 'a disk with logical partitions: deleting'),
    (J, 'size <= g.size && ', '', 'larger than the free place'),
    (J, '$0.start == p.start && $0.size == p.size } }', '$0.bsd == p.bsd } }', 'the partition is found by where it lies'),
    (C, 'let p = try release(old, now, t, images, said)\n            said(L("Changing the partition table"))', 'let p = old\n            said(L("Changing the partition table"))', 'deleted: closed first, without force'),
    (C, 'p.container.isEmpty ? ["unmount", p.bsd]', 'p.container.isEmpty ? ["unmount", "force", p.bsd]', 'deleted: closed first, without force'),
    (C, '    guard now.places == d.places, now.entries == d.entries,\n        let same = now.partitions.first(where: { $0.start == p.start && $0.size == p.size && $0.mounted.isEmpty })\n    else { throw Trouble.changed }\n    return same\n', '    return p\n', 'connected again while the partition was being closed'),
    (C, ' && $0.mounted.isEmpty })\n    else', ' })\n    else', 'connected again while the partition was being closed'),
    (C, 'if !p.mounted.isEmpty || !p.container.isEmpty {', 'if !p.mounted.isEmpty {', 'APFS with nothing connected that we show'),
    (C, '    guard t.known.mustRead(d) else { return }\n', '    guard false else { return }\n', 'free space on MBR: the table is read first'),
    (C, '    try t.read(fd, d)\n', '', 'something hidden in the table'),
    (C, '(d.table == .gpt || t.known.has(d))', 'true', 'an empty MBR the app has not seen before'),
    (C, '        guard hidden(after) >= hidden(before) else { return false }\n', '', 'a hidden partition is gone'),
    (C, '        begin()\n        do { try t.label', '        do { try t.label', 'the engine has begun to rename and failed'),
    (P, 'showConsent(now, job().on(now) ?? job())', 'showConsent(now, job())', 'files put on the partition while its new format was being chosen'),
    (J, 'p.problem(d, part: d.room(x).0)', 'p.problem(d, part: x.size)', 'over 2 TB'),
    (D, 'size < Self.least', 'false', 'FAT32 on a partition that is too small'),
    (E, 'if job.isNew {', 'if false {', 'it is not said that files have been erased'),
    (T, 'line(i).type == 0 && line(i).size == 0', 'line(i).type == 0', 'a line of type 0 with a size'),
    (T, 'line(i).type == 0 && line(i).size == 0', 'sector[Self.place(i)..<Self.place(i + 1)].allSatisfy { $0 == 0 }', 'a line with neither type nor size is free'),
    (C, 'if job.lost != nil || job.isNew || job.isSize { t.known.add(after) }', 't.known.add(after)', 'renamed: the table has not been read'),
    (C, '        if begun { t.known.forget(d) }\n', '', 'diskutil failed on the way: the table is not known'),
    (T, 'records: d.partitions.map(\\.id)', 'records: []', 'somebody has written to the table'),
    (C, '            _ = try verified(d, t, images)\n            said(L("Changing', '            said(L("Changing', 'another disk while the window with the password is open: the table is not touched'),
    (C, 'let same = (job.isNew || job.isSize && job.purpose == .mac) && now.table == .gpt && ', 'let same = ', 'it is not said that nothing has changed'),
    (C, 'if job.isDone(now, after) {', 'if true {', 'afterwards: it is not called done'),
    (C, '        case Trouble.password where !begun || same: throw Trouble.noAccess\n', '', 'no password for the table'),
    (T, 'lines.count == d.entries && ', '', 'one more partition in the table: not touched'),
    (T, 'd.partitions.allSatisfy { lines.contains([$0.start, $0.size]) }', 'true', 'a partition is not in the table: not touched'),
    (T, '$0.isOdd || $0.start < start + size && start < $0.start + $0.size', '$0.isOdd', 'over a partition'),
    (T, '[0, 0x05, 0x0F, 0x85, 0xEE]', '[0, 0xEE]', 'an extended partition'),
    (T, '[0, 0x05, 0x0F, 0x85, 0xEE]', '[0, 0x05, 0x0F, 0x85]', 'the table that guards a GPT'),
    (D, '(free, last) = (p.start + p.size, p.bsd)', '(free, last) = (p.start, p.bsd)', 'between and after, a hidden partition counts'),
    (P, 'title = L("Delete the partition “\\(x.name)”?")', 'title = L("Delete the partition “\\(d.name)”?")', 'deleting: the partition is named'),
    (P, 'held.partitions.removeAll { $0.start != place }', '_ = place', 'in use: only those who hold this partition are looked for'),
    (B, 'guard let job = consent?.on(now) else { return showDisk(now) }', 'guard let job = consent else { return showDisk(now) }', 'more files on it: the page is new'),
    (D, '!locked && !raid && writable && table', 'table', 'the disk of the Mac: no way to change it'),
    # Pages about files that are kept
    (W, 'if let p = place(d) { return (L("Format…"), .partition(p), nil) }', 'if place(d) != nil { return (L("Format Disk…"), .disk, nil) }', 'only it is formatted, never the whole disk'),
    (W, ' && problem != .notFormatted', '', 'NTFS with nothing on it'),
    (W, 'way == nil\n', 'false\n', 'did not come to the end'),
    (W, 'job.place == nil ? L("Not', 'false ? L("Not', 'a computer will not start from it any more'),
    (W, 'job.place == nil ? L("Not', 'true ? L("Not', 'nothing is said of starting'),
    (W, 'if case .files(let some, let count) = problem, homes.count == 1 {', 'if case .files(let some, let count) = problem, count < 0 {', 'some files are not back'),
    (W, '.gap($0), d.problem($0))', '.gap($0), nil)', 'a place where macOS makes no partition'),
    (W, 'guard k.isReadable else {', 'guard true else {', 'the note cannot be read: the files are spoken of'),
    (W, 'let reads = Known.shared.mustRead(d)', 'let reads = false', 'a place before the partition that macOS does not explain'),
    (W, 'guard waiting.contains(where: { $0.folder == k.folder }) else { return start() }', '', 'thrown away in Finder meanwhile'),
    (W, 'title, words + " " + L("Nothing on the disk has changed.")', 'title, words', 'and that nothing has changed'),
    (B, 'about(new) == about(old) ? problem : nil', 'nil', 'an event of the disk does not take the reason away'),
    (B, 'about(new) == about(old) ? problem : nil', 'problem', 'it is not said of another disk'),
    (A, 'covers($0.start, $0.size) } }', '$0.start == start } }', 'made anew from'),
    # The page of files
    (G, 'go.isEnabled = count != nil', 'go.keyEquivalent = "\\r"', 'not deleted by Return'),
    (G, 'let may = files.onlyRead == nil && look.whole', 'let may = look.whole', 'only for reading, notClosed'),
    (G, 'let may = files.onlyRead == nil && look.whole', 'let may = files.onlyRead == nil', 'a damaged folder: it is said that not all is shown'),
    (G, 'guard files.onlyRead == nil, look.whole, !selected.isEmpty, carrier == nil else { return }', 'guard !selected.isEmpty else { return }', 'nor by the keys'),
    (G, 'if files.onlyRead == nil { table.registerForDraggedTypes([.fileURL]) } else { table.unregisterDraggedTypes() }', 'table.registerForDraggedTypes([.fileURL])', 'only for reading, asleep'),
    (G, 'guard carrier == nil else { return waiting.append((errand, title, done)) }', '', 'one after another'),
    (O, '            guard filesPage?.carrier != nil else { return close() }\n', '', 'quit from the list'),
    (O, 'yes in yes ? close() : reply(false) }', 'yes in close() }', 'and the work goes on if the person wants so'),
    (O, 'guard filesPage != nil || !busy else { return .terminateCancel }', 'if true { return busy ? .terminateCancel : .terminateNow }', 'quit from the list'),
    (B, 'filesPage == nil ? showDisk(d) : closeFiles(then: { [unowned self] in showDisk(d) })', 'showDisk(d)', 'another disk is chosen'),
    (B, 'changes = !d.locked && d.writable && (format == .ntfs || p.isOpened)', 'changes = true', 'only NTFS that can be written to'),
    (G, 'guard browser.filesPage === self, carrier == nil, mine == reading else { return }', 'guard browser.filesPage === self else { return }', 'the list that comes late does not hide the work'),
    (G, 'func readAgain() { if case .told = panel { read(panel) } else { read() } }', 'func readAgain() { read() }', 'and it is still said when the Mac wakes up'),
    (G, '                pressed?.isEnabled = false\n', '', 'pressed twice, it is done once'),
    (G, 'rest.forEach { $0.2(error ?? KeepTrouble.stopped) }', '', 'one fails: the others are not begun'),
    (O, 'guard let page = filesPage else { return letGo() }', 'guard let page = filesPage else { return }', 'the disk is gone before the answer'),
    (U, 'fileNameForType _: String) -> String { (p.userInfo as! Thing).name }', 'fileNameForType _: String) -> String { shown((p.userInfo as! Thing).name) }', 'Finder is given a name with «:»'),
    (U, 'done(error == nil && access(url.path, F_OK) == 0 ? nil : CocoaError(.userCancelled))', 'done(error)', 'a file that has not come is not promised as done'),
    (G, 'unread = done == nil ? nil : told', 'unread = nil', 'the trouble with the first is not hidden by the second'),
    (O, 'guard let told else { return start() }', 'guard false, let told else { return start() }', 'it is still said'),
    (O, '        page.stopReading()\n', '', '«Done» while a folder is read'),
    (G, 'names.contains(look.things[$0].name)', 'Set(select.map(sameName)).contains(sameName(look.things[$0].name))', 'one was chosen, and one is chosen'),
    (G, 'if !asks { _ = browser.primary(done) }', '_ = browser.primary(done)', 'nor does Return leave the page'),
    (G, '(way, look, files.onlyRead) = (new, l, l.onlyRead)', '(way, look) = (new, l)', 'after sleep the disk may have become one'),
    (O, 'if error != nil, let here {', 'if false, let here {', 'quit, but the disk is not closed'),
    (O, '                return stays()\n', '                return then?() ?? ()\n', 'quit, but the disk is not closed'),
    (G, 'inside.isEmpty ? "" :', 'true ? "" :', 'in which folder the name is taken'),
    (O, '            view.window?.makeKeyAndOrderFront(nil)  // it may have been closed, and there it is said\n', '', 'and its window is there to say it'),
    (W, 'if case Trouble.odd = error ?? Trouble.gone, job.place == nil {', 'if false {', 'something hidden, the whole disk'),
    (B, 'format == .ntfs && !changes ?', 'false ?', 'nobody is told there that files can be added'),
    (B, 'changes = !d.locked && d.writable && (format', 'changes = !d.locked && (format', 'NTFS on a disk with a switch'),
    (L, '(![.exFAT, .fat32].contains(p.format) || p.canKeep)', 'true', 'not for exFAT that is not connected'),
    (L, 'if format == .exFAT || format == .fat32 { showKeepWork', 'if false { showKeepWork', 'exFAT: its files go to this Mac first'),
    (L, 'go.isEnabled = now != nil && agreed', 'go.isEnabled = now != nil', 'NTFS: not before the person has said'),
    (J, 'size <= d.most(x) && size >= Gap.least && (size', 'size >= Gap.least && (size', 'not larger than there is place'),
    (J, '(size % Gap.step == 0 || size == x.size)', 'true', 'only whole megabytes'),
    (J, 'case .ntfs: sector == 512', 'case .ntfs: true', 'not for NTFS on sectors of 4096 bytes'),
    (T, 'return !isTaken(i) || from > 0 && from <= to && to < end', 'return true', 'a partition that ends before it begins'),
    (T, 'place == far || place == Self.near,', 'place > 0,', 'a wild number: where the list is'),
    (J, '(size != x.size || x.isShort)', 'size != x.size', 'a volume shorter than its partition'),
    (J, 'min(all, $0 * Int64(UInt32.max)', 'min(all, $0 * Int64(UInt32.max) * 99', 'no larger than Windows takes'),
    (E, 'case .lost where job.isSize && job.purpose == .windows:', 'case .lost where job.isSize && job.isNew:', 'nobody is told that the files are gone'),
    (T, 'number(b, 16, 4) == Self.sum(b, size) else', 'size > 0 else', 'GPT: one wrong byte in the header'),
    (T, 'guard number(head, 88, 4) == Int64(crc32(list.prefix(count))) else', 'guard count > 0 else', 'GPT: one wrong byte in the list'),
    (T, 'guard isTheSame(table.lines.map { [$0.start, $0.size] }, d) else', 'guard d.size > 0 else', 'GPT: not if the table has changed'),
    (T, 'guard !lines.contains(where: \\.isOdd), isTheSame(lines.map { [$0.start, $0.size] }, d) else', 'guard !lines.contains(where: \\.isOdd) else', 'MBR: not if the table has changed'),
    (T, '!lines.contains(where: { $0.isOdd || $0.start > start && $0.start < start + size })', 'true', 'MBR: not over it'),
    ('Sources/OpenFiles.swift', '_ = moving?.over.wait(timeout: .now() + 25)', '', 'the work has ended before that'),
    (P, '(disks, moving) = (now, nil)', 'disks = now', 'and it is said why, and that the size'),
    (T, 'guard (0..<4).allSatisfy({ [0, 0xEE].contains(old[446 + 16 * $0 + 4]) }) else { throw Trouble.odd }', '', 'not with a second list of partitions'),
    (P, 'halt.isHidden = stop.isTooLate', '', 'and then the button goes away'),
    (I, 'why == .notClosed ? .notClosed : .onlyRead(why)', '.notClosed', 'every answer of the engine has its own words'),
    (I, 'e.code == EPERM || e.code == EIO ?', 'e.code == EPERM ?', 'every answer of the engine has its own words'),
    (I, '        case EILSEQ: .spoils\n', '', 'every answer of the engine has its own words'),
    ('Sources/Browser.swift', 'p.isShort && offersSize(d, p) ?', 'p.isShort ?', 'and not where the size cannot be changed'),
    (P, 'if known != nil || isBetween || t == .stopped {', 'if known != nil || t == .stopped {', 'just this size cannot be made'),
    (P, 'let words = hasSlept && t == .stopped ?', 'let words = !hasSlept && t == .stopped ?', 'and it is said why, and that the size'),
    (E, 'do { fd = try t.open("/dev/r" + part.bsd) } catch Trouble.busy { throw Trouble.ntfs("in use") }', 'fd = try t.open("/dev/r" + part.bsd)', 'in use when NTFS is to be created'),
]
J2, PL = 'Sources/Carrier.swift', 'Sources/Places.swift'
LO, OU, OP, LP = (f'Sources/{n}.swift' for n in ('BitLocker', 'Outlet', 'Opened', 'LockPage'))
same = 'unlocked: no other format, size or name for any partition of the disk'
CASES += [  # a disk locked with BitLocker, its pages
    (B, '        if p != .secret, p != .work { lock = nil }\n', '', 'not now: the disk is let go'),
    (B, 'd.writable && !d.raid && !d.isOpened', 'd.writable && !d.raid', same),
    (B, '!d.isOpened, p.canBeRenamed', 'p.canBeRenamed', same),
    (D, ' && !logical && !isOpened }', ' && !logical }', same),
    (LP, '|| format == .fat32 && mounts.isEmpty', '', 'a FAT32 that is not connected may have a lock under it'),
    (LP, '            case BitLocker.Problem.plain where p.format == .fat32: showDisk(here, .lock(.ordinary))\n', '', 'the person is not sent away to another device'),
    (O, '.noPassword : .damaged)', '.noPassword : .closed)', 'the files cannot be opened: a password is not blamed'),
    (LP, '[.secret, .onlyKey, .notShown].contains(problem)', '[.secret].contains(problem)', 'the disk stays open, and it is said what is wrong'),
    (LP, 'showDisk(here, .held(work.holders(here, pids), changing: true))\n        }\n    }\n\n    /// Unlocked disks', 'showDisk(here, .held(work.holders(here, pids), changing: false))\n        }\n    }\n\n    /// Unlocked disks', 'a file is open there: it is said, and there is nothing to eject by mistake'),
    (LP, '(lock == nil ? [passwordBox(', '(true ? [passwordBox(', 'a mistake: it is said, and macOS does not ask for its password again'),
]
KEEP = [  # the same with the files kept; the last word is the part of `images` that must notice, a few at a time: they work with disks
    (H, 'guard keepsNumber else { return }', 'guard keepsNumber, node.isEmpty else { return }', 'the other disk has another number and stays as it was', 'replaced'),
    (Q, '            guard !watch.isGone, device(root) == ours else { throw Trouble.gone }\n            do {', '            guard device(root) == ours else { throw Trouble.gone }\n            do {', 'another disk in its place while the files go back', 'broken'),
    (Q, '            guard !watch.isGone, device(root) == ours else { throw Trouble.gone }\n            do {', '            guard !watch.isGone else { throw Trouble.gone }\n            do {', 'in its place, without being taken out', 'broken'),
    (K, '            try? release(p, before, t)\n', '            try? t.diskutil(["unmount", p.volume]) { _ in }\n', 'stopped, and somebody looks at the disk at that moment', 'broken'),
    (K, '        if !t.disks().contains(where: { $0.id == d.id }) { throw Trouble.gone }\n', '', 'the disk fails and is not there any more', 'broken'),
    (Q, '    case Trouble.busy: .busy\n', '', 'a program does not let the disk go before the last look', 'returns'),
    (Q, '    case let e as Unread where e.code == EPERM || e.code == EACCES: .noPermission\n', '', 'macOS does not let the app look at the disk', 'returns'),
    (K, 'repeat { t.wait() } while t.screenIsLocked()', 't.wait()', 'does not ask macOS all the time', 'returns'),
    (K, 'said, moved, stop, t)\n        whole = true\n', 'said, moved, stop, t)\n', 'taken out while the copy is checked', 'broken'),
    (K, 'if whole, !areThere(kept, p, d, t) {', 'if whole, !t.disks().contains(where: { $0.id == d.id }) {', 'macOS does not connect it any more', 'broken'),
    (K, 's.st_size == i.size && nanoseconds(s.st_mtimespec) == i.changed)', 'true)', 'one file is written anew while the copy is checked', 'broken'),
    (K, 'return (try? List.each(kept.list) { i in', 'if true { return true }; return (try? List.each(kept.list) { i in', 'formatted by another program while the copy is checked', 'broken'),
    (K, 'job.source(late)?.mounts == [root], ', '', 'a volume made while the files were copied', 'broken'),
    (K, 'job.source(late)?.mounts == [root], ', 'job.source(late) != nil, ', 'this is not the same disk any more', 'refused'),
    (K, 'late.entries == now.entries, ', '', 'a hidden partition made while the files were copied', 'broken'),
    (F, 'count[sameName(n), default: 0] > 1 ? .sameName : nil', 'nil', 'two names that become one', 'refused'),
    (F, 'precomposedStringWithCanonicalMapping.uppercased().lowercased()', 'precomposedStringWithCanonicalMapping', 'two names that become one', 'refused'),
    (F, 'guard i.mode & special == 0 else { return .special }', '', 'did not come to the end', 'refused'),
    (F, 'if new == .tv, i.size >= 4 << 30 { return .tooLarge }', '', 'a file of 4 GB for FAT32', 'refused'),
    (F, 'if new == .tv, lines > 65_000 {', 'if false {', 'a folder too full for FAT32', 'refused'),
    (F, 'name.hasPrefix("._") || name.utf16.count > 253', 'false', 'a tag on a file with a very long name', 'refused'),
    (F, 'try i.kind == .folder || !attributeNames(of: pair).isEmpty', 'false', 'a folder «._name» beside «name»', 'refused'),
    (F, 'f.flatMap(obstacle) ?? twice', 'twice', 'every file that would be lost is named', 'ntfs'),
    (F, '            guard n >= 0 else {\n                extra = .max\n                return\n            }\n', '', 'every file that would be lost is named', 'ntfs'),
    (F, 'listxattr($0, nil, 0, XATTR_NOFOLLOW) > 0', '!$0.isEmpty', 'ExFAT → APFS: every file', 'keep'),
    (F, 'inside.map { (sameName("._" + $0), $0) }', 'inside.map { ("._" + $0, $0) }', 'a file «._NAME» beside a tagged «name»', 'refused'),
    (F, 'if extra.contains(XATTR_RESOURCEFORK_NAME), ', 'if false, ', 'a short addition of a kind FAT does not take', 'refused'),
    (F, 'if extra.count > 250 { return .attributes }', '', 'more attributes than FAT takes', 'refused'),
    (F, 'min(max(t.tv_sec, -9_000_000_000), 9_000_000_000)', 't.tv_sec', 'did not come to the end', 'ntfs'),
    (F, ', "com.apple.lastuseddate#PS"]', ']', 'somebody has opened a file meanwhile', 'returns'),
    (F, 'allNames(of: full).filter({ $0 != fromInternet }).count', 'extra.count', 'NTFS → exFAT: done', 'ntfs'),
    (A, 'if flock(fd, LOCK_EX | LOCK_NB) != 0 {', 'if false {', 'ExFAT → APFS: done', 'keep'),
    (A, 'if [k.about, k.inside].contains(where: { access($0.path, F_OK) != 0 && errno == ENOENT }) {', 'if (try? PropertyListDecoder().decode(Kept.self, from: Data(contentsOf: k.about))) == nil {', 'the only copy is not thrown away', 'returns'),
    (A, 'for at in places.reversed() {', 'for at in places {', 'every file, tag, link and date is there', 'keep'),
    (K, 'mounts.count == 1 && everything == 1', 'mounts.count == 1', 'a second volume, though it is not connected', 'refused'),
    (K, '    guard there <= room else { throw KeepTrouble.noRoomThere(there - room) }\n', '', 'small files that will not fit', 'refused'),
    (K, 'purpose == .mac ? 64 << 20 : 0', '0', 'a little more, and it is refused', 'keep'),
    (K, '        try readFirst(before, t, images, said)\n', '', 'a card with a place before the partition', 'single'),
    (K, ', (try? isReadOnly(root)) == true else { throw Trouble.changed }', ' else { throw Trouble.changed }', 'somebody has connected the disk for writing meanwhile', 'refused'),
    (K, '    guard try isReadOnly(same.mounts[0]) else { throw Trouble.unchanged(nil) }\n', '', 'macOS connects the disk for writing, though it was asked not to', 'refused'),
    (K, '        if try t.snapshots(p.volume) > 0 { throw KeepTrouble.snapshots }\n', '', 'a disk with snapshots', 'refused'),
    (K, 'throw (error as? Trouble)?.touched == false ? error', 'throw (error as? Trouble)?.touched != true ? error', 'nobody knows how formatting has ended', 'broken'),
    (K, ' catch POSIXError.EPERM { return no(Obstacle(path: i.path, why: .attributes)) }', ' catch POSIXError.EDOM {}', 'a folder with an addition this Mac does not take', 'refused'),
    (K, '        } catch POSIXError.EILSEQ {\n            return no(Obstacle(path: i.path, why: .name))\n', '', 'a name this Mac does not take', 'refused'),
    (K, 'catch POSIXError.ENOENT where troubles > 0 { return }', 'catch POSIXError.EDOM { return }', 'a name this Mac does not take', 'refused'),
    (Q, '            if let other = try different(in: root, onlyFirst: true).0.first { throw KeepTrouble.Problem.stranger(other) }\n', '', 'the disk has been used since', 'returns'),
    (Q, 'if access(root + mark, F_OK) != 0 {', 'if false {', 'the disk has been used since', 'returns'),
    (Q, '        guard !closed else { throw KeepTrouble.Problem.notFormatted }\n', '', 'formatted by hand to NTFS', 'broken'),
    (Q, 'for f in [mark, double(of: mark)] { unlink(f) }', '', 'every file, tag, link and date is there', 'keep'),
    (Q, '            } catch POSIXError.ENOSPC {\n                throw KeepTrouble.Problem.noRoom\n', '', 'formatted by hand, but too small', 'broken'),
    (Q, '{ note(i, .refused) }', '{ throw e }', 'macOS does not let some files be written', 'returns'),
    (Q, 'why: why[$0] ?? .changed', 'why: .changed', 'two damaged files in closed folders', 'returns'),
    (Q, '                if isLoose(i) { return }\n', '', 'Finder has opened the disk meanwhile', 'returns'),
    (Q, 'count += 1', 'count = 1', 'two damaged files in closed folders', 'returns'),
    (Q, '            guard tries < 3 else { throw KeepTrouble.Problem.closed }\n', '', 'macOS does not connect it at all', 'returns'),
    (Q, '        if closed, try kept.place(verified(d, t, images))?.format != .ntfs { throw KeepTrouble.Problem.closed }\n', '', 'all files are still on the disk, but macOS', 'returns'),
    (Q, 'guard tries < 3, p.format', 'guard p.format', 'macOS connects the disk only for reading', 'returns'),
    (K, ' || e.code == EIO && root.map(isConnected) == true', '', 'a place on the disk that cannot be read', 'returns'),
    (F, '    setattrlist(path, &list, &made, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW))\n', '    setattrlist(path, &list, &made, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW))\n    utimensat(AT_FDCWD, path, changed, AT_SYMLINK_NOFOLLOW)\n', 'ExFAT → APFS: every file', 'keep'),
    (Q, 'sum(extra) == i.attributes else { throw Unreturned.Why.damaged }', 'extra.count >= 0 else { throw Unreturned.Why.damaged }', 'a tag of the copy is lost', 'returns'),
    (Q, '    guard let lock = Lock(kept.folder) else { throw KeepTrouble.Problem.other }\n    defer { lock.free() }\n', '', 'the return waits for the other copy of the app', 'returns'),
    (Q, '                Darwin.chmod(to, 0o755)\n', '', 'it is back in the closed folder', 'returns'),
    (Q, '                lchflags(to, 0)\n', '', 'it is back in the closed folder', 'returns'),
    (Q, 'throw error is Unread ? Unreturned.Why.damaged : error', 'throw error', 'a file of the copy cannot be read', 'returns'),
    (K, '    guard here + 2 << 30 <= free else { throw KeepTrouble.noRoomHere(here + 2 << 30 - free) }\n', '', 'no room on this Mac', 'refused'),
    (K, '    if p.format == .fat32, try names(in: root).contains("BitLockerToGo.exe") { throw KeepTrouble.bitLocker }\n', '', 'locked with BitLocker, though it looks like FAT32', 'refused'),
    (K, '        if try t.encrypted(p.volume) { throw KeepTrouble.encrypted }\n', '', 'a disk locked with a password', 'refused'),
    (K, '        throw untouched(error)', '        throw error', 'it is not said that files are lost', 'refused'),
    (K, '        try stop.check()\n        try release(p, before, t)\n', '        try release(p, before, t)\n', 'stopped at «format»', 'refused'),
    (K, '        try release(p, before, t)\n        do {', '        do {', 'the screen is locked at «check»', 'returns'),
    (K, '    } catch is Unread { throw KeepTrouble.badCopy }\n    try kept.note()', '    } catch {}\n    try kept.note()', 'the copy has changed before the disk is formatted', 'refused'),
    (K, 'case .lost, .password, .ntfs, .failed, .unread, .spoils: true', 'case .lost, .password, .ntfs, .failed, .unread, .spoils: false', 'macOS says only that it has failed', 'broken'),
    (Q, 'if doubles, i.attributes.isEmpty, !owned(i), (try? Silidisk.attributes(of: to + i.path))?.isEmpty == true { unlink(double(of: to + i.path)) }', '', 'no «._» files', 'keep'),
    (Q, 'guard count == 0 else {', 'guard count >= 0 else {', 'a byte has changed on the new disk', 'returns'),
    (Q, '    guard whole || !there || over || isBare else { throw Unreturned.Why.changed }\n', '    _ = isBare\n', "somebody's other file with this name", 'returns'),
    (Q, 'guard size == i.size, sum == i.sum else { throw Unread() }', 'guard size + Int64(sum.count) >= 0 else { throw Unread() }', 'a byte has changed on this Mac', 'returns'),
    (Q, 'guard tries < 3, p.format != .ntfs, try isReadOnly(mount) else { return mount }', 'if true { return mount }', 'killed at «format»', 'broken'),
    (N, 'disks_create_ntfs($0, folder, name.precomposedStringWithCanonicalMapping,', 'disks_create_ntfs($0, folder, name,', 'the work goes on to the end', 'writing'),
    (N, 'other, new.precomposedStringWithCanonicalMapping,', 'other, new.decomposedStringWithCanonicalMapping,', 'at once: the engine reads', 'writing'),
    (N, 'id, made, changed, $1', 'id, changed, changed, $1', 'at once: the engine reads', 'writing'),
    (N, 'replacing, $1', 'true, $1', 'a file in the way is not replaced unasked', 'writing'),
    (N, 'try answer { disks_close_ntfs(v, $0, $1) }', '_ = v', 'the disk is marked as closed', 'writing'),
    (N, 'UInt32(sector), writable,', 'UInt32(sector), true,', 'opened for reading it takes nothing', 'writing'),
    (N, 'guard code == 0 else {', 'guard code != EIO else { return }; guard code == 0 else {', 'pull 0: it is told at once', 'pulled'),
    # The page of files
    (N, '        if let trouble { throw trouble }\n', '', 'and a list of it is refused', 'writing'),
    (N, 'if why != 0 { onlyRead =', 'if why > 9 { onlyRead =', 'opened only for reading, and it is told why', 'writing'),
    (Z, 'if place.volume.onlyRead == nil { do { try place.rest() }', 'if false { do { try place.rest() }', 'nothing half done is left', 'carrying'),
    (Z, 'try volume.onlyRead != nil || place.tidy()', 'true', 'opened again, nothing half done is left', 'carrying'),
    (Z, 'let same = now.partitions.first(where: { $0.start == p.start && $0.size == p.size })', 'let same = now.partitions.first', 'another partition is in its place', 'carrying'),
    (Z, '            guard let still = try? found().1, still.bsd == part.bsd, still.mounts.isEmpty else {\n                Darwin.close(fd)\n                throw Trouble.changed\n            }\n', '', 'another partition is in its place', 'carrying'),
    (Z, '            Self.back(part, nil, t)\n            throw error', '            throw error', 'without the password macOS has it back', 'carrying'),
    (Z, 'let now = try verified(d, t, images)', 'let now = d', 'the work goes on to the end', 'carrying'),
    (X, "guard UUID(uuidString: String(mark)) != nil, inside.contains(where: { $0.name == mark && $0.size == 0 && !$0.isFolder }) else { continue }", '', 'a folder of the person with a name like ours stays', 'carrying'),
    (X, 'guard inside.allSatisfy({ !$0.isFolder && ($0.name == mark || Int($0.name) != nil) }) else { continue }', '', 'nor one with a file of theirs beside our mark', 'carrying'),
    (Y, "guard least <= free else { throw CarryTrouble.noRoom(least - free) }", '', 'too large a file is refused before the work', 'carrying'),
    (Y, 'guard t.size <= free else { throw CarryTrouble.noRoom(t.size - free) }', '', 'a file is not replaced when there is no room for both', 'carrying'),
    (Y, "var there = Dictionary(grouping: all) { alike($0.name) }", "var there = Dictionary(grouping: all) { $0.name }", 'folders with one name become one', 'carrying'),
    (Y, 'var mayReplace: Bool { !new.isFolder && !old.isFolder }', 'var mayReplace: Bool { true }', 'folders with one name become one', 'carrying'),
    (Y, 'if q.mayReplace { always = one }', 'if q.mayReplace {}', 'asks once', 'carrying'),
    (Y, 'case .replace: over = old', 'case .replace: break', 'replaced, kept beside and skipped', 'carrying'),
    (Y, '                        try stop.check()\n                        try give(bytes)', '                        try give(bytes)', 'stopped: what is whole stays', 'carrying'),
    (Y, 'if t.size > 8 << 20, safe < now.files { try settle(to) }', '', 'how much is done', 'page'),
    (Y, 'if error is Unread {\n            guard isThere() else', 'if error is Unread {\n            guard false else', 'a file thrown away meanwhile is named', 'carrying'),
    (X, 'guard at == file.size else { throw Unread(code: EIO) }', '', 'a file shorter than its folder says', 'carrying'),
    (Y, 'guard !all.contains(where: { $0.id != own && alike($0.name) == alike(name) }) else { throw CarryTrouble.taken }', '', 'a name that is taken, in other letters', 'carrying'),
    (X, 'try finish(new, like: like, tags: tags)\n            try volume.move', 'try volume.setDates(new.id, made: like.made, changed: like.changed)\n            try volume.move', 'macOS sees every file, tag and date there', 'carrying'),
    (Y, 'return try to.finish(new, like: t, tags: from.tags(t))', 'return', 'macOS sees every file, tag and date there', 'carrying'),
    (G, '        carrier?.stop.ask()\n        files.sleep()', '        files.sleep()', 'after it: it is said what is done', 'page'),
    (X, 'guard size == file.size, now.size == size, now.changed == file.changed else { throw Unread(code: Unread.changed) }', '', 'a file that is being written meanwhile is named', 'carrying'),
    (Y, 'fresh?.contains(key(old)) == true ? .both : q.mayReplace', 'q.mayReplace', 'two files with one name at once', 'carrying'),
    (F, 'all.append(small.count == 1 ? small.first! : c)', 'all.append(contentsOf: c.properties.uppercaseMapping.unicodeScalars)', 'they are two files', 'carrying'),
    (X, 'return getxattr(at, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) > 0 ? .attributes : nil', 'return nil', 'a file that lies in its resource fork', 'carrying'),
    (X, 'let isDisk = isConnected(folder.at)', 'let isDisk = false', 'comes without its trash', 'carrying'),
    (X, 'lstat(over.at, &now) == 0, now.st_ino == old.st_ino { unlink(over.at) }', 'false { unlink(over.at) }', 'replaced on Case-sensitive APFS', 'carrying'),
    (X, 'if known, let over, over.name != name, pathconf(folder.at, _PC_CASE_SENSITIVE) == 1, lstat(over.at, &now) == 0, now.st_ino == old.st_ino { unlink(over.at) }', 'if let over { unlink(over.at) }', 'replaced on ExFAT', 'carrying'),
    (X, 'if i.name.contains("/") || i.name == ".." { return .name }', '', 'a name that leads out of the folder goes nowhere', 'carrying'),
    (X, 'let (all, trouble) = volume.look(NTFS.root)\n', 'let (all, trouble) = (try volume.list(NTFS.root), Error?.none)\n', 'the work goes on to the end', 'carrying'),
    (Y, 'if error as? CarryTrouble != .gone, (try? v.sync()) != nil { safe = now.files }\n            throw error', 'throw error', 'it is known how many are gone', 'carrying'),
    (Y, 'throw error is NTFS.Refused ? CarryTrouble.gone :', 'throw true ? CarryTrouble.gone :', 'it is not the disk that is blamed', 'carrying'),
    (Y, 'same.first(where: { $0.name == name }) ?? same.first', 'same.first', 'the very same one is replaced', 'carrying'),
    (X, 'throw errno == EPERM ? POSIXError(.EACCES) : posix()', 'throw posix()', 'it is said about the folder', 'carrying'),
    (X, 'return trouble == nil', 'return true', 'the list of the disk itself is damaged', 'carrying'),
    (Y, 'if fresh == nil { fresh = [] }  // the name made up', '// the name made up', 'a name made up by «keep both»', 'carrying'),
    (K, 'if let why = look?.onlyRead { throw why == .damaged ? KeepTrouble.badList : .unseen(why) }', '', 'no file Windows knows of is lost', 'ntfs'),
    (S, 'guard tries < 100 else { throw Trouble.busy([]) }', 'guard tries < 100 else { break }', 'held by a program that only reads', 'trouble'),
    (S, 'said.contains("Resource busy") ? Trouble.busy([]) : .password', 'Trouble.password', 'opened by another program while the password is typed', 'trouble'),
    (S, 'guard tries < 100 else', 'guard tries < 1 else', 'and when the program lets it go, the app goes on', 'trouble'),
    (S, 'if code == EPERM, let refused { throw refused }', '', 'nor another name, and it is said why', 'ntfs'),
    (Q, 'over || isBare else', 'over else', 'a name with nothing in it', 'returns'),
    (Q, 'if !theirs.isEmpty {', 'if false {', 'tags somebody has put there since', 'returns'),
    (F, 'if name == XATTR_RESOURCEFORK_NAME { removexattr(path, name, XATTR_NOFOLLOW) }', '', 'a damaged fork is written anew', 'returns'),
    (Q, '|| byHand.contains(a.0) && isWhole(a) && !mine', '|| !mine', 'a damaged fork is written anew', 'returns'),
    (Q, ' && isWhole(a)', '', 'a tag torn by the power', 'returns'),
    (Q, 'onlyFirst && !owned(i) ? byHand : theirs[i.path]', 'theirs[i.path]', 'a new tag does not make it another disk', 'returns'),
    (Q, ', (try? Silidisk.attributes(of: to + i.path))?.isEmpty == true {', ' {', 'tags somebody has put there since', 'returns'),
    (O, 'queue.sync { try? shelf.place.volume.forget() }', 'queue.sync {}', 'after sleep the disk is read anew', 'carrying'),
    (Y, 'old.isFolder, !Self.isPackage(t) {', 'old.isFolder {', 'a package does not become one with another', 'carrying'),
    (Y, 'now.all - files,', 'now.all - (t.isFolder ? files - files : 1),', 'what is skipped is not waited for', 'carrying'),
    (Y, 't.isFolder && !Self.isPackage(t)) {', 't.isFolder) {', 'and stays a package', 'carrying'),
    (X, 'return [XATTR_RESOURCEFORK_NAME, "AFP_Resource"].contains { volume.hasAttribute($0, of: i.id) } ? .attributes : nil', 'return nil', 'whose content lies beside it', 'carrying'),
    (X, 'return [XATTR_RESOURCEFORK_NAME, "AFP_Resource"].contains { volume.hasAttribute($0, of: i.id) } ? .attributes : nil', 'return .attributes', 'whose content lies beside it', 'carrying'),
    (X, 'where cleans && n.has', 'where n.has', 'nothing is thrown away where files come from', 'carrying'),
    (X, 'partName = ".silidisk-part-"', 'partName = ".silidisk-"', 'and so does our mark', 'carrying'),
    (Y, 'if all { if q.mayReplace { always = one } else { beside = one } }', 'if all { always = one }', 'about packages is not about files', 'carrying'),
    (Y, '                fresh?.insert(key(new))\n                try fill(new, t, from, to)', '                try fill(new, t, from, to)', 'two packages with one name at once', 'carrying'),
    (O, '        page.files.wake()  // the list may', '        // the list may', 'fallen asleep in the middle of the work', 'page'),
    (O, 'guard let page = filesPage else { return }\n        page.files.wake()', 'guard let page = filesPage, !busy else { return }\n        page.files.wake()', 'and the list is slow', 'page'),
    (N, 'return (error as? Refused)?.code != ENOENT }', 'return false }', 'what cannot be read, there is something', 'carrying'),
    (Z, '        if let closed { return try closed.get() }\n', '', 'closed twice', 'carrying'),
    (X, '            unlink(folder.at + "/" + n)\n', '', 'what was left half done on this Mac', 'carrying'),
    (X, ' && UUID(uuidString: String(n.dropFirst(Self.partName.count))) != nil', '', 'a file of the person stays', 'carrying'),
    (X, 'O_NOFOLLOW, 0o755)', 'O_NOFOLLOW, 0o644)', 'programs from the disk can be started', 'carrying'),
    (Y, 'if over != nil { replaced += 1 }', '', 'how many files have been replaced', 'carrying'),
    (O, 'c.replaced > 0 ?', 'c.replaced < 0 ?', 'it is said when the disk is gone', 'carrying'),
    (X, 'if i.size > volume.size { return .unreadable }', '', 'a file larger than the disk', 'carrying'),
    (X, 'if s.st_flags & UInt32(SF_DATALESS) != 0 { return .cloud }', '', 'only in a cloud', 'carrying'),
    (X, 'return max(now, more ?? 0)', 'return 0', 'as much room as Finder says', 'carrying'),
    (X, '{ $0.starts(with: Array("ntfs".utf8)) }) else', '{ $0.isEmpty }) else', 'dragged from another NTFS disk', 'ntfs'),
    (I, '[.apfs, .hfs, .ntfs].contains(p.format) || copied', 'true', 'without a copy of the files: refused', 'sizes-copy'),
    (I, 'throw smallest < size ? Trouble.between(smallest, room.least) : .tooSmall(room.least, room.wall)', '_ = smallest', 'smaller than its files', 'sizes-gpt'),
    (I, 'return !stop.isAsked\n            }', 'return true\n            }', 'stopped by the person', 'sizes-gpt'),
    (I, 'guard pwrite(fd, zeros, zeros.count, off_t(p.start)) == zeros.count else { throw Trouble.failed(nil) }', '', 'the way back is that very partition', 'sizes-copy'),
    (T, '        try write(leading(head, to: far), 1)\n        try write(list, near)', '        try write(list, near)', 'GPT, the power went after write', 'sizes-table'),
    (T, 'if place == far {', 'if false {', 'GPT, the power went after write', 'sizes-table'),
    (T, 'guard size <= most else { throw Trouble.smallTable(most / Gap.step * Gap.step) }', '', 'the table is for a smaller disk', 'sizes-table'),
    (K, '                _ = try t.inTable(fd, before, p.start, size)\n                said', '                said', 'it is said before the files are copied', 'sizes-table'),
    (I, '    if stop.isAsked { throw Trouble.stopped }\n    func change', '    func change', 'stopped before anything is written, larger too', 'sizes-gpt'),
    (I, '        _ = try verified(d, t, images)\n        if p.format == .ntfs', '        if p.format == .ntfs', 'not there any more after the password', 'sizes-gpt'),
    (I, 'guard let why = v.onlyRead else { return v }', 'guard let why = v.onlyRead, size < 0 else { return v }', 'not closed by Windows: another size is refused', 'sizes-gpt'),
    (I, 'throw Trouble.moving(e)', 'throw Trouble.failed(nil)', 'a place cannot be read: the file is named', 'sizes-gpt'),
    (K, '                _ = try t.inTable(fd, before, p.start, size)\n                said(" ")\n', '                _ = try t.inTable(fd, before, p.start, size)\n', 'nobody is told to look for a window', 'sizes-copy'),
    (I, '        _ = try verified(d, t, images)\n        if stop.isAsked', '        if stop.isAsked', 'the disk that comes instead is not closed', 'sizes-gpt'),
    (I, '        if stop.isAsked { throw Trouble.stopped }\n        do { return', '        do { return', 'the person may stop waiting', 'sizes-gpt'),
    (K, '            try releaseAll(before, t, images, stop)\n', '', 'it is known before anything is copied', 'sizes-copy'),
    (I, 'do { try change(opened(size)) } catch { throw Trouble.failed(nil) }', '', 'the same size once more finishes it', 'sizes-gpt'),
    (I, 'let write = try t.inTable(fd, d, p.start, size)\n    said(', 'let write = { try t.inTable(fd, d, p.start, size)() }\n    said(', 'it is known before the files move', 'sizes-gpt'),
    (C, '(p.format?.purpose == .mac ? 4 : 1) * Gap.step', 'Gap.step', 'larger up to the end of the disk', 'sizes-mac'),
    ('Sources/System.swift', 'for more in [true, true, true, false] {', 'for more in [false] {', 'somebody has held the disk for a second', 'trouble'),
    # Locked with BitLocker, real disks from Windows
    # Only the number is remembered, as it was once.
    (OP, 'readDisks().first { $0.id == image && $0.image }', '{ () -> Disk? in enum Seen { static var number: [UInt64: String] = [:] }; let all = readDisks(); if let d = all.first(where: { $0.id == image }) { Seen.number[image] = d.bsd; return d }; return all.first { $0.image && $0.bsd == Seen.number[image] } }()', 'another disk with the same number is left alone', 'locked'),
    (OP, 'every.first(where: { $0.id == image })', 'every.last(where: { $0.image })', 'nothing of another disk is shown in its place', 'locked'),
    (OP, 'DispatchQueue.global(qos: .userInitiated).async { o.ejected(image) }\n', '_ = o\n', 'look: ejected in Finder, it is locked again', 'locked'),
    (OP, 'try sector == 512\n', 'try sector > 0\n', 'FAT32 on sectors of 4096 bytes: macOS reads it', 'locked'),
    (OP, '"--mountPolicy", "autoMount", ', '', 'unlocked, and macOS cannot read it: the password is not blamed', 'locked'),
    (OP, '            outlet.settle()\n', '', 'another program does not get in, though it knows the address', 'locked'),
    (OP, '            outlet?.close()\n            outlet = nil  // on a disk that does not answer it takes long, once is enough\n            // Only now: meanwhile it may have been ejected, and its number given to another disk.\n            if let d = current {', '            let late = current\n            outlet?.close()\n            outlet = nil\n            if let d = late {', 'a disk that did not answer is dropped, and the other one is left alone', 'locked'),
    (OP, '                Browser.sweep()  // macOS may have taken it all the same\n', '', 'the disk was not shown: nothing of it stays', 'locked'),
    (LO, 'if Thread.isMainThread {', 'if true {', 'the app quits: what macOS saw before is there again', 'locked'),
    (O, '                tried?.release()\n', '', 'is there again (quit at the password)', 'locked'),
    (OP, '            guard lock.isSame else { throw BitLocker.Problem.changed }\n', '', 'the lock is not what it was: Finder does not get the disk', 'locked'),
    (B, 'catch { throw error as? BitLocker.Problem ?? .notShown }', 'catch { throw error }', 'the window: the password fits, and macOS has not taken the disk', 'locked'),
    (B, '        forgetGone(new)\n        guard new != disks else { return }\n', '        guard new != disks else { return }\n        forgetGone(new)\n', 'gone from the list before, and it is locked all the same', 'locked'),
    (N, 'guard key != nil, lock.isSame else', 'guard key != nil else', 'the lock is not what it was before sleep', 'locked'),
    (OP, '        lock.release()\n', '', 'a disk that is open is counted', 'locked'),
    (OP, 'drop(comesBack: false)', 'drop()', 'ejected in Finder: what macOS saw before does not come back', 'locked'),
    (R, 'return all.contains(id)', 'return looks == true', 'ejected in Finder: what macOS saw before does not come back', 'locked'),
    (C, '            guard try !verified(d, t, images).partitions.contains(where: { $0.start == p.start && $0.isDisguised }) else { throw Trouble.unsuitable }\n', '', 'a disguised disk does not get another name', 'locked'),
    (O, 'if Opened.everything.contains(where: \\.isInUse) {', 'if false {', 'it is asked, and «no» changes nothing', 'locked'),
    (B, 'close(comesBack: false)', 'close()', 'ejected at once, and nothing comes back', 'locked'),
    (LO, 'guard pthread_rwlock_trywrlock(&readers) == 0 else { return false }\n        defer { pthread_rwlock_unlock(&readers) }\n', '', 'the key stays as long as somebody reads', 'locked'),
    (LO, 'guard key != nil, case', 'guard case', 'the key is forgotten when nobody reads any more', 'locked'),
    (OU, 'for (c, pid) in open where pid != 0 && !helpers.contains(pid) { shutdown(c, SHUT_RDWR) }', '', 'who has come in before is turned out', 'locked'),
    (OU, '!settled || pid == 0 || helpers.contains(pid), ', '', 'another program does not get in, though it knows the address', 'locked'),
    (OU, '!settled || pid == 0 || helpers.contains(pid), ', '!settled || pid == 0, ', 'the connection is cut, and macOS comes in again', 'locked'),
    (OU, 'what.count == 3, what[1] == "/\\(secret).img"', 'what.count == 3', 'another address: nothing of the disk', 'locked'),
    (OU, '                guard last >= at else { return }\n', '', 'a range that runs back: nothing of the disk', 'locked'),
    (Z, '        try o.hide()\n', '', 'while the files are changed here, Finder does not have it', 'locked'),
    (Z, 'do { try o.show() } catch { o.drop() }', '_ = o', 'files are written and deleted, and Finder has it again', 'locked'),
    (LP, '    guard try found().1.bsd == part.bsd else { throw Trouble.changed }\n', '', 'another partition is there by the time of the password', 'locked'),
    (LP, 'guard now.serial == d.serial, now.size', 'guard now.size', 'no password of macOS, another disk: not opened', 'locked'),
    (LP, '(now.writable ? t.open : t.openToRead)', 't.open', 'a card with its switch on: its files are seen', 'locked'),
    (J2, '        if !t.isFolder, t.size > to.longest { return note(t.path, .tooLarge) }\n', '', 'a file too long for FAT32 is named', 'locked'),
    (PL, 'try? volume.remove(old.name, in: folder)', '_ = old', 'it goes with the file: renamed, replaced, deleted', 'locked'),
    (PL, 'volume.hasFork(b) { return .attributes }', 'volume.hasFork(b) { return nil }', 'what macOS has put beside files is not shown', 'locked'),
    (J2, 'if let b = v.companions(in: folder.id)[alike(name)] { try? v.remove(b.name, in: folder.id) }', '', 'it goes with the file: renamed, replaced, deleted', 'locked'),
    (J2, 'if let b = beside[alike(t.name)] { try? v.remove(b.name, in: folder.id) }', '', 'it goes with the file: renamed, replaced, deleted', 'locked'),
    (J2, 'if let b = beside[alike(t.name)] { try? v.move(', 'if let b = beside[alike(name)] { try? v.move(', 'it goes with the file: renamed, replaced, deleted', 'locked'),
    (OP, 'try letGo { current }', 'if let d = current { try runDiskutil(["eject", d.bsd]) { _ in } }', 'somebody has held the open disk for a second', 'locked'),
    (PL, 'if let tags, volume.keepsTags {', 'if let tags {', 'files are written and deleted, and Finder has it again', 'locked'),
    (LP, ' where Outlet.isDead(dead.port) {', ' {', 'an app that is alive keeps its disk', 'locked'),
    (B, '                for p in d.partitions { try Opened.of(p)?.close(comesBack: false) }\n', '', 'ejected while it is open: it is locked first', 'locked'),
    (B, '        forgetGone(new)\n', '', 'the window: taken out, and nothing is left', 'locked'),
    (LO, 'secret.precomposedStringWithCanonicalMapping', 'secret', 'typed as two characters is the same', 'locked'),
    (R, 'found.isDisguised = format == .fat32 &&', 'found.isDisguised = format == .hfs &&', 'it looks like a full FAT32, and it is known for what it is', 'locked'),
]
# Without this protection macOS erases whatever is connected in the next five seconds, a real disk as well: never on somebody's Mac.
if not os.environ.get('CI'): KEEP = [c for c in KEEP if c[4] != 'replaced']; print('The case with another disk connected instead is only for a Mac of GitHub')
if not os.environ.get('SILIDISK_LOCKED'): KEEP = [c for c in KEEP if c[4] != 'locked']; print('SILIDISK_LOCKED is not set: what needs disks locked by Windows is left out')
if not os.environ.get('SILIDISK_NTFS'): KEEP = [c for c in KEEP if c[4] != 'ntfs']; print('SILIDISK_NTFS is not set: what needs disks from Windows is left out')

os.environ.setdefault('SILIDISK_LOCKED_ONLY', 'ntfs-xts128 disguised-fat32')
LONG = {'sizes-mbr', 'sizes-gpt'}  # half an hour each on a Mac of GitHub, the others take minutes

def run(case, part=None):
    """The names of the checks that are red; None if the code could not be built."""
    with tempfile.TemporaryDirectory() as t:
        for d in ('Sources', 'Checks'): shutil.copytree(f'{ROOT}/{d}', f'{t}/{d}')
        shutil.copytree(f'{ROOT}/Resources', t, dirs_exist_ok=True)
        if case:
            file, old, new = case[:3]; s = open(f'{t}/{file}').read(); assert s.count(old) == 1, f'{file}: {s.count(old)} places: {old}'
            open(f'{t}/{file}', 'w').write(s.replace(old, new))
        code = [f for f in glob.glob(f'{t}/Sources/*.swift') if not f.endswith('/main.swift')] + glob.glob(f'{t}/Checks/*.swift')
        b = sp.run(['swiftc', '-Onone', '-suppress-warnings', '-swift-version', '5', '-module-name', 'Silidisk', '-D', 'CHECKS', '-target', 'arm64-apple-macos26.0', '-import-objc-header', HEADER, *code, ENGINE, '-o', f'{t}/p'], capture_output=True, text=True)
        if b.returncode: return print(b.stderr[-600:])
        red = []
        os.mkdir(f'{t}/i')
        for words in [['images', f'{t}/i', part]] if part else [['guards', ''], ['real', '']]:
            said = open(f'{t}/said', 'w+')  # why it fell
            p = sp.Popen([f'{t}/p', *words, '-AppleLanguages', '(ru)', '-AppleLocale', 'ru_RU'], stdout=sp.PIPE, stderr=said, text=True)
            late = threading.Timer(3600 if part in LONG else 900 if case else 1500, p.kill); late.start()  # without a protection the app may wait for ever
            last = ''
            for last in p.stdout:
                if last.startswith('  ERROR'): red.append(last[8:].strip())
                if case and part and red and case[3] in red[-1]:  # noticed: the rest of the part would only take time
                    p.kill(); p.wait(); late.cancel(); eject(t); return red
            late.cancel()
            if 'passed' not in last and 'failed' not in last: said.seek(0); red.append(f'did not come to the end: {last.strip()[:200]} {said.read()[-300:]}'); eject(t)
        return red

def eject(folder):
    """The images of checks that did not come to the end. Only those from their own folder, and unlocked disks that nobody serves any more."""
    def dead(line):
        m = re.search(r'http://127\.0\.0\.1:(\d+)/silidisk-', line)
        with socket.socket() as s: return bool(m) and s.connect_ex(('127.0.0.1', int(m[1]))) != 0
    mine = False
    for l in sp.run(['hdiutil', 'info'], capture_output=True, text=True).stdout.splitlines():
        if l.startswith('image-path'): mine = folder in l or dead(l)
        if mine and l.startswith('/dev/disk') and 's' not in l.split()[0][9:]: sp.run(['hdiutil', 'detach', l.split()[0], '-force'], capture_output=True)

def look(case):
    part, begun = case[4] if case and len(case) > 4 else None, time.monotonic()
    return run(None if case[0] == '' else case, part), round((time.monotonic() - begun) / 60)

def go(cases, at_once):
    """Tells of every case as soon as it is done."""
    bad = False
    with cf.ThreadPoolExecutor(at_once) as pool:
        works = {pool.submit(look, c): c for c in cases}
        for w in cf.as_completed(works):
            c, (red, minutes) = works[w], w.result()
            # The code as it is has to be green, or the red of a mutation would mean nothing.
            ok = red == [] if c[0] == '' else red is not None and any(c[3] in l for l in red)
            bad |= not ok
            print('  noticed ' if ok else '  MISSED  ', c[3], f'({minutes} min)', '' if ok else red, flush=True)
    return bad

if words := ' '.join(sys.argv[1:]):
    words = words.split('|')
    if lost := [w for w in words if not any(w in c[3] for c in CASES + KEEP)]: sys.exit(f'There is no such protection: {lost}')
    CASES, KEEP = ([c for c in l if any(w in c[3] for w in words)] for l in (CASES, KEEP))
if share := os.environ.get('SHARE'):  # «0/5»: the first of five parts, for as many machines
    k, n = map(int, share.split('/')); CASES = CASES[k::n]
    # The cases of one part go to one machine: the code as it is has to pass every part there first. A long one counts for eight.
    KEEP = [c for c in sorted(KEEP, key=lambda c: c[4]) for _ in range(8 if c[4] in LONG else 1)]
    KEEP = [c for j, c in enumerate(KEEP) if j * n // len(KEEP) == k and (j == 0 or KEEP[j - 1] is not c)]
if not CASES + KEEP: sys.exit('Nothing to check')
# Two parts that open locked disks at the same time see the disks of each other.
# Those without disks mostly wait, so many go at the same time: AT_ONCE. Without one of the protections the disks of a neighbour are erased.
works = [([('', '', '', 'the code as it is')] + CASES, int(os.environ.get('AT_ONCE', 5)))] if CASES else []
works += [([('', '', '', f'the code as it is: {p}', p) for p in dict.fromkeys(c[4] for c in KEEP)] + KEEP, 1 if any(c[4] in ('replaced', 'locked') for c in KEEP) else int(os.environ.get('DISKS_AT_ONCE', 4)))] if KEEP else []
with cf.ThreadPoolExecutor(2) as pool: bad = any(list(pool.map(lambda w: go(*w), works)))
print(f'{len(CASES) + len(KEEP)} protections'); sys.exit(bad)
