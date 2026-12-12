import 'app_connections.dart';

/// The illustration and copy ship with Wing. Only exact, observed connector
/// identities can satisfy the requirements of a suggestion.
enum ConnectionScene {
  sunrise,
  trail,
  harbor,
  library,
  mail,
  garden,
  station,
  studio,
  beacon,
  desk,
  workshop,
  orbit,
  bridge,
  chart,
  market,
  palette,
  night,
  summit,
}

enum ConnectionIdea {
  morningBrief(
    ConnectionScene.sunrise,
    ['gmail', 'googlecalendar'],
    'Morning brief',
    'See which emails and meetings need your attention today.',
    'Review my unread Gmail and today’s Google Calendar. Flag urgent replies, meeting prep and time conflicts. Include links. Don’t send or change anything.',
  ),
  planAWeekendRun(
    ConnectionScene.trail,
    ['googlecalendar'],
    'Plan a weekend run',
    'Fit a run around your plans and recent mileage.',
    'Find a free hour this weekend in Google Calendar. Use recent exercise and distance records from the connected workout tool to suggest a route length. If the data is missing, ask me about my last run. Leave my calendar unchanged.',
    requiresWorkouts: true,
  ),
  meetingPrep(
    ConnectionScene.harbor,
    ['slack', 'googlecalendar'],
    'Meeting prep',
    'Catch up on Slack before your next meeting.',
    'Find my next meeting on Google Calendar. Summarize relevant Slack threads with links, decisions and open questions. Don’t post anything.',
  ),
  projectNotes(
    ConnectionScene.library,
    ['googledrive', 'notion'],
    'Project notes',
    'Turn Drive documents into a Notion outline.',
    'Find the latest project brief in Google Drive. Compare it with the current Notion page and draft a revised outline here. Leave both sources unchanged.',
  ),
  repliesToWrite(
    ConnectionScene.mail,
    ['gmail'],
    'Replies to write',
    'Find the messages waiting on you.',
    'Find recent Gmail threads where someone is waiting for me. Draft short replies here in order of urgency. Don’t send them.',
  ),
  makeSpaceForFocus(
    ConnectionScene.garden,
    ['googlecalendar'],
    'Make space for focus',
    'Find a quiet stretch in a busy week.',
    'Find two uninterrupted 90-minute blocks in Google Calendar this week. Explain the tradeoffs without changing my schedule.',
  ),
  travelDay(
    ConnectionScene.station,
    ['gmail', 'googlecalendar'],
    'Travel day',
    'Line up bookings and calendar times.',
    'Match upcoming travel confirmations in Gmail to Google Calendar. List local departure times and any gaps or overlaps. Omit booking codes.',
  ),
  tidyYourNotes(
    ConnectionScene.studio,
    ['notion'],
    'Tidy your notes',
    'Spot stale plans and unfinished decisions.',
    'Review my recently updated Notion pages. List decisions and unanswered questions with page links. Don’t edit the pages.',
  ),
  catchUpOnSlack(
    ConnectionScene.beacon,
    ['slack'],
    'Catch up on Slack',
    'Find questions and decisions you missed.',
    'Review recent Slack mentions and threads I took part in. Group decisions and questions for me, with links. Don’t reply.',
  ),
  findTheLatestDraft(
    ConnectionScene.library,
    ['googledrive'],
    'Find the latest draft',
    'Compare recent versions of a document.',
    'Look for likely duplicate drafts among my recent Google Drive files. Compare dates and important changes with links. Leave the files alone.',
  ),
  planALighterWeek(
    ConnectionScene.trail,
    ['googlecalendar', 'googletasks'],
    'Plan a lighter week',
    'Give overdue tasks room on your calendar.',
    'Compare overdue Google Tasks with open time in next week’s Google Calendar. Propose a realistic schedule here. Don’t edit either app.',
  ),
  fromMailToTasks(
    ConnectionScene.desk,
    ['gmail', 'googletasks'],
    'From mail to tasks',
    'Turn requests into a short checklist.',
    'Review requests from recent Gmail threads against my Google Tasks. Draft a checklist of missing items and due dates here. Don’t create tasks.',
  ),
  decisionsToDocument(
    ConnectionScene.harbor,
    ['slack', 'notion'],
    'Decisions to document',
    'Find what changed since the last write-up.',
    'Compare decisions in recent Slack conversations with the related Notion pages. Suggest an update here with source links.',
  ),
  unblockARelease(
    ConnectionScene.workshop,
    ['linear', 'slack'],
    'Unblock a release',
    'Match open issues with team discussions.',
    'Check unresolved Linear blockers against Slack discussions. Summarize each blocker, the last decision and the next question to ask.',
  ),
  issueTriage(
    ConnectionScene.workshop,
    ['linear'],
    'Issue triage',
    'Group urgent work by project.',
    'Review my assigned Linear issues. Group them by project and flag urgent items without a next step. Don’t modify issues.',
  ),
  deadlineCheck(
    ConnectionScene.desk,
    ['asana', 'googlecalendar'],
    'Deadline check',
    'Spot dates at risk before the week starts.',
    'Compare upcoming Asana deadlines with Google Calendar. Highlight work with too little free time and suggest a new order here.',
  ),
  fromDocToDeck(
    ConnectionScene.studio,
    ['googledocs', 'googleslides'],
    'From doc to deck',
    'Sketch a presentation from a recent brief.',
    'Read my recent project brief in Google Docs. Compare it with the latest Google Slides deck. Draft a slide outline and speaker notes here.',
  ),
  readAProjectBrief(
    ConnectionScene.library,
    ['googledocs'],
    'Read a project brief',
    'Pull out goals, risks and open questions.',
    'Read the most recently edited project brief I own in Google Docs. Summarize its goals, risks and open questions with references.',
  ),
  findPromisedFiles(
    ConnectionScene.mail,
    ['gmail', 'googledrive'],
    'Find promised files',
    'Check which documents a reply needs.',
    'Review recent Gmail requests for documents. Find candidate files in Google Drive and list links for me to review. Don’t send or share files.',
  ),
  aRealisticDay(
    ConnectionScene.garden,
    ['todoist_mcp', 'googlecalendar'],
    'A realistic day',
    'Fit Todoist priorities into free time.',
    'Use Todoist and today’s Google Calendar to suggest a manageable plan. Call out anything that should wait. Don’t change either app.',
  ),
  sharedFiles(
    ConnectionScene.harbor,
    ['slack', 'googledrive'],
    'Shared files',
    'Find the documents behind a conversation.',
    'Find recent Drive links shared in Slack. Summarize the Google Drive files I can access and link back to the discussion.',
  ),
  meetingFollowup(
    ConnectionScene.sunrise,
    ['granola_mcp', 'googlecalendar'],
    'Meeting follow-up',
    'Revisit what you agreed to last time.',
    'Check upcoming Google Calendar meetings against past Granola notes. List commitments and questions to revisit at each meeting.',
  ),
  notesToHandoff(
    ConnectionScene.studio,
    ['granola_mcp', 'notion'],
    'Notes to handoff',
    'Prepare a clean handoff from meeting notes.',
    'Compare recent Granola meeting notes with the Notion project plan. Draft a handoff here with decisions, owners and unresolved work.',
  ),
  sprintReview(
    ConnectionScene.workshop,
    ['jira', 'confluence'],
    'Sprint review',
    'Compare shipped work with the plan.',
    'Compare this sprint’s Jira issues with the Confluence plan. Summarize delivered work and open commitments with links.',
  ),
  watchTheBlockers(
    ConnectionScene.beacon,
    ['jira', 'slack'],
    'Watch the blockers',
    'Find stalled tickets with new information.',
    'Look at open Jira blockers and recent Slack threads mentioning them. Identify updates worth adding to each ticket. Leave tickets unchanged.',
  ),
  errorTriage(
    ConnectionScene.orbit,
    ['sentry_mcp', 'linear'],
    'Error triage',
    'Find new errors missing an issue.',
    'Compare recent Sentry regressions with open Linear issues. List likely matches and draft titles for missing reports here.',
  ),
  whatBrokeRecently(
    ConnectionScene.orbit,
    ['sentry_mcp'],
    'What broke recently?',
    'Find new errors affecting the most people.',
    'Summarize new Sentry issues from the past day. Rank them by affected users where available and include links to examples.',
  ),
  incidentTimeline(
    ConnectionScene.beacon,
    ['datadog_mcp', 'slack'],
    'Incident timeline',
    'Line up alerts with response messages.',
    'Build a timeline of the latest Datadog incident and related Slack messages. Separate observed events from hypotheses.',
  ),
  serviceHandover(
    ConnectionScene.bridge,
    ['better_stack_mcp', 'slack'],
    'Service handover',
    'Summarize incidents for the next shift.',
    'Compare recent Better Stack incidents with Slack updates. Draft a handover here with unresolved items and links.',
  ),
  afterDeployment(
    ConnectionScene.bridge,
    ['vercel_mcp', 'sentry_mcp'],
    'After deployment',
    'Check releases against new errors.',
    'Compare recent Vercel deployments with Sentry error spikes. Note timing and uncertainty without assuming causation.',
  ),
  buildReview(
    ConnectionScene.workshop,
    ['vercel_mcp'],
    'Build review',
    'Find recent deployments that need attention.',
    'Inspect recent Vercel deployments. Summarize failures and warnings with build links. Don’t rerun or deploy anything.',
  ),
  usageChanges(
    ConnectionScene.orbit,
    ['posthog_mcp'],
    'Usage changes',
    'See which product events moved this week.',
    'Compare PostHog event counts for the last two complete weeks. Highlight meaningful changes and note missing data.',
  ),
  dashboardDigest(
    ConnectionScene.chart,
    ['metabase'],
    'Dashboard digest',
    'Turn recent metrics into a short briefing.',
    'Use my recent Metabase dashboards to summarize the latest metrics. Include date ranges, definitions and dashboard links.',
  ),
  paymentsSummary(
    ConnectionScene.chart,
    ['stripe_mcp'],
    'Payments summary',
    'Compare completed and failed payments.',
    'Summarize Stripe payment counts and totals by currency for the last week versus the previous week. Exclude customer details.',
  ),
  ordersToReview(
    ConnectionScene.market,
    ['shopify'],
    'Orders to review',
    'Group orders by fulfilment status.',
    'Summarize Shopify orders waiting for fulfilment. Group them by age and flag unusual delays without exposing customer details.',
  ),
  storeReconciliation(
    ConnectionScene.market,
    ['shopify', 'stripe_mcp'],
    'Store reconciliation',
    'Compare store orders with payment totals.',
    'Compare daily Shopify order totals and Stripe payments for the last week by currency. Flag discrepancies for review. Don’t change records.',
  ),
  supportToEngineering(
    ConnectionScene.mail,
    ['intercom_mcp', 'linear'],
    'Support to engineering',
    'Find customer reports behind open bugs.',
    'Group recurring Intercom reports from the past week. Match each group to Linear issues without including personal details.',
  ),
  reviewATracker(
    ConnectionScene.desk,
    ['airtable'],
    'Review a tracker',
    'Find records with missing next steps.',
    'Review my recently used Airtable tracker. List records missing an owner, due date or next action. Don’t edit records.',
  ),
  documentDigest(
    ConnectionScene.library,
    ['box', 'googledocs'],
    'Document digest',
    'Turn shared files into a briefing outline.',
    'Compare recent shared Box files with the current Google Docs brief. Draft a summary of missing material and cite both sources.',
  ),
  bookingConflicts(
    ConnectionScene.station,
    ['calendly', 'googlecalendar'],
    'Booking conflicts',
    'Spot overlapping calls and tight turnarounds.',
    'Compare upcoming Calendly bookings against Google Calendar. Flag overlaps and meetings with no break. Don’t reschedule.',
  ),
  projectCheckin(
    ConnectionScene.garden,
    ['asana'],
    'Project check-in',
    'Identify deadlines and unassigned work.',
    'Review my current Asana projects. List upcoming milestones and tasks without owners. Include links and keep the projects unchanged.',
  ),
  presentationPolish(
    ConnectionScene.palette,
    ['canva_mcp', 'googleslides'],
    'Presentation polish',
    'Check slides against a design reference.',
    'Compare my latest Google Slides presentation with relevant Canva designs. Suggest layout and consistency improvements here.',
  ),
  designReview(
    ConnectionScene.palette,
    ['canva_mcp'],
    'Design review',
    'Review your latest design for clarity.',
    'Find my latest Canva design. Review hierarchy, readability and visual consistency if the content is available. Leave the design untouched.',
  ),
  tomorrowAtAGlance(
    ConnectionScene.night,
    ['googlecalendar', 'gmail'],
    'Tomorrow at a glance',
    'Prepare for the morning before signing off.',
    'Review tomorrow’s Google Calendar and related Gmail threads. List what to read or bring and the first time I need to be ready.',
  ),
  wrapUpTheDay(
    ConnectionScene.night,
    ['slack', 'googletasks'],
    'Wrap up the day',
    'Check chat commitments against your list.',
    'Review my Slack messages today for commitments. Compare with Google Tasks and draft missing follow-ups here.',
  ),
  weeklyReflection(
    ConnectionScene.summit,
    ['googlecalendar', 'notion'],
    'Weekly reflection',
    'Compare the week you planned with what happened.',
    'Review this week’s Google Calendar and my recent Notion notes. Draft a reflection here on progress, unfinished work and priorities for next week.',
  ),
  weeklyActivityReview(
    ConnectionScene.summit,
    ['googlecalendar'],
    'Weekly activity review',
    'Compare planned sessions with recorded activity.',
    'Compare recent exercise records from the connected workout tool with my Google Calendar. Summarize planned and recorded activities, and flag gaps without guessing.',
    requiresWorkouts: true,
  ),
  trackerAudit(
    ConnectionScene.chart,
    ['airtable', 'googledrive'],
    'Tracker audit',
    'Find source files missing from your tracker.',
    'Compare document links in my recent Airtable tracker with the related Google Drive folder. List missing or outdated references here.',
  );

