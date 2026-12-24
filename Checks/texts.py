"""Every text of the app has a Russian translation with the same values in it. The compiler lists the texts of the code."""
import collections, glob, json, plistlib, re, subprocess, sys
here = sys.argv[1]
texts = {e['key'] for f in glob.glob(f'{here}/*.stringsdata') for t in json.load(open(f))['tables'].values() for e in t}
pack = plistlib.loads(subprocess.check_output(['plutil', '-convert', 'xml1', '-o', '-', f'{here}/ru.lproj/Localizable.strings'])) | {k: k for k in plistlib.load(open(f'{here}/ru.lproj/Localizable.stringsdict', 'rb'))}
values = lambda s: collections.Counter(re.findall(r'%(?:\d+\$)?(@|lld)', s))
wrong = [('no translation', k) for k in texts - set(pack)] + [('not in the code', k) for k in set(pack) - texts] + [('other values', k) for k in texts & set(pack) if values(k) != values(pack[k])]
print('  ERROR' if wrong or len(texts) < 100 else '  ok   ', f'Russian: {len(pack)} of {len(texts)} texts', *(f'\n        {w}: {k}' for w, k in sorted(wrong))); sys.exit(bool(wrong or len(texts) < 100))
