import 'provider_access.dart';

enum ProviderInventoryFilter {
  all('All'),
  stored('Stored'),
  attention('Needs attention');

  const ProviderInventoryFilter(this.label);
  final String label;
}

enum ProviderSignInFlow { deviceCode, pkce, cliLogin }

/// Passive identity for stock in-app provider sign-in routes, never a credential.
class ProviderSignInTarget {
  const ProviderSignInTarget({
    required this.id,
    required this.name,
    this.flow = ProviderSignInFlow.deviceCode,
    this.supportsAccounts = false,
    this.account,
  });
  final String id, name;
  final ProviderSignInFlow flow;
  final bool supportsAccounts;
  final String? account;

  bool get isPkce => flow == ProviderSignInFlow.pkce;
  bool get isCliLogin => flow == ProviderSignInFlow.cliLogin;

  ProviderSignInTarget withAccount(String account) => ProviderSignInTarget(
    id: id,
    name: name,
    flow: flow,
    supportsAccounts: supportsAccounts,
    account: account,
  );

  static ProviderSignInTarget? tryFromAccess(ProviderAccess access) {
    if (access.id.isEmpty) {
      return null;
    }
    if (access.supportsCliLogin) {
      return ProviderSignInTarget(
        id: access.id,
        name: access.name,
        flow: ProviderSignInFlow.cliLogin,
        supportsAccounts: access.supportsCliLoginAccounts,
        account: 'primary',
      );
    }
    final flow = switch (access.row['flow']) {
      'device_code' => ProviderSignInFlow.deviceCode,
      'pkce' => ProviderSignInFlow.pkce,
      _ => null,
    };
    if (flow == null) {
      return null;
    }
    return ProviderSignInTarget(id: access.id, name: access.name, flow: flow);
  }

  factory ProviderSignInTarget.fromAccess(ProviderAccess access) {
    final target = tryFromAccess(access);
    if (target == null) {
      throw const FormatException('Unsupported provider sign-in');
    }
    return target;
  }
}

/// One pooled external CLI login account from `GET /api/providers/oauth/{id}/accounts`.
final class ProviderCliAccount {
  const ProviderCliAccount({
    required this.id,
    required this.label,
    required this.state,
    required this.canSignIn,
  });

  final String id;
  final String label;
  final String state;
  final bool canSignIn;

  String get displayLabel => label.trim().isEmpty ? id : label.trim();

  String get statusLabel => switch (state) {
    'active' => 'Active',
    'signed_out' => 'Signed out',
    'rate_limited' || 'cooldown' => 'Rate limited',
    'disabled' => 'Disabled',
    _ => state.replaceAll('_', ' '),
  };

  static ProviderCliAccount fromJson(Map row) {
    final id = row['id'];
    final label = row['label'];
    final state = row['state'];
    final canSignIn = row['can_sign_in'];
    if (id is! String ||
        id.trim().isEmpty ||
        label is! String ||
        state is! String ||
        canSignIn is! bool) {
      throw const FormatException('Invalid CLI login account row');
    }
    return ProviderCliAccount(
      id: id,
      label: label,
      state: state,
      canSignIn: canSignIn,
    );
  }

  static List<ProviderCliAccount> decode(Map<String, dynamic> response) {
    final rows = response['accounts'];
    if (rows is! List || rows.any((row) => row is! Map)) {
      throw const FormatException('Invalid CLI login accounts response');
    }
    return List.unmodifiable(
      rows.cast<Map>().map(ProviderCliAccount.fromJson),
    );
  }
}

String providerInventoryStatus(ProviderAccess access) => switch (access.state) {
  ProviderAccessState.connected => 'Credentials detected',
  ProviderAccessState.expired => 'Access token expired',
  ProviderAccessState.signedOut => 'No sign-in stored',
  ProviderAccessState.external =>
    access.cliMissing != null ? 'CLI not installed' : 'Check external sign-in',
  ProviderAccessState.unknown => 'Status unavailable',
};

