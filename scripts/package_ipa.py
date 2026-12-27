#!/usr/bin/env python3
"""Package ad-hoc-signed inputs for Sideloadly; these are not provisioned IPAs."""
import json
import pathlib
import plistlib
import shutil
import subprocess
import tempfile
import zipfile

root = pathlib.Path(__file__).resolve().parents[1]
source = root / 'build/device/Build/Products/Release-iphoneos/LyricsApp.app'
if not source.is_dir():
    raise SystemExit(f'Missing device build: {source}')
output = root / 'artifacts'
output.mkdir(exist_ok=True)

def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()

for variant in ['FreeSigning', 'AppGroups']:
    with tempfile.TemporaryDirectory(prefix='carplay-ipa-') as scratch:
        payload = pathlib.Path(scratch) / 'Payload'
        payload.mkdir()
        app = payload / source.name
        shutil.copytree(source, app)
        app_info = plistlib.loads((app / 'Info.plist').read_bytes())
        extensions = list((app / 'PlugIns').glob('*.appex'))
        assert len(extensions) == 1, 'Expected exactly one embedded widget extension'
        report = {'variant': variant, 'provisioned': False, 'targets': []}
        for framework in app.rglob('*.framework'):
            run('codesign', '--force', '--sign', '-', str(framework))
        for bundle in extensions + [app]:
            info = plistlib.loads((bundle / 'Info.plist').read_bytes())
            bundle_id = info['CFBundleIdentifier']
            if bundle != app:
                assert bundle_id.startswith(app_info['CFBundleIdentifier'] + '.')
                assert info['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.widgetkit-extension'
            assert info['UIDeviceFamily'] == [1], info['UIDeviceFamily']
            assert (info['CFBundleShortVersionString'], info['CFBundleVersion']) == (app_info['CFBundleShortVersionString'], app_info['CFBundleVersion'])
            binary = bundle / info['CFBundleExecutable']
            assert b'fake-services' not in binary.read_bytes(), 'Test code in a Release build'
            architecture = run('lipo', '-archs', str(binary))
            assert architecture == 'arm64', architecture
            entitlements = {
                'application-identifier': '0000000000.' + bundle_id,
                'com.apple.developer.team-identifier': '0000000000',
                'keychain-access-groups': ['0000000000.org.carplaylyrics.shared'],
            }
            if variant == 'AppGroups':
                entitlements['com.apple.security.application-groups'] = ['group.org.carplaylyrics.personal']
            path = pathlib.Path(scratch) / (bundle.name + '.entitlements')
            path.write_bytes(plistlib.dumps(entitlements))
            run('codesign', '--force', '--sign', '-', '--entitlements', str(path), str(bundle))
            signed = subprocess.check_output(['codesign', '-d', '--entitlements', ':-', str(bundle)], stderr=subprocess.DEVNULL)
            actual = plistlib.loads(signed)
            assert actual == entitlements, (actual, entitlements)
            assert not any('carplay' in key.lower() or key in ('aps-environment', 'com.apple.developer.aps-environment') for key in actual)
            assert 'CPTemplateApplicationSceneSessionRoleApplication' not in str(info)
            report['targets'].append({'bundleID': bundle_id, 'architecture': architecture, 'entitlements': actual})
        assert app_info['NSSupportsLiveActivities'] is True
        assert app_info['UIBackgroundModes'] == ['audio']
        assert 'carplay-lyrics-auth' in app_info['CFBundleURLTypes'][0]['CFBundleURLSchemes']
        run('codesign', '--verify', '--deep', '--strict', str(app))
        ipa = output / f'CarPlayLyrics-{variant}.ipa'
        with zipfile.ZipFile(ipa, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
            for path in payload.rglob('*'):
                if path.is_file():
                    archive.write(path, path.relative_to(payload.parent))
        with zipfile.ZipFile(ipa) as archive:
            assert any('/PlugIns/' in name and name.endswith('/Info.plist') for name in archive.namelist())
        (output / f'IPA-VERIFY-{variant}.json').write_text(json.dumps(report, indent=2))
        print(f'Verified {ipa.name}: arm64, widget, bundle IDs, plist keys and ad-hoc entitlements. Requires re-signing.')
