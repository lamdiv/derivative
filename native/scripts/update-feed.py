#!/usr/bin/env python3
"""Generate and verify a signed Sparkle feed from a notarized release DMG.

When an earlier notarized release is present in release/, a delta update from it
is generated, applied to the old app, and checked against the new app. Upload the
.delta file with the other release assets.

Publish release assets first, then deploy appcast.xml unchanged to the website.
"""
import argparse
import hashlib
import os
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from contextlib import contextmanager

from sparkle import dependency, LOCK, ROOT

NS = {'sparkle': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}


def notarized_release(directory):
    try:
        manifest = json.loads((directory / 'build-info.json').read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return None
    if not manifest.get('notarized') or manifest.get('signing') != 'Developer ID':
        return None
    dmg = directory / f'Derivative-{directory.name}-macos-arm64.dmg'
    return (int(manifest['bundleVersion']), dmg) if dmg.exists() else None


def previous_release(build, requested=None):
    base = ROOT.parent / 'release'
    candidates = [base / requested] if requested else sorted(base.iterdir())
    found = [r for r in (notarized_release(d) for d in candidates if d.is_dir()) if r and r[0] < build]
    if requested and not found:
        raise RuntimeError(f'No notarized release {requested} to build a delta from')
    return max(found) if found else None


@contextmanager
def mounted(dmg):
    with tempfile.TemporaryDirectory(prefix='derivative-mount-') as point:
        subprocess.run(['hdiutil', 'attach', '-nobrowse', '-readonly', '-quiet', '-mountpoint', point, dmg], check=True)
        try:
            yield Path(point) / 'Derivative.app'
        finally:
            subprocess.run(['hdiutil', 'detach', '-quiet', point], check=True)


def snapshot(app):
    """Every file's bytes, every symlink's target, and every mode, without following links."""
    entries = {}
    for path in sorted(app.rglob('*')):
        relative = str(path.relative_to(app))
        if path.is_symlink():
            entries[relative] = ('link', os.readlink(path))
        elif path.is_file():
            entries[relative] = ('file', path.stat().st_mode, hashlib.sha256(path.read_bytes()).hexdigest())
        else:
            entries[relative] = ('dir', path.stat().st_mode)
    return entries


def verify_delta(tools, old_dmg, new_dmg, delta):
    """Apply the delta to the old app and require the exact new app, still validly signed."""
    with tempfile.TemporaryDirectory(prefix='derivative-delta-') as temporary, mounted(old_dmg) as old, mounted(new_dmg) as new:
        before, after = Path(temporary) / 'before.app', Path(temporary) / 'after.app'
        subprocess.run(['ditto', old, before], check=True)
        subprocess.run([tools / 'BinaryDelta', 'apply', before, after, delta], check=True)
        if snapshot(after) != snapshot(new):
            raise RuntimeError('Applying the delta did not reproduce the new app exactly')
        subprocess.run(['codesign', '--verify', '--deep', '--strict', after], check=True)
        subprocess.run(['xcrun', 'stapler', 'validate', after], check=True)


def generate(version, delta_from=None, no_delta=False, compression=None):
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
    # Sparkle can fail to diff some engine changes; then updates download the full app.
    previous = None if no_delta else previous_release(release['build'], delta_from)
    with tempfile.TemporaryDirectory(prefix='derivative-appcast-') as temporary:
        work = Path(temporary)
        shutil.copy2(directory / name, work / name)
        if previous:
            shutil.copy2(previous[1], work / previous[1].name)
        subprocess.run([tools / 'generate_appcast', '--account', LOCK['keychainAccount'],
                        '--maximum-deltas', '1' if previous else '0',
                        *(['--delta-compression', compression] if compression else []), '--download-url-prefix',
                        f'https://github.com/lamdiv/derivative/releases/download/v{version}/',
                        '--full-release-notes-url', f'https://github.com/lamdiv/derivative/releases/tag/v{version}',
                        '--link', 'https://derivativebrowser.com', work], check=True)
        feed = work / 'appcast.xml'
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', feed], check=True)
        tree = ET.parse(feed)
        channel = tree.find('./channel')
        for item in channel.findall('item'):
            if item.find('sparkle:version', NS).text != str(release['build']):
                channel.remove(item)
        items = tree.findall('./channel/item')
        if len(items) != 1 or items[0].find('sparkle:version', NS).text != str(release['build']):
            raise RuntimeError('Unexpected version in generated feed')
        enclosure = items[0].find('enclosure')
        if enclosure.get('url') != f'https://github.com/lamdiv/derivative/releases/download/v{version}/{name}':
            raise RuntimeError('Unexpected update download URL')
        signature = enclosure.get('{'+NS['sparkle']+'}edSignature')
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', directory / name, signature], check=True)
        deltas = items[0].findall('sparkle:deltas/enclosure', NS)
        if previous and len(deltas) != 1:
            raise RuntimeError('Expected one delta update from the previous release')
        for delta in deltas:
            if delta.get('{'+NS['sparkle']+'}deltaFrom') != str(previous[0]):
                raise RuntimeError('Delta is not from the previous release')
            file = delta.get('url').rsplit('/', 1)[1]
            if delta.get('url') != f'https://github.com/lamdiv/derivative/releases/download/v{version}/{file}':
                raise RuntimeError('Unexpected delta download URL')
            subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', work / file,
                            delta.get('{'+NS['sparkle']+'}edSignature')], check=True)
            verify_delta(tools, previous[1], directory / name, work / file)
            shutil.copy2(work / file, directory / file)
            print(f'Delta update from build {previous[0]}: {directory / file} ({(work / file).stat().st_size // 1_000_000} MB)')
        # Re-sign: removing older items changed the feed.
        tree.write(feed, xml_declaration=True, encoding='utf-8')
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], feed], check=True)
        subprocess.run([tools / 'sign_update', '--account', LOCK['keychainAccount'], '--verify', feed], check=True)
        shutil.copy2(feed, directory / 'appcast.xml')
    print(f'Signed update feed: {directory / "appcast.xml"}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', default=json.loads((ROOT / 'release.json').read_text())['version'])
    parser.add_argument('--delta-from', help='Earlier release version to build a delta update from (default: the newest notarized one in release/)')
    parser.add_argument('--delta-compression', help='Sparkle delta compression (lzma, lzfse, lz4); try another if the default fails to verify')
    parser.add_argument('--no-delta', action='store_true', help='Publish only the full update (when Sparkle cannot build a delta)')
    arguments = parser.parse_args()
    generate(arguments.version, arguments.delta_from, arguments.no_delta, arguments.delta_compression)
