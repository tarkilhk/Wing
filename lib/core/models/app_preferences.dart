import 'composer_action.dart';

enum AppThemePreference { system, light, dark }

enum AppAccentPreference { teal, iris, glacier, coral, gold }

enum AppTextSizePreference {
  system('system', 1),
  small('small', .90),
  standard('default', 1),
  large('large', 1.15),
  extraLarge('extra_large', 1.30);

  const AppTextSizePreference(this.storageValue, this.multiplier);
  final String storageValue;
  final double multiplier;
}

enum AppVoiceProcessing { local, hermes }

enum WebLinkDestination { wing, externalBrowser }

enum ActivityDetailStyle { curated, technical, minimal }

enum ComposerQuotaCueMode { off, nearOrFastPace, always }

const quotaLowCreditFloorChoices = [2, 5, 10];
const quotaPostpaidDailyTargetChoices = [0, 5, 10, 25];

/// Immutable phone-local quota & pace display preferences.
class QuotaDisplayOptions {
  const QuotaDisplayOptions({
    this.composerCue = ComposerQuotaCueMode.nearOrFastPace,
    this.showPaceNotch = true,
    this.lowCreditFloorUsd = 5,
    this.postpaidDailyTargetUsd = 10,
  });

  static const defaults = QuotaDisplayOptions();

  final ComposerQuotaCueMode composerCue;
  final bool showPaceNotch;
  final int lowCreditFloorUsd;
  final int postpaidDailyTargetUsd;

  @override
  bool operator ==(Object other) =>
      other is QuotaDisplayOptions &&
      other.composerCue == composerCue &&
      other.showPaceNotch == showPaceNotch &&
      other.lowCreditFloorUsd == lowCreditFloorUsd &&
      other.postpaidDailyTargetUsd == postpaidDailyTargetUsd;

  @override
  int get hashCode => Object.hash(
    composerCue,
    showPaceNotch,
    lowCreditFloorUsd,
    postpaidDailyTargetUsd,
  );
}

/// Immutable phone-local Activity display preferences shared down the widget tree.
class ActivityDisplayOptions {
  const ActivityDisplayOptions({
    this.detailStyle = ActivityDetailStyle.curated,
    this.inlineDiffs = true,
    this.collapseLiveThinking = false,
    this.stepTimestamps = false,
  });

  static const defaults = ActivityDisplayOptions();

  final ActivityDetailStyle detailStyle;
  final bool inlineDiffs;
  final bool collapseLiveThinking;
  final bool stepTimestamps;

  bool get showRawDetails => detailStyle == ActivityDetailStyle.technical;
  bool get useTechnicalLabels => detailStyle == ActivityDetailStyle.technical;
  bool get minimal => detailStyle == ActivityDetailStyle.minimal;

  @override
  bool operator ==(Object other) =>
      other is ActivityDisplayOptions &&
      other.detailStyle == detailStyle &&
      other.inlineDiffs == inlineDiffs &&
      other.collapseLiveThinking == collapseLiveThinking &&
      other.stepTimestamps == stepTimestamps;

  @override
  int get hashCode =>
      Object.hash(detailStyle, inlineDiffs, collapseLiveThinking, stepTimestamps);
}

/// Built-in GPT-Live voices. The plugin confirms availability at startup.
const liveSubscriptionVoices = [
  'arbor',
  'breeze',
  'cove',
  'ember',
  'juniper',
  'maple',
  'sol',
  'spruce',
  'vale',
];

enum AppVoiceRate {
  slower('0.8', .8),
  normal('1.0', 1),
  faster('1.2', 1.2);

  const AppVoiceRate(this.storageValue, this.multiplier);
  final String storageValue;
  final double multiplier;
}

/// Exact device-owned settings. Credentials, journals, browser arrangements,
/// profile colors and connection visibility belong to their existing owners.
enum AppPreferenceField {
  theme('theme_mode'),
  accent('workspace_accent_v1'),
  textSize('app_text_size_preference'),
  runningAction('composer_running_action'),
  webLinkDestination('web_link_destination'),
  completedNotifications('completion_notifications'),
  attentionNotifications('attention_notifications'),
  inboxNotifications('inbox_notifications'),
  notificationPreviews('notification_message_previews'),
  activityDetailStyle('activity.detail_style'),
  activityInlineDiffs('activity.inline_diffs'),
  activityCollapseLiveThinking('activity.collapse_live_thinking'),
  activityStepTimestamps('activity.step_timestamps'),
  liveSubscriptionVoice('voice.live_subscription_voice'),
  voiceInput('voice.input'),
  voiceOutput('voice.output'),
  voiceLanguage('voice.android_language'),
  voice('voice.android_voice'),
  voiceRate('voice.android_rate'),
  composerQuotaCue('quota.composer_cue'),
  quotaPaceNotch('quota.pace_notch'),
  quotaLowCreditFloorUsd('quota.low_credit_floor_usd'),
  quotaPostpaidDailyTargetUsd('quota.postpaid_daily_target_usd');

