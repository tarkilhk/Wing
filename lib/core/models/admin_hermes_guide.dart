import 'package:meta/meta.dart';

/// Offline vanilla-Hermes v1.0.0 documentation entry shown in the docked
/// Administration **Hermes guide** right pane on wide DeX (`>= 1200dp`).
@immutable
class AdminHermesGuideEntry {
  const AdminHermesGuideEntry({
    required this.id,
    required this.title,
    required this.configKey,
    required this.fileScope,
    required this.summary,
    required this.gotchas,
    required this.yamlSnippet,
  });

  final String id;
  final String title;
  final String configKey;
  final String fileScope;
  final String summary;
  final List<String> gotchas;
  final String yamlSnippet;
}

/// Complete offline guide catalog covering every Administration destination and
/// Behavior sub-section, aligned with upstream Hermes `config.yaml` and
/// `~/.hermes/.env` semantics.
const List<AdminHermesGuideEntry> adminHermesGuideCatalog = [
  AdminHermesGuideEntry(
    id: 'models',
    title: 'Models and reasoning',
    configKey: 'model.*, delegation.model, fallback_model',
    fileScope: 'config.yaml (profile)',
    summary:
        'Sets the profile’s primary model, reasoning effort, fallback chain, and default subagent route.',
    gotchas: [
      'Selecting a catalog model or Inherit parent model for subagents clears any previous direct endpoint, API key, and protocol together on Save.',
      'Existing running subagents keep their current route until new children are spawned.',
      'Auxiliary helper models are configured separately from the main and subagent routes.',
    ],
    yamlSnippet: '''model:
  provider: anthropic
  default: claude-sonnet-4-6
  reasoning_effort: medium
delegation:
  model: null # inherit parent route''',
  ),
  AdminHermesGuideEntry(
    id: 'helper-models',
    title: 'Helper models',
    configKey: 'auxiliary.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Assigns smaller or specialized models to background tasks such as compression summaries, vision, web extraction, and smart approvals.',
    gotchas: [
      'Leaving a helper task on Auto lets Hermes pick a fast compatible route automatically.',
      'Resetting all helper models restores automatic routing and clears saved custom helper endpoint credentials.',
      'Helper models are independent of the subagent delegation model.',
    ],
    yamlSnippet: '''auxiliary:
  compression:
    provider: auto
    model: auto
  approval:
    provider: auto
    model: auto''',
  ),
  AdminHermesGuideEntry(
    id: 'identity',
    title: 'Identity',
    configKey: 'SOUL.md, profile description',
    fileScope: 'SOUL.md & profile metadata',
    summary:
        'Defines the profile’s description and persistent SOUL.md instructions loaded at the start of every session.',
    gotchas: [
      'Unsaved edits stay local to the editor; concurrent changes on the server trigger an explicit conflict comparison.',
      'A profile’s display name is presentation-only; its canonical directory name remains the routing identity.',
    ],
    yamlSnippet: '''# ~/.hermes/profiles/<profile>/SOUL.md
# Persistent role, tone, and operating instructions
# injected into every new conversation for this profile.''',
  ),
  AdminHermesGuideEntry(
    id: 'styles',
    title: 'Conversation styles',
    configKey: 'personalities.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Manages built-in and custom response styles that shape tone and formatting without rewriting SOUL.md.',
    gotchas: [
      'Custom styles belong to the active profile and can be switched per conversation without mutating global defaults.',
      'Built-in Hermes styles stay available even when custom styles are added or removed.',
    ],
    yamlSnippet: '''personalities:
  concise:
    description: Brief, direct technical answers
    prompt: Respond concisely with actionable steps.''',
  ),
  AdminHermesGuideEntry(
    id: 'memory',
    title: 'Memory',
    configKey: 'memory.*',
    fileScope: 'config.yaml, MEMORY.md, USER.md (profile)',
    summary:
        'Controls whether Hermes retains cross-session facts and user preferences, plus the character budgets allocated to each store.',
    gotchas: [
      'memory_char_limit and user_char_limit are maximum character budgets, not current usage.',
      'Retained memories are inspectable read-only in Wing; editing or deleting individual entries happens in Hermes.',
      'Disabling memory stops future writes without erasing existing files on disk.',
    ],
    yamlSnippet: '''memory:
  memory_enabled: true
  user_profile_enabled: true
  memory_char_limit: 2200
  user_char_limit: 1375''',
  ),
  AdminHermesGuideEntry(
    id: 'skills',
    title: 'Skills and tools',
    configKey: 'skills.*, toolsets.*',
    fileScope: 'config.yaml & ~/.hermes/skills/ (profile)',
    summary:
        'Configures profile skill instructions, Skill Hub installations, enabled toolsets, and per-tool API keys.',
    gotchas: [
      'Skill Hub previews show instructions before installing; installing or removing a skill affects only the selected profile.',
      'Tool API keys are stored in the profile environment (~/.hermes/.env) and never echoed back in plain text.',
    ],
    yamlSnippet: '''skills:
  disabled: []
toolsets:
  web:
    enabled: true''',
  ),
  AdminHermesGuideEntry(
    id: 'plugins',
    title: 'Agent plugins',
    configKey: 'plugins.*, plugins.mcp_tools',
    fileScope: 'config.yaml & ~/.hermes/plugins/ (profile)',
    summary:
        'Installs, updates, and manages Hermes agent plugins from the catalog or Git URLs, including per-profile MCP tool access overrides.',
    gotchas: [
      'Plugin-provided MCP server definitions stay owned by their plugin; profile overrides are stored under plugins.mcp_tools without copying the definition.',
      'Use Reconnect MCP tools after changing plugin tool allowlists so active chats pick up the new policy.',
    ],
    yamlSnippet: '''plugins:
  enabled:
    - example-plugin
  mcp_tools:
    example-plugin/server:
      allowed_tools:
        - search_docs''',
  ),
  AdminHermesGuideEntry(
    id: 'scheduled-tasks',
    title: 'Scheduled tasks',
    configKey: 'cron/jobs',
    fileScope: 'Profile scheduler store',
    summary:
        'Schedules recurring cron, interval, or one-shot agent runs with delivery targets, catch-up rules, and run history.',
    gotchas: [
      'Run now executes immediately on Hermes and waits for the run lifecycle; Stop requests cancellation of the active execution.',
      'Per-task output wrapping defaults to Hermes profile settings unless explicitly set to On or Off.',
    ],
    yamlSnippet: '''# Managed via Hermes cron API (cron/jobs)
schedule:
  kind: cron
  expr: "0 8 * * *"
timezone: UTC
catch_up: false''',
  ),
  AdminHermesGuideEntry(
    id: 'access',
    title: 'Access and connectors',
    configKey: 'providers, mcp_servers, platforms',
    fileScope: 'config.yaml & ~/.hermes/.env (profile)',
    summary:
        'Unified hub for hosted app accounts, AI model providers, MCP servers, and chat-platform messaging channels.',
    gotchas: [
      'Hosted app accounts and MCP server definitions are separate inventories.',
      'Merely opening Connections never creates an account or launches an external OAuth flow.',
      'Cached runtime status reflects the gateway’s last observation and does not substitute for an explicit Test connection.',
    ],
    yamlSnippet: '''# Profile secrets live in ~/.hermes/.env
# Structured connector config lives in config.yaml
mcp_servers: {}
platforms: {}''',
  ),
  AdminHermesGuideEntry(
    id: 'providers',
    title: 'Provider access',
    configKey: 'providers.*, ~/.hermes/.env',
    fileScope: '~/.hermes/.env & auth store (profile)',
    summary:
        'Manages AI model provider OAuth sessions, API key pools, and service credentials scoped to the selected profile.',
    gotchas: [
      'Saved secrets are write-only in Wing and are never displayed back in plain text.',
      'Switching profiles never redirects an in-flight OAuth login or credential save into the new profile.',
    ],
    yamlSnippet: '''# ~/.hermes/.env (profile-scoped credentials)
ANTHROPIC_API_KEY=sk-ant-...
OPENAI_API_KEY=sk-...
OPENROUTER_API_KEY=sk-or-...''',
  ),
  AdminHermesGuideEntry(
    id: 'connectors',
    title: 'MCP connectors',
    configKey: 'mcp_servers.*, plugins.mcp_tools',
    fileScope: 'config.yaml (profile)',
    summary:
        'Configures local stdio or remote HTTP/SSE MCP servers, OAuth sign-in, runtime health tests, and per-tool allowlists.',
    gotchas: [
      'Not loaded does not mean failed, and ready-on-first-use does not mean a connection test passed.',
      'Running Test connection may launch the configured MCP server process.',
      'After updating Tool access (All tools vs. Selected tools), run Reconnect MCP tools to apply changes to existing chats.',
    ],
    yamlSnippet: '''mcp_servers:
  docs:
    url: https://mcp.example.com/sse
    enabled: true
    allowed_tools:
      - search
      - read_page''',
  ),
  AdminHermesGuideEntry(
    id: 'messaging',
    title: 'Messaging & pairing',
    configKey: 'platforms.*, pairing',
    fileScope: 'config.yaml & ~/.hermes/.env (profile)',
    summary:
        'Connects external chat platforms (Telegram, Discord, Slack, WhatsApp, Signal), sets home channels, and manages DM pairing approvals.',
    gotchas: [
      'Bot tokens and webhook secrets live in ~/.hermes/.env while channel routing and enabled flags live in config.yaml.',
      'DM pairing restricts unknown senders until explicitly approved.',
    ],
    yamlSnippet: '''platforms:
  telegram:
    enabled: true
    home_channel: "123456789"
    dm_policy: pairing''',
  ),
  AdminHermesGuideEntry(
    id: 'behavior',
    title: 'Behavior',
    configKey: 'agent.*, approvals.*, compression.*, security.*, voice.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Groups runtime guardrails for turn and subagent limits, command approvals, context compression, network/checkpoint safety, and speech defaults.',
    gotchas: [
      'Select a sub-section in Column 2 to edit its fields in place without leaving Administration.',
      'A server policy or validation refusal keeps your draft intact so you can review and save a corrected value.',
    ],
    yamlSnippet: '''agent:
  max_turns: 90
approvals:
  mode: manual
compression:
  enabled: true''',
  ),
  AdminHermesGuideEntry(
    id: 'execution',
    title: 'Execution',
    configKey: 'agent.*, delegation.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Bounds agent turns, per-turn time budget, API retries, and delegated subagent concurrency, depth, iterations, and timeout.',
    gotchas: [
      'agent.max_turns and delegation.max_iterations accept 0 (or negative values) for unlimited.',
      'delegation.max_spawn_depth >= 2 allows children to delegate further and can multiply token cost.',
      'delegation.child_timeout_seconds accepts 0 to disable; positive values enforce a 30-second minimum on Hermes.',
    ],
    yamlSnippet: '''agent:
  max_turns: 90          # 0 = unlimited
  run_budget_seconds: 0  # 0 = no time limit
  api_max_retries: 3
delegation:
  max_iterations: 40     # 0 = unlimited
  max_concurrent_children: 3
  max_spawn_depth: 1
  child_timeout_seconds: 300''',
  ),
  AdminHermesGuideEntry(
    id: 'approval',
    title: 'Approval policy',
    configKey: 'approvals.*, command_allowlist',
    fileScope: 'config.yaml (profile)',
    summary:
        'Determines how Hermes handles flagged terminal commands and MCP connector reloads, including timeouts and pre-approved command patterns.',
    gotchas: [
      'manual prompts you on flagged actions; smart delegates assessment to the approval model; off skips recoverable prompts while hard blocks and explicit deny rules still apply.',
      'approvals.timeout is in seconds; 0 gives no waiting time before an unanswered gateway request times out.',
      'command_allowlist takes one command pattern per line that may run without prompting.',
    ],
    yamlSnippet: '''approvals:
  mode: manual # manual | smart | off
  timeout: 120
  mcp_reload_confirm: true
command_allowlist:
  - git status
  - git diff''',
  ),
  AdminHermesGuideEntry(
    id: 'compression',
    title: 'Compression',
    configKey: 'compression.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Summarizes older conversation turns automatically when context usage crosses your threshold, keeping recent messages intact.',
    gotchas: [
      'threshold and target_ratio are stored as 0.0–1.0 fractions in config.yaml and edited as percentages in Wing.',
      'prepare_ahead is off by default; enabling it reduces compression pauses but may spend tokens on a summary even if it is not used.',
      'protect_last_n preserves the most recent N messages verbatim during compression.',
    ],
    yamlSnippet: '''compression:
  enabled: true
  threshold: 0.75
  target_ratio: 0.40
  protect_last_n: 8
  prepare_ahead: false''',
  ),
  AdminHermesGuideEntry(
    id: 'reach',
    title: 'Reach and recovery',
    configKey: 'security.*, checkpoints.*',
    fileScope: 'config.yaml (profile)',
    summary:
        'Controls secret redaction in tool outputs, private-network URL access, and backend file recovery checkpoints.',
    gotchas: [
      'Keeping security.redact_secrets enabled prevents credentials from leaking into transcripts and logs.',
      'Enable security.allow_private_urls only when Hermes needs to reach trusted LAN or loopback services.',
      'checkpoints.enabled stores supported file recovery snapshots on the Hermes backend.',
    ],
    yamlSnippet: '''security:
  redact_secrets: true
  allow_private_urls: false
checkpoints:
  enabled: true''',
  ),
  AdminHermesGuideEntry(
    id: 'voice',
    title: 'Voice',
    configKey: 'stt.*, tts.*, voice.*',
    fileScope: 'config.yaml & ~/.hermes/.env (profile)',
    summary:
        'Configures backend speech-to-text recognition, language hints, text-to-speech provider selection, and automatic spoken replies.',
    gotchas: [
      'tts.provider must reference a speech provider configured under Skills and tools.',
      'Device-local microphone and playback preferences stay in Wing App Settings; backend synthesis defaults live here.',
    ],
    yamlSnippet: '''stt:
  enabled: true
  language: en
tts:
  provider: openai
voice:
  auto_tts: false''',
  ),
  AdminHermesGuideEntry(
    id: 'profiles',
    title: 'Profiles',
    configKey: 'profiles.*',
    fileScope: '~/.hermes/profiles/ (server)',
    summary:
        'Creates, switches, archives, and deletes isolated Hermes profiles, each with its own config.yaml, SOUL.md, memory, and schedules.',
    gotchas: [
      'Canonical profile names use lowercase letters, digits, hyphens, or underscores; display names are cosmetic only.',
      'Deleting a profile removes its server configuration after confirmation; archive first if you want a backup.',
    ],
    yamlSnippet: '''# Each profile isolates its own directory:
# ~/.hermes/profiles/<name>/
#   config.yaml
#   SOUL.md
#   MEMORY.md
#   .env''',
  ),
];

const Map<String, String> _guideAliases = {
  'connections': 'access',
  'mcp': 'connectors',
  'personalities': 'styles',
  'approvals': 'approval',
  'reach-and-recovery': 'reach',
};

final Map<String, AdminHermesGuideEntry> adminHermesGuideById =
    Map<String, AdminHermesGuideEntry>.unmodifiable({
      for (final entry in adminHermesGuideCatalog) entry.id: entry,
    });

/// Resolves the offline Hermes guide entry for an Administration section or
/// Behavior sub-section key, falling back to `models` if unrecognized.
AdminHermesGuideEntry adminHermesGuideFor(String? sectionKey) {
  final normalized = sectionKey?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) {
    return adminHermesGuideById['models']!;
  }
  final canonical = _guideAliases[normalized] ?? normalized;
  return adminHermesGuideById[canonical] ?? adminHermesGuideById['models']!;
}
