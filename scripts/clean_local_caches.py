#!/usr/bin/env python3
"""Audit and optionally prune unbounded local Flutter/Dart/test build caches.

Dry-run by default; pass --apply to delete stale cache directories. Never
touches tracked files, key.properties, android/.gradle, or active builds.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import shutil
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]


def directory_bytes(path: Path) -> int:
    if path.is_symlink() or not path.exists():
        return 0
    if path.is_file():
        try:
            return path.stat().st_size
        except OSError:
            return 0
    total = 0
    for child in path.rglob('*'):
        if child.is_symlink():
            continue
        try:
            if child.is_file():
                total += child.stat().st_size
        except OSError:
            pass
    return total


def _mtime(path: Path) -> float:
    try:
        return path.stat().st_mtime
    except OSError:
        return 0.0


def find_stale_entries(
    root: Path,
    *,
    keep_flutter_builds: int = 3,
    keep_arch_bindings: int = 2,
    tmp_root: Path | None = None,
    tmp_max_age_days: float = 3.0,
    now: float | None = None,
) -> list[tuple[str, Path]]:
    """Return (category, path) pairs eligible for safe local cache pruning."""
    candidates: list[tuple[str, Path]] = []
    current = time.time() if now is None else now

    # 1. .dart_tool/flutter_build/<hash> accumulates unbounded build snapshots.
    flutter_build = root / '.dart_tool/flutter_build'
    if flutter_build.is_dir():
        entries = sorted(
            (p for p in flutter_build.iterdir() if p.is_dir() and not p.is_symlink()),
            key=_mtime,
            reverse=True,
        )
        for stale in entries[max(0, keep_flutter_builds):]:
            candidates.append(('flutter_build', stale))

    # 2. .dart_tool/architecture/<namespace>/<binding> accumulates per-SDK/path caches.
    arch_root = root / '.dart_tool/architecture'
    if arch_root.is_dir():
        for ns in sorted(p for p in arch_root.iterdir() if p.is_dir() and not p.is_symlink()):
            bindings = sorted(
                (p for p in ns.iterdir() if p.is_dir() and not p.is_symlink()),
                key=_mtime,
                reverse=True,
            )
            keep = max(0, keep_arch_bindings) if ns.name == 'commit-batch' else 1
            for stale in bindings[keep:]:
                candidates.append(('architecture_cache', stale))

    # 3. build/test_cache (Flutter's incremental test kernel cache; safely rebuilt on demand).
    test_cache = root / 'build/test_cache'
    if test_cache.is_dir() and not test_cache.is_symlink():
        candidates.append(('test_cache', test_cache))

    # 4. Stale /tmp/wing-host-tests-* evidence directories older than tmp_max_age_days.
    temp_dir = Path(tempfile.gettempdir()) if tmp_root is None else tmp_root
    cutoff = current - max(0.0, tmp_max_age_days) * 86400.0
    if temp_dir.is_dir():
        for entry in sorted(temp_dir.glob('wing-host-tests-*')):
            if entry.is_dir() and not entry.is_symlink() and _mtime(entry) < cutoff:
                candidates.append(('tmp_host_tests', entry))

    return candidates


def format_bytes(size: int) -> str:
    value = float(size)
    for unit in ('B', 'KiB', 'MiB', 'GiB', 'TiB'):
        if value < 1024.0 or unit == 'TiB':
            return f'{value:.1f} {unit}' if unit != 'B' else f'{int(value)} B'
        value /= 1024.0
    return f'{size} B'


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--keep-flutter-builds', type=int, default=3,
                        help='Keep this many most-recent .dart_tool/flutter_build hashes (default: 3)')
    parser.add_argument('--keep-arch-bindings', type=int, default=2,
                        help='Keep this many most-recent commit-batch analyzer bindings (default: 2)')
    parser.add_argument('--tmp-max-age-days', type=float, default=3.0,
                        help='Prune /tmp/wing-host-tests-* older than this many days (default: 3)')
    parser.add_argument('--apply', action='store_true',
                        help='Delete discovered stale cache directories (default: dry-run)')
    args = parser.parse_args(argv)
    if args.keep_flutter_builds < 0 or args.keep_arch_bindings < 0 or args.tmp_max_age_days < 0:
        parser.error('retention limits must be non-negative')

    entries = find_stale_entries(
        args.root.resolve(),
        keep_flutter_builds=args.keep_flutter_builds,
        keep_arch_bindings=args.keep_arch_bindings,
        tmp_max_age_days=args.tmp_max_age_days,
    )
    by_category: dict[str, list[tuple[Path, int]]] = {}
    total_bytes = 0
    for category, path in entries:
        size = directory_bytes(path)
        total_bytes += size
        by_category.setdefault(category, []).append((path, size))

    mode = 'Pruning' if args.apply else 'Dry-run (pass --apply to delete)'
    print(f'{mode}: {len(entries)} stale cache entries totaling {format_bytes(total_bytes)}')
    for category, items in sorted(by_category.items()):
        cat_bytes = sum(size for _, size in items)
        print(f'  {category:20s}: {len(items):4d} entries, {format_bytes(cat_bytes)}')
        if args.apply:
            for path, _ in items:
                shutil.rmtree(path, ignore_errors=False)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