  const AppPreferenceField(this.storageKey);
  final String storageKey;
}

class AppPreferencesSnapshot {
  AppPreferencesSnapshot({
    required this.theme,
    required this.accent,
    required this.textSize,
    required this.runningAction,
    required this.webLinkDestination,
    required this.completedNotifications,
    required this.attentionNotifications,
    required this.inboxNotifications,
    required this.notificationPreviews,
    required this.activityDetailStyle,
    required this.activityInlineDiffs,
    required this.activityCollapseLiveThinking,
    required this.activityStepTimestamps,
    required this.liveSubscriptionVoice,
    required this.voiceInput,
    required this.voiceOutput,
    required this.voiceLanguage,
    required this.voice,
    required this.voiceRate,
    required this.composerQuotaCue,
    required this.quotaPaceNotch,
    required this.quotaLowCreditFloorUsd,
    required this.quotaPostpaidDailyTargetUsd,
  });

  final AppThemePreference theme;
  final AppAccentPreference accent;
  final AppTextSizePreference textSize;
  final ComposerAction runningAction;
  final WebLinkDestination webLinkDestination;
  final bool completedNotifications;
  final bool attentionNotifications;
  final bool inboxNotifications;
  final bool notificationPreviews;
  final ActivityDetailStyle activityDetailStyle;
  final bool activityInlineDiffs;
  final bool activityCollapseLiveThinking;
  final bool activityStepTimestamps;
  final String liveSubscriptionVoice;
  final AppVoiceProcessing voiceInput;
  final AppVoiceProcessing voiceOutput;
  final String voiceLanguage;
  final String voice;
  final AppVoiceRate voiceRate;
  final ComposerQuotaCueMode composerQuotaCue;
  final bool quotaPaceNotch;
  final int quotaLowCreditFloorUsd;
  final int quotaPostpaidDailyTargetUsd;

  /// Product defaults apply only to absent settings, never malformed values.
  factory AppPreferencesSnapshot.freshInstall() => AppPreferencesSnapshot(
    theme: AppThemePreference.system,
    accent: AppAccentPreference.teal,
    textSize: AppTextSizePreference.system,
    runningAction: ComposerAction.steer,
    webLinkDestination: WebLinkDestination.wing,
    completedNotifications: true,
    attentionNotifications: true,
    inboxNotifications: true,
    notificationPreviews: true,
    activityDetailStyle: ActivityDetailStyle.curated,
    activityInlineDiffs: true,
    activityCollapseLiveThinking: false,
    activityStepTimestamps: false,
    liveSubscriptionVoice: 'cove',
    voiceInput: AppVoiceProcessing.local,
    voiceOutput: AppVoiceProcessing.local,
    voiceLanguage: '',
    voice: '',
    voiceRate: AppVoiceRate.normal,
    composerQuotaCue: ComposerQuotaCueMode.nearOrFastPace,
    quotaPaceNotch: true,
    quotaLowCreditFloorUsd: 5,
    quotaPostpaidDailyTargetUsd: 10,
  );

