import 'package:flutter/material.dart';

/// Exposes a conversation's text-citation handler to descendant selectable text
/// controls without coupling Markdown/message renderers to composer owners.
///
/// Context menus read this scope lazily via [readOf] when opened, so changing
/// writability never forces rendered transcript blocks to rebuild.
class SelectionCiteScope extends InheritedWidget {
  const SelectionCiteScope({
    super.key,
    required this.onCite,
    required super.child,
  });

  final ValueChanged<String>? onCite;

  /// Reads the active citation callback without subscribing to rebuilds.
  static ValueChanged<String>? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SelectionCiteScope>()?.onCite;

  @override
  bool updateShouldNotify(SelectionCiteScope oldWidget) =>
      onCite != oldWidget.onCite;
}

/// Builds the native text-selection context menu with a **Cite** action when
/// inside a writable [SelectionCiteScope] and non-whitespace text is selected.
Widget buildCiteAwareContextMenu(
  BuildContext context,
  EditableTextState editableTextState,
) {
  final buttonItems = List<ContextMenuButtonItem>.of(
    editableTextState.contextMenuButtonItems,
  );
  final onCite =
      SelectionCiteScope.readOf(editableTextState.context) ??
      SelectionCiteScope.readOf(context);
  if (onCite != null) {
    final value = editableTextState.textEditingValue;
    final selection = value.selection;
    final selected = selection.isValid && !selection.isCollapsed
        ? selection.textInside(value.text)
        : '';
    if (selected.trim().isNotEmpty) {
      final citeItem = ContextMenuButtonItem(
        label: 'Cite',
        onPressed: () {
          editableTextState.hideToolbar(false);
          editableTextState.userUpdateTextEditingValue(
            value.copyWith(
              selection: const TextSelection.collapsed(offset: -1),
            ),
            SelectionChangedCause.toolbar,
          );
          onCite(selected);
        },
      );
      final copyIndex = buttonItems.indexWhere(
        (item) => item.type == ContextMenuButtonType.copy,
      );
      if (copyIndex >= 0) {
        buttonItems.insert(copyIndex + 1, citeItem);
      } else {
        buttonItems.insert(0, citeItem);
      }
    }
  }
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: editableTextState.contextMenuAnchors,
    buttonItems: buttonItems,
  );
}
