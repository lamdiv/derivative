#!/usr/bin/env python3
"""Generate and verify a signed Sparkle feed from a notarized release DMG.

Publish release assets first, then deploy appcast.xml unchanged to the website.
"""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from sparkle import dependency, LOCK, ROOT

NS = {'sparkle': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}


def generate(version):
    release = json.loads((ROOT / 'release.json').read_text())
    if version != release['version']:
        raise RuntimeError('Release must match native/release.json')
    directory = ROOT.parent / 'release' / version
    name = f'Derivative-{version}-macos-arm64.dmg'
    manifest = json.loads((directory / 'build-info.json').read_text())
    if not manifest['notarized'] or manifest['signing'] != 'Developer ID':
        raise RuntimeError('Updates require Developer ID signing and Apple notarization')
    if int(manifest['bundleVersion']) != release['build']:
        raise RuntimeError('Build number does not match the release')
    tools = dependency() / 'bin'
    key = subprocess.check_output([tools / 'generate_keys', '--account', LOCK['keychainAccount'], '-p'], text=True).strip()
    if key != LOCK['publicEDKey']:
        raise RuntimeError('Keychain update key does not match the public key embedded in the app')
    subprocess.run(['xcrun', 'stapler', 'validate', directory / name], check=True)
    with tempfile.TemporaryDirectory(prefix='derivative-appcast-') as temporary:
        work = Path(temporary)
        shutil.copy2(directory / name, work / name)
        subprocess.run([tools / 'generate_appcast', '--account', LOCK['keychainAccount'],
                        '--maximum-deltas', '0', '--download-url-prefix',
                        f'https://github.com/lamdiv/derivative/releases/download/v{version}/',
                        '--full-release-notes-url', f'https://github.com/lamdiv/derivative/releases/tag/v{version}',
                        '--link', 'https://derivativebrowser.com', work], check=True)
        feed = work / 'appcast.xml'
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', feed], check=True)
        tree = ET.parse(feed)
        items = tree.findall('./channel/item')
        if len(items) != 1 or items[0].find('sparkle:version', NS).text != str(release['build']):
            raise RuntimeError('Unexpected version in generated feed')
        enclosure = items[0].find('enclosure')
        if enclosure.get('url') != f'https://github.com/lamdiv/derivative/releases/download/v{version}/{name}':
            raise RuntimeError('Unexpected update download URL')
        signature = enclosure.get('{'+NS['sparkle']+'}edSignature')
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', directory / name, signature], check=True)
        shutil.copy2(feed, directory / 'appcast.xml')
    print(f'Signed update feed: {directory / "appcast.xml"}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', default=json.loads((ROOT / 'release.json').read_text())['version'])
    generate(parser.parse_args().version)
