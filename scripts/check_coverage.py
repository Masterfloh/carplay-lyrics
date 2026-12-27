#!/usr/bin/env python3
"""Fail if LyricsCore's line coverage is below 90 %."""
import json
import sys

files = json.load(open(sys.argv[1], encoding='utf-8'))['data'][0]['files']
total = covered = 0
for file in files:
    if '/Sources/LyricsCore/' not in file['filename']:
        continue
    lines = file['summary']['lines']
    total += lines['count']
    covered += lines['covered']
    print(f"{lines['percent']:6.1f} %  {file['filename'].rsplit('/', 1)[-1]}")
percent = 100 * covered / max(1, total)
print(f'{percent:6.1f} %  total')
sys.exit(0 if total and percent >= 90 else 'Coverage below 90 %')
