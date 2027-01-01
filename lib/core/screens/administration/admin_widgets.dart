import 'admin_navigation.dart';
export 'admin_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/wing_icons.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../../widgets/workspace_picker.dart';

class AdminPage extends StatelessWidget {
  final String title;
  final String scope;
  final WorkspacePickerMode? pickerMode;
  final Widget child;
  final List<Widget> actions;
  final List<Widget> contextActions;
  final Widget? bottomNavigationBar;
  final Widget? floatingActionButton;
  const AdminPage({
    super.key,
    required this.title,
    required this.scope,
    this.pickerMode,
    required this.child,
    this.actions = const [],
    this.contextActions = const [],
    this.bottomNavigationBar,
    this.floatingActionButton,
  });
  @override
  Widget build(BuildContext context) {
    final connectionStatus = ServerConnectionScope.of(context);
    final routeScope = AdminRouteScopeProvider.of(context);
    final effectivePickerMode =
        pickerMode ??
        switch (routeScope) {
          AdminRouteScope.followingProfile =>
            WorkspacePickerMode.connectionAndProfile,
          AdminRouteScope.connection ||
          AdminRouteScope.capturedProfile => WorkspacePickerMode.connections,
          null => null,
        };
    return Scaffold(
      appBar: WingAppBar(
        context: context,

        title: Text(title, maxLines: 6, softWrap: true),
        actions: actions,
        contextActions: contextActions,
        contextRow: connectionStatus == null
            ? Text(scope, style: Theme.of(context).textTheme.bodySmall)
            : ServerConnectionLabel(
                label: scope,
                pickerMode: effectivePickerMode,
                includeProfiles: routeScope == null
                    ? scope != connectionStatus.label
                    : routeScope == AdminRouteScope.followingProfile,
                status: connectionStatus,
              ),
      ),
      bottomNavigationBar: bottomNavigationBar == null
          ? null
          : Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: bottomNavigationBar,
            ),
      floatingActionButton: floatingActionButton,
      body: child,
    );
  }
}

class AdminGroup extends StatelessWidget {
  final List<Widget> children;
  final bool selected;
  const AdminGroup({super.key, required this.children, this.selected = false});
  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          children[i],
        ],
      ],
    ),
  );
}

/// Quiet, restrained scope caption placed at the top of an administration page.
class AdminScopeNote extends StatelessWidget {
  const AdminScopeNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Text(
      text,
      style: tokens.typography.body.copyWith(
        fontSize: 13,
        height: 1.35,
        color: tokens.muted,
      ),
    );
  }
}

/// Subordinate Studio section header with consistent spacing rhythm.
class AdminSectionHeader extends StatelessWidget {
  const AdminSectionHeader(
    this.title, {
    super.key,
    this.subtitle,
    this.topPadding = WingSpacing.lg,
  });

