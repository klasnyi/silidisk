"""Four disks as Windows makes them, for Checks/Keep.swift, and what Windows itself reads there: `clean` can get another format with
its files kept, `hard` has everything macOS shows wrong or not at all, `pulled` and `rest` were taken out without ejecting. Run: python Checks/ntfs.py <folder>"""
import hashlib, json, os, shutil, subprocess as sp, sys, time, unicodedata as u

FOLDER = os.path.abspath(sys.argv[1]); os.makedirs(FOLDER, exist_ok=True)
V, X = 'T:\\', '\\\\?\\T:\\'  # the second one takes names Windows itself would not
# What a Mac writes for the characters Windows does not take, and what macOS shows for it.
SIGNS = {'\uf020': '"', '\uf021': '*', '\uf022': ':', '\uf023': '<', '\uf024': '>', '\uf025': '?', '\uf027': '|', '\uf02a': '\uf8ff'}
EMPTY = b'AFP\0\0\0\1\0' + bytes(4) + b'\0\0\0\x80' + bytes(44)  # Finder leaves it on a server beside every file it has copied
NOBODYS = {'Zone.Identifier', 'com.apple.provenance', 'com.apple.macl', 'AFP_AfpInfo', 'AFP_Resource'}

def run(*a):
    r = sp.run(a, capture_output=True, text=True, errors='replace')
    assert r.returncode == 0, f'{a}: {r.stdout}{r.stderr}'
def diskpart(*lines):
    p = os.path.join(FOLDER, 'diskpart.txt')
    with open(p, 'w') as f: f.write('\n'.join(lines))
    run('diskpart', '/s', p); os.remove(p)

def make(name, hard):
    image = os.path.join(FOLDER, name + '.vhd'); items = {}
    diskpart(f'create vdisk file="{image}" maximum=200 type=fixed', f'select vdisk file="{image}"', 'attach vdisk',
             'create partition primary', 'format fs=ntfs label=SOURCE quick', 'assign letter=T')
    text = ('Строка, которая хорошо сжимается. ' * 9000).encode(); noise = os.urandom(3_000_000)
    def put(path, data, why='', streams={}):
        """`why`: what the app has to say about the file."""
        os.makedirs(os.path.dirname(X + path) or X, exist_ok=True)
        with open(X + path, 'wb') as f: f.write(data)
        for s, value in streams.items():
            with open(f'{X}{path}:{s}', 'wb') as f: f.write(value)
        kept = {s: v.decode() for s, v in streams.items() if s not in NOBODYS}
        shown = ''.join(chr(ord(c) - 0xF000) if '\uf001' <= c <= '\uf01f' else SIGNS.get(c, c) for c in path)
        items[shown.replace('\\', '/')] = {'why': why, 'sum': hashlib.sha256(data).hexdigest(), 'streams': kept}
    put('Обычные\\фото.bin', noise); put('Обычные\\пустой.txt', b''); put('Обычные\\маленький.txt', b'abc')
    for n in range(60): put(f'Много\\{n}.bin', os.urandom(n * 411))
    put('Сжатые\\текст.txt', text); put('Сжатые\\шум.bin', noise); run('compact', '/c', '/s:T:\\Сжатые', '/i')
    sparse = b'a' + bytes(5_000_000) + b'end'
    put('Разреженный.bin', b'a'); run('fsutil', 'sparse', 'setflag', V + 'Разреженный.bin')
    with open(X + 'Разреженный.bin', 'r+b') as f: f.seek(5_000_001); f.write(b'end')
    items['Разреженный.bin']['sum'] = hashlib.sha256(sparse).hexdigest()
    put('Потоки\\файл.txt', b'main', streams={'second': b'second stream' * 100})
    put('Потоки\\из интернета.txt', b'main', streams={'Zone.Identifier': b'[ZoneTransfer]\r\nZoneId=3\r\n'})
    put('С Mac\\из другой программы.txt', b'main', streams={'com.apple.provenance': b'\1\2', 'com.apple.macl': bytes(72), 'com.apple.test': b'kept'})
    put('С Mac\\с сервера.txt', b'main', streams={'AFP_AfpInfo': EMPTY, 'AFP_Resource': b''})
    put('С Mac\\отчёт 12\uf02230\uf025.txt', b'signs'); put('С Mac\\папка\uf0221\\\uf02a.txt', b'inside')
    put('Признаки\\древний.txt', b'1601'); os.utime(X + 'Признаки\\древний.txt', (-11644473599, -11644473599))
    put('Имена\\CON', b'con'); put('Имена\\🎉👨‍👩‍👧.txt', b'emoji'); put('Имена\\' + u.normalize('NFC', 'Ёжик и йод') + '.txt', b'nfc')
    put('Имена\\._сирота', b'no pair'); put('Имена\\._пара.txt', b'like any other file'); put('Имена\\пара.txt', b'pair')
    put('Признаки\\скрытый.txt', b'hidden file'); run('attrib', '+h', '+r', V + 'Признаки\\скрытый.txt')
    put('Ссылки\\цель.txt', b'target'); os.link(X + 'Ссылки\\цель.txt', X + 'Ссылки\\жёсткая.txt')
    items['Ссылки/жёсткая.txt'] = dict(items['Ссылки/цель.txt'])
    if hard:
        run('fltmc', 'attach', 'wof', 'T:')
        for a in ('lzx', 'xpress4k'):
            put(f'Программы\\{a}.txt', text, 'packed'); run('compact', '/c', f'/exe:{a}', f'{V}Программы\\{a}.txt')
        put('Шифр\\тайна.txt', text, 'encrypted'); run('cipher', '/e', V + 'Шифр\\тайна.txt')
        os.makedirs(X + 'Регистр'); run('fsutil', 'file', 'setCaseSensitiveInfo', V + 'Регистр', 'enable')
        put('Регистр\\Aa.txt', b'first', 'sameName'); put('Регистр\\aA.txt', b'second', 'sameName')
        for form in ('NFC', 'NFD'): put('Формы\\' + u.normalize(form, 'йод.txt'), form.encode(), 'sameName')
        put('Имена\\конец.', b'dot', 'unreadable'); put('Имена\\конец ', b'space', 'unreadable')
        put('Имена\\' + 'я' * 251 + '.txt', b'long', 'unreadable')
        deep = 'Глубоко\\' + '\\'.join(f'папка с длинным именем {i}' for i in range(45)) + '\\дно.txt'
        put(deep, b'deep'); items.pop(deep.replace('\\', '/'))  # a folder above it stands in the way first
        put('Потоки\\длинный.txt', b'main', 'attributes', {'s' * 200: b'macOS does not show this one'})
        # A colour of Finder: macOS does not show it on NTFS.
        put('Потоки\\цветной.txt', b'main', 'attributes', {'AFP_AfpInfo': EMPTY[:25] + b'\x0c' + EMPTY[26:]})
        put('Имена\\\ud7ff.txt', b'no such letter')  # a Mac does not take it, but this disk stays as it is for other reasons
        put('Признаки\\системный.txt', b's', 'special'); run('attrib', '+s', V + 'Признаки\\системный.txt')
        for kind, link, to in (([], 'символьная', 'Ссылки\\цель.txt'), (['/d'], 'символьная-папка', 'Обычные'),
                               (['/j'], 'соединение', 'Обычные'), ([], 'в никуда', 'нет такого')):
            run('cmd', '/c', 'mklink', *kind, f'{V}Ссылки\\{link}', V + to); items[f'Ссылки/{link}'] = {'why': 'link'}
    with open(os.path.join(FOLDER, name + '.json'), 'w', encoding='utf-8') as f: json.dump(items, f, ensure_ascii=False, indent=1)
    run('chkdsk', 'T:')
    diskpart(f'select vdisk file="{image}"', 'detach vdisk')
    print(name, len(items))