  const ConnectionIdea(
    this.scene,
    this.slugs,
    this.title,
    this.subtitle,
    this.prompt, {
    this.requiresWorkouts = false,
  });
  final ConnectionScene scene;
  final List<String> slugs;
  final String title, subtitle, prompt;
  final bool requiresWorkouts;
}

final class ConnectionSuggestion {
  ConnectionSuggestion._(this.idea, List<AppConnectionItem> items)
    : connections = List.unmodifiable(items);

  final ConnectionIdea idea;
  final List<AppConnectionItem> connections;
  bool get ready => connections.every(hasAccess);
  static bool hasAccess(AppConnectionItem item) =>
      item.kind == AppConnectionKind.mcpServer || item.hasActiveAccount;

  bool matches(String query) => matchesNormalized(query.trim().toLowerCase());

  bool matchesNormalized(String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    if (idea.title.toLowerCase().contains(normalizedQuery) ||
        idea.subtitle.toLowerCase().contains(normalizedQuery)) {
      return true;
    }
    for (final app in connections) {
      if (app.name.toLowerCase().contains(normalizedQuery)) return true;
    }
    return false;
  }

  /// Keep a stable curated order within each readiness group. A partially
  /// configured pair is more useful than starting with two unfamiliar apps.
  static List<ConnectionSuggestion> select(
    Iterable<AppConnectionItem> items, {
    required Set<String> catalog,
    required Set<String> workoutServers,
  }) {
    final bySlug = <String, AppConnectionItem>{};
    AppConnectionItem? workout;
    for (final item in items) {
      if (item.kind == AppConnectionKind.hostedApp &&
          catalog.contains(item.targetId)) {
        bySlug[item.targetId] = item;
      }
      if (item.kind == AppConnectionKind.mcpServer &&
          workoutServers.contains(item.targetId)) {
        workout ??= item;
      }
    }
    final ready = <ConnectionSuggestion>[],
        partial = <ConnectionSuggestion>[],
        discover = <ConnectionSuggestion>[];
    for (final idea in ConnectionIdea.values) {
      if (idea.requiresWorkouts && workout == null ||
          !idea.slugs.every(bySlug.containsKey)) {
        continue;
      }
      final suggestion = ConnectionSuggestion._(idea, [
        for (final slug in idea.slugs) bySlug[slug]!,
        if (idea.requiresWorkouts) workout!,
      ]);
      if (suggestion.ready) {
        ready.add(suggestion);
      } else if (suggestion.connections.any(hasAccess)) {
        partial.add(suggestion);
      } else {
        discover.add(suggestion);
      }
    }
    return List.unmodifiable([...ready, ...partial, ...discover]);
  }
}
