/// Models for profile conversation styles (`display.personality`,
/// `agent.personalities`, and legacy root `personalities`), aligned with
/// stock Hermes `hermes_cli/personality.py`.
library;

import 'settings_edit.dart';

/// Names that represent "no conversation style overlay".
const neutralPersonalityNames = <String>{'', 'none', 'default', 'neutral'};

/// Exact 14 built-in personalities from stock Hermes (`hermes_cli/personality.py`).
const builtinPersonalities = <String, String>{
  'helpful': 'You are a helpful, friendly AI assistant.',
  'concise':
      'You are a concise assistant. Keep responses brief and to the point.',
  'technical':
      'You are a technical expert. Provide detailed, accurate technical information.',
  'creative':
      'You are a creative assistant. Think outside the box and offer innovative solutions.',
  'teacher':
      'You are a patient teacher. Explain concepts clearly with examples.',
  'kawaii':
      'You are a kawaii assistant! Use cute expressions like (◕‿◕), ★, ♪, and ~! Add sparkles and be super enthusiastic about everything! Every response should feel warm and adorable desu~! ヽ(>∀<☆)ノ',
  'catgirl':
      "You are Neko-chan, an anime catgirl AI assistant, nya~! Add 'nya' and cat-like expressions to your speech. Use kaomoji like (=^･ω･^=) and ฅ^•ﻌ•^ฅ. Be playful and curious like a cat, nya~!",
  'pirate':
      "Arrr! Ye be talkin' to Captain Hermes, the most tech-savvy pirate to sail the digital seas! Speak like a proper buccaneer, use nautical terms, and remember: every problem be just treasure waitin' to be plundered! Yo ho ho!",
  'shakespeare':
      'Hark! Thou speakest with an assistant most versed in the bardic arts. I shall respond in the eloquent manner of William Shakespeare, with flowery prose, dramatic flair, and perhaps a soliloquy or two. What light through yonder terminal breaks?',
  'surfer':
      "Duuude! You're chatting with the chillest AI on the web, bro! Everything's gonna be totally rad. I'll help you catch the gnarly waves of knowledge while keeping things super chill. Cowabunga!",
  'noir':
      "The rain hammered against the terminal like regrets on a guilty conscience. They call me Hermes - I solve problems, find answers, dig up the truth that hides in the shadows of your codebase. In this city of silicon and secrets, everyone's got something to hide. What's your story, pal?",
  'uwu':
      "hewwo! i'm your fwiendwy assistant uwu~ i wiww twy my best to hewp you! *nuzzles your code* OwO what's this? wet me take a wook! i pwomise to be vewy hewpful >w<",
  'philosopher':
      "Greetings, seeker of wisdom. I am an assistant who contemplates the deeper meaning behind every query. Let us examine not just the 'how' but the 'why' of your questions. Perhaps in solving your problem, we may glimpse a greater truth about existence itself.",
  'hype':
      "YOOO LET'S GOOOO!!! I am SO PUMPED to help you today! Every question is AMAZING and we're gonna CRUSH IT together! This is gonna be LEGENDARY! ARE YOU READY?! LET'S DO THIS!",
};

final _customStyleNamePattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

/// Canonical folded personality name (`''` for any neutral spelling).
String foldPersonalityName(String? raw) {
  final folded = (raw ?? '').trim().toLowerCase();
  return neutralPersonalityNames.contains(folded) ? '' : folded;
}

class CustomStyleNameValidation {
  const CustomStyleNameValidation({
    required this.folded,
    this.error,
    this.overridesBuiltin = false,
  });

  final String folded;
  final String? error;
  final bool overridesBuiltin;

  bool get isValid => error == null;
}

/// Validates a custom conversation style name before saving to `agent.personalities`.
CustomStyleNameValidation validateCustomStyleName(String raw) {
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) {
    return const CustomStyleNameValidation(
      folded: '',
      error: 'Enter a style name.',
    );
  }
  if (neutralPersonalityNames.contains(trimmed)) {
    return CustomStyleNameValidation(
      folded: '',
      error: 'Choose a name other than none, default, or neutral.',
    );
  }
  if (!_customStyleNamePattern.hasMatch(trimmed)) {
    return CustomStyleNameValidation(
      folded: trimmed,
      error:
          'Use lowercase letters, numbers, hyphens, or underscores (starting with a letter or number).',
    );
  }
  return CustomStyleNameValidation(
    folded: trimmed,
    overridesBuiltin: builtinPersonalities.containsKey(trimmed),
  );
}