class ProviderInventoryEntry {
  ProviderInventoryEntry(ProviderAccess access)
    : id = access.id,
      name = access.name,
      state = access.state,
      statusLabel = providerInventoryStatus(access),
      sourceLabel = access.cliMissing != null
          ? 'CLI not installed'
          : access.supportsCliLogin
          ? 'Managed via CLI'
          : access.external
          ? 'Managed externally'
          : access.status['source_label'] is String
          ? access.status['source_label'] as String
          : 'Source not reported',
      expiresAt = access.expiresAt,
      hasCredential = access.hasCredential,
      sortOrder = access.sortOrder,
      cliMissing = access.cliMissing,
      supportsCliLoginAccounts = access.supportsCliLoginAccounts,
      signIn = ProviderSignInTarget.tryFromAccess(access);
  final String id, name, statusLabel, sourceLabel;
  final ProviderAccessState state;
  final DateTime? expiresAt;
  final bool hasCredential;
  final int sortOrder;
  final String? cliMissing;
  final bool supportsCliLoginAccounts;
  final ProviderSignInTarget? signIn;
  bool get needsAttention =>
      state == ProviderAccessState.expired ||
      state == ProviderAccessState.unknown;
  String get expiryPrefix =>
      state == ProviderAccessState.expired ? 'Expired' : 'Expires';
  bool matches(String query, ProviderInventoryFilter filter) =>
      '$name $id $sourceLabel'.toLowerCase().contains(query.toLowerCase()) &&
      switch (filter) {
        ProviderInventoryFilter.all => true,
        ProviderInventoryFilter.stored =>
          state == ProviderAccessState.connected,
        ProviderInventoryFilter.attention => needsAttention,
      };
}

/// Whitelisted env metadata. Secret values/previews never enter this value.
class ProviderEnvironmentField {
  const ProviderEnvironmentField({
    required this.key,
    required this.label,
    required this.isSet,
    required this.managed,
    required this.category,
    this.description = '',
    this.url,
    this.isPassword = true,
  });
  final String key, label, category, description;
  final Uri? url;
  final bool isSet, managed, isPassword;
  bool get editable => !managed && category != 'custom';
  bool matches(String query, {required bool catalog}) =>
      editable &&
      (catalog || query.isNotEmpty || isSet) &&
      '$key $label'.toLowerCase().contains(query.toLowerCase());
  static Uri? _parseUrl(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return null;
    }
    return parsed;
  }

  factory ProviderEnvironmentField.fromWire(String key, Object? value) {
    if (key.isEmpty ||
        value is! Map ||
        value['is_set'] is! bool ||
        value['channel_managed'] is! bool ||
        value['category'] is! String ||
        value['provider_label'] is! String) {
      throw const FormatException('Invalid environment metadata');
    }
    final label = value['provider_label'] as String;
    final rawDescription = value['description'];
    final rawIsPassword = value['is_password'];
    return ProviderEnvironmentField(
      key: key,
      label: label.isEmpty ? key : label,
      isSet: value['is_set'] as bool,
      managed: value['channel_managed'] as bool,
      category: value['category'] as String,
      description: rawDescription is String ? rawDescription.trim() : '',
      url: _parseUrl(value['url']),
      isPassword: rawIsPassword is bool ? rawIsPassword : true,
    );
  }
  static List<ProviderEnvironmentField> fromResponse(
    Map<String, dynamic> data,
  ) => List.unmodifiable(
    data.entries.map(
      (entry) => ProviderEnvironmentField.fromWire(entry.key, entry.value),
    ),
  );
}

class ProviderInventory {
  ProviderInventory({
    required Iterable<ProviderInventoryEntry> providers,
    required Iterable<ProviderEnvironmentField> keys,
    required this.checkedAt,
  }) : providers = List.unmodifiable(providers),
       keys = List.unmodifiable(keys);
  final List<ProviderInventoryEntry> providers;
  final List<ProviderEnvironmentField> keys;
  final DateTime checkedAt;
  int count(ProviderInventoryFilter filter) => switch (filter) {
    ProviderInventoryFilter.all => providers.length,
    ProviderInventoryFilter.stored =>
      providers.where((p) => p.state == ProviderAccessState.connected).length,
    ProviderInventoryFilter.attention =>
      providers.where((p) => p.needsAttention).length,
  };
}
