"""Pinned updater dependency. Private signing keys stay in macOS Keychain."""
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import tempfile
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
    # Immutable, content-addressed extraction: a second build must not remove
    # headers or executables while the first compiler/signing tool uses them.
    destination = cache / f'sparkle-{LOCK["version"]}-{LOCK["sha256"][:12]}'
    if not destination.exists():
        with tempfile.TemporaryDirectory(prefix='sparkle-extract-', dir=cache) as temporary:
            extracted = Path(temporary) / 'distribution'
            extracted.mkdir()
            with tarfile.open(archive) as bundle:
                bundle.extractall(extracted, filter='data')
            try:
                extracted.rename(destination)
            except OSError:
                if not destination.is_dir():
                    raise
    if not (destination / 'Sparkle.framework/Headers/SPUUpdaterDelegate.h').is_file():
        raise RuntimeError('Incomplete Sparkle cache; restore it when no builds are running')
    return destination
