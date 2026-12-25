"""Takes the protections out of a copy of the code one by one: the check of each must turn red. `guards` has no access to real disks, `real` only reads them.
Run: ./build.sh guards"""
import concurrent.futures as cf, glob, os, shutil, subprocess as sp, sys, tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE, HEADER = os.environ['SILIDISK_LIBRARY'], os.environ['SILIDISK_HEADER']
E, B, R, P, C, J, T, D, F, K, A = (f'Sources/{n}.swift' for n in ('Eraser', 'Browser', 'Reader', 'Pages', 'Changer', 'Job', 'Table', 'Disk', 'Files', 'Keeper', 'Kept'))
CASES = [ # file, what is there, what instead, the check that must notice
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
    (E, 'error as? Trouble == .failed(-69877) ? Trouble.busy([]) : error', '{ if case Trouble.failed = error { Trouble.busy([]) } else { error } }()', 'another failure, though the partition table has not been reached'),
    (B, 'guard let d = disks.first(where: { $0.id == old.id }) else { return start() }', 'let d = old', 'taken out after formatting: its page is not shown'),
    (P, 'return showFailed(old, job, trouble ?? .lost)', 'if let trouble { showFailed(old, job, trouble) } else { showDone(old, job, before: old, kept: kept) }; return', 'the disk is not found after the work'),
    (R, '"/dev/" + $0.bsd == root', '"/dev/" + $0.bsd == "/"', 'the disk macOS works from is locked'),
    (R, 'whole.yes(kDADiskDescriptionDeviceInternalKey) != false', 'whole.yes(kDADiskDescriptionDeviceInternalKey) == nil', 'the disk macOS works from is locked'),
    (B, 'page == .consent, now.partitions != shown?.partitions || now.gaps != shown?.gaps', 'page == .consent, false', 'the disk has changed: the page is new, without the tick'),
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
    (C, '    if t.known.mustRead(d) {', '    if false {', 'free space on MBR: the table is read first'),
    (C, '        try t.read(fd, d)\n', '', 'something hidden in the table'),
    (C, '(d.table == .gpt || t.known.has(d))', 'true', 'an empty MBR the app has not seen before'),
    (C, '        guard hidden(after) >= hidden(before) else { return false }\n', '', 'a hidden partition is gone'),
    (C, '        begin()\n        do { try t.label', '        do { try t.label', 'the engine has begun to rename and failed'),
    (P, 'showConsent(now, job().on(now) ?? job())', 'showConsent(now, job())', 'files put on the partition while its new format was being chosen'),
    (J, 'p.problem(d, part: d.room(x).0)', 'p.problem(d, part: x.size)', 'over 2 TB'),
    (D, 'size < Self.least', 'false', 'FAT32 on a partition that is too small'),
    (E, 'if job.isNew {', 'if false {', 'it is not said that files have been erased'),
    (T, 'line(i).type == 0 && line(i).size == 0', 'line(i).type == 0', 'a line of type 0 with a size'),
    (T, 'line(i).type == 0 && line(i).size == 0', 'sector[Self.place(i)..<Self.place(i + 1)].allSatisfy { $0 == 0 }', 'a line with neither type nor size is free'),
    (C, 'if job.lost != nil || job.isNew { t.known.add(after) }', 't.known.add(after)', 'renamed: the table has not been read'),
    (C, '        if begun { t.known.forget(d) }\n', '', 'diskutil failed on the way: the table is not known'),
    (T, 'records: d.partitions.map(\\.id)', 'records: []', 'somebody has written to the table'),
    (C, '            _ = try verified(d, t, images)\n            said(L("Changing', '            said(L("Changing', 'another disk while the window with the password is open: the table is not touched'),
    (C, 'let same = job.isNew && now.table == .gpt && ', 'let same = ', 'it is not said that nothing has changed'),
    (C, 'if job.isDone(now, after) {', 'if true {', 'afterwards: it is not called done'),
    (C, '        case Trouble.password where !begun || same: throw Trouble.noAccess\n', '', 'no password for the table'),
    (T, 'lines.count == d.entries, ', '', 'one more partition in the table: not touched'),
    (T, 'd.partitions.allSatisfy({ p in lines.contains { $0.start == p.start && $0.size == p.size } })', 'true', 'a partition is not in the table: not touched'),
    (T, '$0.isOdd || $0.start < start + size && start < $0.start + $0.size', '$0.isOdd', 'over a partition'),
    (T, '[0, 0x05, 0x0F, 0x85, 0xEE]', '[0, 0xEE]', 'an extended partition'),
    (T, '[0, 0x05, 0x0F, 0x85, 0xEE]', '[0, 0x05, 0x0F, 0x85]', 'the table that guards a GPT'),
    (D, '(free, last) = (p.start + p.size, p.bsd)', '(free, last) = (p.start, p.bsd)', 'between and after, a hidden partition counts'),
    (P, 'title = L("Delete the partition “\\(x.name)”?")', 'title = L("Delete the partition “\\(d.name)”?")', 'deleting: the partition is named'),
    (P, 'held.partitions.removeAll { $0.start != place }', '_ = place', 'in use: only those who hold this partition are looked for'),
    (B, 'guard let job = consent?.on(now) else { return showDisk(now) }', 'guard let job = consent else { return showDisk(now) }', 'more files on it: the page is new'),
    (D, '!locked && !raid && writable && table', 'table', 'the disk of the Mac: no way to change it'),
]
KEEP = [  # the same with the files kept; the last word is the part of `images` that must notice, a few at a time: they work with disks
    (F, 'count[sameName(n), default: 0] > 1 ? .sameName : nil', 'nil', 'two names that become one', 'refused'),
    (F, 'precomposedStringWithCanonicalMapping.uppercased().lowercased()', 'precomposedStringWithCanonicalMapping', 'two names that become one', 'refused'),
    (F, 'guard i.mode & special == 0 else { return .special }', '', 'a file that is not a file', 'refused'),
    (F, 'if new == .tv, i.size >= 4 << 30 { return .tooLarge }', '', 'a file of 4 GB for FAT32', 'refused'),
    (F, 'if new == .tv, lines > 65_000 {', 'if false {', 'a folder too full for FAT32', 'refused'),
    (F, 'name.hasPrefix("._") || name.utf16.count > 253', 'false', 'a tag on a file with a very long name', 'refused'),
    (F, 'try i.kind == .folder || !attributeNames(of: pair).isEmpty', 'false', 'a folder «._name» beside «name»', 'refused'),
    (F, 'f.flatMap(obstacle) ?? twice', 'twice', 'every file that would be lost is named', 'ntfs'),
    (F, '            guard n >= 0 else {\n                extra = .max\n                return\n            }\n', '', 'every file that would be lost is named', 'ntfs'),
    (F, 'doubles && pairs.contains($0) && isAttributes(at + "/" + $0)', 'doubles && pairs.contains($0)', 'ExFAT → APFS: every file', 'keep'),
    (A, 'guard UUID(uuidString: folder.lastPathComponent) != nil, let lock = Lock(folder) else { return nil }\n            defer { lock.free() }', 'guard UUID(uuidString: folder.lastPathComponent) != nil else { return nil }', 'two copies of the app do not disturb each other', 'keep'),
    (A, 'if access(k.about.path, F_OK) != 0, errno == ENOENT {', 'if (try? PropertyListDecoder().decode(Kept.self, from: Data(contentsOf: k.about))) == nil {', 'the only copy is not thrown away', 'broken'),
    (A, 'for at in places.reversed() {', 'for at in places {', 'every file, tag, link and date is there', 'keep'),
    (K, 'mounts.count == 1 && everything == 1', 'mounts.count == 1', 'a second volume, though it is not connected', 'refused'),
    (K, '    guard there <= size - size / 50 else { throw KeepTrouble.noRoomThere(there - size + size / 50) }\n', '', 'small files that will not fit', 'refused'),
    (K, '    guard here + 2 << 30 <= free else { throw KeepTrouble.noRoomHere(here + 2 << 30 - free) }\n', '', 'no room on this Mac', 'refused'),
    (K, 'if !p.container.isEmpty, try t.encrypted(p.volume) { throw KeepTrouble.encrypted }', '', 'a disk locked with a password', 'refused'),
    (K, '        throw untouched(error)', '        throw error', 'it is not said that files are lost', 'refused'),
    (K, '        try stop.check()\n        do { try perform(', '        do { try perform(', 'stopped at «format»', 'refused'),
    (K, '    } catch is Unread { throw KeepTrouble.badCopy }\n    try kept.note()', '    } catch {}\n    try kept.note()', 'the copy has changed before the disk is formatted', 'refused'),
    (K, 'case .lost, .password, .ntfs, .failed: true', 'case .lost, .password, .ntfs, .failed: false', 'macOS fails in the middle of formatting', 'broken'),
    (K, 'if doubles, i.attributes.isEmpty, !owned(i) { unlink(double(of: to + i.path)) }', '', 'no «._» files', 'keep'),
    (K, 'if let n = try stranger(kept, root) { throw KeepTrouble.Problem.stranger(n) }', '', 'another disk of the same kind', 'broken'),
    (K, 'catch is Different { throw KeepTrouble.Problem.changed(i.path) }', 'catch is Different {}', 'a byte has changed on the new disk', 'broken'),
    (K, '    guard whole || !there || over else { throw KeepTrouble.Problem.changed(i.path) }\n', '', "somebody's other file with this name", 'broken'),
    (K, 'guard size == i.size, sum == i.sum else {\n                unlink(part)', 'guard size + Int64(sum.count) >= 0 else {\n                unlink(part)', 'a byte has changed on this Mac', 'broken'),
    (K, 'if there, isLoose(i) { return }', '', 'Finder has opened the disk meanwhile', 'broken'),
    (K, 'guard p.format != .ntfs, try isReadOnly(mount) else { return mount }', 'if true { return mount }', 'killed at «format»', 'broken'),
]
if not os.environ.get('SILIDISK_NTFS'): KEEP = [c for c in KEEP if c[4] != 'ntfs']; print('SILIDISK_NTFS is not set: what needs disks from Windows is left out')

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
            r = sp.run([f'{t}/p', *words, '-AppleLanguages', '(ru)', '-AppleLocale', 'ru_RU'], capture_output=True, text=True)
            assert 'passed' in r.stdout or 'failed' in r.stdout, r.stderr[-600:]
            red += [l[8:].strip() for l in r.stdout.splitlines() if l.startswith('  ERROR')]
        return red

with cf.ThreadPoolExecutor(5) as pool: found = list(pool.map(run, [None] + CASES))
print('the code as it is:', 'green' if found[0] == [] else f'RED {found[0]}'); bad = found[0] != []
with cf.ThreadPoolExecutor(3) as pool: found += list(pool.map(lambda c: run(c, c[4]), KEEP))
CASES += KEEP
for (_, _, _, want, *_), red in zip(CASES, found[1:]):
    ok = red is not None and any(want in l for l in red); bad |= not ok
    print('  noticed ' if ok else '  MISSED  ', want, '' if ok else red)
print(f'{len(CASES)} protections'); sys.exit(bad)
