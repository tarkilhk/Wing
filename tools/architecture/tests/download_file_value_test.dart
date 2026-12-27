import '../rules/download_file_value.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.library;

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _valid =
    'final class RemoteFileDownload { final Uint8List bytes; RemoteFileDownload(List<int> bytes) : bytes = Uint8List.fromList(bytes).asUnmodifiableView(); }';
const _cases = [
  SnapshotProofCase('original-direct', {
    _view:
        'class RemoteFileDownload { final Uint8List bytes; RemoteFileDownload(List<int> bytes) : bytes = Uint8List.fromList(bytes); }',
  }, 1),
  SnapshotProofCase('typed-owner', {_view: _valid}, 0),
  SnapshotProofCase('mutable-field', {
    _view:
        'final class RemoteFileDownload { Uint8List bytes; RemoteFileDownload(List<int> bytes) : bytes = Uint8List.fromList(bytes).asUnmodifiableView(); }',
  }, 1),
  SnapshotProofCase('read-only-without-copy', {
    _view:
        'final class RemoteFileDownload { final Uint8List bytes; RemoteFileDownload(List<int> bytes) : bytes = bytes.asUnmodifiableView(); }',
  }, 1),
  SnapshotProofCase('unsealed', {
    _view:
        'class RemoteFileDownload { final Uint8List bytes; RemoteFileDownload(List<int> bytes) : bytes = Uint8List.fromList(bytes).asUnmodifiableView(); }',
  }, 1),
  SnapshotProofCase('missing-part', {_view: 'class Other {}'}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/download_file_value.dart',
  tempPrefix: 'wing-download-value-',
  feature: 'outputs',
  defaultFile: _view,
  cases: _cases,
);