def pulled():
    """Pulled out of Windows without ejecting: `pulled` at once, and a part of its files is only in the log of Windows, `rest` after a while
    of rest. The list is of what Windows finds after it has gone through that log."""
    image, rest, live = (os.path.join(FOLDER, n + '.vhd') for n in ('pulled', 'rest', 'live'))
    diskpart(f'create vdisk file="{live}" maximum=200 type=fixed', f'select vdisk file="{live}"', 'attach vdisk',
             'create partition primary', 'format fs=ntfs label=SOURCE quick', 'assign letter=T')
    def save(folder, count):
        os.makedirs(X + folder, exist_ok=True)
        for n in range(count):
            with open(f'{X}{folder}\\{n}.bin', 'wb') as f: f.write(bytes([n % 251]) * 5000); f.flush(); os.fsync(f.fileno())
    save('Прежние', 50); run('fsutil', 'volume', 'flush', 'T:'); save('Новые', 200)
    disk = sp.run(['powershell', '-c', f'(Get-DiskImage -ImagePath "{live}").Number'], capture_output=True, text=True).stdout.strip()
    def take(to):
        with open(rf'\\.\PhysicalDrive{disk}', 'rb', buffering=0) as a, open(to, 'wb') as b:
            for _ in range(200): b.write(a.read(1 << 20))
    take(image); time.sleep(40); take(rest)
    diskpart(f'select vdisk file="{live}"', 'detach vdisk')
    for to in (image, rest):
        with open(live, 'rb') as a, open(to, 'ab') as b: a.seek(-512, 2); b.write(a.read())  # what makes a disk image of it
    os.remove(live); shutil.copyfile(image, live)
    diskpart(f'select vdisk file="{live}"', 'attach vdisk'); time.sleep(5)
    letter = sp.run(['powershell', '-c', f'(Get-DiskImage -ImagePath "{live}" | Get-Disk | Get-Partition | Where-Object DriveLetter).DriveLetter'], capture_output=True, text=True).stdout.strip()
    there = sorted(os.path.join(r, n)[3:].replace('\\', '/') for r, _, ns in os.walk(letter + ':\\') for n in ns if 'System Volume' not in r)
    diskpart(f'select vdisk file="{live}"', 'detach vdisk'); os.remove(live)
    with open(os.path.join(FOLDER, 'pulled.json'), 'w', encoding='utf-8') as f: json.dump(there, f, ensure_ascii=False)
    print('pulled', len(there), 'letter', letter)

make('clean', False)
make('hard', True)
pulled()
