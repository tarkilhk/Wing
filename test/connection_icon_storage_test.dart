import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/connection_manager.dart';

import 'support/test_harness_helpers.dart';

/// Reproduces SharedPreferences' optimistic cache when a platform write fails.
class _FailedWritePreferences extends Fake implements SharedPreferences {
  _FailedWritePreferences(this.persisted) : cached = List.of(persisted);
  final List<String> persisted;
  List<String> cached;

  @override
  List<String>? getStringList(String key) => List.of(cached);

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    cached = List.of(value);
    return false;
  }

  @override
  Future<void> reload() async => cached = List.of(persisted);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failed icon write restores the last saved selection', () async {
    final connection = SavedConnection(
      id: 'existing',
      label: 'Claw',
      host: 'hermes.example',
      port: 443,
      apiKey: '',
      icon: ConnectionIcon.cloud,
    );
    final prefs = _FailedWritePreferences([jsonEncode(connection.toMap())]);
    final manager = ConnectionManager(prefs, credentialStore: MemoryCredentialStore());
    await expectLater(
      manager.updateConnectionIcon(connection.id, ConnectionIcon.rocket),
      throwsA(isA<CredentialStorageException>()),
    );
    expect(manager.getConnections().single.icon, ConnectionIcon.cloud);
  });

  test(
    'icon updates survive restart and leave secrets intact',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final secrets = MemoryCredentialStore();
      final manager = await ConnectionManager.create(
        prefs,
        credentialStore: secrets,
      );
      final saved = await manager.saveConnection(
        'Claw',
        'https://hermes.example',
        443,
        'api-secret',
        icon: ConnectionIcon.cloud,
        dashboardPassword: 'dashboard-secret',
        gatewayHeaders: {'X-Access-Secret': 'header-secret'},
      );
      expect(manager.getConnections().single.icon, ConnectionIcon.cloud);
      final originalSecrets = Map.of(secrets.values);
      final writes = secrets.writes;
      await manager.updateConnectionIcon(saved.id, ConnectionIcon.rocket);
      final restarted = await ConnectionManager.create(
        prefs,
        credentialStore: secrets,
      );
      final loaded = (await restarted.loadConnectionsWithSecrets()).single;
      expect(loaded.icon, ConnectionIcon.rocket);
      expect(loaded.id, saved.id);
      expect(loaded.apiKey, saved.apiKey);
      expect(loaded.dashboardPassword, saved.dashboardPassword);
      expect(loaded.gatewayHeaders, saved.gatewayHeaders);
      final metadata = jsonDecode(
        prefs.getStringList('saved_connections')!.single,
      );
      expect(metadata['icon'], ConnectionIcon.rocket.name);
      expect(jsonEncode(metadata), isNot(contains('secret')));
      expect(secrets.values, originalSecrets);
      expect(secrets.writes, writes);
    },
  );
}
