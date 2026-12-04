import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';
import 'correction_screen.dart';

/// Lists the positions published from solved boards (`global_arena` in
/// Firestore), each on a cream sheet with the rack to play and the
/// algorithm's score to match. Picking one opens the correction screen as a
/// puzzle; its submit is scored in the app against the algorithm.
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

  @override
  void initState() {
    super.initState();
    _future = _firebase.getArenaChallenges();
  }

  Future<void> _reload() async {
    final future = _firebase.getArenaChallenges();
    setState(() {
      _future = future;
    });
    await future.then((_) {}, onError: (Object _) {});
  }

  void _play(ArenaChallenge challenge) {
    context.read<GameProvider>().beginArena(challenge.initialState);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CorrectionScreen(arenaChallenge: challenge),
      ),
    );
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
              text: 'Could not load challenges.\n${snapshot.error}',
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
                if (index == 0) return const _Intro();
                final challenge = challenges[index - 1];
                return _ChallengeRow(
                  key: ValueKey('challenge-${challenge.id}'),
                  number: index,
                  challenge: challenge,
                  onTap: () => _play(challenge),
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
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Text(
        'Positions from other players\' solved turns. The algorithm finds '
        'the most rack tiles a turn can place: rearrange the table and place '
        'as many to match it. A position you solved yourself is practice and '
        'does not count toward the leaderboard.',
        style: TextStyle(color: TableColors.muted, fontSize: 13),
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
  });

  final int number;
  final ArenaChallenge challenge;
  final VoidCallback onTap;

  /// Rack tiles shown before the rest are summed up as "+N".
  static const _maxTiles = 9;

  @override
  Widget build(BuildContext context) {
    final state = challenge.initialState;
    final rack = state.rack;
    final sets = state.numberOfSets;
    final target = challenge.algorithmScore;

    return TableSheet(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor:
                challenge.firstMeld ? TablePill.gold : TableColors.tan,
            child: const Icon(
              Icons.extension_outlined,
              size: 22,
              color: TableColors.wood,
            ),
          ),
          const SizedBox(width: 14),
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
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${rack.length} on the rack  ·  '
                  '$sets set${sets == 1 ? '' : 's'} on the table',
                  style:
                      const TextStyle(color: TableColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  key: const ValueKey('challenge-rack'),
                  spacing: 3,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final tile in rack.take(_maxTiles))
                      SizedBox(
                        width: 28,
                        height: 35,
                        child: FittedBox(
                          child: TileView(tile: tile, look: TileLook.flat),
                        ),
                      ),
                    if (rack.length > _maxTiles)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          '+${rack.length - _maxTiles}',
                          style: const TextStyle(
                            color: TableColors.muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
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
                  'to match',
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
