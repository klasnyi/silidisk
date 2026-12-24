"""Takes the protections out of a copy of the code one by one: the check of each must turn red. `guards` has no access to real disks, `real` only reads them.
Run: ./build.sh guards"""
import concurrent.futures as cf, glob, os, shutil, subprocess as sp, sys, tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE, HEADER = os.environ['SILIDISK_LIBRARY'], os.environ['SILIDISK_HEADER']
E, B, R = 'Sources/Eraser.swift', 'Sources/Browser.swift', 'Sources/Reader.swift'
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
    (E, '        let still = try verified(d, t, images).partitions\n        guard still.map(\\.bsd) == [part.bsd], still[0].mounts.isEmpty else { throw Trouble.changed }\n', '', 'replaced while the window with the password is open: nothing is written'),
    (E, 'default: throw Trouble.ntfs("\\(error)")', 'default: throw error', 'replaced: the person is not told that nothing has been erased'),
    (B, 'return L("The format is not recognised, there may be files on the disk.")', 'return L("An empty disk. \\("")")', 'an unknown format before erasing'),
    (B, 'label(L("The format is not recognised, there may be files on the disk"), 13, .semibold)', 'label(L("An empty disk. \\("")"), 13, .semibold)', 'an unknown format is called so'),
    (B, 'L("Now"), d.partitions,', 'L("Now"), [after],', 'now and after'),
    (B, '        if d.locked {', '        if false {', 'the built-in disk: no buttons to erase or eject'),
    (B, '        erase.isEnabled = false\n', '', 'no tick — no erasing, and never by Return'),
    (E, '    guard !now.raid else { throw Trouble.locked }\n', '', 'a part of a RAID set'),
    (E, ', still[0].mounts.isEmpty', '', 'connected while the window with the password is open'),
    (B, 'guard let d = disks.first(where: { $0.id == asked.id }) else { return self.start() }', 'let d = asked', 'files copied after a failure are seen'),
    (E, '        if begun {', '        if false {', 'a failure after the partition table is written'),
    (B, 'guard let d = disks.first(where: { $0.id == old.id }) else { return start() }', 'let d = old', 'taken out after formatting: its page is not shown'),
    (B, 'return showFailed(d, trouble ?? .lost)', 'if let trouble { showFailed(d, trouble) } else { showDone(d) }; return', 'the disk is not found after the work'),
    (R, '"/dev/" + $0.bsd == root', '"/dev/" + $0.bsd == "/"', 'the disk macOS works from is locked'),
    (R, 'whole.yes(kDADiskDescriptionDeviceInternalKey) != false', 'whole.yes(kDADiskDescriptionDeviceInternalKey) == nil', 'the disk macOS works from is locked'),
    (B, 'now.partitions != shown?.partitions', 'false', 'the disk has changed: the page is new, without the tick'),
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
