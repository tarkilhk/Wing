#!/usr/bin/env python3
"""Verify an unread QA reply is restored silently after Android force-stop.

Install integration_test/notification_revamp_device.dart built with
notificationQa=true on an emulator. The driver resets only that isolated QA
package, grants notifications and launches the fixture before generating the
test reply. Never targets Wing's production package or a personal device.
"""

# These acceptance checks use assertions; optimization would remove their verdict.
if not __debug__:
    raise RuntimeError("Native acceptance requires Python assertions; remove -O/PYTHONOPTIMIZE")

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
import time
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.qa import check_notification_revamp as native

PACKAGE = 'com.tarkilhk.wing.notificationqa'
ACTIVITY = f'{PACKAGE}/com.tarkilhk.wing.MainActivity'
STARTUP_MARKER = 'WING_NOTIFICATION_FIXTURE_STARTUP '


def last_startup_stage(command):
    """Read only the fixture's typed startup marker from its current process."""
    try:
        pid = command('shell', 'pidof', '-s', PACKAGE).strip()
        if not pid.isdecimal():
            return 'fixture process unavailable'
        log = command('logcat', '-d', '--pid=' + pid, '-s', 'flutter:I')
    except (OSError, subprocess.SubprocessError):
        return 'fixture startup log unavailable'
    for line in reversed(log.splitlines()):
        _, marker, payload = line.partition(STARTUP_MARKER)
        if not marker:
            continue
        try:
            event = json.loads(payload)
        except ValueError:
            continue
        if not isinstance(event, dict) or event.get('outcome') not in ('entered', 'failed'):
            continue
        stage = event.get('stage')
        if not isinstance(stage, str) or not re.fullmatch(r'[a-zA-Z]{1,32}', stage):
            continue
        error_type = event.get('error_type')
        suffix = (f', error_type={error_type}' if isinstance(error_type, str)
                  and re.fullmatch(r'[a-zA-Z_][a-zA-Z0-9_]{0,63}', error_type) else '')
        return f'stage={stage}, outcome={event["outcome"]}{suffix}'
    return 'fixture startup stage unavailable'


def wait_for_startup(command, phase):
    try:
        return native.until(
            lambda: native.state('/ready') == {'ready': True, 'lifecycle': 'resumed'},
            f'Notification fixture did not reach resumed readiness during {phase}',
            timeout=120,
        )
    except AssertionError as error:
        raise AssertionError(f'{error} ({last_startup_stage(command)})') from error


def persisted_fixture_json(command, store, key, empty):
    xml = command('shell', 'run-as', PACKAGE, 'cat', f'shared_prefs/{store}.xml')
    try:
        root = ET.fromstring(xml)
    except ET.ParseError as error:
        raise ValueError('Fixture preferences are temporarily unreadable') from error
    item = root.find(f'./string[@name="{key}"]')
    return json.loads(item.text) if item is not None else empty


def persisted_notices(command):
    return persisted_fixture_json(
        command, 'FlutterSharedPreferences', 'flutter.chat_notification_state', {},
    )


def posted_reply_revision(command, text):
    matches = []
    for chat, row in persisted_notices(command).items():
        result = row.get('result') or {}
        if (result.get('content', {}).get('preview') == text and
                row.get('posted') and row['posted'] == result.get('identity')):
            matches.append((chat, row['posted']))
    assert len(matches) <= 1, 'Expected a unique durable slot for the dismissal sample'
    return matches[0] if matches else None


def dismissal_in_journal(command, chat, revision):
    row = persisted_notices(command).get(chat, {})
    return row.get('dismissed') == revision and row.get('posted') != revision


def dismissal_is_durable(command, chat, revision):
    if dismissal_in_journal(command, chat, revision):
        return True
    pending = persisted_fixture_json(command, 'notification_interactions', 'pending', [])
    return any(receipt.get('dismiss') is True and receipt.get('chat') == chat
               and receipt.get('revision') == revision for receipt in pending)


