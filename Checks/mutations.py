"""Takes the protections out of a copy of the code one by one: the check of each must turn red. `guards` has no access to real disks, `real` only reads them.
Run: ./build.sh guards"""
import concurrent.futures as cf, glob, os, shutil, subprocess as sp, sys, tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE, HEADER = os.environ['SILIDISK_LIBRARY'], os.environ['SILIDISK_HEADER']
E, B, R, P, C, J, T, D = (f'Sources/{n}.swift' for n in ('Eraser', 'Browser', 'Reader', 'Pages', 'Changer', 'Job', 'Table', 'Disk'))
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
    (B, 'guard let d = disks.first(where: { $0.id == old.id }) else { return start() }', 'let d = old', 'taken out after formatting: its page is not shown'),
    (P, 'return showFailed(d, job, trouble ?? .lost)', 'if let trouble { showFailed(d, job, trouble) } else { showDone(d, job, before: old) }; return', 'the disk is not found after the work'),
    (R, '"/dev/" + $0.bsd == root', '"/dev/" + $0.bsd == "/"', 'the disk macOS works from is locked'),
    (R, 'whole.yes(kDADiskDescriptionDeviceInternalKey) != false', 'whole.yes(kDADiskDescriptionDeviceInternalKey) == nil', 'the disk macOS works from is locked'),
    (B, 'page == .consent, now.partitions != shown?.partitions || now.gaps != shown?.gaps', 'page == .consent, false', 'the disk has changed: the page is new, without the tick'),
    # Partitions
    (C, 'now.places == d.places, ', '', 'one more partition'),
    (C, ', now.entries == d.entries', '', 'one more partition, a hidden one'),
    (C, 'now.table == d.table, ', '', 'another table'),
    (C, '    guard job.suits(now) else { throw Trouble.unsuitable }\n', '', 'APFS on one partition of MBR'),
    (D, 'if self == .mac, size != nil, d.table == .mbr {', 'if false {', 'APFS on one partition of MBR'),
    (J, 'if table == .mbr, entries > 3 {', 'if false {', 'a fifth partition on MBR'),
    (J, 'if table == .gpt, g.after.isEmpty, entries > 0 {', 'if false {', 'GPT, before the first partition'),
    (D, 'table != .none && !logical', 'table != .none', 'a disk with logical partitions: deleting'),
    (J, 'size <= g.size && ', '', 'larger than the free place'),
    (J, '$0.start == p.start && $0.size == p.size } }', '$0.bsd == p.bsd } }', 'the partition is found by where it lies'),
    (C, '            try release(p, now, t, said)\n            said(L("Changing the partition table"))', '            said(L("Changing the partition table"))', 'deleted: closed first, without force'),
    (C, '["unmount", p.bsd]', '["unmount", "force", p.bsd]', 'deleted: closed first, without force'),
    (C, '            _ = try verified(d, t, images)\n', '', 'another disk while the window with the password is open: the table is not touched'),
    (C, 'if !begun || job.lost == nil && left.contents == now.contents {', 'if !begun || left.contents == now.contents {', 'it is not said that nothing has changed'),
    (C, '    guard job.isDone(now, after) else { throw Trouble.failed(nil) }\n', '', 'afterwards: it is not called done'),
    (C, '            case Trouble.password: throw Trouble.noAccess\n', '', 'no password for the table'),
    (T, 'lines.count == d.entries, ', '', 'one more partition in the table: not touched'),
    (T, 'd.partitions.allSatisfy({ p in lines.contains { $0.start == p.start && $0.size == p.size } })', 'true', 'a partition is not in the table: not touched'),
    (T, '            !lines.contains(where: { $0.start < start + size && start < $0.start + $0.size }),\n', '', 'over a partition'),
    (T, '[0x05, 0x0F, 0x85, 0xEE].contains($0.type)', '[0xEE].contains($0.type)', 'an extended partition'),
    (T, '[0x05, 0x0F, 0x85, 0xEE].contains($0.type)', '[0x05, 0x0F, 0x85].contains($0.type)', 'the table that guards a GPT'),
    (D, '(free, last) = (p.start + p.size, p.bsd)', '(free, last) = (p.start, p.bsd)', 'between and after, a hidden partition counts'),
    (P, 'title = L("Delete the partition “\\(x.name)”?")', 'title = L("Delete the partition “\\(d.name)”?")', 'deleting: the partition is named'),
    (P, 'held.partitions.removeAll { $0.start != place }', '_ = place', 'in use: only those who hold this partition are looked for'),
    (B, 'guard let job = consent?.on(now) else { return showDisk(now) }', 'guard let job = consent else { return showDisk(now) }', 'more files on it: the page is new'),
    (D, '!locked && !raid && writable && table', 'table', 'the disk of the Mac: no way to change it'),
]

def run(case):
    """The names of the checks that are red; None if the code could not be built."""
    with tempfile.TemporaryDirectory() as t:
        for d in ('Sources', 'Checks'): shutil.copytree(f'{ROOT}/{d}', f'{t}/{d}')
        shutil.copytree(f'{ROOT}/Resources', t, dirs_exist_ok=True)
        if case:
            file, old, new, _ = case; s = open(f'{t}/{file}').read(); assert s.count(old) == 1, f'{file}: {s.count(old)} places: {old}'
            open(f'{t}/{file}', 'w').write(s.replace(old, new))
        code = [f for f in glob.glob(f'{t}/Sources/*.swift') if not f.endswith('/main.swift')] + glob.glob(f'{t}/Checks/*.swift')
        b = sp.run(['swiftc', '-Onone', '-suppress-warnings', '-swift-version', '5', '-module-name', 'Silidisk', '-D', 'CHECKS', '-target', 'arm64-apple-macos26.0', '-import-objc-header', HEADER, *code, ENGINE, '-o', f'{t}/p'], capture_output=True, text=True)
        if b.returncode: return print(b.stderr[-600:])
        red = []
        for part in ('guards', 'real'):
            r = sp.run([f'{t}/p', part, '', '-AppleLanguages', '(ru)', '-AppleLocale', 'ru_RU'], capture_output=True, text=True)
            assert 'passed' in r.stdout or 'failed' in r.stdout, r.stderr[-600:]
            red += [l[8:].strip() for l in r.stdout.splitlines() if l.startswith('  ERROR')]
        return red

with cf.ThreadPoolExecutor(5) as pool: found = list(pool.map(run, [None] + CASES))
print('the code as it is:', 'green' if found[0] == [] else f'RED {found[0]}'); bad = found[0] != []
for (_, _, _, want), red in zip(CASES, found[1:]):
    ok = red is not None and any(want in l for l in red); bad |= not ok
    print('  noticed ' if ok else '  MISSED  ', want, '' if ok else red)
print(f'{len(CASES)} protections'); sys.exit(bad)
