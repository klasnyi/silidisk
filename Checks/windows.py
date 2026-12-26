"""Windows looks at the disks the app has divided: python windows.py <folder with disks.json and the raw images>. Elevated Windows only.
Every partition has to be there with its format, size and name, chkdsk has to find nothing, the files have to be what was written on the Mac."""
import hashlib, json, os, struct, subprocess as sp, sys, time, uuid

F = os.path.abspath(sys.argv[1])
red = 0


def check(what, good, got=''):
    global red
    print('  ok    ' if good else '  ERROR ', what, '' if good else got, flush=True)
    red += not good


def ps(command):
    r = sp.run(['powershell', '-NoProfile', '-Command', '[Console]::OutputEncoding=[Text.Encoding]::UTF8; ' + command], capture_output=True, text=True, encoding='utf-8')
    assert r.returncode == 0, r.stderr
    return r.stdout


def vhd(raw):
    """A raw image with 512 bytes at the end is a fixed VHD."""
    size = os.path.getsize(raw)
    c = min(65535, size // 512 // (16 * 63))
    foot = struct.pack('>8sIIQI4sI4sQQHBBII16sB', b'conectix', 2, 0x10000, 0xFFFF_FFFF_FFFF_FFFF, int(time.time()) - 946684800, b'slds', 0x10000, b'Wi2k', size, size, c, 16, 63, 2, 0, uuid.uuid4().bytes, 0).ljust(512, b'\0')
    foot = foot[:64] + struct.pack('>I', ~sum(foot) & 0xFFFF_FFFF) + foot[68:]
    with open(raw, 'ab') as f: f.write(foot)
    new = raw[:-4] + '.vhd'
    os.rename(raw, new)
    return new


for d in json.load(open(F + '/disks.json', encoding='utf-8')):
    path = vhd(f'{F}/{d["name"]}.cdr')
    try:
        ps(f"Mount-DiskImage -ImagePath '{path}' | Out-Null")
        for _ in range(40):
            got = json.loads(ps(f"$d = Get-DiskImage -ImagePath '{path}' | Get-Disk; $p = @($d | Get-Partition | Where-Object Type -notin 'System','Reserved' | ForEach-Object {{ $v = $_ | Get-Volume; @{{start=$_.Offset; size=$_.Size; letter=[string]$_.DriveLetter; format=$v.FileSystem; label=$v.FileSystemLabel}} }}); @{{table=[string]$d.PartitionStyle; parts=$p}} | ConvertTo-Json -Depth 4"))
            parts = sorted(got['parts'], key=lambda p: p['start'])
            if len(parts) == len(d['volumes']) and all(p['letter'].strip('\0 ') and p['format'] for p in parts): break
            time.sleep(.5)
        name = d['name']
        check(f'{name}: the table', got['table'] == d['table'], got['table'])
        check(f'{name}: {len(d["volumes"])} partitions in their places', [(p['start'], p['size']) for p in parts] == [(v['start'], v['size']) for v in d['volumes']], (parts, d['volumes']))
        for p, v in zip(parts, d['volumes']):
            root, who = p['letter'].strip('\0 ') + ':', f'{name}, «{v["label"]}», {v["format"]}'
            check(f'{who}: the format and the name', (p['format'].upper(), p['label']) == (v['format'].upper(), v['label']), p)
            if v['text']:
                try: text = open(root + '\\Файл Ёж.txt', encoding='utf-8').read()
                except OSError as x: text = str(x)
                check(f'{who}: the file from the Mac', text == v['text'], text)
            if v['dates']:  # as Explorer shows them: from the folder, before anybody has opened the files
                shown, left = {}, ['']
                while left:
                    at = left.pop()
                    for e in os.scandir('\\\\?\\' + root + '\\' + at.replace('/', '\\')):
                        own = at + '/' + e.name if at else e.name
                        s = e.stat(follow_symlinks=False)
                        if e.is_dir(follow_symlinks=False): left += [own] if e.name != 'System Volume Information' else []
                        else: shown[own] = [s.st_birthtime_ns, s.st_mtime_ns]
                bad = [(f, d, shown.get(f)) for f, d in v['dates'].items() if shown.get(f) != d]
                check(f'{who}: the folders show the right dates of {len(v["dates"])} files', len(v['dates']) > 300 and not bad, bad[:3])
            if v['files'] or name.startswith('kept'):
                bad = []
                for file, was in v['files'].items():
                    try: now = hashlib.sha256(open('\\\\?\\' + root + '\\' + file.replace('/', '\\'), 'rb').read()).hexdigest()
                    except OSError as x: now = str(x)
                    if now != was: bad.append((file, now))
                check(f'{who}: every file that was kept, {len(v["files"])} of them', len(v['files']) > 300 and not bad, bad[:5])
            for when in ('', ' after Windows has written to it'):
                c = sp.run(['chkdsk', root], capture_output=True, text=True, errors='replace')
                check(f'{who}: chkdsk finds nothing{when}', c.returncode == 0, c.stdout[-900:])
                if not when: open(root + '\\from Windows.txt', 'w').write('x' * 100_000)
    finally:
        ps(f"Dismount-DiskImage -ImagePath '{path}' | Out-Null")
print('all passed' if not red else f'failed: {red}')
sys.exit(bool(red))