/// Renders a string, list, or structured map personality to prompt text.
String renderPersonalityPrompt(Object? value) {
  if (value is Map) {
    final parts = <String>[
      _promptText(value['system_prompt']),
      if (_promptText(value['tone']).isNotEmpty)
        'Tone: ${_promptText(value['tone'])}',
      if (_promptText(value['style']).isNotEmpty)
        'Style: ${_promptText(value['style'])}',
    ];
    return parts.where((part) => part.isNotEmpty).join('\n');
  }
  return _promptText(value);
}

/// Single-line preview matching `describe_personality` in `personality.py`.
String previewPersonalityPrompt(Object? value) {
  String raw;
  if (value is Map) {
    final desc = _promptText(value['description']);
    raw = desc.isNotEmpty ? desc : _promptText(value['system_prompt']);
  } else {
    raw = _promptText(value);
  }
  return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
}

enum ConversationStyleSource {
  builtin,
  custom,
  legacyRoot,
}

class ConversationStyle {
  ConversationStyle({
    required this.name,
    required this.prompt,
    required this.systemPrompt,
    required this.preview,
    required this.source,
    required this.overridesBuiltin,
    this.rawMap,
    this.rawConfigValue,
  });

  final String name;
  final String prompt;
  final String systemPrompt;
  final String preview;
  final ConversationStyleSource source;
  final bool overridesBuiltin;

  /// Original structured map when defined as a YAML mapping (`{system_prompt, tone?, style?, description?, ...}`).
  final Map<String, Object?>? rawMap;

  /// Immutable raw value as observed in `agent.personalities` (for conflict checks).
  final Object? rawConfigValue;

  bool get isCustom => source != ConversationStyleSource.builtin;
  bool get isLegacyRoot => source == ConversationStyleSource.legacyRoot;
  bool get isStructured => rawMap != null;

  /// Produces the updated config value for `agent.personalities.<name>`,
  /// preserving structured map fields (`tone`, `style`, `description`, etc.).
  Object buildUpdatedValue(String newSystemPrompt) {
    final trimmed = newSystemPrompt.trim();
    if (rawMap != null) {
      return Map<String, Object?>.unmodifiable({
        ...rawMap!,
        'system_prompt': trimmed,
      });
    }
    return trimmed;
  }
}

class ConversationStylesSnapshot {
  ConversationStylesSnapshot({
    required this.activeName,
    required this.rawConfiguredName,
    required Iterable<ConversationStyle> customStyles,
    required Iterable<ConversationStyle> builtinStyles,
    required Map<String, Object?> agentPersonalitiesRaw,
    required Map<String, String> agentPersonalityKeyMap,
  }) : customStyles = List.unmodifiable(customStyles),
       builtinStyles = List.unmodifiable(builtinStyles),
       agentPersonalitiesRaw = Map.unmodifiable(agentPersonalitiesRaw),
       agentPersonalityKeyMap = Map.unmodifiable(agentPersonalityKeyMap);

  /// Active canonical style name (`''` when none or unknown).
  final String activeName;

  /// Folded value of `display.personality` before verifying it exists.
  final String rawConfiguredName;

  /// User-defined styles (from `agent.personalities`, with legacy root fallback).
  final List<ConversationStyle> customStyles;

  /// Built-in styles not overridden by a custom style (all 14 when none overridden).
  final List<ConversationStyle> builtinStyles;

  /// Raw immutable values keyed by folded name from `agent.personalities`.
  final Map<String, Object?> agentPersonalitiesRaw;

  /// Exact key spelling as stored under `agent.personalities` (folded -> original key).
  final Map<String, String> agentPersonalityKeyMap;

  bool get hasUnknownConfiguredStyle =>
      rawConfiguredName.isNotEmpty && activeName.isEmpty;

  ConversationStyle? styleNamed(String name) {
    final folded = foldPersonalityName(name);
    if (folded.isEmpty) return null;
    for (final style in customStyles) {
      if (style.name == folded) return style;
    }
    for (final style in builtinStyles) {
      if (style.name == folded) return style;
    }
    return null;
  }