  Map<String, Object> toStorage() => Map.unmodifiable({
    AppPreferenceField.theme.storageKey: theme.name,
    AppPreferenceField.accent.storageKey: accent.name,
    AppPreferenceField.textSize.storageKey: textSize.storageValue,
    AppPreferenceField.runningAction.storageKey: runningAction.name,
    AppPreferenceField.webLinkDestination.storageKey: webLinkDestination.name,
    AppPreferenceField.completedNotifications.storageKey:
        completedNotifications,
    AppPreferenceField.attentionNotifications.storageKey:
        attentionNotifications,
    AppPreferenceField.inboxNotifications.storageKey: inboxNotifications,
    AppPreferenceField.notificationPreviews.storageKey: notificationPreviews,
    AppPreferenceField.activityDetailStyle.storageKey: activityDetailStyle.name,
    AppPreferenceField.activityInlineDiffs.storageKey: activityInlineDiffs,
    AppPreferenceField.activityCollapseLiveThinking.storageKey:
        activityCollapseLiveThinking,
    AppPreferenceField.activityStepTimestamps.storageKey:
        activityStepTimestamps,
    AppPreferenceField.liveSubscriptionVoice.storageKey: liveSubscriptionVoice,
    AppPreferenceField.voiceInput.storageKey: voiceInput.name,
    AppPreferenceField.voiceOutput.storageKey: voiceOutput.name,
    AppPreferenceField.voiceLanguage.storageKey: voiceLanguage,
    AppPreferenceField.voice.storageKey: voice,
    AppPreferenceField.voiceRate.storageKey: voiceRate.storageValue,
    AppPreferenceField.composerQuotaCue.storageKey: composerQuotaCue.name,
    AppPreferenceField.quotaPaceNotch.storageKey: quotaPaceNotch,
    AppPreferenceField.quotaLowCreditFloorUsd.storageKey:
        quotaLowCreditFloorUsd,
    AppPreferenceField.quotaPostpaidDailyTargetUsd.storageKey:
        quotaPostpaidDailyTargetUsd,
  });
}

class AppPreferenceIssue {
  const AppPreferenceIssue(this.field);
  final AppPreferenceField field;
}

class AppPreferencesRead {
  AppPreferencesRead._(this.values, Iterable<AppPreferenceIssue> issues)
    : issues = List.unmodifiable(issues);

  final AppPreferencesValues values;
  final List<AppPreferenceIssue> issues;
}

/// Typed per-field observations permit explicit repair when only some stored
/// settings are valid. Unknown fields remain null, without guessed selections.
class AppPreferencesValues {
  AppPreferencesValues._(Map<AppPreferenceField, Object> values)
    : _values = Map.unmodifiable(values);

  final Map<AppPreferenceField, Object> _values;

  T? _named<T extends Enum>(AppPreferenceField field, List<T> choices) {
    final value = _values[field];
    return value == null
        ? null
        : choices.singleWhere((choice) => choice.name == value);
  }

  AppThemePreference? get theme =>
      _named(AppPreferenceField.theme, AppThemePreference.values);
  AppAccentPreference? get accent =>
      _named(AppPreferenceField.accent, AppAccentPreference.values);
  AppTextSizePreference? get textSize {
    final value = _values[AppPreferenceField.textSize];
    return value == null
        ? null
        : AppTextSizePreference.values.singleWhere(
            (choice) => choice.storageValue == value,
          );
  }

  ComposerAction? get runningAction =>
      _named(AppPreferenceField.runningAction, ComposerAction.runningDefaults);
  WebLinkDestination? get webLinkDestination =>
      _named(AppPreferenceField.webLinkDestination, WebLinkDestination.values);
  bool? get completedNotifications =>
      _values[AppPreferenceField.completedNotifications] as bool?;
  bool? get attentionNotifications =>
      _values[AppPreferenceField.attentionNotifications] as bool?;
  bool? get inboxNotifications =>
      _values[AppPreferenceField.inboxNotifications] as bool?;
  bool? get notificationPreviews =>
      _values[AppPreferenceField.notificationPreviews] as bool?;
  ActivityDetailStyle? get activityDetailStyle => _named(
    AppPreferenceField.activityDetailStyle,
    ActivityDetailStyle.values,
  );
  bool? get activityInlineDiffs =>
      _values[AppPreferenceField.activityInlineDiffs] as bool?;
  bool? get activityCollapseLiveThinking =>
      _values[AppPreferenceField.activityCollapseLiveThinking] as bool?;
  bool? get activityStepTimestamps =>
      _values[AppPreferenceField.activityStepTimestamps] as bool?;
  String? get liveSubscriptionVoice =>
      _values[AppPreferenceField.liveSubscriptionVoice] as String?;
  AppVoiceProcessing? get voiceInput =>
      _named(AppPreferenceField.voiceInput, AppVoiceProcessing.values);
  AppVoiceProcessing? get voiceOutput =>
      _named(AppPreferenceField.voiceOutput, AppVoiceProcessing.values);
  String? get voiceLanguage =>
      _values[AppPreferenceField.voiceLanguage] as String?;
  String? get voice => _values[AppPreferenceField.voice] as String?;
  AppVoiceRate? get voiceRate {
    final value = _values[AppPreferenceField.voiceRate];
    return value == null
        ? null
        : AppVoiceRate.values.singleWhere(
            (choice) => choice.storageValue == value,
          );
  }