  final String title;
  final String? subtitle;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(top: topPadding, bottom: WingSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: tokens.typography.section.copyWith(
                fontSize: 14,
                color: tokens.muted,
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: tokens.typography.label.copyWith(
                color: tokens.muted,
                fontWeight: FontWeight.w400,
                letterSpacing: 0,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact Studio status and action card used by provider, connector, sign-in
/// and routing detail screens. Keeps status, timestamp, optional body and
/// natural-width actions grouped inside one bordered surface.
class AdminStatusCard extends StatelessWidget {
  const AdminStatusCard({
    super.key,
    required this.icon,
    required this.iconColor,
    this.title,
    this.titleColor,
    this.trailingMeta,
    this.subtitle,
    this.detail,
    this.body,
    this.actions = const [],
    this.footerMeta,
    this.busyIcon = false,
    this.busySemanticsLabel,
    this.liveRegion = false,
  });

  final IconData icon;
  final Color iconColor;
  final String? title;
  final Color? titleColor;
  final Widget? trailingMeta;
  final String? subtitle;
  final String? detail;
  final Widget? body;
  final List<Widget> actions;
  final Widget? footerMeta;
  final bool busyIcon;
  final String? busySemanticsLabel;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final hasTitle = title != null && title!.isNotEmpty;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final hasDetail = detail != null && detail!.isNotEmpty;
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: iconColor.withValues(alpha: 0.14),
        borderRadius: WingRadius.control,
      ),
      child: SizedBox.square(
        dimension: 34,
        child: Center(
          child: busyIcon
              ? Semantics(
                  container: true,
                  liveRegion: liveRegion,
                  child: SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: iconColor,
                      value: reducedMotion ? 0.75 : null,
                      semanticsLabel: busySemanticsLabel,
                    ),
                  ),
                )
              : ExcludeSemantics(child: Icon(icon, size: 18, color: iconColor)),
        ),
      ),
    );
    final subtitleWidget = hasSubtitle
        ? Text(
            subtitle!,
            style: tokens.typography.label.copyWith(
              color: tokens.muted,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          )
        : null;
    final detailWidget = hasDetail
        ? Text(
            detail!,
            style: tokens.typography.body.copyWith(
              fontSize: 13,
              height: 1.35,
              color: tokens.muted,
            ),
          )
        : null;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: !largeText && (hasSubtitle || hasDetail)
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    badge,
                    if (hasTitle ||
                        trailingMeta != null ||
                        (!largeText && (hasSubtitle || hasDetail))) ...[
                      const SizedBox(width: WingSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (hasTitle || trailingMeta != null)
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: WingSpacing.md,
                                runSpacing: 2,
                                children: [
                                  if (hasTitle)
                                    Text(
                                      title!,
                                      style: tokens.typography.section.copyWith(
                                        color: titleColor ?? tokens.onSurface,
                                      ),
                                    ),
                                  ?trailingMeta,
                                ],
                              ),
                            if (!largeText && subtitleWidget != null) ...[
                              if (hasTitle || trailingMeta != null)
                                const SizedBox(height: 2),
                              subtitleWidget,
                            ],
                            if (!largeText && detailWidget != null) ...[
                              if (hasTitle ||
                                  trailingMeta != null ||
                                  hasSubtitle)
                                const SizedBox(height: WingSpacing.xs),
                              detailWidget,
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                if (largeText && subtitleWidget != null) ...[
                  const SizedBox(height: WingSpacing.xs),
                  subtitleWidget,
                ],
                if (largeText && detailWidget != null) ...[
                  const SizedBox(height: WingSpacing.xs),
                  detailWidget,
                ],
                if (body case final content?) ...[
                  const SizedBox(height: WingSpacing.md),
                  content,
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty || footerMeta != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.md,
                WingSpacing.xs,
                WingSpacing.sm,
                WingSpacing.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: WingSpacing.xs),
                      child: Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: 0,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                    ),
                  ?footerMeta,
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Framed Studio collapsible section replacing bare unpadded [ExpansionTile].
/// Suppresses Material's harsh expanded top/bottom dividers so the card border
/// owns framing cleanly in both themes.
class AdminDisclosureCard extends StatelessWidget {
  const AdminDisclosureCard({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.initiallyExpanded = false,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: 2,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(
            WingSpacing.md,
            0,
            WingSpacing.md,
            WingSpacing.md,
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          iconColor: tokens.muted,
          collapsedIconColor: tokens.muted,
          leading: leading,
          title: Text(
            title,
            style: tokens.typography.section.copyWith(
              fontSize: 15,
              color: tokens.onSurface,
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle!,
                  style: tokens.typography.label.copyWith(
                    color: tokens.muted,
                    fontWeight: FontWeight.w400,
                    letterSpacing: 0,
                  ),
                ),
          children: children,
        ),
      ),
    );
  }
}

/// Aligned label/value metadata row inside a detail or disclosure card.
/// Stacks cleanly at enlarged text sizes without clipping.
class AdminFactRow extends StatelessWidget {
  const AdminFactRow({
    super.key,
    required this.label,
    required this.value,
    this.tabular = false,
  });

  final String label;
  final String value;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final labelWidget = Text(
      label,
      style: tokens.typography.label.copyWith(
        color: tokens.muted,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
    );
    final valueWidget = Text(
      value,
      textAlign: largeText ? TextAlign.start : TextAlign.end,
      style: tokens.typography.body.copyWith(
        fontSize: 13,
        height: 1.35,
        color: tokens.onSurface,
        fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
      child: largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [labelWidget, const SizedBox(height: 2), valueWidget],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                labelWidget,
                const SizedBox(width: WingSpacing.md),
                Expanded(child: valueWidget),
              ],
            ),
    );
  }
}

/// Framed monospace surface for commands, device codes, or server file paths,
/// with an optional inline icon-only copy button.
class AdminCodeBlock extends StatelessWidget {
  const AdminCodeBlock({
    super.key,
    required this.text,
    this.style,
    this.copyTooltip,
  });

  final String text;
  final TextStyle? style;
  final String? copyTooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.sm,
        copyTooltip == null ? WingSpacing.md : WingSpacing.xs,
        WingSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: viewportSelection(
              SelectableText(
                text,
                style: style ?? tokens.typography.mono,
                selectionWidthStyle: .tight,
              ),
            ),
          ),
          if (copyTooltip case final tooltip?) ...[
            const SizedBox(width: WingSpacing.xs),
            StudioButtonPress(
              child: IconButton(
                tooltip: tooltip,
                onPressed: () => Clipboard.setData(ClipboardData(text: text)),
                icon: const Icon(Icons.copy, size: 18),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact Studio action/navigation row inside an [AdminGroup], suited for
/// secondary routes or destructive account/resource removal.
class AdminActionRow extends StatelessWidget {
  const AdminActionRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.destructive = false,
    this.showChevron = true,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool destructive;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final fg = destructive ? tokens.danger : tokens.onSurface;
    return StudioButtonPress(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: WingSpacing.md),
        minTileHeight: 52,
        minVerticalPadding: WingSpacing.sm,
        minLeadingWidth: 20,
        horizontalTitleGap: WingSpacing.md,
        leading: icon == null
            ? null
            : Icon(
                icon,
                size: 20,
                color: destructive ? tokens.danger : tokens.muted,
              ),
        title: Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w500, color: fg),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
        trailing: showChevron && onTap != null
            ? Icon(Icons.chevron_right, size: 20, color: tokens.muted)
            : null,
        onTap: onTap,
      ),
    );
  }
}

/// Compact pill badge used for status or count cues inside administration cards.
class AdminStatusPill extends StatelessWidget {
  const AdminStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.filled = true,
  });

  final String label;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: WingSpacing.sm,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: filled ? color.withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: WingRadius.control,
      border: Border.all(color: color.withValues(alpha: filled ? 0.35 : 0.4)),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class AdminEditorActions extends StatelessWidget {
  const AdminEditorActions({
    super.key,
    required this.dirtyCount,
    required this.saving,
    required this.onClose,
    required this.onSave,
  });
  final int dirtyCount;
  final bool saving;
  final VoidCallback onClose;
  final VoidCallback? onSave;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final status = Text(
      dirtyCount == 0
          ? 'No unsaved changes'
          : '$dirtyCount unsaved ${dirtyCount == 1 ? 'change' : 'changes'}',
      style: Theme.of(context).textTheme.bodySmall,
    );
    final actions = StudioFormActions(
      onCancel: saving ? null : onClose,
      onConfirm: saving ? null : onSave,
      confirmLabel: 'Save changes',
      busy: saving,
      progressLabel: 'Saving changes',
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.raised,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WingSpacing.lg,
            WingSpacing.sm,
            WingSpacing.lg,
            WingSpacing.sm,
          ),
          child: largeText
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    status,
                    const SizedBox(height: WingSpacing.xs),
                    actions,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: status),
                    const SizedBox(width: WingSpacing.sm),
                    actions,
                  ],
                ),
        ),
      ),
    );
  }
}

class AdminRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color? iconColor;
  final VoidCallback? onTap;
  const AdminRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.iconColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => StudioButtonPress(
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      minTileHeight: 64,
      minVerticalPadding: 8,
      leading: Icon(icon, size: 22, color: iconColor),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right, size: 20),
      onTap: onTap,
    ),
  );
}

/// A finding stays distinct from ordinary configuration metadata.
class AdminAttention extends StatelessWidget {
  const AdminAttention(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) => StudioError(
    label,
    severity: StudioErrorSeverity.noResult,
    announce: false,
    framed: false,
  );
}

class AdminNotice extends StatelessWidget {
  final String text;
  final VoidCallback? retry;
  final bool isError;
  const AdminNotice(this.text, {super.key, this.retry, this.isError = false});
  const AdminNotice.error(this.text, {super.key, this.retry}) : isError = true;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
      child: isError && retry != null
          ? StudioRetryNotice(message: text, onRetry: retry)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isError)
                  StudioError(text)
                else
                  Text(
                    text,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.35,
                      color: tokens.muted,
                    ),
                  ),
                if (retry != null)
                  StudioRefreshMorphButton(
                    onPressed: retry,
                    tooltip: 'Retry',
                  ),
              ],
            ),
    );
  }
}

/// Bring a failed/partial save into view without moving focus into an input.
void revealAdminNotice(BuildContext context, GlobalKey anchor) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = anchor.currentContext;
    if (!context.mounted || target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
    );
  });
}

/// Synchronous boolean confirmation dialog.
///
/// Use only for local synchronous decisions (such as discarding an unsaved
/// draft) or flows that push a dedicated live-progress destination immediately
/// on the first frame after confirmation. For async mutations (such as remote
/// delete/remove/reset), use [adminConfirmAction] so the dialog stays open with
/// immediate component progress until settlement.
Future<bool> adminConfirm(
  BuildContext context,
  String title,
  String detail, {
  required String action,
  required IconData actionIcon,
  required bool destructive,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        scrollable: true,
        title: Text(title),
        content: Text(detail),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: action,
            confirmIcon: actionIcon,
            destructive: destructive,
          ),
        ],
      ),
    ) ??
    false;

/// Result returned from an async operation owned by [adminConfirmAction].
final class AdminActionResult<T> {
  const AdminActionResult.completed(this.value) : error = null;
  const AdminActionResult.failed(this.error) : value = null;

  final T? value;
  final String? error;
  bool get succeeded => error == null;
}

