import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';
import 'correction_screen.dart';

/// Lists the positions published from solved boards (`global_arena` in
/// Firestore), each on a cream sheet with the table and the rack to play, the
/// algorithm's score to match, and how the player did so far. Picking one
/// opens the correction screen as a puzzle; its submit is scored in the app
/// against the algorithm.
class CommunityChallengeScreen extends StatefulWidget {
  const CommunityChallengeScreen({super.key, this.firebaseService});

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<CommunityChallengeScreen> createState() =>
      _CommunityChallengeScreenState();
}

class _CommunityChallengeScreenState extends State<CommunityChallengeScreen> {
  late final FirebaseService _firebase =
      widget.firebaseService ?? FirebaseService();
  late Future<List<ArenaChallenge>> _future;

  /// The player's best attempt per challenge id; empty until loaded, or if it
  /// cannot be read (the list still works without it).
  Map<String, int> _best = const {};

  @override
  void initState() {
    super.initState();
    _future = _loadChallenges();
    _loadBest();
  }

  Future<List<ArenaChallenge>> _loadChallenges() =>
      logFailure(_firebase.getArenaChallenges(), 'Loading challenges');

  Future<void> _loadBest() async {
    try {
      final best = await _firebase.getMyBestAttempts();
      if (mounted) setState(() => _best = best);
    } catch (_) {
      // Progress marks are a nicety: no marks rather than no list.
    }
  }

  Future<void> _reload() async {
    final future = _loadChallenges();
    setState(() {
      _future = future;
    });
    await Future.wait([
      future.then((_) {}, onError: (Object _) {}),
      _loadBest(),
    ]);
  }

  Future<void> _play(ArenaChallenge challenge, int number) async {
    context.read<GameProvider>().beginArena(challenge.initialState);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CorrectionScreen(
          arenaChallenge: challenge,
          challengeNumber: number,
          firebaseService: widget.firebaseService,
        ),
      ),
    );
    // A submitted attempt may have changed the marks.
    await _loadBest();
  }

  @override
  Widget build(BuildContext context) {
    return TablePage(
      title: 'Community challenges',
      builder: (context, padding) => FutureBuilder<List<ArenaChallenge>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return TableMessage(
              icon: Icons.cloud_off,
              text: UserMessages.challengesLoadFailed,
              onRetry: _reload,
            );
          }

          final challenges = snapshot.data ?? [];
          if (challenges.isEmpty) {
            return const TableMessage(
              icon: Icons.extension_outlined,
              text: 'No community challenges yet.\n'
                  'Solve a board from Play to publish the position here.',
            );
          }

          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              itemCount: challenges.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (index == 0) return _Intro(count: challenges.length);
                final challenge = challenges[index - 1];
                return _ChallengeRow(
                  key: ValueKey('challenge-${challenge.id}'),
                  number: index,
                  challenge: challenge,
                  best: _best[challenge.id],
                  onTap: () => _play(challenge, index),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return TableSheet(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(
        children: [
          const Icon(Icons.smart_toy_outlined, color: TableColors.wood),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Beat the algorithm. ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: '$count position${count == 1 ? '' : 's'} from '
                        'other players\' turns. Rearrange the table and '
                        'place more rack tiles than the algorithm did: '
                        'only wins count toward the leaderboard. '
                        'Positions you solved yourself are practice.',
                  ),
                ],
              ),
              style: const TextStyle(color: TableColors.ink, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChallengeRow extends StatelessWidget {
  const _ChallengeRow({
    super.key,
    required this.number,
    required this.challenge,
    required this.onTap,
    this.best,
  });

  final int number;
  final ArenaChallenge challenge;
  final VoidCallback onTap;

  /// The player's best attempt so far; null if not played yet.
  final int? best;

  /// Rack tiles shown before the rest are summed up as "+N".
  static const _maxTiles = 9;

  /// Table sets shown before the rest are summed up as "+N sets".
  static const _maxSets = 4;

  @override
  Widget build(BuildContext context) {
    final state = challenge.initialState;
    final rack = state.rack;
    final board = state.board;
    final target = challenge.algorithmScore;
    final best = this.best;
    final beaten = best != null && best > target;
    final matched = best != null && best == target && best > 0;
    // A phone has no room for the badge beside two lines of tiles.
    final wide = MediaQuery.sizeOf(context).width >= 480;

    return TableSheet(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          if (wide) ...[
            CircleAvatar(
              radius: 20,
              backgroundColor: beaten || challenge.firstMeld
                  ? TablePill.gold
                  : TableColors.tan,
              child: Icon(
                beaten
                    ? Icons.emoji_events
                    : matched
                        ? Icons.handshake_outlined
                        : Icons.extension_outlined,
                size: 22,
                color: TableColors.wood,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Challenge #$number',
                      style: const TextStyle(
                        color: TableColors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (challenge.firstMeld)
                      const TablePill(
                        'First meld · 30+ points',
                        background: TablePill.gold,
                      ),
                    if (beaten)
                      const TablePill(
                        'Beaten',
                        key: ValueKey('challenge-beaten'),
                        icon: Icons.emoji_events,
                        background: TablePill.gold,
                      )
                    else if (matched)
                      const TablePill(
                        'Matched',
                        key: ValueKey('challenge-matched'),
                        icon: Icons.handshake_outlined,
                      )
                    else if (best != null)
                      TablePill(
                        'Your best: $best of $target',
                        key: const ValueKey('challenge-best'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _Line(
                  label: 'Table',
                  child: board.isEmpty
                      ? Text(
                          challenge.firstMeld
                              ? 'Empty: open with new sets from the rack'
                              : 'Empty',
                          style: const TextStyle(
                            color: TableColors.muted,
                            fontSize: 13,
                          ),
                        )
                      : Wrap(
                          key: const ValueKey('challenge-table'),
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final set in board.take(_maxSets))
                              _MiniSet(tiles: set.tiles),
                            if (board.length > _maxSets)
                              _More('+${board.length - _maxSets} sets'),
                          ],
                        ),
                ),
                const SizedBox(height: 6),
                _Line(
                  label: 'Rack',
                  child: Wrap(
                    key: const ValueKey('challenge-rack'),
                    spacing: 2,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final tile in rack.take(_maxTiles)) _MiniTile(tile),
                      if (rack.length > _maxTiles)
                        _More('+${rack.length - _maxTiles}'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: 'Algorithm placed $target tile${target == 1 ? '' : 's'}',
            child: Column(
              children: [
                Text(
                  '$target',
                  style: const TextStyle(
                    color: TableColors.wood,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
                const Text(
                  'to beat',
                  style: TextStyle(color: TableColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: TableColors.dash),
        ],
      ),
    );
  }
}

/// "Table" or "Rack" in a narrow column, then what lies there.
class _Line extends StatelessWidget {
  const _Line({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 42,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              label,
              style: const TextStyle(
                color: TableColors.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

/// A set on the table, small, on a tan strip so sets read apart.
class _MiniSet extends StatelessWidget {
  const _MiniSet({required this.tiles});

  final List<Tile> tiles;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: TableColors.tan,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Wrap(
          spacing: 1,
          runSpacing: 2,
          children: [for (final tile in tiles) _MiniTile(tile, small: true)],
        ),
      ),
    );
  }
}

class _MiniTile extends StatelessWidget {
  const _MiniTile(this.tile, {this.small = false});

  final Tile tile;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: small ? 20 : 26,
      height: small ? 25 : 32,
      child: FittedBox(child: TileView(tile: tile, look: TileLook.flat)),
    );
  }
}

class _More extends StatelessWidget {
  const _More(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: TableColors.muted,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
