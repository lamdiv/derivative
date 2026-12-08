#!/usr/bin/env python3
"""Install a real signed update over a disposable lower-build fixture.

Never opens the user's browser or touches /Applications or production profiles.
The external harness suppresses relaunch; native shutdown is checked separately.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time
from urllib.parse import urlparse
from release_signing import sign_app

ROOT = Path(__file__).resolve().parents[2]
os.environ.setdefault('DEVELOPER_DIR', '/Library/Developer/CommandLineTools')


def run(*args):
    subprocess.run([str(x) for x in args], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True, help='Signed, notarized current app')
    parser.add_argument('--from-app', type=Path, help='Use a real older notarized app instead of a lower-build fixture')
    parser.add_argument('--identity', required=True)
    parser.add_argument('--feed', required=True, help='Public HTTPS signed appcast')
    args = parser.parse_args()
    if urlparse(args.feed).scheme != 'https':
        parser.error('Use a public HTTPS feed')
    source = args.app.resolve(strict=True)
    info = plistlib.loads((source / 'Contents/Info.plist').read_bytes())
    build = int(info['CFBundleVersion'])
    if build < 2:
        parser.error('Need a build number greater than one')
    run('codesign', '--verify', '--deep', '--strict', source)
    run('xcrun', 'stapler', 'validate', source)
    previous = args.from_app.resolve(strict=True) if args.from_app else None
    if previous:
        previous_info = plistlib.loads((previous / 'Contents/Info.plist').read_bytes())
        if previous_info['CFBundleIdentifier'] != info['CFBundleIdentifier'] or int(previous_info['CFBundleVersion']) >= build:
            parser.error('The older app must have the same bundle ID and a lower build number')
        run('codesign', '--verify', '--deep', '--strict', previous)
        run('xcrun', 'stapler', 'validate', previous)
    with tempfile.TemporaryDirectory(prefix='derivative-update-install-') as temporary:
        work = Path(temporary)
        host = work / 'Derivative.app'
        run('ditto', '--norsrc', '--noextattr', previous or source, host)
        if not previous:
            old = dict(info, CFBundleVersion=str(build - 1))
            (host / 'Contents/Info.plist').write_bytes(plistlib.dumps(old))
            # Only this disposable fixture is re-signed. Real older releases
            # retain their original signature and notarization ticket.
            sign_app(host, args.identity)
        marker = work / 'profile/native-state.json'
        marker.parent.mkdir()
        marker.write_text('{"fixture":"preserve tabs and settings"}\n')
        expected = marker.read_bytes()
        harness = work / 'Harness.app'
        contents = harness / 'Contents'
        (contents / 'MacOS').mkdir(parents=True)
        (contents / 'Frameworks').mkdir()
        run('ditto', host / 'Contents/Frameworks/Sparkle.framework', contents / 'Frameworks/Sparkle.framework')
        (contents / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': 'app.derivative.updater-harness',
            'CFBundleExecutable': 'Harness', 'CFBundleName': 'Derivative Update Test',
            'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1',
            'LSMinimumSystemVersion': '14.0', 'LSUIElement': True,
        }))
        run('xcrun', 'clang', '-fobjc-arc', '-F', contents / 'Frameworks',
            '-framework', 'AppKit', '-framework', 'Sparkle',
            '-Wl,-rpath,@executable_path/../Frameworks', ROOT / 'native/Tests/UpdaterHarness.m',
            '-o', contents / 'MacOS/Harness')
        run('codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', args.identity, harness)
        with (work / 'update.log').open('w+') as log:
            process = subprocess.Popen([str(contents / 'MacOS/Harness'), str(host), args.feed, str(build)],
                                       stdout=log, stderr=log)
            try:
                end = time.monotonic() + 180
                installed = False
                while time.monotonic() < end:
                    try:
                        actual = plistlib.loads((host / 'Contents/Info.plist').read_bytes())
                        if actual['CFBundleVersion'] == str(build):
                            installed = True
                            break
                    except (OSError, KeyError, plistlib.InvalidFileException):
                        pass
                    if process.poll() is not None:
                        log.seek(0)
                        output = log.read()
                        if 'UPDATE ERROR' in output or process.returncode != 0:
                            raise RuntimeError(output)
                    time.sleep(0.5)
                log.seek(0)
                print(log.read())
                if not installed:
                    raise RuntimeError('Sparkle did not replace the disposable app before timeout')
                run('codesign', '--verify', '--deep', '--strict', host)
                run('xcrun', 'stapler', 'validate', host)
                run('spctl', '--assess', '--type', 'execute', '--verbose=2', host)
                assert marker.read_bytes() == expected
                starting = f'published build {previous_info["CFBundleVersion"]}' if previous else 'a signed lower-build fixture'
                print(f'PASS: Sparkle downloaded, verified and installed build {build} over {starting}; adjacent profile data was preserved. Relaunch was disabled for this external harness.')
            finally:
                if process.poll() is None:
                    process.terminate()
                process.wait(timeout=10)


if __name__ == '__main__':
    main()
