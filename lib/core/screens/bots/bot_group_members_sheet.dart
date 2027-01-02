import 'package:flutter/material.dart';

import '../../models/bots.dart';
import '../../services/bot_group_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';

/// A local draft; the room session owns revision, command and uncertain retry.
class BotGroupMembersSheet extends StatefulWidget {
  const BotGroupMembersSheet({super.key, required this.session});
  final BotGroupSession session;
  @override
  State<BotGroupMembersSheet> createState() => _BotGroupMembersSheetState();
}

class _BotGroupMembersSheetState extends State<BotGroupMembersSheet> {
  late BotGroup _initialRoom = widget.session.membersDraftRoom;
  late List<BotGroupMember> _members = List.of(widget.session.membersDraft);
  List<BotRecord> _choices = const [];
  bool _loading = true, _saving = false;
  String? _error;
  final _errorKey = GlobalKey();
  bool get _editable =>
      !_loading && !_saving && !widget.session.membersUncertain;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final choices = await widget.session.memberChoices();
      if (!mounted) return;
      setState(() {
        _choices = choices;
        _initialRoom = widget.session.membersDraftRoom;
        _members = List.of(widget.session.membersDraft);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Members could not be loaded. Retry.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _add(BotRecord bot) {
    if (!_editable || _members.length >= 6) return;
    setState(
      () => _members.add(
        BotGroupMember.localAddition(
          bot,
          selected: _members,
          existing: _initialRoom.members,
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.session.saveMembers(
      _members,
      expectedRoom: _initialRoom,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = saved
          ? null
          : widget.session.error ?? 'Members could not be saved. Retry.';
    });
    if (saved) {
      Navigator.pop(context);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final error = _errorKey.currentContext;
        if (mounted && error != null) Scrollable.ensureVisible(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _initialRoom.members;
    final changed =
        _members.length != initial.length ||
        _members.any(
          (member) => !initial.any((other) => other.id == member.id),
        );
    return StudioLoadingFrame(
      child: PopScope(
        canPop: !_saving,
        child: StudioFormSheet(
          actions: StudioFormActions(
            onCancel: () => Navigator.pop(context),
            onConfirm:
                !_loading &&
                    _members.length >= 2 &&
                    _members.length <= 6 &&
                    (changed || widget.session.membersUncertain)
                ? _save
                : null,
            confirmLabel: 'Save group members',
            busy: _saving,
            progressLabel: 'Saving group members',
          ),
          children: [
            const StudioFormHeader(title: Text('Edit members')),
            StudioPageLoading(
              active: _loading,
              label: 'Loading group members',
              child: const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            Text(
              '${_members.length} of 6 agents · ${widget.session.group.instance}',
            ),
            const SizedBox(height: 8),
            const Text('Earlier replies stay in this group.'),
            for (final member in _members)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(member.name),
                subtitle: Text('@${member.handle}'),
                trailing: member.target.isPeer
                    ? const Tooltip(
                        message: 'Remote agent stays in this group',
                        child: Icon(Icons.link),
                      )
                    : StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Remove ${member.name}',
                          icon: const Icon(Icons.close),
                          onPressed: _editable
                              ? () => setState(() => _members.remove(member))
                              : null,
                        ),
                      ),
              ),
            for (final bot in _choices.where(
              (bot) => !_members.any(
                (member) =>
                    !member.target.isPeer && member.profile == bot.profile.name,
              ),
            ))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(bot.title),
                subtitle: Text('@bot_${bot.profile.name}'),
                trailing: StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Add ${bot.title}',
                    icon: const Icon(Icons.add),
                    onPressed: _editable && _members.length < 6
                        ? () => _add(bot)
                        : null,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                key: _errorKey,
                padding: const EdgeInsets.only(top: 8),
                child:
                    _choices.isEmpty &&
                        !_saving &&
                        !widget.session.membersUncertain
                    ? StudioRetryNotice(
                        message: _error!,
                        busy: _loading,
                        onRetry: _load,
                      )
                    : StudioError(_error!),
              ),
          ],
        ),
      ),
    );
  }
}
