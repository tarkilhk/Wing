import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wing/core/models/answer_versions.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/screens/git_review_screen.dart';
import 'package:wing/core/services/administration_repository.dart';

import '../test/helpers/journey_controls.dart';
import 'hermes_next_conversation_prod_test.dart'
    show
        ownedProductionJourney,
        productionWorkspace,
        sendProductionText,
        showProductionWorkspace,
        waitForProductionState;
import 'support/journey_capture.dart';

const _nonce = String.fromEnvironment('WING_QA_NONCE');
const _profile = String.fromEnvironment('WING_QA_PROFILE');

/// Records exact directory ownership separately from the ordinary chat lease.
class _WorktreeFiles {
  _WorktreeFiles(this.server, this.parent, this.root);
  final AdministrationRepository server;
  final String parent, root;
  final receipt = <String, Object?>{
    'nonce': _nonce,
    'kind': 'v1-worktrees-files',
    'profile': _profile,
    'cleanup': 'not started',
    'outcome': 'incomplete',
  };
  final file = File(
    '${Directory.systemTemp.path}/wing-prod-owned-$_nonce-v1-worktrees-files.json',
  );

  Future<void> checkpoint() async {
    receipt['root'] = root;
    final pending = File('${file.path}.pending');
    await pending.writeAsString(jsonEncode(receipt), flush: true);
    await pending.rename(file.path);
  }

