import '../rules/browser_values.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.library;

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _valid =
    'final class ChatListEntry { final BrowserProject? project; ChatListEntry(this.project); } '
    'final class ChatListGroup { final List<ChatListEntry> entries; final BrowserProject? project; ChatListGroup(Iterable<ChatListEntry> entries, this.project):entries=List.unmodifiable(entries); } '
    'final class BrowserProject { final String id; BrowserProject(this.id); } '
    'final class BrowserProfileRead { final Set<String> searchMatches; BrowserProfileRead(Iterable<String> searchMatches):searchMatches=Set.unmodifiable(searchMatches); } '
    'final class BrowserReadState { final Map<String,BrowserProfileRead> profiles; BrowserReadState(Map<String,BrowserProfileRead> profiles):profiles=Map.unmodifiable(profiles); }';
final _cases = [
  SnapshotProofCase('original-direct', {
    _view: _valid.replaceFirst(
      'final BrowserProject? project;',
      'final Map<String,dynamic>? project;',
    ),
  }, 1),
  SnapshotProofCase('typed-owner', {_view: _valid}, 0),
  SnapshotProofCase('mutable-field', {
    _view: _valid.replaceFirst(
      'final BrowserProject? project;',
      'BrowserProject? project;',
    ),
  }, 1),
  SnapshotProofCase('borrowed-group-collection', {
    _view: _valid.replaceFirst(
      'entries=List.unmodifiable(entries)',
      'entries=entries',
    ),
  }, 1),
  SnapshotProofCase('unrelated-map', {
    _view: '$_valid class Unrelated { Map<String,dynamic> row = {}; }',
    'lib/other.dart': 'class ChatListEntry { Map<String,dynamic> row = {}; }',
  }, 0),
  SnapshotProofCase('missing-part', {_view: 'class Other {}'}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/browser_values.dart',
  tempPrefix: 'wing-browser-values-',
  feature: 'browser',
  defaultFile: _view,
  cases: _cases,
);
