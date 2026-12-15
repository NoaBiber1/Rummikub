import 'package:flutter/material.dart';

import 'tabletop.dart';

/// Asks before a destructive action: true only if the player confirms.
/// Cancel has the focus, so Enter or Space backs out.
///
/// Give it a [context] that outlives whatever opened it (a screen's own
/// context, not a menu's that closes behind the dialog).
Future<bool> confirmDestructive(
  BuildContext context, {
  required Key dialogKey,
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: dialogKey,
      backgroundColor: TableColors.cream,
      icon: const Icon(Icons.warning_amber_rounded, color: TableColors.wood),
      title: Text(title),
      content: Text(
        message,
        style: const TextStyle(color: TableColors.ink, height: 1.4),
      ),
      actions: [
        TextButton(
          key: const ValueKey('confirm-cancel'),
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-ok'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// End game, the same on the Play screen and the correction screen.
Future<bool> confirmEndGame(BuildContext context) => confirmDestructive(
      context,
      dialogKey: const ValueKey('end-game-dialog'),
      title: 'End this game?',
      message: 'This clears the photos, the board and the First meld '
          'setting. It cannot be undone.',
      confirmLabel: 'End game',
    );

/// Clear rack on the correction screen; Undo can bring the tiles back.
Future<bool> confirmClearRack(BuildContext context, int tiles) =>
    confirmDestructive(
      context,
      dialogKey: const ValueKey('clear-rack-dialog'),
      title: 'Clear the rack?',
      message: tiles == 1
          ? 'This removes the 1 tile on the rack.'
          : 'This removes all $tiles tiles on the rack.',
      confirmLabel: 'Clear rack',
    );
