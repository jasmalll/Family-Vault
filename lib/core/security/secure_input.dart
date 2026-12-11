import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Phase 6.1.5 - keyboard / input leakage hygiene for secret fields.
///
/// A visibility toggle (show password / show passphrase) turns `obscureText`
/// off, and Flutter then offers Copy and Cut again. This context-menu builder
/// removes those two actions from secret fields at all times. Paste, Select all
/// and the rest stay, so password managers and pasting a long backup
/// passphrase keep working.
Widget secretFieldContextMenu(
  BuildContext context,
  EditableTextState editableTextState,
) {
  final items = editableTextState.contextMenuButtonItems
      .where((i) =>
          i.type != ContextMenuButtonType.copy &&
          i.type != ContextMenuButtonType.cut)
      .toList();
  if (items.isEmpty) return const SizedBox.shrink();
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: editableTextState.contextMenuAnchors,
    buttonItems: items,
  );
}
