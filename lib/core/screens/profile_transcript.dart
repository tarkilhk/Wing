import '../widgets/profile_message.dart';
import '../widgets/selection_cite_scope.dart';
import '../widgets/conversation_activity.dart';
import '../widgets/scroll_capture_viewport.dart';
import '../widgets/conversation_page.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../widgets/recent_conversations/conversation_gestures.dart';
import '../widgets/recent_conversations/conversation_presentation_scope.dart';
import '../models/chat_output.dart';
import '../models/git_review.dart';
import '../services/server_connection_status.dart';
import '../models/notification_focus.dart';
import '../models/transcript_timeline.dart' as timeline_facts;
import '../models/transcript_timeline_rail.dart';
import '../widgets/studio_error.dart' show StudioError;
import '../widgets/transcript_timeline_rail.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import '../models/chat_runtime.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, ScrollDirection;
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import '../models/transcript_presentation.dart';
import '../models/transcript_position.dart';
import '../models/transcript_message.dart';
import '../models/reading_snapshot_message.dart';
import '../models/remote_agent.dart';
import '../services/transcript_reading.dart';
import '../services/completion_diagnostics.dart';
import '../utils/expansion_scroll_controller.dart';
import '../widgets/anchored_expansion_tile.dart';
import '../widgets/background_markdown_content.dart';
import '../widgets/profile_tool_activity.dart';
import '../widgets/remote_report_card.dart';
import '../widgets/profile_activity_tabs.dart';
import '../widgets/playful_portrait.dart';
import '../widgets/transcript_latest_button.dart';

/// Comfortable desktop reading column width, clamped to the window layout's
/// maximum reading width.
const double _kDesktopReadingWidth = 760;

double _desktopHorizontalInset(BuildContext context, double availableWidth) {
  final layout = WingWindowLayout.of(context);
  if (!layout.isTwoPane) return 0;
  final readingWidth = math.min(_kDesktopReadingWidth, layout.maxReadingWidth);
  return math.max(0.0, (availableWidth - readingWidth) / 2);
}

/// Presentation commands stay with the shared viewport, independently of I/O.
final class ConversationTranscriptController {
  _ProfileTranscriptState? _state;
  Future<void> showLatest() => _state?._latest() ?? Future<void>.value();
}

/// Reversed layout opens at the newest row. Older pages grow at the far end;
/// a visible durable row anchors the viewport when streaming changes the tail.
class ProfileTranscript extends StatefulWidget {
  final TranscriptPresentation presentation;
  final Widget? openingContent;
  final TranscriptReading? notificationReading;
  final void Function(NotificationFocus)? onAnswerRead;
  final Future<void> Function() onRefreshHistory;
  final Widget Function(timeline_facts.TranscriptTimelineEntry) messageBuilder;
  final Widget? Function(timeline_facts.TranscriptTimelineSection)?
  activityTrailingBuilder;
  final List<Widget> tail;
  final Future<void> Function()? onLoadOlder;
  final Map<(String, int), String> outcomes;
  final ConversationActivity? activity;
  final List<ProfileActivityTab> additionalActivityTabs;
  final ValueChanged<bool>? onCaptureChanged;
  final ValueChanged<int>? onReadThrough;
  final Widget? emptyContent;
  final ConversationTranscriptController? controller;
  final Future<Uint8List> Function(String)? loadImage;
  final Future<TranscriptToolResult> Function(TranscriptToolResult)?
  loadFullToolOutput;
  final Future<void> Function(ChatOutput)? onOpenResource;
  final Future<void> Function(ChatOutput)? onShareResource;
  final int? focusedMessageId;
  final String focusLabel;
  final bool focusArchiveWindow;
  final VoidCallback? onBackToLatest;
  final Map<String, GlobalKey> notificationAnchors;
  final TimelineRailScope timelineScope;
  final List<TimelineRailEntry> timelineIndex;
  final Future<void> Function(TimelineRailEntry entry)? onJumpToTimelineEntry;
  final bool timelineLoading;
  final int? timelineBusyRowId;
  final ValueChanged<MessageReplyQuote>? onReply;
  final ValueChanged<MessageReplyQuote>? onOpenReplyTarget;
  final ValueChanged<String>? onCite;
  final ValueChanged<RemoteReportEnvelope>? onFollowUpRemoteReport;
  final ValueChanged<String>? onOpenRemoteAgent;
  final Uint8List? Function(String agent)? remoteAvatarBytesFor;
  final RemoteAgentAppearance? Function(String agent)? remoteAppearanceFor;
  final RemoteDelegationSentCardHost? remoteSentHost;
  const ProfileTranscript({
    super.key,
    required this.presentation,
    this.openingContent,
    this.notificationReading,
    this.onAnswerRead,
    required this.onRefreshHistory,
    this.onLoadOlder,
    required this.messageBuilder,
    this.outcomes = const {},
    this.activityTrailingBuilder,
    required this.tail,
    this.activity,
    this.additionalActivityTabs = const [],
    this.onCaptureChanged,
    this.onReadThrough,
    this.emptyContent,
    this.controller,
    this.loadImage,
    this.loadFullToolOutput,
    this.onOpenResource,
    this.onShareResource,
    this.focusedMessageId,
    this.focusLabel = 'Search result',
    this.focusArchiveWindow = false,
    this.onBackToLatest,
    this.notificationAnchors = const {},
    this.timelineScope = TimelineRailScope.conversation,
    this.timelineIndex = const [],
    this.onJumpToTimelineEntry,
    this.timelineLoading = false,
    this.timelineBusyRowId,
    this.onReply,
    this.onOpenReplyTarget,
    this.onCite,
    this.onFollowUpRemoteReport,
    this.onOpenRemoteAgent,
    this.remoteAvatarBytesFor,
    this.remoteAppearanceFor,
    this.remoteSentHost,
  }) : assert(focusedMessageId == null || onBackToLatest != null);

  static ValueChanged<MessageReplyQuote>? onReplyOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
          ?.onReply;

