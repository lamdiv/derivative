"""A second build must not invalidate a framework used by a compiler."""
import concurrent.futures
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('sparkle_cache', Path(__file__).resolve().parents[1] / 'scripts/sparkle.py')
sparkle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sparkle)


class SparkleCacheTests(unittest.TestCase):
    def test_concurrent_extraction_and_reuse_preserve_in_use_files(self):
        archive = sparkle.ROOT / '.cache' / f'Sparkle-{sparkle.LOCK["version"]}.tar.xz'
        if not archive.exists():
            self.skipTest('Verified Sparkle dependency must be downloaded by the native build first')
        with tempfile.TemporaryDirectory(prefix='derivative-cache-test-') as directory:
            root = Path(directory)
            (root / '.cache').mkdir()
            os.link(archive, root / '.cache' / archive.name)
            original = sparkle.ROOT
            sparkle.ROOT = root
            try:
                with concurrent.futures.ThreadPoolExecutor(max_workers=2) as workers:
                    paths = list(workers.map(lambda _: sparkle.dependency(), range(2)))
                self.assertEqual(paths[0], paths[1])
                marker = paths[0] / 'in-use.marker'
                marker.write_text('another build is using this directory')
                header = paths[0] / 'Sparkle.framework/Headers/SPUUpdaterDelegate.h'
                before = header.stat().st_mtime_ns
                self.assertEqual(sparkle.dependency(), paths[0])
                self.assertTrue(marker.exists())
                self.assertEqual(before, header.stat().st_mtime_ns)
            finally:
                sparkle.ROOT = original


if __name__ == '__main__':
    unittest.main()
