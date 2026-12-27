#!/usr/bin/env python3
"""Select an installed stable Xcode with iOS >=26; never assume an SDK path."""
import json
import os
import pathlib
import re
import subprocess

candidates = []
for app in pathlib.Path('/Applications').glob('Xcode*.app'):
    if 'beta' in app.name.lower():
        continue
    developer = str(app / 'Contents/Developer')
    env = dict(os.environ, DEVELOPER_DIR=developer)
    result = subprocess.run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'], env=env, text=True, capture_output=True)
    if result.returncode == 0:
        version = tuple(int(part) for part in result.stdout.strip().split('.'))
        if version[0] >= 26:
            candidates.append((version, developer))
if not candidates:
    raise SystemExit('No installed stable Xcode with iOS SDK >=26')
version, developer = max(candidates)
subprocess.run(['sudo', 'xcode-select', '-s', developer], check=True)
subprocess.run(['xcodebuild', '-version'], check=True)
subprocess.run(['xcodebuild', '-showsdks'], check=True)
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', 'available', '-j']))['devices']
matches = []
for runtime, entries in devices.items():
    match = re.search(r'iOS-(\d+)-(\d+)', runtime)
    if not match or int(match[1]) < 26:
        continue
    for device in entries:
        if device['name'].startswith('iPhone') and device.get('isAvailable'):
            matches.append(((int(match[1]), int(match[2])), device['name'], device['udid']))
if not matches:
    raise SystemExit('No available iPhone simulator with iOS >=26')
runtime, name, udid = max(matches)
print(f'Selected {developer}, SDK {version}, simulator {name} {runtime}, {udid}')
with open(os.environ['GITHUB_ENV'], 'a', encoding='utf-8') as output:
    output.write(f'DEVELOPER_DIR={developer}\nSIMULATOR_ID={udid}\n')
pathlib.Path('artifacts').mkdir(exist_ok=True)
pathlib.Path('artifacts/toolchain.json').write_text(json.dumps({'xcode': developer, 'sdk': version, 'simulator': name, 'runtime': runtime, 'udid': udid}, indent=2))