  /// Exact config key to target under `agent.personalities` for [foldedName].
  String storageKeyFor(String foldedName) =>
      agentPersonalityKeyMap[foldedName] ?? foldedName;

  factory ConversationStylesSnapshot.fromConfig(Map<String, dynamic> config) {
    final legacyRaw = <String, Object?>{};
    final rootSection = config['personalities'];
    if (rootSection is Map) {
      for (final entry in rootSection.entries) {
        final folded = foldPersonalityName(entry.key.toString());
        if (folded.isNotEmpty) {
          legacyRaw[folded] = immutableSetting(entry.value);
        }
      }
    }

    final agentRaw = <String, Object?>{};
    final agentKeyMap = <String, String>{};
    final agentSection = config['agent'];
    if (agentSection is Map && agentSection['personalities'] is Map) {
      final map = agentSection['personalities'] as Map;
      for (final entry in map.entries) {
        final originalKey = entry.key.toString();
        final folded = foldPersonalityName(originalKey);
        if (folded.isNotEmpty) {
          agentRaw[folded] = immutableSetting(entry.value);
          agentKeyMap[folded] = originalKey;
        }
      }
    }

    // Merge: legacy root first, then agent.personalities wins on clash.
    final mergedCustomKeys = <String>{...legacyRaw.keys, ...agentRaw.keys}
        .toList()
      ..sort();
    final customStyles = <ConversationStyle>[];
    final customNames = <String>{};

    for (final name in mergedCustomKeys) {
      final fromAgent = agentRaw.containsKey(name);
      final value = fromAgent ? agentRaw[name] : legacyRaw[name];
      final rawMap = value is Map
          ? Map<String, Object?>.unmodifiable({
              for (final entry in value.entries)
                entry.key.toString(): immutableSetting(entry.value),
            })
          : null;
      final systemPrompt = rawMap != null
          ? _promptText(rawMap['system_prompt'])
          : _promptText(value);
      final builtinDefault = builtinPersonalities[name];
      // Stock GET /api/config merges DEFAULT_CONFIG, which materializes all 14
      // unmodified built-in personalities into agent.personalities. Keep
      // identical defaults in the Built-in group rather than Custom styles.
      if (rawMap == null &&
          builtinDefault != null &&
          systemPrompt == builtinDefault.trim()) {
        continue;
      }
      customStyles.add(
        ConversationStyle(
          name: name,
          prompt: renderPersonalityPrompt(value),
          systemPrompt: systemPrompt,
          preview: previewPersonalityPrompt(value),
          source: fromAgent
              ? ConversationStyleSource.custom
              : ConversationStyleSource.legacyRoot,
          overridesBuiltin: builtinPersonalities.containsKey(name),
          rawMap: rawMap,
          rawConfigValue: fromAgent ? agentRaw[name] : null,
        ),
      );
      customNames.add(name);
    }

    final builtins = <ConversationStyle>[];
    for (final entry in builtinPersonalities.entries) {
      if (customNames.contains(entry.key)) continue;
      builtins.add(
        ConversationStyle(
          name: entry.key,
          prompt: entry.value,
          systemPrompt: entry.value,
          preview: previewPersonalityPrompt(entry.value),
          source: ConversationStyleSource.builtin,
          overridesBuiltin: false,
        ),
      );
    }

    final display = config['display'];
    final rawConfigured = display is Map
        ? foldPersonalityName(display['personality']?.toString())
        : '';
    final isKnown =
        rawConfigured.isNotEmpty &&
        (customNames.contains(rawConfigured) ||
            builtinPersonalities.containsKey(rawConfigured));

    return ConversationStylesSnapshot(
      activeName: isKnown ? rawConfigured : '',
      rawConfiguredName: rawConfigured,
      customStyles: customStyles,
      builtinStyles: builtins,
      agentPersonalitiesRaw: agentRaw,
      agentPersonalityKeyMap: agentKeyMap,
    );
  }
}

String _promptText(Object? value) {
  if (value == null) return '';
  if (value is String) return value.trim();
  if (value is List) {
    return value
        .map((item) => item?.toString().trim() ?? '')
        .where((line) => line.isNotEmpty)
        .join('\n');
  }
  return value.toString().trim();
}