/// Confirmation dialog for an async (often destructive) action.
///
/// Keeps the dialog open when the user confirms, immediately switching
/// [StudioFormActions] to its pending progress indicator and locking Back,
/// barrier dismissal and repeat taps until [onConfirm] completes. On failure,
/// keeps the dialog open with an inline [StudioError] so the user can retry or
/// cancel; on success, closes and returns the result.
Future<T?> adminConfirmAction<T>(
  BuildContext context,
  String title,
  String detail, {
  required String action,
  required IconData actionIcon,
  required bool destructive,
  required String progressLabel,
  required Future<AdminActionResult<T>> Function() onConfirm,
}) => showDialog<T>(
  context: context,
  builder: (context) => _AdminConfirmActionDialog<T>(
    title: title,
    detail: detail,
    action: action,
    actionIcon: actionIcon,
    destructive: destructive,
    progressLabel: progressLabel,
    onConfirm: onConfirm,
  ),
);

class _AdminConfirmActionDialog<T> extends StatefulWidget {
  const _AdminConfirmActionDialog({
    required this.title,
    required this.detail,
    required this.action,
    required this.actionIcon,
    required this.destructive,
    required this.progressLabel,
    required this.onConfirm,
  });

  final String title;
  final String detail;
  final String action;
  final IconData actionIcon;
  final bool destructive;
  final String progressLabel;
  final Future<AdminActionResult<T>> Function() onConfirm;

  @override
  State<_AdminConfirmActionDialog<T>> createState() =>
      _AdminConfirmActionDialogState<T>();
}

class _AdminConfirmActionDialogState<T>
    extends State<_AdminConfirmActionDialog<T>> {
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.onConfirm();
      if (!mounted) return;
      if (result.succeeded) {
        Navigator.pop(context, result.value);
      } else {
        setState(() {
          _busy = false;
          _error = result.error ?? 'Operation failed.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: StudioDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.detail),
          if (_error != null) ...[
            const SizedBox(height: WingSpacing.md),
            StudioError(_error!),
          ],
        ],
      ),
      actions: [
        StudioFormActions(
          onCancel: _busy ? null : () => Navigator.pop(context),
          onConfirm: _busy ? null : _submit,
          confirmLabel: widget.action,
          confirmIcon: widget.actionIcon,
          destructive: widget.destructive,
          busy: _busy,
          progressLabel: widget.progressLabel,
        ),
      ],
    ),
  );
}

void adminMessage(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  if (isError) {
    showStudioError(context, message);
  } else {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Shared inline callback/code submission card used inside single-screen
/// connector and provider sign-in flows.
class ConnectionSignInCallbackCard extends StatelessWidget {
  const ConnectionSignInCallbackCard({
    super.key,
    required this.instructions,
    required this.fieldLabel,
    required this.controller,
    required this.enabled,
    required this.busy,
    required this.onSubmit,
    this.keyboardType = TextInputType.url,
  });

  final String instructions;
  final String fieldLabel;
  final TextEditingController controller;
  final bool enabled;
  final bool busy;
  final VoidCallback onSubmit;
  final TextInputType keyboardType;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return AdminGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                instructions,
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.muted,
                ),
              ),
              const SizedBox(height: WingSpacing.md),
              viewportSelection(
                TextField(
                  controller: controller,
                  enabled: enabled,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: keyboardType,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(labelText: fieldLabel),
                  onSubmitted: (_) {
                    if (enabled) onSubmit();
                  },
                  selectionWidthStyle: .tight,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: WingSpacing.sm,
          ),
          child: Wrap(
            spacing: WingSpacing.sm,
            children: [
              StudioButtonPress(
                child: OutlinedButton(
                  onPressed: enabled ? onSubmit : null,
                  child: StudioActionLabel('Complete sign-in', busy: busy),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shared icon-only cancel button for inline sign-in flows.
class ConnectionSignInCancelButton extends StatelessWidget {
  const ConnectionSignInCancelButton({
    super.key,
    required this.onPressed,
    this.cancelling = false,
    this.tooltip = 'Cancel sign-in',
  });

  final VoidCallback? onPressed;
  final bool cancelling;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return StudioButtonPress(
      child: IconButton.outlined(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: cancelling
            ? SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: reducedMotion ? 0.75 : null,
                ),
              )
            : const Icon(Icons.close),
      ),
    );
  }
}

/// Shared diagnostic chat action for Doctor findings and failed schedules.
class AdminAskHermesButton extends StatelessWidget {
  const AdminAskHermesButton({
    super.key,
    required this.label,
    required this.onPressed,
  });
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => StudioButtonPress(
    child: TextButton.icon(
      onPressed: onPressed,
      icon: const Icon(WingIcons.newChat, size: 18),
      label: Text(label),
    ),
  );
}
