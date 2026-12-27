#!/usr/bin/env python3
"""Reject two exact retired Kotlin declarations using the cached Android PSI parser."""
import argparse
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'native_voice'))
from file_api_boundary import ROOT, command as compile_guard

ID = 'NATIVE_RETIRED_DECLARATION'
SOURCE = Path(__file__).with_name('RetiredDeclarationGuard.kt')
NATIVE = Path('android/app/src/main/kotlin/com/tarkilhk/wing')


def command(output=None):
    return compile_guard(
        source=SOURCE,
        main_class='RetiredDeclarationGuardKt',
        cache_name='native-retired-declaration-guard',
        cache_dir=output,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--cache-dir', type=Path)
    args = parser.parse_args()
    try:
        paths = [args.root / NATIVE / name for name in
                 ('BackgroundMonitoringService.kt', 'NotificationInteractionSecurity.kt')]
        return subprocess.run(command(args.cache_dir) + list(map(str, paths))).returncode
    except (OSError, ValueError, subprocess.CalledProcessError):
        print(f'[{ID}] Invalid native declaration tooling/input; inspect existing compiler prerequisites.',
              file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
