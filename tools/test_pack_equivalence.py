"""Compare every shipped vocabulary body to the approved importer output."""
import json
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = '9d5059a57dcc6392b0e1f81f33237c6c17742ae3'
total = 0
for name in ('cet4', 'cet6', 'npee'):
    path = f'assets/packs/{name}.json'
    old = json.loads(subprocess.check_output(['git', 'show', f'{BASE}:{path}'], cwd=ROOT))
    new = json.loads((ROOT / path).read_text(encoding='utf-8'))
    assert old['count'] == new['count'] == len(new['cards'])
    for prior, current in zip(old['cards'], new['cards']):
        expected = prior['front'] if not prior['back'].strip() else prior['front'] + '\n\n' + prior['back']
        assert current['content'].encode('utf-8') == expected.encode('utf-8')
        assert current['tag'] == prior['tag']
        assert set(current) == {'content', 'tag'}
        total += 1
    print(f'{name}: {len(new["cards"])} bodies byte-for-byte equivalent')
assert subprocess.check_output(['git', 'diff', BASE, '--', 'tools/wordlists'], cwd=ROOT) == b''
print(f'PASS: {total} bodies equivalent; upstream wordlists unchanged')
