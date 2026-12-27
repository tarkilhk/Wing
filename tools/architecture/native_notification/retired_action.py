#!/usr/bin/env python3
"""Finite parsed-Kotlin guard for the retired notification cancelAll action."""
import argparse
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'native_voice'))
from file_api_boundary import ROOT, command as compile_guard

ID = 'NATIVE_NOTIFICATION_RETIRED_ACTION'
SOURCE = Path(__file__).with_name('RetiredActionGuard.kt')
NATIVE = ROOT / 'android/app/src/main/kotlin/com/tarkilhk/wing/ChatNotifications.kt'


def command():
    return compile_guard(
        source=SOURCE,
        main_class='RetiredActionGuardKt',
        cache_name='native-notification-action-guard',
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=NATIVE)
    args = parser.parse_args()
    try:
        return subprocess.run(command() + [str(args.source)]).returncode
    except (OSError, ValueError, subprocess.CalledProcessError):
        print(f'[{ID}] Invalid native action tooling/input; inspect existing compiler prerequisites.',
              file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
