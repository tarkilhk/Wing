part of 'conversation_composer.dart';

class _AttachmentMenu extends StatefulWidget {
  const _AttachmentMenu({
    super.key,
    required this.composer,
    required this.remaining,
    required this.canCapture,
    required this.onAttach,
  });
  final BuildContext composer;
  final bool canCapture;
  final int? remaining;
  final ComposerAttachCallback? onAttach;
  @override
  State<_AttachmentMenu> createState() => _AttachmentMenuState();
}

class _AttachmentMenuState extends State<_AttachmentMenu>
    with WidgetsBindingObserver {
  RawDialogRoute<ComposerAttachmentRequest>? _route;
  OverlayEntry? _held;
  bool _dispatching = false;
  Rect _bounds = Rect.zero;
  ComposerAttachmentSource? _hot;
  static const _choices = [
    ComposerAttachmentSource.files,
    ComposerAttachmentSource.camera,
    ComposerAttachmentSource.photoLibrary,
  ];
  bool _enabled(ComposerAttachmentSource source) =>
      source != ComposerAttachmentSource.camera || widget.canCapture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(_AttachmentMenu old) {
    super.didUpdateWidget(old);
    if (widget.onAttach == null ||
        widget.canCapture != old.canCapture ||
        widget.remaining != old.remaining) {
      _close();
    }
  }

  @override
  void didChangeMetrics() => _close();
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancelHeld();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }

  void _cancelHeld() {
    _held?.remove();
    _held?.dispose();
    _held = null;
    _hot = null;
  }

  void _close() {
    _cancelHeld();
    final route = _route;
    _route = null;
    if (route == null) return;
    void remove() {
      if (route.isActive) route.navigator?.removeRoute(route);
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => remove());
    } else {
      remove();
    }
  }

  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    _close();
    return true;
  }

  Future<void> _open() async {
    if (_route != null || _held != null || widget.onAttach == null) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!;
    final box = widget.composer.findRenderObject()! as RenderBox;
    final parent = overlay.context.findRenderObject()! as RenderBox;
    final frame = box.localToGlobal(Offset.zero, ancestor: parent) & box.size;
    final themes = InheritedTheme.capture(from: context, to: overlay.context);
    final capture = widget.canCapture;
    final remaining = widget.remaining;
    final keyboard =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final route = RawDialogRoute<ComposerAttachmentRequest>(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: Duration.zero,
      barrierColor: Colors.transparent,
      requestFocus: keyboard,
      pageBuilder: (context, _, _) => themes.wrap(
        Stack(
          children: [
            Positioned(
              left: frame.left + 16,
              width: frame.width - 32,
              bottom: parent.size.height - frame.top,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    0,
                    frame.top - MediaQuery.viewPaddingOf(context).top - 4,
                  ),
                ),
                child: _AttachmentTray(
                  canCapture: capture,
                  remaining: remaining,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    _route = route;
    HardwareKeyboard.instance.addHandler(_escape);
    final result = await navigator.push(route);
    HardwareKeyboard.instance.removeHandler(_escape);
    if (!mounted || _route != route) return;
    _route = null;
    if (result != null && _enabled(result.source)) {
      await _dispatch(result);
    }
  }

  Future<void> _dispatch(ComposerAttachmentRequest selection) async {
    final attach = widget.onAttach;
    if (attach == null || _dispatching) return;
    setState(() => _dispatching = true);
    try {
      await attach(selection);
    } finally {
      if (mounted) setState(() => _dispatching = false);
    }
  }

  void _hold(LongPressStartDetails details) {
    if (_route != null || _held != null || widget.onAttach == null) return;
    final overlay = Overlay.of(context);
    final parent = overlay.context.findRenderObject()! as RenderBox;
    final anchor = context.findRenderObject()! as RenderBox;
    _bounds = composerScrubBounds(
      anchor.localToGlobal(Offset.zero, ancestor: parent) & anchor.size,
      parent.size,
      MediaQuery.viewPaddingOf(context).top,
      width: 64,
      height: 156,
    );
    if (_bounds.height <= 0) return;
    _held = OverlayEntry(
      builder: (_) =>
          InheritedTheme.captureAll(context, Builder(builder: _selector)),
    );
    overlay.insert(_held!);
    HapticFeedback.selectionClick();
  }

  Widget _selector(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = _hot;
    return IgnorePointer(
      child: Stack(
        children: [
          ComposerScrubColumn(
            bounds: _bounds,
            panelKey: const Key('attachment-selector'),
            children: [
              for (final source in _choices)
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: WingRadius.control,
                      color: source == selected
                          ? colors.primaryContainer
                          : null,
                    ),
                    child: Icon(
                      source.icon,
                      color: !_enabled(source)
                          ? colors.onSurfaceVariant
                          : source == selected
                          ? colors.primary
                          : colors.onSurface,
                    ),
                  ),
                ),
            ],
          ),
          if (selected != null)
            Positioned(
              left: _bounds.right + 8,
              top:
                  _bounds.top + _choices.indexOf(selected) * _bounds.height / 3,
              height: _bounds.height / 3,
              width: math.max(
                0,
                MediaQuery.sizeOf(context).width - _bounds.right - 16,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Material(
                  color: colors.inverseSurface,
                  borderRadius: WingRadius.card,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      _enabled(selected)
                          ? selected.label
                          : 'Camera unavailable',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: colors.onInverseSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _move(LongPressMoveUpdateDetails details) {
    if (_held == null) return;
    final parent = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final next = composerScrubHit(
      parent.globalToLocal(details.globalPosition),
      _bounds,
      _choices,
    );
    if (next == _hot) return;
    _hot = next;
    _held!.markNeedsBuild();
    HapticFeedback.selectionClick();
  }

  void _release(LongPressEndDetails details) {
    final source = _hot;
    _cancelHeld();
    if (source != null &&
        _enabled(source) &&
        ModalRoute.isCurrentOf(context) != false) {
      _dispatch((source: source, multiple: false, recent: const []));
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onAttach != null && !_dispatching;
    return Semantics(
      hint:
          'Tap to choose an attachment or hold and slide. Slide away to cancel.',
      child: GestureDetector(
        onLongPressStart: enabled ? _hold : null,
        onLongPressMoveUpdate: enabled ? _move : null,
        onLongPressEnd: enabled ? _release : null,
        onLongPressCancel: _cancelHeld,
        child: TooltipTheme(
          data: TooltipTheme.of(
            context,
          ).copyWith(triggerMode: TooltipTriggerMode.manual),
          child: StudioButtonPress(
            child: IconButton(
              tooltip: 'Attach file',
              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: _dispatching
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: 'Opening attachment',
                      ),
                    )
                  : const Icon(Icons.add),
              onPressed: enabled ? _open : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachmentTray extends StatefulWidget {
  const _AttachmentTray({required this.canCapture, required this.remaining});
  final bool canCapture;
  final int? remaining;
  @override
  State<_AttachmentTray> createState() => _AttachmentTrayState();
}

class _AttachmentTrayState extends State<_AttachmentTray>
    with WidgetsBindingObserver {
  MediaShelf? _shelf;
  final _selected = <int>[];
  bool _reading = false, _copying = false, _active = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _active = state == AppLifecycleState.resumed);
    if (_active && !_reading && !_copying) _read();
  }

  Future<void> _read({bool request = false}) async {
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final page = await ComposerAttachmentPicker.recent(request: request);
      if (!mounted) return;
      _shelf = page;
      _selected.removeWhere((id) => !page.items.any((m) => m.id == id));
      if (request && !page.full && page.items.isEmpty) {
        _error =
            'Allow recent photos in Android settings or use Photo library.';
      }
    } on MissingPluginException {
      _shelf = (items: const [], camera: false, full: false);
    } catch (_) {
      _shelf = null;
      _error = 'Could not load recent media. Try again.';
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _attach(List<int> ids) async {
    if (_reading || _copying || ids.isEmpty) return;
    setState(() {
      _copying = true;
      _error = null;
    });
    try {
      final files = await ComposerAttachmentPicker.pickRecent(ids);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, (
          source: ComposerAttachmentSource.photoLibrary,
          multiple: ids.length > 1,
          recent: files,
        ));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _copying = false;
          _error = ids.length == 1
              ? 'Could not attach this item. Try again or choose another.'
              : 'Could not attach this selection. Choose fewer or smaller items.';
        });
      }
    }
  }

  Widget _action(ComposerAttachmentSource source, {Widget? icon}) {
    final enabled =
        !_copying &&
        (source != ComposerAttachmentSource.camera || widget.canCapture);
    final picker = source != ComposerAttachmentSource.camera;
    void choose({required bool multiple}) {
      Navigator.pop(context, (
        source: source,
        multiple: multiple,
        recent: const <PickedComposerAttachment>[],
      ));
    }

    final button = StudioButtonPress(
      child: IconButton(
        tooltip: source.label,
        icon: icon ?? Icon(source.icon),
        onPressed: enabled ? () => choose(multiple: false) : null,
        onLongPress: enabled && picker ? () => choose(multiple: true) : null,
      ),
    );
    if (!picker) return button;
    return Semantics(
      hint: 'Tap to choose one item. Hold to choose several.',
      child: TooltipTheme(
        data: TooltipTheme.of(
          context,
        ).copyWith(triggerMode: TooltipTriggerMode.manual),
        child: button,
      ),
    );
  }

  Widget _camera(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final live = _active && widget.canCapture && _shelf?.camera == true;
    return Material(
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      borderRadius: WingRadius.card,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (live)
            const IgnorePointer(
              child: AndroidView(viewType: 'com.tarkilhk.wing/camera_preview'),
            ),
          _action(
            ComposerAttachmentSource.camera,
            icon: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: live ? Colors.black54 : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.camera_alt_outlined,
                    size: 26,
                    color: live ? Colors.white : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heading(BuildContext context) {
    if (_copying || _reading) {
      return SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          semanticsLabel: _copying
              ? 'Preparing selected attachments'
              : 'Reading recent media',
        ),
      );
    }
    if (_selected.isNotEmpty) {
      return StudioButtonPress(
        child: IconButton(
          tooltip: 'Attach ${_selected.length} selected',
          onPressed: () => _attach(List.of(_selected)),
          icon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check),
              const SizedBox(width: 4),
              Badge(
                label: Text('${_selected.length}'),
                backgroundColor: Theme.of(context).colorScheme.primary,
                textColor: Theme.of(context).colorScheme.onPrimary,
              ),
            ],
          ),
        ),
      );
    }
    if (_shelf == null) {
      return StudioButtonPress(
        child: IconButton(
          tooltip: 'Retry recent media',
          onPressed: _read,
          icon: const Icon(Icons.refresh),
        ),
      );
    }
    if (!_shelf!.full && _shelf!.items.isNotEmpty) {
      return StudioButtonPress(
        child: TextButton(
          onPressed: () => _read(request: true),
          child: const Text('Manage access', textAlign: TextAlign.center),
        ),
      );
    }
    return Text('Recent', style: Theme.of(context).textTheme.labelLarge);
  }

  void _chooseRecent(int id, {required bool held}) {
    if (_reading || _copying) return;
    if (!held && _selected.isEmpty && (widget.remaining ?? 1) > 0) {
      _attach([id]);
      return;
    }
    setState(() {
      _error = null;
      if (_selected.remove(id)) return;
      final remaining = widget.remaining;
      if (remaining != null && _selected.length >= remaining) {
        _error = remaining <= 0
            ? 'Remove an attachment before adding more.'
            : 'You can add up to $remaining more.';
        return;
      }
      _selected.add(id);
    });
  }

  Widget _strip(BuildContext context, List<RecentMedia> items, double size) {
    Widget camera() =>
        SizedBox.square(dimension: size, child: _camera(context));
    if (items.isEmpty) {
      return Row(
        children: [
          camera(),
          const SizedBox(width: 8),
          if (_shelf != null)
            Expanded(
              child: Center(
                child: _shelf!.full
                    ? const Text(
                        'No recent photos or videos',
                        textAlign: TextAlign.center,
                      )
                    : StudioButtonPress(
                        child: TextButton(
                          onPressed: _reading
                              ? null
                              : () => _read(request: true),
                          child: const Text(
                            'Allow recent media',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
              ),
            ),
        ],
      );
    }
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      scrollCacheExtent: ScrollCacheExtent.pixels(size),
      itemCount: items.length + 1,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        if (index == 0) return camera();
        final item = items[index - 1];
        return SizedBox(
          width: size,
          child: _RecentTile(
            key: ValueKey(item.id),
            item: item,
            number: _selected.indexOf(item.id) + 1,
            onTap: _copying || _reading
                ? null
                : () => _chooseRecent(item.id, held: false),
            onLongPress: _copying || _reading
                ? null
                : () => _chooseRecent(item.id, held: true),
            selecting: _selected.isNotEmpty,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items = _shelf?.items ?? const <RecentMedia>[];
    final viewport = MediaQuery.sizeOf(context);
    final size = viewport.height < 540
        ? 64.0
        : (viewport.width * .225).clamp(68.0, 94.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: WingRadius.card,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: .20),
            offset: const Offset(0, 4),
            blurRadius: 16,
          ),
        ],
      ),
      child: Material(
        key: const Key('attachment-tray'),
        color: colors.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    _action(ComposerAttachmentSource.photoLibrary),
                    Expanded(child: Center(child: _heading(context))),
                    _action(ComposerAttachmentSource.files),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    _error!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: SizedBox(
                  height: size,
                  child: _strip(context, items, size),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentTile extends StatefulWidget {
  const _RecentTile({
    super.key,
    required this.item,
    required this.number,
    required this.onTap,
    required this.onLongPress,
    required this.selecting,
  });
  final RecentMedia item;
  final int number;
  final VoidCallback? onTap, onLongPress;
  final bool selecting;
  @override
  State<_RecentTile> createState() => _RecentTileState();
}

class _RecentTileState extends State<_RecentTile> {
  late final _thumbnail = ComposerAttachmentPicker.thumbnail(widget.item.id);
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = widget.item.duration;
    final time = duration == null
        ? null
        : '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
    final selected = widget.number > 0;
    return FutureBuilder<Uint8List?>(
      future: _thumbnail,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return Center(
            child: snapshot.connectionState == ConnectionState.done
                ? const Icon(
                    Icons.broken_image_outlined,
                    semanticLabel: 'Thumbnail unavailable',
                  )
                : const Icon(
                    Icons.image_outlined,
                    semanticLabel: 'Loading thumbnail',
                  ),
          );
        }
        return Semantics(
          selected: widget.selecting ? selected : null,
          hint: widget.selecting
              ? (selected ? 'Tap to deselect' : 'Tap to select')
              : 'Tap to attach. Hold to select several.',
          button: true,
          label: time == null ? 'Photo' : 'Video $time',
          child: StudioButtonPress(
            child: InkWell(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              borderRadius: WingRadius.card,
              child: ClipRRect(
                borderRadius: WingRadius.card,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                    if (time != null)
                      Positioned(
                        left: 4,
                        bottom: 4,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Colors.black87,
                            borderRadius: WingRadius.control,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Text(
                              time,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (selected) ...[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: WingRadius.card,
                          border: Border.all(color: colors.primary, width: 3),
                        ),
                      ),
                      Positioned(
                        right: 4,
                        top: 4,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: colors.primary,
                          foregroundColor: colors.onPrimary,
                          child: Text(
                            '${widget.number}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
