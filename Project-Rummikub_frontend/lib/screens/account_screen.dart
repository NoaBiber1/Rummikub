import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../logic/plural.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Account details, display name, and sign out, on one cream card lying on
/// the table.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.firebaseService});

  /// Test seam; defaults to the Firebase-backed service.
  final FirebaseService? firebaseService;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final FirebaseService _firebase =
      widget.firebaseService ?? FirebaseService();
  late Future<UserProfile?> _profileFuture;

  @override
  void initState() {
    super.initState();
    _profileFuture = _load();
  }

  /// Firestore waits for a lost connection without a limit of its own: past
  /// this, the page says so and offers Retry instead of a spinner.
  static const _loadLimit = Duration(seconds: 10);

  Future<UserProfile?> _load() => logFailure(
        _firebase.getCurrentUserProfile().timeout(_loadLimit),
        'Loading the profile',
      );

  Future<void> _reload() async {
    final future = _load();
    setState(() {
      _profileFuture = future;
    });
    await future;
  }

  /// This screen is pushed over the main screen. Signing out swaps the
  /// navigator's home for the login page, so pop back to it first or this page
  /// would stay on top of the login.
  Future<void> _signOut() async {
    final firebase = _firebase;
    // Leaving ends the game, and the next account must not see its tiles.
    context.read<GameProvider>().endGame();
    Navigator.of(context).popUntil((route) => route.isFirst);
    await firebase.signOut();
  }

  Future<void> _editDisplayName(UserProfile profile) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initial: profile.displayName),
    );
    if (name == null) return;

    try {
      await _firebase.updateDisplayName(name);
      await _reload();
    } catch (error, stack) {
      logError('Rename failed', error, stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userMessageFor(error))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = _firebase.currentUserEmail;
    const buttonSize = Size.fromHeight(48);

    return TablePage(
      title: 'Account',
      builder: (context, padding) => FutureBuilder<UserProfile?>(
        future: _profileFuture,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final loading = snapshot.connectionState == ConnectionState.waiting;
          final name = profile?.displayName ?? email ?? 'Signed in';

          return ListView(
            padding: padding,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: TableSheet(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(child: _MonogramTile(name: name)),
                        const SizedBox(height: 16),
                        Text(
                          name,
                          key: const ValueKey('account-name'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: TableColors.ink,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (email != null && email != name) ...[
                          const SizedBox(height: 4),
                          Text(
                            email,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: TableColors.muted),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Center(
                          child: loading
                              ? const SizedBox.square(
                                  dimension: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : profile != null
                                  ? TablePill(
                                      '${countOf(profile.tilesBeatingAlgorithm, 'tile')} '
                                      'beating the algorithm',
                                      icon: Icons.emoji_events,
                                      background: TablePill.gold,
                                    )
                                  : TextButton.icon(
                                      // A failed retry shows this again.
                                      onPressed: () => _reload().then(
                                        (_) {},
                                        onError: (Object _) {},
                                      ),
                                      icon: const Icon(Icons.refresh),
                                      label: const Text(
                                        'Could not load your profile. Retry',
                                      ),
                                    ),
                        ),
                        const SizedBox(height: 24),
                        const Divider(color: TableColors.line, height: 1),
                        const SizedBox(height: 20),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: buttonSize,
                          ),
                          onPressed: profile == null
                              ? null
                              : () => _editDisplayName(profile),
                          icon: const Icon(Icons.edit),
                          label: const Text('Edit display name'),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: buttonSize,
                          ),
                          onPressed: _signOut,
                          icon: const Icon(Icons.logout),
                          label: const Text('Sign out'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The player's initial on a large tile, in the red ink of a real tile.
class _MonogramTile extends StatelessWidget {
  const _MonogramTile({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed.characters.first;
    return Container(
      width: 72,
      height: 90,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Color(0xFFECEAE3)],
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD2CEC3)),
        boxShadow: const [
          BoxShadow(color: Color(0xFFCDC8BB), offset: Offset(0, 6)),
          BoxShadow(
            color: Color(0x4D2B1D0B),
            blurRadius: 8,
            offset: Offset(3, 8),
          ),
        ],
      ),
      alignment: const Alignment(0, 0.1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            initial.toUpperCase(),
            style: TextStyle(
              color: inkForTile('RED'),
              fontSize: 40,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: inkForTile('RED'),
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: 8),
          ),
        ],
      ),
    );
  }
}

/// Asks for a new display name; pops it, or null on Cancel. It owns its
/// controller, so the controller lives until the dialog has animated out.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});

  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: tableTheme,
      child: AlertDialog(
        backgroundColor: TableColors.cream,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Display name',
          style: TextStyle(color: TableColors.ink, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          key: const ValueKey('display-name-field'),
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Name',
            helperText: 'Shown on the leaderboard.',
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