def swipe_notice(command, shade_target, original, current_slot):
    """Allow one missed SystemUI gesture, never dismiss a replacement post."""
    width = int(re.search(r'(\d+)x\d+', command('shell', 'wm', 'size')).group(1))
    for attempt in range(2):
        _, y1, _, y2 = shade_target()
        if attempt:
            # Reopening the shade can move the card. Match the Android record
            # and exact sample again after locating it, even for a reused ID.
            assert current_slot() == original, 'Notification changed before the second swipe'
            print('Original QA notification still visible; swiping its relocated card once more', flush=True)
        y = str((y1 + y2) // 2)
        command('shell', 'input', 'swipe', str(width // 8), y, str(width - 5), y, '300')
        for _ in range(20):
            slot = current_slot()
            if slot is None:
                return
            assert slot == original, 'Notification changed after the swipe'
            time.sleep(.25)
    raise AssertionError('Swipe did not remove the QA notification')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--port', type=int, default=0,
                        help='Owned host forward port; 0 asks ADB for a free port')
    parser.add_argument('--timings-output', type=Path,
                        help='Write phase timings from a QA APK built with WING_PERF_INSTRUMENTATION=true')
    args = parser.parse_args()
    if not args.serial.startswith('emulator-'):
        parser.error('Use an isolated emulator, never a personal device.')
    adb = ['adb', '-s', args.serial]
    native.SERIAL = args.serial

    def command(*parts):
        return subprocess.check_output(adb + list(parts), text=True, timeout=20)

    if not 0 <= args.port <= 65535:
        parser.error('--port must be between 0 and 65535')
    if command('shell', 'getprop', 'ro.kernel.qemu').strip() != '1':
        parser.error('Use an isolated Android emulator.')
    exempt_before = PACKAGE in command('shell', 'dumpsys', 'deviceidle', 'whitelist')
    # Never replace another run's mapping. An allocated port belongs to this run.
    allocated = command('forward', '--no-rebind', f'tcp:{args.port}', 'tcp:18766').strip()
    args.port = int(allocated or args.port)
    native.LOCAL_PORT = args.port
    timings = {}

    def capture_timings(phase, *, foreground=False):
        if args.timings_output is None:
            return
        if foreground:
            command('shell', 'am', 'start', '-n', ACTIVITY)
            wait_for_startup(command, phase)
        events = native.state('/notification-timings')
        timings[phase] = events
        args.timings_output.write_text(json.dumps(timings, indent=2) + '\n')

    added_exemption = False
    try:
        command('shell', 'pm', 'clear', PACKAGE)
        command('shell', 'pm', 'grant', PACKAGE, 'android.permission.POST_NOTIFICATIONS')
        if not exempt_before:
            # Same precondition as the other native notification journeys.
            command('shell', 'dumpsys', 'deviceidle', 'whitelist', '+' + PACKAGE)
            added_exemption = True
        command('shell', 'am', 'start', '-n', ACTIVITY)

        # A distinct event avoids reusing any previous run's dismissal/read ledger.
        answer = f'WING-RESTORE-QA-{time.time_ns()}: Unread result ready.'

        def notices(only_answer=True):
            dump = command('shell', 'dumpsys', 'notification', '--noredact')
            result = {}
            for block in re.split(r'(?=NotificationRecord\()', dump):
                if not re.match(
                    r'NotificationRecord\([^\n]*pkg=' + re.escape(PACKAGE) + r'\b',
                    block,
                ):
                    continue
                head = block.splitlines()[0]
                if 'channel=wing_turn_notifications' not in head:
                    continue
                fields = {}
                for field in ['text']:
                    found = re.search(
                        r'android\.' + field + r'=String \((.*?)\)\n', block, re.S,
                    )
                    if found:
                        fields[field] = found.group(1)
                if not only_answer or fields.get('text') == answer:
                    identifier = int(re.search(r'\bid=(\d+)', head).group(1))
                    result[identifier] = {'head': head, **fields}
            return result

        def wait_for_notice():
            for _ in range(60):
                found = notices()
                if found:
                    return found
                time.sleep(.25)
            return {}

        wait_for_startup(command, 'initial launch')
        capture_timings('initialLaunch')
        native.state('/preview', {'enabled': True})
        native.state('/reply', {'text': answer})
        before = wait_for_notice()
        assert len(before) == 1, f'Expected one newly posted QA reply: {before}'
        identifier = next(iter(before))
        for expanded in (False, True):
            native.shown_notification('Website refresh', expanded=expanded, required=[answer])
        print('PASS: fresh unread QA reply appears in one notification slot', flush=True)

        command('shell', 'am', 'force-stop', PACKAGE)
        assert not notices(), 'Android did not remove the notification on force-stop'
        command('shell', 'am', 'start', '-n', ACTIVITY)
        wait_for_startup(command, 'unread reply relaunch')
        restored = wait_for_notice()
        assert set(restored) == {identifier}, (
            f'Unread reply not restored to its original slot after relaunch: {restored}'
        )
        for expanded in (False, True):
            native.shown_notification('Website refresh', expanded=expanded, required=[answer])
        head = restored[identifier]['head']
        assert 'ONLY_ALERT_ONCE' in head and 'SILENT' in head, head
        print('PASS: relaunch restores the same unread reply and ID silently', flush=True)

        def shade_target():
            card = native.shown_notification('Website refresh', expanded=True, required=[answer])
            target = next((node for node in card.iter('node') if node.get('text') == answer), None)
            assert target is not None, 'Exact restored answer is not exposed on the owning card'
            return list(map(int, re.findall(r'\d+', target.get('bounds'))))

        # Shade inspection backgrounds the idle fixture, which Android may
        # freeze. Reenter it before this explicit list command. The subsequent
        # body tap must still establish its own exact destination unaided.
        command('shell', 'cmd', 'statusbar', 'collapse')
        command('shell', 'am', 'start', '-n', ACTIVITY)
        wait_for_startup(command, 'foregrounding the list')
        native.state('/list', {})
        assert identifier in notices(), 'Opening only the list marked the answer read'
        x1, y1, x2, y2 = shade_target()
        command('shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))
        native.until(lambda: (current := native.state())['chat_visible']
                     and current['read_guards']['selected_is_target'],
                     'Restored notification did not open its exact owner')
        native.until(lambda: any(answer in (node.get('text'), node.get('content-desc'))
                                 for node in native.nodes()),
                     'The exact restored answer is not visible')
        def read_completed():
            current = native.state()
            return (all(value['result'] is None for value in json.loads(current['notices']).values())
                    and current['read_acks'] == [{'profile': 'a', 'session': 'same'}]
                    and not current['mark_read_failed'])
        native.until(read_completed, 'Visible restored answer was not acknowledged')
        assert identifier not in notices(only_answer=False), 'Read notification is still posted'
        print('PASS: seeing the restored answer acknowledges its exact owner and clears the result', flush=True)
        capture_timings('openedAndRead')
        command('shell', 'am', 'force-stop', PACKAGE)
        command('shell', 'am', 'start', '-n', ACTIVITY)
        wait_for_startup(command, 'read reply relaunch')
        for _ in range(12):
            assert identifier not in notices(only_answer=False), 'Read reply resurrected'
            time.sleep(.25)
        print('PASS: read reply stays absent after another launch', flush=True)

        # A separate fresh result tests the actual Android delete intent.
        answer = f'WING-DISMISS-QA-{time.time_ns()}: Swipe this fresh result.'
        native.state('/reply', {'text': answer})
        dismissal = wait_for_notice()
        assert len(dismissal) == 1, 'Exactly one fresh dismissal sample must arrive'
        identifier = next(iter(dismissal))
        chat, revision = native.until(
            lambda: posted_reply_revision(command, answer),
            'Fresh dismissal sample has no durable scoped revision',
        )
        swipe_notice(command, shade_target, dismissal[identifier],
                     lambda: notices(only_answer=False).get(identifier))
        # SystemUI removes the slot before Android delivers its delete intent.
        # A force-stop before receipt would cancel the action we need to verify.
        native.until(lambda: dismissal_is_durable(command, chat, revision),
                     'Swipe removed the slot but its exact dismissal was not saved')
        command('shell', 'cmd', 'statusbar', 'collapse')
        capture_timings('swipeBeforeRelaunch', foreground=True)
        command('shell', 'am', 'force-stop', PACKAGE)
        command('shell', 'am', 'start', '-n', ACTIVITY)
        wait_for_startup(command, 'swiped reply relaunch')
        native.until(lambda: dismissal_in_journal(command, chat, revision),
                     'The exact swiped revision was not settled after relaunch')
        for _ in range(12):
            assert identifier not in notices(only_answer=False), (
                'Explicitly dismissed reply resurrected after relaunch'
            )
            time.sleep(.25)
        capture_timings('swipeAfterRelaunch')
        print('PASS: explicitly swiped reply stays absent after another relaunch', flush=True)
    finally:
        try:
            if added_exemption:
                command('shell', 'dumpsys', 'deviceidle', 'whitelist', '-' + PACKAGE)
        finally:
            command('forward', '--remove', f'tcp:{args.port}')


if __name__ == '__main__':
    main()
