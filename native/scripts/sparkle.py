"""Pinned updater dependency. Private signing keys stay in macOS Keychain."""
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
LOCK = json.loads((ROOT / 'sparkle.lock.json').read_text())


def dependency():
    cache = ROOT / '.cache'
    cache.mkdir(exist_ok=True)
    archive = cache / f'Sparkle-{LOCK["version"]}.tar.xz'
    if not archive.exists():
        partial = archive.with_suffix('.download')
        with urllib.request.urlopen(LOCK['url']) as source, partial.open('wb') as out:
            shutil.copyfileobj(source, out)
        partial.replace(archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != LOCK['sha256']:
        raise RuntimeError('Sparkle archive checksum mismatch')
    destination = cache / f'sparkle-{LOCK["version"]}'
    if destination.exists():
        shutil.rmtree(destination)
    destination.mkdir()
    with tarfile.open(archive) as bundle:
        bundle.extractall(destination, filter='data')
    return destination
