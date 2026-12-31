import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/screens/administration/admin_connector_routes.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';
import 'support/pull_refresh_helper.dart';

Map<String, dynamic> provider(
  String id,
  Map<String, dynamic> status, {
  String flow = 'device_code',
}) => {
  'id': id,
  'name': id,
  'status': status,
  'flow': flow,
  'disconnectable': true,
};

void main() {
  setUpAll(loadFormFamilyFonts);
  final pageScroll = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  testWidgets(
    'multiple connected providers, expired tokens and defaults remain independent',
    (tester) async {
      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      var fail = false;
      fixture.rpcOverride = (method, params) async => switch (method) {
        'connectors.catalog' => {'connectors': []},
        'connectors.accounts' => {'accounts': []},
        'mcp.servers.status' => {'servers': []},
        _ => {'ok': true},
      };
      fixture.override = (method, path, query, body) async {
        if (fail) throw StateError('Offline');
        if (path == 'env') return {};
        if (path == 'credentials/pool') return {'providers': {}};
        if (path == 'mcp/servers') return {'servers': []};
        if (path == 'messaging/platforms') return {'platforms': []};
        if (path == 'connectors/catalog') return {'connectors': []};
        if (path == 'connectors/accounts') return {'accounts': []};
        if (path == 'model/options') return {'providers': []};
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal', 'provider': 'alpha'},
              {'name': 'work', 'provider': 'beta'},
            ],
          };
        }
        return {
          'providers': [
            provider('alpha', {'logged_in': true}),
            provider('beta', {'logged_in': true}),
            provider('expired', {
              'logged_in': true,
              'expires_at': '2020-01-01T00:00:00Z',
              'has_refresh_token': true,
            }),
            provider('unused', {'logged_in': false}),
          ],
        };
      };
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: profileConnectionsPage(
            fixture.server.profile('default'),
            initialFilter: AppConnectionsFilter.providers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('connections-filter-providers')), findsOneWidget);
      expect(find.text('Needs attention (1)'), findsOneWidget);
      double rowTop(String id) => tester
          .getTopLeft(find.byKey(ValueKey('connection-provider:$id')))
          .dy;
      expect(rowTop('expired'), lessThan(rowTop('alpha')));
      expect(rowTop('alpha'), lessThan(rowTop('beta')));
      expect(rowTop('beta'), lessThan(rowTop('unused')));
      await tester.tap(find.text('alpha'));
      await tester.pumpAndSettle();
      expect(find.text('Server A / default'), findsOneWidget);
      expect(find.text('Manage shared account'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('beta'));
      await tester.pumpAndSettle();
      expect(find.text('Server A / default'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final accountReads = fixture.requests
          .where((request) => request.$2 == 'providers/oauth')
          .toList();
      expect(accountReads, isNotEmpty);
      expect(
        accountReads.map((request) => request.$3['profile']),
        everyElement('default'),
      );
      fail = true;
      await pullToRefresh(tester, settle: true);
      expect(find.byKey(const ValueKey('connections-filter-providers')), findsOneWidget);
      expect(find.byType(StudioError), findsWidgets);
      expect(fixture.requests.every((r) => r.$1 == 'GET'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'provider view survives service-key read failure and opens external detail ${brightness.name} $scale',
        (tester) async {
          final fixture = AdministrationFixture();
          addTearDown(fixture.server.close);
          var failEnv = true;
          fixture.rpcOverride = (method, params) async => switch (method) {
            'connectors.catalog' => {'connectors': []},
            'connectors.accounts' => {'accounts': []},
            'mcp.servers.status' => {'servers': []},
            _ => {'ok': true},
          };
          fixture.override = (method, path, query, body) async {
            if (path == 'env') {
              if (failEnv) throw StateError('Unavailable');
              return {
                'OPENROUTER_API_KEY': {
                  'is_set': true,
                  'channel_managed': false,
                  'category': 'provider',
                  'provider_label': 'OpenRouter',
                },
              };
            }
            if (path == 'credentials/pool') return {'providers': {}};
            if (path == 'mcp/servers') return {'servers': []};
            if (path == 'messaging/platforms') return {'platforms': []};
            if (path == 'connectors/catalog') return {'connectors': []};
            if (path == 'connectors/accounts') return {'accounts': []};
            if (path == 'model/options') return {'providers': []};
            return {
              'providers': [
                provider('External provider with a long display name', {
                  'logged_in': false,
                }, flow: 'external'),
              ],
            };
          };
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: formFamilyCapture, child: child!),
              ),
              home: profileConnectionsPage(
                fixture.server.profile('personal'),
                initialFilter: AppConnectionsFilter.providers,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final error = find.byType(StudioError);
          await tester.scrollUntilVisible(error, 200, scrollable: pageScroll);
          await tester.ensureVisible(error.first);
          await tester.pumpAndSettle();
          expect(error, findsWidgets);
          await captureFormFamily(
            tester,
            'error-screen-provider-inventory-${brightness.name}-$scale',
          );
          failEnv = false;
          await pullToRefresh(tester, settle: true);
          expect(find.byType(StudioError), findsNothing);
          await tester.scrollUntilVisible(
            find.text('OPENROUTER_API_KEY'),
            200,
            scrollable: pageScroll,
          );
          expect(find.text('OPENROUTER_API_KEY'), findsOneWidget);
          await captureFormFamily(
            tester,
            'connections-providers-${brightness.name}-$scale',
          );
          await tester.scrollUntilVisible(
            find.text('External provider with a long display name'),
            -200,
            scrollable: pageScroll,
          );
          await tester.ensureVisible(
            find.text('External provider with a long display name'),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.text('External provider with a long display name'),
          );
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('Credential details'),
            200,
            scrollable: pageScroll,
          );
          await tester.ensureVisible(find.text('Credential details'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Credential details'));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('Check external sign-in'),
            -200,
            scrollable: pageScroll,
          );
          expect(find.text('Check external sign-in'), findsOneWidget);
          expect(find.text('Disconnect'), findsNothing);
          expect(find.text('Remove profile account'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
