import contextlib
import io
import os
from pathlib import Path
import tempfile
import time
import unittest

from scripts import clean_local_caches as cleaner


class CleanLocalCachesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='wing-clean-cache-test-')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / 'repo'
        self.tmp_dir = Path(self.tmp.name) / 'tmp'
        self.root.mkdir()
        self.tmp_dir.mkdir()

    def _make_dir(self, path: Path, size: int, mtime: float) -> Path:
        path.mkdir(parents=True, exist_ok=True)
        payload = path / 'blob.bin'
        payload.write_bytes(b'x' * size)
        os.utime(payload, (mtime, mtime))
        os.utime(path, (mtime, mtime))
        return path

    def test_retains_newest_flutter_builds_and_arch_bindings(self):
        now = 1_800_000_000.0
        fb = self.root / '.dart_tool/flutter_build'
        for idx in range(5):
            self._make_dir(fb / f'hash-{idx}', 100, now - (5 - idx) * 60)

        arch = self.root / '.dart_tool/architecture'
        for idx in range(4):
            self._make_dir(arch / 'commit-batch' / f'b-{idx}', 50, now - (4 - idx) * 60)
        for idx in range(3):
            self._make_dir(arch / 'view-draft-write' / f'v-{idx}', 50, now - (3 - idx) * 60)

        self._make_dir(self.root / 'build/test_cache', 200, now - 10)
        self._make_dir(self.tmp_dir / 'wing-host-tests-old', 75, now - 5 * 86400)
        self._make_dir(self.tmp_dir / 'wing-host-tests-fresh', 75, now - 3600)

        stale = cleaner.find_stale_entries(
            self.root,
            keep_flutter_builds=3,
            keep_arch_bindings=2,
            tmp_root=self.tmp_dir,
            tmp_max_age_days=3.0,
            now=now,
        )
        names = {(cat, p.name) for cat, p in stale}
        self.assertEqual(names, {
            ('flutter_build', 'hash-0'),
            ('flutter_build', 'hash-1'),
            ('architecture_cache', 'b-0'),
            ('architecture_cache', 'b-1'),
            ('architecture_cache', 'v-0'),
            ('architecture_cache', 'v-1'),
            ('test_cache', 'test_cache'),
            ('tmp_host_tests', 'wing-host-tests-old'),
        })

    def test_dry_run_preserves_files_and_apply_deletes_only_stale(self):
        now = time.time()
        fb = self.root / '.dart_tool/flutter_build'
        old = self._make_dir(fb / 'old-hash', 64, now - 1000)
        keep = self._make_dir(fb / 'new-hash', 64, now - 10)
        tracked = self.root / 'key.properties'
        tracked.write_text('keep\n')

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = cleaner.main(['--root', str(self.root), '--keep-flutter-builds', '1'])
        self.assertEqual(rc, 0)
        self.assertIn('Dry-run', out.getvalue())
        self.assertTrue(old.exists())
        self.assertTrue(keep.exists())

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = cleaner.main(['--root', str(self.root), '--keep-flutter-builds', '1', '--apply'])
        self.assertEqual(rc, 0)
        self.assertIn('Pruning', out.getvalue())
        self.assertFalse(old.exists())
        self.assertTrue(keep.exists())
        self.assertTrue(tracked.exists())


if __name__ == '__main__':
    unittest.main()
