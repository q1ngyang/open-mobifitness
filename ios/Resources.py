"""Build the native catalog from the same translations and artwork as Android."""
import csv
import json
from pathlib import Path
import re
import shutil
import sys
import xml.etree.ElementTree as ET

target = Path(sys.argv[1])
debug = sys.argv[2] == 'Debug'
base = Path('app/src/main')
languages = {'en': '', 'zh-Hans': '-b+zh+Hans', 'zh-Hant': '-b+zh+Hant', 'ko': '-ko', 'de': '-de', 'ja': '-ja'}
labels = {}
for locale, suffix in languages.items():
    entries = {}
    for flavor in (['main', 'debug'] if debug else ['main']):
        folder = base.parent / flavor / 'res' / ('values' + suffix)
        for path in sorted(folder.glob('*.xml')):
            for label in ET.parse(path).findall('string'):
                key = label.attrib['name']
                text = ''.join(label.itertext()).replace("\\'", "'").replace('\\"', '"').replace('\\n', '\n')
                text = re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m[1],16)), text)
                if not debug and key in ('demo_description', 'start_demo', 'exit_demo', 'debug_build_help'):
                    continue
                entries[key] = text
    labels[locale] = entries

titles = dict(re.findall(r'"(\w+)" -> R.string.(\w+)', (base / 'java/org/openmobifitness/app/WorkoutLabels.kt').read_text()))
programs = []
with Path('ios/Data/Programs.csv').open(encoding='utf-8-sig') as stream:
    for row in csv.DictReader(stream):
        key = row['workout_id']
        if int(row['step_index']) == 0:
            title = row['title'][1:]
            assert all(titles[title] in labels[lang] for lang in languages)
            programs.append(dict(id=key, title=title, nameKey=titles[title], machine=row['machine'],
                                 stages=[], builtin=True, sound=row['sound']=='true',
                                 vibration=row['vibration']=='true', frequency={'mode':'OFF'}, heart={'mode':'OFF'}))
        p = programs[-1]
        assert p['id'] == key and len(p['stages']) == int(row['step_index'])
        assert row['default_frequency_enabled'] == row['default_heart_enabled'] == 'false'
        assert not any(row['default_'+metric+'_'+bound] for metric in ('heart','frequency') for bound in ('lower','upper'))
        stage = dict(id=row['stage_id'], kind=row['stage_kind'], condition=row['condition'], target=float(row['target']))
        for k, column, cast in [('percent','resistance_percent',int), ('speed','speed_target_mps',float),
                                ('incline','incline_target_percent',float)]:
            if row[column]:
                stage[k] = cast(row[column])
        for k in ('frequency', 'heart'):
            stage[k] = {'mode':row[k+'_mode']}
            for bound in ('lower', 'upper'):
                if row[k+'_'+bound]:
                    stage[k][bound] = float(row[k+'_'+bound])
        p['stages'].append(stage)
assert [sum(p['machine']==machine for p in programs) for machine in ('ELLIPTICAL','BIKE','ROWER','TREADMILL')] == [21,21,14,14]
assert len(set(p['id'] for p in programs)) == 70
(target / 'Catalog.json').write_text(json.dumps(dict(labels=labels, programs=programs), ensure_ascii=False, separators=(',', ':')))
images = target / 'Brand.xcassets/Wordmark.imageset'
images.mkdir(parents=True,exist_ok=True)
for style in ('light','dark'):
    shutil.copyfile(base / 'res/drawable-nodpi' / ('brand_'+style+'.png'),images / (style+'.png'))
(images / 'Contents.json').write_text(json.dumps({'images':[
    {'idiom':'universal','filename':'light.png','scale':'1x'},
    {'idiom':'universal','filename':'dark.png','scale':'1x','appearances':[{'appearance':'luminosity','value':'dark'}]}],
    'info':{'author':'xcode','version':1}}))