  static ValueChanged<MessageReplyQuote>? onOpenReplyTargetOf(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
      ?.onOpenReplyTarget;

  static ValueChanged<RemoteReportEnvelope>? onFollowUpRemoteReportOf(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
      ?.onFollowUpRemoteReport;

  static ValueChanged<String>? onOpenRemoteAgentOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
          ?.onOpenRemoteAgent;

  static Uint8List? Function(String agent)? remoteAvatarBytesForOf(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
      ?.remoteAvatarBytesFor;

  static RemoteAgentAppearance? Function(String agent)? remoteAppearanceForOf(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<_TranscriptReplyScope>()
      ?.remoteAppearanceFor;

  static MessageReplyQuote? replyQuoteFor(
    timeline_facts.TranscriptTimelineEntry entry,
    Map<Object?, Object?> rawRow,
  ) {
    if (entry.streaming ||
        entry.message.kind != TranscriptMessageKind.dialogue) {
      return null;
    }
    final author = entry.message.role;
    if (author != 'user' && author != 'assistant') return null;
    final sourceText = entry.message.copyText.isNotEmpty
        ? entry.message.copyText
        : entry.message.text;
    final excerpt = MessageReplyQuote.normalizeExcerpt(sourceText);
    if (excerpt == null) return null;
    final rawId = rawRow['id'] ?? rawRow['row_id'];
    final int? rowId = rawId is int && rawId > 0
        ? rawId
        : (entry.savedMessageId != null && entry.savedMessageId! > 0
              ? entry.savedMessageId
              : null);
    String? messageId = readingMessageUid(rawRow);
    if (messageId == null) {
      final metadata = rawRow['display_metadata'];
      if (metadata is Map) {
        final subId = metadata['submission_id'];
        if (subId is String && subId.trim().isNotEmpty) {
          messageId = subId.trim();
        }
      }
    }
    if (rowId == null && messageId == null) return null;
    return MessageReplyQuote(
      author: author,
      excerpt: excerpt,
      messageId: messageId,
      rowId: rowId,
    );
  }
  @override
  State<ProfileTranscript> createState() => _ProfileTranscriptState();
}

class _ProfileTranscriptState extends State<ProfileTranscript>
    with WidgetsBindingObserver {
  late final _scroll = ExpansionScrollController(
    preserveViewportPosition: () => !widget.presentation.needsInput,
  );
  TranscriptBookmark? _resume;
  Object? _centerMessage;
  TranscriptBookmark? _departureBookmark;
  bool _presentationVisible = false;
  bool _appActive = true;
  bool _restoreOnReturn = false;
  bool? _detachedAtLatest;
  bool _positionChosen = false;
  bool _restoringMarkdown = false;
  bool _localTimelineJump = false;
  bool _placingResume = false;
  bool _readingFrameScheduled = false;
  bool _userScrolling = false;
  bool _readScrollPending = false;
  (Object, int)? _visibleAnswerReported;
  final _mountedRows = <TranscriptAnchorBox, ({Object id, int? readId})>{};
  final _mountedAnchors = <TranscriptAnchorBox>{};
  final _centerSliver = GlobalKey();
  List<TimelineRailEntry> _railEntries = const [];
  Map<Object, int> _anchorToRailIndex = const {};
  int _railScrollSerial = 0;
  late final _railViewport = ValueNotifier<TimelineRailViewportState>(
    const TimelineRailViewportState(),
  );

  double get _latestDistance => !_scroll.hasClients
      ? 0
      : (_scroll.offset -
                (_centerMessage == null ? 0 : _scroll.position.minScrollExtent))
            .abs();

  bool get _canObserveReading =>
      mounted &&
      !_capturing &&
      !_jumping &&
      !_restoringMarkdown &&
      widget.focusedMessageId == null &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      TickerMode.valuesOf(context).enabled &&
      (ConversationPresentationScope.maybeOf(context)?.visible ?? true) &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  void _rebuildTimelineRailIndex(timeline_facts.TranscriptTimeline timeline) {
    final loaded = deriveLoadedTimelineEntries(
      timeline,
      scope: widget.timelineScope,
    );
    final merged = mergeTimelineRailEntries(
      indexed: widget.timelineIndex,
      loaded: loaded,
    );
    _railEntries = merged;
    if (merged.isEmpty) {
      _anchorToRailIndex = const {};
      return;
    }
    final byId = <Object, int>{};
    for (var i = 0; i < merged.length; i++) {
      final entry = merged[i];
      byId[entry.id] = i;
      if (entry.rowId != null) byId[entry.rowId!] = i;
      if (entry.presentationId != null) byId[entry.presentationId!] = i;
    }
    final map = <Object, int>{};
    var currentRailIndex = -1;
    for (final section in timeline.sections) {
      for (final msg in section.messages) {
        final matched =
            byId[msg.id] ??
            byId[msg.savedMessageId] ??
            byId[msg.presentationId];
        if (matched != null) {
          currentRailIndex = matched;
        }
      }
      if (currentRailIndex >= 0) {
        for (final msg in section.messages) {
          map[_anchorId(msg)] = currentRailIndex;
          map[msg.presentationId] = currentRailIndex;
        }
      }
    }
    _anchorToRailIndex = map;
  }

  void _updateRailViewportObservation(Rect bounds) {
    final pos = _scroll.hasClients && _scroll.position.hasContentDimensions
        ? _scroll.position
        : null;
    final scrollRange = pos == null
        ? 0.0
        : math.max(0.0, pos.maxScrollExtent - pos.minScrollExtent);
    final scrollable = scrollRange > 16.0;
    final scrollFraction = pos == null || scrollRange <= 0
        ? 1.0
        : ((pos.maxScrollExtent - pos.pixels) / scrollRange).clamp(0.0, 1.0);
    final viewportExtent = pos?.viewportDimension ?? 0.0;
    final totalExtent = scrollRange + viewportExtent;
    final viewportStartFraction = pos == null || totalExtent <= 0
        ? 0.0
        : ((pos.maxScrollExtent - pos.pixels) / totalExtent).clamp(0.0, 1.0);
    final viewportEndFraction = pos == null || totalExtent <= 0
        ? 1.0
        : ((pos.maxScrollExtent - pos.pixels + viewportExtent) / totalExtent)
              .clamp(0.0, 1.0);
    const fallbackTickCount = 16;
    final scrollTickCount = scrollable && viewportExtent > 0
        ? fallbackTickCount
        : 0;

    if (_railEntries.length < 2) {
      final next = TimelineRailViewportState(
        scrollSerial: _railScrollSerial,
        scrollable: scrollable,
        scrollFraction: scrollFraction,
        viewportStartFraction: viewportStartFraction,
        viewportEndFraction: viewportEndFraction,
        scrollTickCount: scrollTickCount,
      );
      if (_railViewport.value != next) {
        _railViewport.value = next;
      }
      return;
    }
    final top = bounds.top;
    final bottom = bounds.bottom;
    final visible = <int>{};
    var leadingIndex = -1;
    double? leadingTop;
    var firstVisible = -1;
    double? firstVisibleTop;

    for (final entry in _mountedRows.entries) {
      final box = entry.key;
      if (!box.attached || !box.hasSize || box.size.height <= 0) continue;
      final railIndex = _anchorToRailIndex[entry.value.id];
      if (railIndex == null) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      final end = y + box.size.height;
      if (end > top + 4 && y < bottom - 4) {
        visible.add(railIndex);
        if (firstVisibleTop == null || y < firstVisibleTop) {
          firstVisibleTop = y;
          firstVisible = railIndex;
        }
      }
      if (y <= top + 24 && (leadingTop == null || y > leadingTop)) {
        leadingTop = y;
        leadingIndex = railIndex;
      }
    }

    var active = _railViewport.value.activeIndex.clamp(
      0,
      _railEntries.length - 1,
    );
    if (!widget.focusArchiveWindow && _latestDistance <= 24) {
      active = _railEntries.length - 1;
      visible.add(active);
    } else if (leadingIndex >= 0) {
      active = leadingIndex;
    } else if (firstVisible >= 0) {
      active = firstVisible;
    }

    final next = TimelineRailViewportState(
      activeIndex: active,
      visibleIndices: Set<int>.unmodifiable(visible),
      scrollSerial: _railScrollSerial,
      scrollable: scrollable,
      scrollFraction: scrollFraction,
      viewportStartFraction: viewportStartFraction,
      viewportEndFraction: viewportEndFraction,
      scrollTickCount: scrollTickCount,
    );
    if (_railViewport.value != next) {
      _railViewport.value = next;
    }
  }

  void _scrollToTimelineFraction(double fraction, {required bool animate}) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final pos = _scroll.position;
    final range = pos.maxScrollExtent - pos.minScrollExtent;
    if (range <= 0) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final target = (pos.maxScrollExtent - clamped * range).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    _gestureGeneration++;
    _cancelMarkdownRestoration();
    _revealedNotificationGeneration =
        widget.notificationReading?.notificationFocusGeneration ?? -1;
    _jumping = false;
    _scroll.releaseExpansionAnchor();
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      unawaited(
        _scroll.animateTo(
          target,
          duration: WingMotion.standard,
          curve: WingMotion.curve,
        ),
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _jumpToTimelineEntry(TimelineRailEntry entry) {
    final sections = widget.presentation.timeline.sections;
    Object? localAnchor;
    for (final section in sections) {
      for (final msg in section.messages) {
        if (entry.matchesAnchor(_anchorId(msg)) ||
            entry.matchesAnchor(msg.presentationId)) {
          localAnchor = _anchorId(msg);
          break;
        }
      }
      if (localAnchor != null) break;
    }
    if (localAnchor != null) {
      _gestureGeneration++;
      _scroll.releaseExpansionAnchor();
      setState(() {
        _localTimelineJump = true;
        _centerMessage = localAnchor;
        _resume = TranscriptBookmark(
          messageId: localAnchor!,
          fraction: 0,
          alignment: 0.02,
        );
        _restoringMarkdown = true;
        _positionChosen = true;
        _readingThrough = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _finishMarkdownRestoration();
      });
      return;
    }
    final external = widget.onJumpToTimelineEntry;
    if (external != null) {
      unawaited(external(entry));
    }
  }

  void _scheduleReadingObservation() {
    if (_readingFrameScheduled) return;
    _readingFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readingFrameScheduled = false;
      final scrolledPast = _readScrollPending;
      _readScrollPending = false;
      if (!mounted || !_scroll.hasClients) return;
      final viewport = _viewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return;
      final bounds = viewport.localToGlobal(Offset.zero) & viewport.size;
      if (!_capturing) {
        _updateRailViewportObservation(bounds);
      }
      if (!_canObserveReading) return;
      final top = bounds.top;
      final bottom = bounds.bottom;
      final bodyStyle = Theme.of(context).textTheme.bodyLarge!;
      final lineHeight =
          MediaQuery.textScalerOf(context).scale(bodyStyle.fontSize!) *
          (bodyStyle.height ?? 1);
      final latestAnswer = widget.presentation.timeline.entries.reversed
          .where(
            (entry) =>
                !entry.suppressed &&
                !entry.streaming &&
                entry.role == 'assistant' &&
                (entry.message.kind == TranscriptMessageKind.dialogue ||
                    entry.message.kind == TranscriptMessageKind.discussion),
          )
          .firstOrNull
          ?.id;
      TranscriptBookmark? bookmark;
      double? firstTop;
      int? read;
      int? visibleLatestAnswer;
      for (final entry in _mountedRows.entries) {
        final box = entry.key;
        if (!box.attached || !box.hasSize || box.contentPending) continue;
        final y = box.localToGlobal(Offset.zero).dy;
        final end = y + box.size.height;
        if (box.size.height <= 0) continue;
        // Seeing the latest saved answer is enough. Older messages retain the
        // scroll-through rule, and pending/hidden content cannot count as read.
        final passed =
            end <= top + .5 || _latestDistance <= .5 && end <= bottom + .5;
        final readId = entry.value.readId;
        final visibleAnswer =
            readId != null &&
            readId == latestAnswer &&
            box.contentVisible(bounds, lineHeight);
        if (visibleAnswer) visibleLatestAnswer = readId;
        final freshVisibleAnswer =
            visibleAnswer &&
            _visibleAnswerReported !=
                (widget.presentation.readingIdentity, readId);
        if (readId != null &&
            (freshVisibleAnswer || scrolledPast && passed) &&
            (read == null || readId > read)) {
          read = readId;
        }
        if (end <= top || y >= bottom) continue;
        if (firstTop == null || y < firstTop) {
          firstTop = y;
          bookmark = TranscriptBookmark(
            messageId: entry.value.id,
            fraction: ((top - y) / box.size.height).clamp(0.0, 1.0),
            alignment: ((y - top) / viewport.size.height).clamp(0.0, 1.0),
          );
        }
      }
      if (bookmark == null && _latestDistance > 24 && read == null) return;
      _departureBookmark = bookmark;
      if (widget.presentation.history.loading ||
          widget.presentation.history.error != null) {
        read = null;
        visibleLatestAnswer = null;
      }
      widget.presentation.recordReading(
        _latestDistance <= 24 ? null : bookmark,
        readThrough: read,
      );
      if (read != null && read == latestAnswer) {
        _visibleAnswerReported = (widget.presentation.readingIdentity, read);
      }
      // Owners coalesce receipts. A later scroll can clear explicit unread
      // even when the user reaches the same saved message again.
      if (read != null) {
        widget.onReadThrough?.call(read);
      }
      // A new notice can name an answer this retained viewport already read.
      // Settle it from current visibility without issuing another shared read.
      final observedRead = read ?? visibleLatestAnswer;
      final target = widget.notificationReading?.notificationReadTarget;
      if (observedRead != null && target?.kind == 'answer') {
        final presentation =
            timeline_facts.TranscriptTimeline.notificationAnswerPresentation(
              widget.notificationReading!.messages,
              presentationId: widget.notificationReading!.messagePresentationId,
              messageId: target!.messageId,
            );
        final answerId = widget.presentation.timeline.entries
            .where((entry) => entry.presentationId == presentation)
            .firstOrNull
            ?.id;
        if (answerId is int && observedRead >= answerId) {
          widget.onAnswerRead?.call(target);
        }
      }
    });
  }

  final _viewport = GlobalKey();
  final _focusedRow = GlobalKey();
  final _tail = GlobalKey();
  final _executionRow = GlobalKey();
  final _rows = <Object, GlobalKey>{};
  final _messageBodies = <Object, GlobalKey>{};
  final _rowHeights = <Key, double>{};
  double? _viewportWidth;
  double? _lastKeyboardInset;

  Widget _messageBody(timeline_facts.TranscriptTimelineEntry entry) =>
      KeyedSubtree(
        key: _messageBodies.putIfAbsent(entry.presentationId, GlobalKey.new),
        child: widget.messageBuilder(entry),
      );

  void _recordRowHeight(Key key, TranscriptAnchorBox row, double height) {
    _mountedAnchors.add(row);
    final previous = _rowHeights[key];
    _rowHeights[key] = height;
    if (previous != null) _scroll.recordRowHeightChange(row, height - previous);
    // Keep live approval/input buttons anchored at the bottom when the tail
    // card grows asynchronously (for example when a background script audit
    // resolves) while the reader is already looking at the tail.
    if (key == _tail &&
        previous != null &&
        height > previous &&
        widget.presentation.needsInput &&
        _scroll.hasClients &&
        !_scroll.position.isScrollingNotifier.value &&
        _latestDistance > 0 &&
        _latestDistance <= (height - previous) + 32) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_scroll.hasClients ||
            _scroll.position.isScrollingNotifier.value) {
          return;
        }
        if (widget.presentation.needsInput &&
            _latestDistance > 0 &&
            _latestDistance <= (height - previous) + 32) {
          _scroll.jumpTo(0);
          _updateJump();
        }
      });
    }
  }

  int _layoutGeneration = 0;
  int _gestureGeneration = 0;
  int _revealedNotificationGeneration = -1;
  int _noticeRevealAttempts = 0;
  int _noticeRevealGeneration = -1;
  bool _noticeFrameScheduled = false;
  bool _olderLoadScheduled = false;
  bool _jumping = false;
  bool _capturing = false;
  bool _hasNewContent = false;
  Object? _newestId, _readingThrough;
  bool _admittingLatest = false;
  late String _streaming;
  Object? _streamingPresentationId;
  String? _segment;
  late final _jump = ValueNotifier<({String label, bool attention})?>(
    widget.focusedMessageId == null &&
            widget.presentation.readingPosition.resume != null
        ? (label: 'Latest', attention: false)
        : null,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.controller?._state = this;
    _newestId = widget.presentation.timeline.entries
        .where((entry) => !entry.streaming)
        .lastOrNull
        ?.presentationId;
    _streaming = widget.presentation.streaming;
    _streamingPresentationId = widget.presentation.timeline.entries
        .where((entry) => entry.streaming)
        .firstOrNull
        ?.presentationId;
    _segment = widget.presentation.segment;
    if (widget.focusArchiveWindow && widget.focusedMessageId != null) {
      _positionChosen = true;
      _centerMessage = widget.focusedMessageId;
      _resume = TranscriptBookmark(
        messageId: widget.focusedMessageId!,
        fraction: 0,
        alignment: 0.02,
      );
      _restoringMarkdown = true;
      _localTimelineJump = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.focusedMessageId == null || widget.focusArchiveWindow) {
        _updateJump();
      } else {
        _revealFocusedRow();
      }
      _finishMarkdownRestoration();
    });
  }

  Object _anchorId(timeline_facts.TranscriptTimelineEntry entry) =>
      entry.id ?? entry.presentationId;

  bool _matchesAnchor(
    timeline_facts.TranscriptTimelineEntry entry,
    Object? id,
  ) => id != null && (entry.id == id || entry.presentationId == id);

  void _rememberDeparture() {
    if (!_presentationVisible ||
        !_appActive ||
        _restoreOnReturn ||
        _capturing ||
        _jumping ||
        widget.focusedMessageId != null) {
      return;
    }
    // A pending prompt is the boundary before its unread reply. Local prompts
    // already have presentation identity, even before history supplies an ID.
    final last = widget.presentation.timeline.entries.lastOrNull;
    final bookmark = _restoringMarkdown
        ? _resume
        : (_detachedAtLatest ?? (_latestDistance <= 24)) && last?.role == 'user'
        ? TranscriptBookmark(messageId: _anchorId(last!), fraction: 1)
        : _departureBookmark;
    _departureBookmark = bookmark;
    if (bookmark != null) widget.presentation.recordReading(bookmark);
    _restoreOnReturn = true;
  }

  void _restoreDeparture() {
    if (!_restoreOnReturn || !_presentationVisible || !_appActive) return;
    _restoreOnReturn = false;
    _resume = _departureBookmark;
    _centerMessage = _resume?.messageId;
    _restoringMarkdown = _resume != null;
    _positionChosen = true;
    _readingThrough = null;
    _scroll.releaseExpansionAnchor();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Non-opaque menus and dialogs keep the conversation mounted and visible.
    // Restore only after its presentation is hidden, not after every popup.
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ConversationPresentationScope.maybeOf(context)?.visible ?? true);
    if (!visible) _rememberDeparture();
    _presentationVisible = visible;
    _lastKeyboardInset ??= View.maybeOf(context)?.viewInsets.bottom ?? 0;
    _restoreDeparture();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final keyboardInset = View.maybeOf(context)?.viewInsets.bottom ?? 0;
    final keyboardOpened =
        _lastKeyboardInset != null && keyboardInset > _lastKeyboardInset!;
    _lastKeyboardInset = keyboardInset;
    if (!keyboardOpened ||
        !widget.presentation.needsInput ||
        _userScrolling ||
        _centerMessage != null ||
        _readingThrough != null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _userScrolling ||
          _scroll.position.isScrollingNotifier.value ||
          !widget.presentation.needsInput) {
        return;
      }
      // When the IME shrinks the viewport while a pending input card is
      // already on screen, keep its bottom action bar anchored in view
      // because the floating attention chip stays hidden over visible cards.
      if (_isTailVisible() && !_isTailBottomVisible() && _latestDistance > 0) {
        _scroll.jumpTo(0);
        _updateJump();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _rememberDeparture();
    _appActive = state == AppLifecycleState.resumed;
    if (_appActive && _restoreOnReturn) {
      setState(_restoreDeparture);
    }
  }

  @override
  void deactivate() {
    _detachedAtLatest = _latestDistance <= 24;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _detachedAtLatest = null;
  }

  // Scroll-end can be delivered during viewport layout. Owner commands may
  // publish synchronously, so issue this request only after the current frame.
  void _scheduleLoadOlder() {
    if (_olderLoadScheduled ||
        widget.focusArchiveWindow ||
        widget.onLoadOlder == null ||
        !widget.presentation.history.hasOlder) {
      return;
    }
    _olderLoadScheduled = true;
    final presentation = widget.presentation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _olderLoadScheduled = false;
      // A bookmark centers the list at zero; newer content can extend below it
      // into negative offsets. Only the actual minimum denotes Latest.
      if (!mounted ||
          !identical(
            widget.presentation.readingIdentity,
            presentation.readingIdentity,
          ) ||
          !_scroll.hasClients ||
          _scroll.position.extentAfter >= 180 ||
          _scroll.position.pixels <= _scroll.position.minScrollExtent ||
          widget.presentation.history.loading ||
          widget.presentation.history.error != null) {
        return;
      }
      final load = widget.onLoadOlder;
      if (load != null && widget.presentation.history.hasOlder) {
        unawaited(load());
      }
    });
  }

  void _finishMarkdownRestoration() {
    if (!mounted ||
        !_restoringMarkdown ||
        _placingResume ||
        !_scroll.hasClients) {
      return;
    }
    final resume = _resume;
    if (resume == null) return;
    final row = _mountedRows.entries
        .where((entry) => entry.value.id == resume.messageId)
        .firstOrNull
        ?.key;
    if (row == null || !row.attached || !row.hasSize || row.contentPending) {
      return;
    }
    final target =
        row.size.height * (1 - resume.fraction) -
        _scroll.position.viewportDimension * (1 - resume.alignment);
    _placingResume = true;
    _scroll.jumpTo(
      target.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _placingResume = false;
      final viewport = _viewport.currentContext?.findRenderObject();
      if (viewport is RenderBox && viewport.hasSize) {
        final top = viewport.localToGlobal(Offset.zero).dy;
        final bottom = top + viewport.size.height;
        // The jump materializes neighboring lazy rows. Keep the bookmark in
        // charge until their visible Markdown settles; anchoring a growing
        // neighbor here can move the restored message before the user scrolls.
        if (_mountedAnchors.any((box) {
          if (!box.attached || !box.hasSize || !box.contentPending) {
            return false;
          }
          final y = box.localToGlobal(Offset.zero).dy;
          return y < bottom && y + box.size.height > top;
        })) {
          return;
        }
      }
      _cancelMarkdownRestoration();
      _updateJump();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _cancelMarkdownRestoration() {
    _placingResume = false;
    _localTimelineJump = false;
    final changed = _restoringMarkdown;
    _restoringMarkdown = false;
    _resume = null;
    if (changed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  void _revealFocusedRow() {
    if (!mounted) return;
    final context = _focusedRow.currentContext;
    if (context != null) {
      _cancelMarkdownRestoration();
      Scrollable.ensureVisible(context, alignment: 0.25);
    }
  }

  GlobalKey? _notificationAnchor(NotificationFocus target) {
    if (target.kind == 'status' &&
        widget.notificationAnchors.containsKey(target.identity)) {
      return widget.notificationAnchors[target.identity];
    }
    if (target.kind == 'answer' || target.kind == 'status') {
      final answer =
          timeline_facts.TranscriptTimeline.notificationAnswerPresentation(
            widget.notificationReading!.messages,
            presentationId: widget.notificationReading!.messagePresentationId,
            messageId: target.messageId,
          );
      return answer == null ? null : _rows[answer];
    }
    return widget.notificationAnchors[target.identity];
  }

  void _scheduleNoticeVisibility() {
    if (_noticeFrameScheduled || widget.notificationReading == null) return;
    _noticeFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _noticeFrameScheduled = false;
      if (!mounted ||
          !_scroll.hasClients ||
          widget.focusedMessageId != null ||
          (widget.openingContent != null) ||
          widget.presentation.history.loading) {
        return;
      }
      final notification = widget.notificationReading!;
      final focus = notification.notificationFocus;
      if (focus != null &&
          _revealedNotificationGeneration !=
              notification.notificationFocusGeneration) {
        _cancelMarkdownRestoration();
        if (_centerMessage != null) {
          setState(() {
            _centerMessage = null;
            _readingThrough = null;
          });
          _scheduleNoticeVisibility();
          return;
        }
        if (_noticeRevealGeneration !=
            notification.notificationFocusGeneration) {
          _noticeRevealGeneration = notification.notificationFocusGeneration;
          _noticeRevealAttempts = 0;
          _scroll.jumpTo(0);
          _scheduleNoticeVisibility();
          WidgetsBinding.instance.scheduleFrame();
          return;
        }
        final anchor = _notificationAnchor(focus)?.currentContext;
        if (anchor != null) {
          final row = anchor.findRenderObject();
          if (row is TranscriptAnchorBox && row.contentPending) {
            _scheduleNoticeVisibility();
            return;
          }
          _revealedNotificationGeneration =
              notification.notificationFocusGeneration;
          _noticeRevealAttempts = 0;
          notification.releaseNotificationFocus(focus, _noticeRevealGeneration);
          _scroll.releaseExpansionAnchor();
          unawaited(
            Scrollable.ensureVisible(
              anchor,
              // The transcript grows upwards. Align the answer's beginning,
              // including when its body is taller than the viewport.
              alignment: focus.kind == 'answer' ? 1 : .2,
            ).then((_) => _scheduleNoticeVisibility()),
          );
        } else if (_noticeRevealAttempts++ < 24) {
          // Lazy rows are materialized a viewport at a time, without estimating
          // message heights or changing normal reader anchoring.
          final next =
              (_scroll.offset + _scroll.position.viewportDimension * .8).clamp(
                0.0,
                _scroll.position.maxScrollExtent,
              );
          if (next != _scroll.offset) {
            _scroll.jumpTo(next);
            _scheduleNoticeVisibility();
          } else {
            _revealedNotificationGeneration =
                notification.notificationFocusGeneration;
          }
        }
      }
      final target = notification.notificationReadTarget;
      if (target == null || target.kind == 'answer') return;
      final viewport = _viewport.currentContext?.findRenderObject();
      final answer = _notificationAnchor(
        target,
      )?.currentContext?.findRenderObject();
      if (viewport is! RenderBox ||
          answer is! RenderBox ||
          !answer.hasSize ||
          !viewport.hasSize) {
        return;
      }
      final bounds = viewport.localToGlobal(Offset.zero) & viewport.size;
      final answerBounds = answer.localToGlobal(Offset.zero) & answer.size;
      if (bounds.intersect(answerBounds).height >= 16 &&
          bounds.overlaps(answerBounds)) {
        widget.onAnswerRead?.call(target);
      }
    });
  }

  bool _isTailVisible() {
    final tailContext = _tail.currentContext;
    final viewportContext = _viewport.currentContext;
    if (tailContext == null || viewportContext == null) return false;
    final tailBox = tailContext.findRenderObject();
    final viewportBox = viewportContext.findRenderObject();
    if (tailBox is! RenderBox ||
        !tailBox.attached ||
        !tailBox.hasSize ||
        viewportBox is! RenderBox ||
        !viewportBox.attached ||
        !viewportBox.hasSize) {
      return false;
    }
    final viewportTop = viewportBox.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportBox.size.height;
    final tailTop = tailBox.localToGlobal(Offset.zero).dy;
    final tailBottom = tailTop + tailBox.size.height;
    final visibleTop = math.max(viewportTop, tailTop);
    final visibleBottom = math.min(viewportBottom, tailBottom);
    return visibleBottom - visibleTop > 4;
  }

  bool _isTailBottomVisible() {
    final tailContext = _tail.currentContext;
    final viewportContext = _viewport.currentContext;
    if (tailContext == null || viewportContext == null) return false;
    final tailBox = tailContext.findRenderObject();
    final viewportBox = viewportContext.findRenderObject();
    if (tailBox is! RenderBox ||
        !tailBox.attached ||
        !tailBox.hasSize ||
        viewportBox is! RenderBox ||
        !viewportBox.attached ||
        !viewportBox.hasSize) {
      return false;
    }
    final viewportTop = viewportBox.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportBox.size.height;
    final tailTop = tailBox.localToGlobal(Offset.zero).dy;
    final tailBottom = tailTop + tailBox.size.height;
    return tailBottom <= viewportBottom + 8 &&
        tailBottom - math.max(viewportTop, tailTop) >= 48;
  }

  void _updateJump() {
    if (!mounted || !_scroll.hasClients) return;
    _scheduleNoticeVisibility();
    _scheduleReadingObservation();
    if (_restoringMarkdown) return;
    final distance = _latestDistance;
    if (distance <= 24) {
      _hasNewContent = false;
      if (_readingThrough != null && !_admittingLatest) {
        _admittingLatest = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _admittingLatest = false;
          if (mounted &&
              !_capturing &&
              _scroll.hasClients &&
              _latestDistance <= 24) {
            setState(() => _readingThrough = null);
          }
        });
      }
    }
    final attention = widget.presentation.needsInput;
    // Never float an attention jump chip over an approval, question, or secure
    // input card that is already visible on screen.
    if (attention && _isTailVisible()) {
      _jump.value = null;
      return;
    }
    final attentionLabel =
        widget.presentation.inputNeededLabel ?? 'Input needed';
    _jump.value =
        distance <= 24 || (distance <= 48 && !_hasNewContent && !attention)
        ? null
        : attention
        ? (label: attentionLabel, attention: true)
        : _hasNewContent
        ? (label: 'New activity', attention: false)
        : (label: 'Latest', attention: false);
  }

  Future<void> _latest() async {
    if (widget.focusArchiveWindow && widget.onBackToLatest != null) {
      widget.onBackToLatest!();
      return;
    }
    if (!_scroll.hasClients) return;
    _cancelMarkdownRestoration();
    _scroll.releaseExpansionAnchor();
    _jumping = true;
    widget.presentation.recordReading(null);
    if (_readingThrough != null || _centerMessage != null) {
      setState(() {
        _readingThrough = null;
        _centerMessage = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
    }
    await scrollToTranscriptLatest(context, _scroll, offset: 0);
    _jumping = false;
    _updateJump();
  }

  @override
  void didUpdateWidget(covariant ProfileTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._state == this) {
        oldWidget.controller?._state = null;
      }
      widget.controller?._state = this;
    }
    if (widget.focusedMessageId != null) return;
    if (!_scroll.hasClients) return;
    final previousResume =
        oldWidget.presentation.readingPosition.resume ??
        (_latestDistance > 24 ? _departureBookmark : null);
    final latestAfterReplacement =
        identical(
          oldWidget.presentation.readingIdentity,
          widget.presentation.readingIdentity,
        ) &&
        _latestDistance > 24 &&
        previousResume != null &&
        oldWidget.presentation.timeline.entries.any(
          (entry) => _matchesAnchor(entry, previousResume.messageId),
        ) &&
        widget.presentation.readingPosition.resume == null &&
        widget.presentation.history.available &&
        widget.presentation.history.error == null &&
        !widget.presentation.timeline.entries.any(
          (entry) => _matchesAnchor(entry, previousResume.messageId),
        );
    final atBottom =
        !_scroll.hasExpansionAnchor &&
        (_jumping ||
            (_latestDistance <= 0.5 &&
                !_scroll.position.isScrollingNotifier.value));
    final newest = widget.presentation.timeline.entries
        .where((entry) => !entry.streaming)
        .lastOrNull
        ?.presentationId;
    final segmentChanged = _segment != widget.presentation.segment;
    final growingRow =
        _rows[_streamingPresentationId]?.currentContext?.findRenderObject()
            as TranscriptAnchorBox?;
    final liveEntriesChanged =
        widget.activity?.live == true &&
        (widget.activity?.entries.isNotEmpty ?? false) &&
        !listEquals(oldWidget.activity?.entries, widget.activity?.entries);
    if (!atBottom &&
        !segmentChanged &&
        ((_newestId != null && newest != null && newest != _newestId) ||
            (widget.presentation.streaming.isNotEmpty &&
                widget.presentation.streaming != _streaming) ||
            liveEntriesChanged)) {
      _hasNewContent = true;
    }
    if (segmentChanged ||
        atBottom ||
        widget.notificationReading?.notificationFocus != null) {
      _readingThrough = null;
    } else if (_centerMessage == null &&
        _readingThrough == null &&
        newest != _newestId &&
        !oldWidget.presentation.timeline.hasLiveMessage &&
        !widget.presentation.timeline.hasLiveMessage &&
        oldWidget.activity?.live != true &&
        widget.activity?.live != true) {
      _readingThrough = oldWidget.presentation.timeline.entries
          .where((entry) => !entry.streaming)
          .lastOrNull
          ?.presentationId;
    }
    _newestId = newest;
    _streaming = widget.presentation.streaming;
    _segment = widget.presentation.segment;
    final revealNewInput =
        !oldWidget.presentation.needsInput &&
        widget.presentation.needsInput &&
        !_userScrolling &&
        !_scroll.position.isScrollingNotifier.value &&
        _centerMessage == null &&
        _readingThrough == null &&
        widget.presentation.readingPosition.resume == null &&
        _latestDistance <= 180;
    if (_scroll.hasExpansionAnchor &&
        oldWidget.presentation.timeline.hasLiveMessage !=
            widget.presentation.timeline.hasLiveMessage) {
      // First-token insertion can move an expanded sibling without changing
      // its height. Retain its content position across this structural change.
      _scroll.preserveReaderAnchor(_scroll.expansionRow);
    } else if (!revealNewInput) {
      _preserveReaderAnchor(growingRow);
    } else {
      _scroll.preserveReaderAnchor(null);
    }
    _streamingPresentationId = widget.presentation.timeline.entries
        .where((entry) => entry.streaming)
        .firstOrNull
        ?.presentationId;
    final generation = ++_layoutGeneration;
    final gesture = _gestureGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          generation != _layoutGeneration ||
          gesture != _gestureGeneration) {
        return;
      }
      if (latestAfterReplacement) {
        unawaited(_latest());
        return;
      }
      if (revealNewInput && !_userScrolling) {
        _scroll.jumpTo(0);
      }
      _scheduleReadingObservation();
      _updateJump();
    });
  }

  void _preserveReaderAnchor(TranscriptAnchorBox? growingRow) {
    // The bookmarked row establishes its own origin during initial layout.
    if (_restoringMarkdown ||
        _scroll.hasExpansionAnchor ||
        widget.focusedMessageId != null ||
        !_scroll.hasClients) {
      return;
    }
    final bottomTolerance = widget.presentation.needsInput ? 24.0 : 0.5;
    final atBottom =
        _jumping ||
        (_latestDistance <= bottomTolerance &&
            !_scroll.position.isScrollingNotifier.value);
    TranscriptAnchorBox? anchor;
    double? top;
    final viewport = _viewport.currentContext?.findRenderObject();
    if (!atBottom && viewport is RenderBox) {
      final start = viewport.localToGlobal(Offset.zero).dy;
      final end = start + viewport.size.height;
      if (growingRow != null && growingRow.attached && growingRow.hasSize) {
        final y = growingRow.localToGlobal(Offset.zero).dy;
        if (y < end && y + growingRow.size.height > start) {
          // An older row can leave the sliver cache while this message grows.
          // Prefer the visible changing row so the captured anchor stays mounted.
          _scroll.preserveReaderAnchor(growingRow);
          return;
        }
      }
      for (final box in _mountedAnchors) {
        if (!box.attached || !box.hasSize) continue;
        final y = box.localToGlobal(Offset.zero).dy;
        if (y < end &&
            y + box.size.height > start &&
            (top == null || y < top)) {
          anchor = box;
          top = y;
        }
      }
    }
    _scroll.preserveReaderAnchor(anchor);
  }

  @override
  void dispose() {
    // Deactivation can be a same-frame reparenting. Persist departure only
    // after this presentation actually leaves the tree.
    _rememberDeparture();
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller?._state == this) widget.controller?._state = null;
    _scroll.dispose();
    _jump.dispose();
    _railViewport.dispose();
    super.dispose();
  }

  timeline_facts.TranscriptTimelineSection? _joinedLiveActivity;

  Object? _liveExecutionInputs;
  List<ChatActivityEntry>? _liveExecutionEntries;
  List<GitReviewWorktree>? _liveExecutionWorktrees;
  Widget? _liveExecutionView;

  // Callbacks borrow the current route configuration. Replacing an equivalent
  // closure during answer publication must not rebuild unchanged work; later
  // actions still dispatch through the current callback, never a captured one.
  Widget? get _liveExecution {
    final activity = widget.activity;
    if (activity == null ||
        !activity.hasPositionedExecution ||
        (activity.entries.isEmpty && _joinedLiveActivity == null)) {
      _liveExecutionInputs = null;
      _liveExecutionEntries = null;
      _liveExecutionWorktrees = null;
      _liveExecutionView = null;
      return null;
    }
    final timing = widget.presentation.timeline.executionTimingBefore(
      activity.beforeMessagePresentationId,
    );
    final inputs = (
      widget.presentation.identity,
      _joinedLiveActivity,
      activity.beforeMessagePresentationId,
      timing,
      activity.live,
      activity.runtime.mainActivity == ChatMainActivity.writing,
      activity.indicatorRevision,
      activity.goal,
      activity.activeSubagentCount,
      activity.hasSavedLiveActivity,
      widget.loadImage,
      widget.onOpenResource,
      widget.onShareResource,
    );
    if (_liveExecutionInputs == inputs &&
        listEquals(_liveExecutionEntries, activity.entries) &&
        listEquals(_liveExecutionWorktrees, activity.worktrees)) {
      return _liveExecutionView;
    }
    _liveExecutionInputs = inputs;
    _liveExecutionEntries = List.of(activity.entries);
    _liveExecutionWorktrees = List.of(activity.worktrees);
    return _liveExecutionView = activity.liveExecution(
      savedActivity: _joinedLiveActivity,
      startedAt: timing.start,
      endedAt: timing.end,
      loadImage: widget.loadImage,
      onOpenResource: widget.onOpenResource,
      onShareResource: widget.onShareResource,
    );
  }

  List<Widget> get _currentActivity =>
      widget.activity?.currentActivity(
        loadImage: widget.loadImage,
        onOpenResource: widget.onOpenResource,
        onShareResource: widget.onShareResource,
      ) ??
      const [];
  List<ProfileActivityTab> get _activityTabs => widget.additionalActivityTabs;

  @override
  Widget build(BuildContext context) {
    if (widget.focusedMessageId != null && !widget.focusArchiveWindow) {
      return SelectionCiteScope(
        onCite: widget.onCite,
        child: _TranscriptReplyScope(
          onReply: widget.onReply,
          onOpenReplyTarget: widget.onOpenReplyTarget,
          onFollowUpRemoteReport: widget.onFollowUpRemoteReport,
          onOpenRemoteAgent: widget.onOpenRemoteAgent,
          remoteAvatarBytesFor: widget.remoteAvatarBytesFor,
          remoteAppearanceFor: widget.remoteAppearanceFor,
          child: _nearbyMessages(context),
        ),
      );
    }
    final buildStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final presentation = widget.presentation;
    _scheduleNoticeVisibility();
    _scheduleReadingObservation();
    final timeline = _readingThrough == null
        ? widget.presentation.timeline
        : widget.presentation.timeline.through(_readingThrough!);
    _rebuildTimelineRailIndex(timeline);
    _joinedLiveActivity =
        (widget.activity?.live == true ||
            widget.activity?.hasFailedExecution == true)
        ? timeline.adjacentLiveActivity
        : null;
    final rows = timeline.sections.reversed
        .where((section) => !identical(section, _joinedLiveActivity))
        .toList();
    if (!_positionChosen && presentation.history.available) {
      _positionChosen = true;
      _resume = widget.notificationReading?.notificationFocus == null
          ? presentation.readingPosition.resume
          : null;
      _centerMessage = _resume?.messageId;
      _restoringMarkdown = _resume != null;
    }
    var centerRow = _centerMessage == null
        ? -1
        : rows.indexWhere(
            (section) => section.messages.any(
              (entry) => _matchesAnchor(entry, _centerMessage),
            ),
          );
    if (_restoringMarkdown && centerRow < 0) {
      if (presentation.history.hasOlder &&
          !presentation.history.loading &&
          presentation.history.error == null &&
          !_olderLoadScheduled) {
        _olderLoadScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          _olderLoadScheduled = false;
          if (mounted && _restoringMarkdown) await widget.onLoadOlder?.call();
        });
      } else if (!presentation.history.hasOlder &&
          !presentation.history.loading &&
          presentation.history.error == null &&
          widget.openingContent == null) {
        // A deleted/expired message no longer supplies a meaningful origin.
        _centerMessage = null;
        _cancelMarkdownRestoration();
      }
    }
    final liveAnswerIndex = rows.indexWhere(
      (section) => !section.isActivity && section.messages.last.streaming,
    );
    // Live answers occupy their ordinary keyed transcript row from the first
    // chunk. Keep work in its own sibling row so completion never reparents the
    // answer, and first-token arrival never reparents the live work controls.
    final beforeMessage = widget.activity?.beforeMessagePresentationId;
    final anchoredAnswerIndex = beforeMessage == null
        ? -1
        : rows.indexWhere(
            (section) => section.presentationIds.contains(beforeMessage),
          );
    final executionIndex = _liveExecution == null
        ? null
        : beforeMessage != null
        ? (anchoredAnswerIndex < 0 ? null : anchoredAnswerIndex + 1)
        : liveAnswerIndex < 0
        ? 0
        : liveAnswerIndex + 1;
    final joinCurrentActivity = _liveExecution == null
        ? timeline.adjacentCurrentActivity
        : null;
    final hasCurrentActivity =
        _currentActivity.isNotEmpty || _activityTabs.isNotEmpty;
    final tailContent = [
      if (hasCurrentActivity && joinCurrentActivity == null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WingSpacing.lg),
          child: ProfileActivitySection(
            label: (widget.activity?.toolCount ?? 0) > 0
                ? 'Activity · ${(widget.activity?.toolCount ?? 0)} ${(widget.activity?.toolCount ?? 0) == 1 ? 'tool' : 'tools'}'
                : 'Activity',
            key: ValueKey(('activity', widget.presentation.identity)),
            detailsBuilder: (_) => ProfileActivityTabs(
              tabs: [
                if (_currentActivity.isNotEmpty)
                  ProfileActivityTab(
                    id: 'timeline',
                    label: 'Timeline',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _currentActivity,
                    ),
                  ),
                ..._activityTabs,
              ],
            ),
          ),
        ),
      ...[
        if (widget.activity case final activity?
            when activity.live && activity.preparingTool)
          activity.preparing,
        ...widget.tail,
      ].map(
        (child) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: WingSpacing.lg),
          child: ConversationGestureBoundary(blocked: true, child: child),
        ),
      ),
    ];
    final tail = [
      if (tailContent.isNotEmpty)
        TranscriptScrollAnchor(
          key: _tail,
          onDetached: _mountedAnchors.remove,
          initialHeight: _rowHeights[_tail] ?? 0,
          onHeightChanged: (row, height) =>
              _recordRowHeight(_tail, row, height),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: tailContent,
          ),
        ),
    ];
    final showOpening =
        (widget.openingContent != null) &&
        !presentation.hasMessages &&
        presentation.streaming.isEmpty;
    final showWelcome =
        !(widget.openingContent != null) &&
        !presentation.hasMessages &&
        !_historyBlocksReading &&
        presentation.history.error == null &&
        !presentation.history.hasOlder &&
        presentation.streaming.isEmpty &&
        !widget.presentation.turnAdmissionBlocked &&
        tail.isEmpty &&
        executionIndex == null;
    final keysStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final activeIds = timeline.sections
        .expand((section) => section.presentationIds)
        .toSet();
    _rows.removeWhere((id, _) => !activeIds.contains(id));
    _messageBodies.removeWhere((id, _) => !activeIds.contains(id));
    // A sliver needs an index lookup to retain mounted message/expansion state
    // when a new tail shifts every existing row's index.
    final keys = <Key>[];
    final usedKeys = <Key>{};
    var newIdlessKeys = 0;
    var newDurableKeys = 0;
    for (final section in rows) {
      final group = section.messages.toList();
      final presentations = section.presentationIds.toList();
      final existing = presentations.reversed
          .map((id) => _rows[id])
          .whereType<GlobalKey>()
          .where((key) => !usedKeys.contains(key))
          .firstOrNull;
      final id = group.last.id;
      final key = existing ?? GlobalKey();
      if (CompletionDiagnostics.enabled && existing == null) {
        if (id == null) {
          newIdlessKeys++;
        } else {
          newDurableKeys++;
        }
      }
      for (final id in presentations) {
        _rows[id] = key;
      }
      keys.add(key);
      usedKeys.add(key);
    }
    _rowHeights.removeWhere(
      (key, _) =>
          key != _tail &&
          !(executionIndex != null && key == _executionRow) &&
          !usedKeys.contains(key),
    );
    final indices = <Key, int>{
      if (tail.isNotEmpty) _tail: 0,
      if (executionIndex != null) _executionRow: tail.length + executionIndex,
      for (var i = 0; i < keys.length; i++)
        keys[i]:
            tail.length +
            i +
            (executionIndex != null && i >= executionIndex ? 1 : 0),
      const ValueKey('history-edge'):
          tail.length + rows.length + (executionIndex == null ? 0 : 1),
    };
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'transcript.key_map_sync',
        keysStarted,
        values: {
          'newIdlessKeys': newIdlessKeys,
          'newDurableKeys': newDurableKeys,
        },
      );
    }
    final transcript = NotificationListener<ExpansionAnchorNotification>(
      onNotification: (event) {
        ++_layoutGeneration;
        _cancelMarkdownRestoration();
        _jumping = false;
        if (event.preserveHeader) {
          _scroll.anchorExpansion(
            event.anchor,
            allowBottomGap: event.allowBottomGap,
          );
        } else {
          _scroll.releaseExpansionAnchor();
        }
        return true;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (event.depth == 0) {
            _scheduleReadingObservation();
            _updateJump();
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            if (event.depth != 0) return false;
            if (event is UserScrollNotification) {
              _userScrolling = event.direction != ScrollDirection.idle;
            }
            if (event is ScrollStartNotification && event.dragDetails != null) {
              _userScrolling = true;
            }
            if (_userScrolling &&
                (event is ScrollUpdateNotification &&
                        (event.scrollDelta ?? 0) < 0 ||
                    event is OverscrollNotification && event.overscroll < 0)) {
              _readScrollPending = true;
            }
            if (event is ScrollEndNotification) _userScrolling = false;
            if (event is ScrollStartNotification && event.dragDetails != null ||
                event is ScrollUpdateNotification &&
                    event.dragDetails != null) {
              _gestureGeneration++;
              _cancelMarkdownRestoration();
              _revealedNotificationGeneration =
                  widget.notificationReading?.notificationFocusGeneration ?? -1;
              _jumping = false;
              _scroll.releaseExpansionAnchor();
            }
            if (event is ScrollUpdateNotification &&
                (event.scrollDelta ?? 0).abs() > 0.5) {
              _railScrollSerial++;
            }
            _scheduleReadingObservation();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _updateJump();
            });
            if ((event is ScrollUpdateNotification ||
                    event is ScrollEndNotification) &&
                event.metrics.extentAfter < 180 &&
                event.metrics.pixels > event.metrics.minScrollExtent &&
                !presentation.history.loading &&
                presentation.history.error == null) {
              _scheduleLoadOlder();
            }
            return false;
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final extraHorizontal = _desktopHorizontalInset(
                context,
                constraints.maxWidth,
              );
              final contentWidth = constraints.maxWidth - extraHorizontal * 2;
              if (_viewportWidth != null && _viewportWidth != contentWidth) {
                _preserveReaderAnchor(null);
                _scroll.prepareForReflow();
              }
              _viewportWidth = contentWidth;
              Widget itemBuilder(BuildContext context, int index) {
                if (index < tail.length) return tail[index];
                final contentIndex = index - tail.length;
                if (executionIndex != null && contentIndex == executionIndex) {
                  final horizontal =
                      BotConversationScope.maybeOf(context) == null
                      ? WingSpacing.lg
                      : 12.0;
                  return TranscriptScrollAnchor(
                    key: _executionRow,
                    onDetached: _mountedAnchors.remove,
                    initialHeight: _rowHeights[_executionRow] ?? 0,
                    onHeightChanged: (row, height) =>
                        _recordRowHeight(_executionRow, row, height),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        0,
                        horizontal,
                        WingSpacing.md,
                      ),
                      child: _liveExecution!,
                    ),
                  );
                }
                final rowIndex =
                    contentIndex -
                    (executionIndex != null && contentIndex > executionIndex
                        ? 1
                        : 0);
                if (rowIndex < rows.length) {
                  final section = rows[rowIndex];
                  final row = section.messages.last;
                  final clearActivity =
                      !section.isActivity &&
                      ProfileMessage.usesBotFrame(context, row.message) &&
                      ((executionIndex != null &&
                              contentIndex + 1 == executionIndex) ||
                          (rowIndex + 1 < rows.length &&
                              rows[rowIndex + 1].isActivity));
                  return TranscriptScrollAnchor(
                    key: keys[rowIndex],
                    initialHeight: _rowHeights[keys[rowIndex]] ?? 0,
                    onDetached: (box) {
                      _mountedRows.remove(box);
                      _mountedAnchors.remove(box);
                    },
                    onHeightChanged: (box, height) {
                      _recordRowHeight(keys[rowIndex], box, height);
                      final centered = section.messages
                          .where(
                            (entry) => _matchesAnchor(entry, _centerMessage),
                          )
                          .firstOrNull;
                      final anchored = centered ?? row;
                      _mountedRows[box] = (
                        id: centered == null
                            ? _anchorId(anchored)
                            : _centerMessage!,
                        readId:
                            !section.isActivity &&
                                !row.streaming &&
                                anchored.id is int &&
                                (anchored.id! as int) >= 0 &&
                                (row.message.kind ==
                                        TranscriptMessageKind.dialogue ||
                                    row.message.kind ==
                                        TranscriptMessageKind.discussion)
                            ? anchored.id! as int
                            : null,
                      );
                      _scheduleReadingObservation();
                      if (_restoringMarkdown) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _finishMarkdownRestoration(),
                        );
                      }
                    },
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: clearActivity ? 28 : 0,
                        left: BotConversationScope.maybeOf(context) == null
                            ? WingSpacing.lg
                            : 12,
                        right: BotConversationScope.maybeOf(context) == null
                            ? WingSpacing.xs
                            : 12,
                      ),
                      child: section.isActivity
                          ? ProfileToolActivitySection(
                              outcomes: widget.outcomes,
                              section: section,
                              noticeBuilder: _messageBody,
                              trailing: widget.activityTrailingBuilder?.call(
                                section,
                              ),
                              loadImage: widget.loadImage,
                              loadFullToolOutput: widget.loadFullToolOutput,
                              onOpenResource: widget.onOpenResource,
                              onShareResource: widget.onShareResource,
                              remoteSentHost: widget.remoteSentHost,
                              tabs: identical(section, joinCurrentActivity)
                                  ? _activityTabs
                                  : const [],
                              liveToolCount:
                                  identical(section, joinCurrentActivity)
                                  ? (widget.activity?.toolCount ?? 0)
                                  : 0,
                              currentActivity:
                                  identical(section, joinCurrentActivity)
                                  ? _currentActivity
                                  : const [],
                            )
                          : _messageBody(row),
                    ),
                  );
                }
                return KeyedSubtree(
                  key: const ValueKey('history-edge'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.lg,
                    ),
                    child: showOpening
                        ? ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (constraints.maxHeight - 16).clamp(
                                0.0,
                                double.infinity,
                              ),
                            ),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 48,
                                  horizontal: 16,
                                ),
                                child: widget.openingContent!,
                              ),
                            ),
                          )
                        : showWelcome
                        ? ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (constraints.maxHeight - 16).clamp(
                                0.0,
                                double.infinity,
                              ),
                            ),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: WingSpacing.xl,
                                ),
                                child:
                                    widget.emptyContent ??
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const PlayfulPortrait(size: 104),
                                        const SizedBox(height: WingSpacing.lg),
                                        Text(
                                          'Start a conversation',
                                          textAlign: TextAlign.center,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                      ],
                                    ),
                              ),
                            ),
                          )
                        : _historyEdge(),
                  ),
                );
              }

              final count =
                  tail.length +
                  rows.length +
                  1 +
                  (executionIndex == null ? 0 : 1);
              final cache = ScrollCacheExtent.pixels(
                (constraints.maxHeight / 2).clamp(0.0, 250.0),
              );
              final verticalPadding = BotConversationScope.maybeOf(context) == null
                  ? const EdgeInsets.symmetric(vertical: WingSpacing.sm)
                  : const EdgeInsets.only(top: 28, bottom: 8);
              final padding =
                  verticalPadding +
                  EdgeInsets.symmetric(horizontal: extraHorizontal);
              if (centerRow < 0) {
                return ListView.builder(
                  key: const ValueKey('profile-transcript'),
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  reverse: true,
                  scrollCacheExtent: cache,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: padding,
                  findChildIndexCallback: (key) => indices[key],
                  itemCount: count,
                  itemBuilder: itemBuilder,
                );
              }
              final pivot =
                  tail.length +
                  centerRow +
                  (executionIndex != null && centerRow >= executionIndex
                      ? 1
                      : 0);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _finishMarkdownRestoration();
              });
              // Two lazy halves share the bookmarked message as their origin.
              // Newer rows grow towards negative offsets; older rows grow up.
              // Locating the origin never measures all intervening messages.
              return CustomScrollView(
                key: const ValueKey('profile-transcript'),
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                reverse: true,
                center: _centerSliver,
                scrollCacheExtent: cache,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      padding.left,
                      0,
                      padding.right,
                      padding.bottom,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) =>
                            itemBuilder(context, pivot - index - 1),
                        childCount: pivot,
                        findChildIndexCallback: (key) {
                          final index = indices[key];
                          return index != null && index < pivot
                              ? pivot - index - 1
                              : null;
                        },
                      ),
                    ),
                  ),
                  SliverPadding(
                    key: _centerSliver,
                    padding: EdgeInsets.fromLTRB(
                      padding.left,
                      padding.top,
                      padding.right,
                      0,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => itemBuilder(context, pivot + index),
                        childCount: count - pivot,
                        findChildIndexCallback: (key) {
                          final index = indices[key];
                          return index != null && index >= pivot
                              ? index - pivot
                              : null;
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final tokens = WingTokens.of(context);
    final navigation = ValueListenableBuilder<({String label, bool attention})?>(
      valueListenable: _jump,
      builder: (_, state, _) => state != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: WingSpacing.lg),
                child: TranscriptLatestButton(
                  key: const ValueKey('jump-to-latest'),
                  onPressed: _latest,
                  label: state.label,
                  icon: Icons.arrow_downward,
                  attention: state.attention,
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
    final bottomScrim = ValueListenableBuilder<({String label, bool attention})?>(
      valueListenable: _jump,
      builder: (_, state, _) => state == null
          ? const SizedBox.shrink()
          : IgnorePointer(
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      tokens.surface.withValues(alpha: 0),
                      tokens.surface.withValues(alpha: .9),
                    ],
                  ),
                ),
              ),
            ),
    );
    final needsInput = widget.presentation.needsInput;
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'transcript.build_setup_sync',
        buildStarted,
        values: {
          'newIdlessKeys': newIdlessKeys,
          'newDurableKeys': newDurableKeys,
          'sections': rows.length,
          'streaming': presentation.streaming.isNotEmpty ? 1 : 0,
          'busy': widget.presentation.turnAdmissionBlocked ? 1 : 0,
        },
      );
    }
    return SelectionCiteScope(
      onCite: widget.onCite,
      child: _TranscriptReplyScope(
        onReply: widget.onReply,
        onOpenReplyTarget: widget.onOpenReplyTarget,
        onFollowUpRemoteReport: widget.onFollowUpRemoteReport,
        onOpenRemoteAgent: widget.onOpenRemoteAgent,
        remoteAvatarBytesFor: widget.remoteAvatarBytesFor,
        remoteAppearanceFor: widget.remoteAppearanceFor,
        child: StudioPageLoading(
      active:
          _historyBlocksReading ||
          widget.timelineLoading ||
          (_restoringMarkdown &&
              !_localTimelineJump &&
              widget.presentation.history.error == null),
      label: 'Loading history',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final extraHorizontal = _desktopHorizontalInset(
            context,
            constraints.maxWidth,
          );
          final sideNavigation =
              needsInput &&
              constraints.maxHeight < ConversationLayout.inputMinimumHeight;
          final showRail =
              !_capturing &&
              !sideNavigation &&
              !showOpening &&
              !showWelcome &&
              (ConversationPresentationScope.maybeOf(context)?.visible ?? true);
          final body = Stack(
            key: _viewport,
            fit: StackFit.expand,
            children: [
              ScrollCaptureViewport(
                controller: _scroll,
                onCaptureChanged: (active) {
                  _capturing = active;
                  widget.onCaptureChanged?.call(active);
                },
                child: NotificationListener<MarkdownContentWillChange>(
                  onNotification: (event) {
                    _preserveReaderAnchor(
                      event.source
                          .findAncestorRenderObjectOfType<
                            TranscriptAnchorBox
                          >(),
                    );
                    _scheduleReadingObservation();
                    if (_restoringMarkdown) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _finishMarkdownRestoration();
                      });
                    }
                    return false;
                  },
                  child: transcript,
                ),
              ),
              if (_restoringMarkdown && presentation.history.error != null)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        WingSpacing.lg + extraHorizontal,
                        WingSpacing.lg,
                        WingSpacing.lg + extraHorizontal,
                        WingSpacing.lg,
                      ),
                      child: _historyEdge(),
                    ),
                  ),
                ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: bottomScrim,
              ),
              Positioned(
                bottom: 10,
                left: 0,
                right: 0,
                child: navigation,
              ),
              if (showRail)
                Positioned.fill(
                  child: TranscriptTimelineRail(
                    entries: _railEntries,
                    viewportState: _railViewport,
                    busyRowId: widget.timelineBusyRowId,
                    onJump: _jumpToTimelineEntry,
                    onScrollToFraction: _scrollToTimelineFraction,
                  ),
                ),
            ],
          );
          if (!widget.focusArchiveWindow) return body;
          return Column(
            children: [
              _focusBanner(context, extraHorizontal),
              Expanded(child: body),
            ],
          );
        },
      ),
      ),
    ),
    );
  }

  Widget _focusBanner(BuildContext context, double extraHorizontal) => Padding(
    padding: EdgeInsets.fromLTRB(
      16 + extraHorizontal,
      8,
      16 + extraHorizontal,
      0,
    ),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.focusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Back to latest',
                onPressed: widget.onBackToLatest,
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _nearbyMessages(BuildContext context) {
    final targetId = widget.focusedMessageId!;
    final timeline = widget.presentation.timeline.nearby(targetId);
    if (timeline == null) return _missingSearchResult();
    final sections = timeline.sections;
    return LayoutBuilder(
      builder: (context, constraints) {
        final extraHorizontal = _desktopHorizontalInset(
          context,
          constraints.maxWidth,
        );
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight),
              child: SingleChildScrollView(
                primary: false,
                child: _focusBanner(context, extraHorizontal),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('profile-transcript-search-result'),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  vertical: WingSpacing.sm,
                  horizontal: extraHorizontal,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final section in sections)
                      Padding(
                        padding: EdgeInsets.only(
                          left: WingSpacing.lg,
                          right: WingSpacing.xs,
                        ),
                        child: section.isActivity
                            ? ProfileToolActivitySection(
                                outcomes: widget.outcomes,
                                section: section,
                                noticeBuilder: widget.messageBuilder,
                                trailing: widget.activityTrailingBuilder?.call(
                                  section,
                                ),
                                loadImage: widget.loadImage,
                                loadFullToolOutput: widget.loadFullToolOutput,
                                onOpenResource: widget.onOpenResource,
                                onShareResource: widget.onShareResource,
                                remoteSentHost: widget.remoteSentHost,
                                expandedMessageId: targetId,
                                focusedMessageKey: _focusedRow,
                              )
                            : Container(
                                key: section.containsMessage(targetId)
                                    ? _focusedRow
                                    : null,
                                decoration: section.containsMessage(targetId)
                                    ? BoxDecoration(
                                        border: Border.all(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.primary,
                                          width: 2,
                                        ),
                                        borderRadius: WingRadius.card,
                                      )
                                    : null,
                                child: widget.messageBuilder(
                                  section.messages.last,
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _missingSearchResult() => Center(
    child: StudioButtonPress(
      child: TextButton(
        onPressed: widget.onBackToLatest,
        child: const Text('Back to latest'),
      ),
    ),
  );

  bool get _historyBlocksReading => widget.presentation.blocksReading;

  Widget _historyEdge() {
    final presentation = widget.presentation;
    if (presentation.history.unavailable) return const SizedBox.shrink();
    if (_historyBlocksReading && !presentation.history.paging) {
      return const SizedBox.shrink();
    }
    if (presentation.history.error != null) {
      return Column(
        children: [
          StudioError(presentation.history.error!),
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh history',
              onPressed: presentation.history.loading
                  ? null
                  : widget.onRefreshHistory,
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (presentation.history.hasOlder && widget.onLoadOlder != null)
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Retry older messages',
                onPressed: presentation.history.loading
                    ? null
                    : widget.onLoadOlder,
                icon: const Icon(Icons.history),
              ),
            ),
        ],
      );
    }
    if (widget.focusArchiveWindow) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Start of loaded window',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return !presentation.history.hasOlder || widget.onLoadOlder == null
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              !presentation.hasMessages
                  ? 'Start a conversation'
                  : 'Start of loaded history',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        : StudioButtonPress(
            child: TextButton(
              onPressed: presentation.history.loading
                  ? null
                  : widget.onLoadOlder,
              child: const Text('Load older messages'),
            ),
          );
  }
}

/// Live connection recovery is composed outside the reusable reading viewport.
class ProfileTranscriptOpening extends StatelessWidget {
  const ProfileTranscriptOpening({
    super.key,
    required this.status,
    required this.error,
    required this.onRetry,
  });
  final ServerConnectionStatus status;
  final String? error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: status,
    builder: (context, _) {
      final reconnecting = status.phase == ServerConnectionPhase.reconnecting;
      final disconnected = status.phase == ServerConnectionPhase.disconnected;
      if (error == null && !disconnected) {
        return StudioPageLoading(
          active: !reconnecting,
          label: 'Opening conversation',
          child: const SizedBox.shrink(),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            error ?? 'Waiting for connection',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            const Text(
              'You can retry or return to your chats.',
              textAlign: TextAlign.center,
            ),
          ],
          if (!reconnecting)
            StudioRefreshMorphButton(tooltip: 'Retry', onPressed: onRetry),
        ],
      );
    },
  );
}

class _TranscriptReplyScope extends InheritedWidget {
  const _TranscriptReplyScope({
    required this.onReply,
    required this.onOpenReplyTarget,
    required this.onFollowUpRemoteReport,
    required this.onOpenRemoteAgent,
    required this.remoteAvatarBytesFor,
    required this.remoteAppearanceFor,
    required super.child,
  });

  final ValueChanged<MessageReplyQuote>? onReply;
  final ValueChanged<MessageReplyQuote>? onOpenReplyTarget;
  final ValueChanged<RemoteReportEnvelope>? onFollowUpRemoteReport;
  final ValueChanged<String>? onOpenRemoteAgent;
  final Uint8List? Function(String agent)? remoteAvatarBytesFor;
  final RemoteAgentAppearance? Function(String agent)? remoteAppearanceFor;

  @override
  bool updateShouldNotify(_TranscriptReplyScope oldWidget) =>
      onReply != oldWidget.onReply ||
      onOpenReplyTarget != oldWidget.onOpenReplyTarget ||
      onFollowUpRemoteReport != oldWidget.onFollowUpRemoteReport ||
      onOpenRemoteAgent != oldWidget.onOpenRemoteAgent ||
      remoteAvatarBytesFor != oldWidget.remoteAvatarBytesFor ||
      remoteAppearanceFor != oldWidget.remoteAppearanceFor;
}