  ComposerQuotaCueMode? get composerQuotaCue => _named(
    AppPreferenceField.composerQuotaCue,
    ComposerQuotaCueMode.values,
  );
  bool? get quotaPaceNotch =>
      _values[AppPreferenceField.quotaPaceNotch] as bool?;
  int? get quotaLowCreditFloorUsd =>
      _values[AppPreferenceField.quotaLowCreditFloorUsd] as int?;
  int? get quotaPostpaidDailyTargetUsd =>
      _values[AppPreferenceField.quotaPostpaidDailyTargetUsd] as int?;

  @override
  bool operator ==(Object other) =>
      other is AppPreferencesValues &&
      AppPreferenceField.values.every(
        (field) => _values[field] == other._values[field],
      );

  @override
  int get hashCode =>
      Object.hashAll(AppPreferenceField.values.map((field) => _values[field]));
}

/// The canonical schema is shared by device reads, saves and portable backup
/// selection. Present invalid data is explicit; no aliases or coercions exist.
class AppPreferencesSchema {
  static bool accepts(AppPreferenceField field, Object? value) =>
      switch (field) {
        AppPreferenceField.theme => AppThemePreference.values.any(
          (choice) => choice.name == value,
        ),
        AppPreferenceField.accent => AppAccentPreference.values.any(
          (choice) => choice.name == value,
        ),
        AppPreferenceField.textSize => AppTextSizePreference.values.any(
          (choice) => choice.storageValue == value,
        ),
        AppPreferenceField.runningAction => ComposerAction.runningDefaults.any(
          (choice) => choice.name == value,
        ),
        AppPreferenceField.webLinkDestination => WebLinkDestination.values.any(
          (choice) => choice.name == value,
        ),
        AppPreferenceField.completedNotifications ||
        AppPreferenceField.attentionNotifications ||
        AppPreferenceField.inboxNotifications ||
        AppPreferenceField.notificationPreviews ||
        AppPreferenceField.activityInlineDiffs ||
        AppPreferenceField.activityCollapseLiveThinking ||
        AppPreferenceField.activityStepTimestamps ||
        AppPreferenceField.quotaPaceNotch => value is bool,
        AppPreferenceField.composerQuotaCue => ComposerQuotaCueMode.values.any(
          (choice) => choice.name == value,
        ),
        AppPreferenceField.quotaLowCreditFloorUsd =>
          value is int && quotaLowCreditFloorChoices.contains(value),
        AppPreferenceField.quotaPostpaidDailyTargetUsd =>
          value is int && quotaPostpaidDailyTargetChoices.contains(value),
        AppPreferenceField.activityDetailStyle => ActivityDetailStyle.values
            .any((choice) => choice.name == value),
        AppPreferenceField.liveSubscriptionVoice =>
          liveSubscriptionVoices.contains(value),
        AppPreferenceField.voiceInput || AppPreferenceField.voiceOutput =>
          AppVoiceProcessing.values.any((choice) => choice.name == value),
        AppPreferenceField.voiceLanguage ||
        AppPreferenceField.voice => value is String,
        AppPreferenceField.voiceRate => AppVoiceRate.values.any(
          (choice) => choice.storageValue == value,
        ),
      };

  static AppPreferencesRead read(Map<String, Object?> stored) {
    final defaults = AppPreferencesSnapshot.freshInstall().toStorage();
    final values = <AppPreferenceField, Object>{};
    final issues = <AppPreferenceIssue>[];
    for (final field in AppPreferenceField.values) {
      final value = stored.containsKey(field.storageKey)
          ? stored[field.storageKey]
          : defaults[field.storageKey];
      if (!accepts(field, value)) {
        issues.add(AppPreferenceIssue(field));
      } else {
        values[field] = value!;
      }
    }
    return AppPreferencesRead._(AppPreferencesValues._(values), issues);
  }

  /// Retention is display history, not validation of the current stored data.
  /// Initial invalid values have no prior observation to retain.
  static AppPreferencesValues retainKnownValues(
    AppPreferencesRead current,
    AppPreferencesValues? previous,
  ) => AppPreferencesValues._({
    for (final issue in current.issues)
      if (previous?._values[issue.field] case final Object value)
        issue.field: value,
    ...current.values._values,
  });
}