  Future<void> clean() async {
    receipt['cleanup'] = 'checking exact owned directory';
    await checkpoint();
    final listing = await server.read('files', {'path': parent});
    final entries = listing['entries'] as List;
    if (entries.any((row) => row is Map && row['path'] == root)) {
      final marker = await server.read('fs/read-text', {
        'profile': _profile,
        'path': '$root/owner.txt',
      });
      expect(
        marker['text'],
        _nonce,
        reason: 'Never delete an unowned directory',
      );
      final deleted = await server.ownedMutation(
        'DELETE',
        'files',
        const {},
        {'path': root, 'recursive': true},
        () => true,
        () {},
      );
      expect(deleted['ok'], isTrue);
      final after = await server.read('files', {'path': parent});
      expect(
        (after['entries'] as List).whereType<Map>().any(
          (row) => row['path'] == root,
        ),
        isFalse,
      );
    }
    receipt['cleanup'] = 'confirmed absent';
    await checkpoint();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;

  testJourney('HERMES_V1_WORKTREES', (tester) async {
    expect(_profile, _nonce);
    final owner = await productionWorkspace(
      'wing-v1-worktrees-$_nonce',
      profile: _profile,
    );
    await showProductionWorkspace(tester, owner);
    final server = owner.administration();
    final listing = await server.read('files');
    final parent = listing['path'] as String;
    final root = '$parent/wing-worktrees-$_nonce';
    expect(
      (listing['entries'] as List).whereType<Map>().any(
        (row) => row['path'] == root,
      ),
      isFalse,
    );
    final files = _WorktreeFiles(server, parent, root);
    await files.checkpoint();
    try {
      await ownedProductionJourney(
        tester,
        owner,
        'v1-worktrees-chat',
        'Wing worktree acceptance $_nonce',
        (chat, checkpoint) async {
          final branch = 'qa-$_nonce';
          final marker = 'WING_WORKTREE_$_nonce';
          final child = '$root/child';
          final script =
              '''
from pathlib import Path
import subprocess
root = Path(${jsonEncode(root)})
root.mkdir()
(root / 'owner.txt').write_text(${jsonEncode(_nonce)})
main = root / 'main'
main.mkdir()
def git(*args):
    subprocess.run(['git', *args], check=True, capture_output=True, text=True)
git('init', '-b', 'qa-main', str(main))
(main / 'proof.txt').write_text('initial\\n')
git('-C', str(main), 'add', 'proof.txt')
git('-C', str(main), '-c', 'user.name=Wing QA', '-c', 'user.email=wing-qa@example.invalid', 'commit', '-m', 'Owned QA baseline')
git('-C', str(main), 'worktree', 'add', '-b', ${jsonEncode(branch)}, ${jsonEncode(child)})
(root / 'child' / 'proof.txt').write_text(${jsonEncode('$marker\n')})
print('OWNED_WORKTREES_CREATED')
''';
          files.receipt['creation'] = 'requested in owned chat';
          await files.checkpoint();
          await sendProductionText(
            tester,
            'Isolated production Wing QA $_nonce. Do these exact bounded operations. '
            'Use terminal once to execute this Python script verbatim (python3 heredoc). '
            'It creates only a new disposable repository and local linked worktree, '
            'with no network, push or global configuration. If any command fails, stop and report it.\n'
            '$script\n'
            'Then use terminal with workdir ${jsonEncode('$root/main')} and command "git status --short". '
            'Then delegate exactly one child with goal "Inspect worktree $_nonce". '
            'Tell that child to use terminal with workdir ${jsonEncode(child)} '
            'and command "git status --short", then reply $marker. '
            'The child must not edit, commit, push or remove anything. '
            'After the child result arrives, reply exactly $marker. Leave the repository for Wing to review.',
          );
          await waitForProductionState(
            tester,
            () =>
                !chat.runtime.blocksTurnAdmission &&
                chat.reading.messages.any(
                  (row) =>
                      row['role'] == 'assistant' &&
                      answerMessageText(row).contains(marker),
                ),
            'The real parent and delegated terminal work settle',
            seconds: 300,
          );
          expect(chat.runtime.error, isNull);
          final reported = await owner.readGitWorktrees(chat);
          final checkout = reported.singleWhere(
            (entry) => entry.path == child && entry.subagentId != null,
          );
          expect(checkout.branch, branch);
          expect(checkout.repo, '$root/main');
          expect(checkout.goal, contains(_nonce));
          files.receipt['reported_worktree'] = {
            'path': checkout.path,
            'branch': checkout.branch,
            'repo': checkout.repo,
            'subagent_id': checkout.subagentId,
            'goal': checkout.goal,
          };
          await files.checkpoint();
          await checkpoint();
          await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
          await waitForProductionState(
            tester,
            () => tester.view.viewInsets.bottom == 0,
            'Keyboard closes for Git review',
            seconds: 15,
          );
          await tapJourneyControl(tester, find.byTooltip('Chat actions'));
          await tapJourneyControl(tester, find.text('Git review'));
          await waitForProductionState(
            tester,
            () =>
                find.byType(GitReviewScreen).evaluate().length == 1 &&
                tester
                    .widget<GitReviewScreen>(find.byType(GitReviewScreen))
                    .session
                    .observed &&
                !tester
                    .widget<GitReviewScreen>(find.byType(GitReviewScreen))
                    .session
                    .loading,
            'Real Git review and worktree choices load',
          );
          final review = tester
              .widget<GitReviewScreen>(find.byType(GitReviewScreen))
              .session;
          expect(review.error, isNull);
          expect(review.workspace, '$root/main');
          await tapJourneyControl(tester, find.byTooltip('Choose branch'));
          await tapJourneyControl(
            tester,
            find.ancestor(
              of: find.text(branch),
              matching: find.byType(CheckedPopupMenuItem<GitReviewWorktree>),
            ),
          );
          await waitForProductionState(
            tester,
            () => !review.loading && review.workspace == child,
            'The selected child checkout supplies changed files',
          );
          expect(review.error, isNull);
          expect(review.files.single.path, 'proof.txt');
          await captureJourney(tester, 'v1-worktree-files');
          await tapJourneyControl(tester, find.text('proof.txt'));
          await waitForProductionState(
            tester,
            () => !review.loading && review.diff != null,
            'The actual child diff loads',
          );
          expect(
            review.diff!.lines.any(
              (line) => line.added && line.text.contains(marker),
            ),
            isTrue,
          );
          await captureJourney(tester, 'v1-worktree-diff');
          await tapJourneyControl(tester, find.byType(BackButton));
          await tapJourneyControl(tester, find.byType(BackButton));
          files.receipt['outcome'] = 'passed';
          await files.checkpoint();
        },
      );
    } finally {
      await files.clean();
    }
  });
}
