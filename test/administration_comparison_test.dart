import 'package:wing/core/widgets/studio_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/screens/analytics_content.dart';
import 'package:wing/core/screens/administration/admin_connector_routes.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'support/administration_design_fixture.dart';
import 'support/administration_fixture.dart';

void main() {
  testWidgets('zero and unknown costs stay distinct in usage composition', (
    tester,
  ) async {
    final fixture = AdministrationFixture();
    fixture.override = (_, path, _, _) async => path == 'analytics/usage'
        ? {'daily': []}
        : {
            'models': [
              {'model': 'Zero', 'estimated_cost': 0},
              {'model': 'Missing'},
              {'model': 'Invalid', 'estimated_cost': -1},
            ],
          };
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: AnalyticsPage(profile: fixture.server.profile('personal')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StudioLoading), findsNothing);
    expect(find.text('Partial total'), findsOneWidget);
    expect(find.text('USD 0.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'usage compares known costs, leaves model rows passive and changes range',
    (tester) async {
      final fixture = AdministrationDesignFixture();
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AnalyticsPage(profile: fixture.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Partial total'), findsOneWidget);
      expect(find.text('USD 12.50'), findsOneWidget);
      final group = find.byKey(const ValueKey('usage-breakdown-group'));
      await tester.ensureVisible(group);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Research model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Research model'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('365D'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('365D'));
      await tester.pumpAndSettle();
      expect(
        fixture.requests
            .where((r) => r.$2 == 'analytics/models')
            .last
            .$3['days'],
        '365',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'service-key addition is explicit and shared detail uses canonical owner',
    (tester) async {
      final fixture = AdministrationDesignFixture();
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: profileConnectionsPage(
            fixture.server.profile('personal'),
            initialFilter: AppConnectionsFilter.providers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-all-keys-row')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('connections-all-keys-row')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('connections-all-keys-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search service'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_API_KEY'), findsWidgets);
      expect(fixture.requests.every((r) => r.$1 == 'GET'), isTrue);
      expect(fixture.requests.every((r) => !r.$2.contains('/reveal')), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
