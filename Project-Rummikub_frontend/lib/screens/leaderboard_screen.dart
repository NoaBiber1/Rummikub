import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Ranks players by the tiles they placed in community challenges where they
/// beat the algorithm (`users.tiles_beating_algorithm`, their best win on
/// each challenge), and shows how many challenges each beat and matched.
///
/// Each rank is a tile on a cream sheet. The signed-in player's row is
/// outlined; outside the top 10 their rank is pinned below the list.
class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key, this.firebaseService});

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

typedef _Standings = ({
  List<LeaderboardEntry> players,
  LeaderboardStanding? me,
});

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  late final FirebaseService _firebase =
      widget.firebaseService ?? FirebaseService();
  late Future<_Standings> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  /// The top 10, and where the player stands. The player's own rank is extra:
  /// when it cannot be read, the list still shows.
  Future<_Standings> _load() async {
    final me = _firebase.getMyStanding().then<LeaderboardStanding?>(
          (standing) => standing,
          onError: (Object _) => null,
        );
    final players =
        await logFailure(_firebase.getLeaderboard(), 'Loading leaderboard');
    return (players: players, me: await me);
  }

  Future<void> _reload() async {
    final future = _load();
    setState(() {
      _future = future;
    });
    await future.then((_) {}, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    return TablePage(
      title: 'Leaderboard',
      builder: (context, padding) => FutureBuilder<_Standings>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return TableMessage(
              icon: Icons.cloud_off,
              text: UserMessages.leaderboardLoadFailed,
              onRetry: _reload,
            );
          }

          final players = snapshot.data!.players;
          final me = snapshot.data!.me;
          if (players.isEmpty) {
            return const TableMessage(
              icon: Icons.emoji_events_outlined,
              text: 'No one has beaten the algorithm yet.',
            );
          }

          final ranks = _ranks(players);
          final listed =
              me != null && players.any((p) => p.uid == me.entry.uid);
          final list = RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              itemCount: players.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (index == 0) return const _Intro();
                final player = players[index - 1];
                return _PlayerRow(
                  key: ValueKey('rank-$index'),
                  player: player,
                  rank: ranks[index - 1],
                  isMe: player.uid == me?.entry.uid,
                );
              },
            ),
          );
          if (me == null || listed) return list;
          return Column(
            children: [
              Expanded(child: list),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  padding.left,
                  0,
                  padding.right,
                  16,
                ),
                child: _PlayerRow(
                  key: const ValueKey('my-rank'),
                  player: me.entry,
                  rank: me.rank,
                  isMe: true,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Competition ranking: tied players share a rank (1, 2, 2, 4).
  static List<int> _ranks(List<LeaderboardEntry> players) {
    final ranks = <int>[];
    for (var i = 0; i < players.length; i++) {
      final tied = i > 0 &&
          players[i].tilesBeatingAlgorithm ==
              players[i - 1].tilesBeatingAlgorithm;
      ranks.add(tied ? ranks[i - 1] : i + 1);
    }
    return ranks;
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Text(
        'Tiles placed in community challenges where you beat the '
        'algorithm: all the tiles of your best win on each challenge. '
        'A tie counts as matched, not as a win.',
        style: TextStyle(color: TableColors.muted, fontSize: 13),
      ),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({
    super.key,
    required this.player,
    required this.rank,
    required this.isMe,
  });

  final LeaderboardEntry player;
  final int rank;
  final bool isMe;

  /// Ranks 1-3 get the colors of a medal's tile; the rest are black.
  static String _tileColor(int rank) => switch (rank) {
        1 => 'YELLOW',
        2 => 'BLUE',
        3 => 'RED',
        _ => 'BLACK',
      };

  static const _medals = {
    1: Color(0xFFD4A017),
    2: Color(0xFF9EA7B0),
    3: Color(0xFFB87333),
  };

  @override
  Widget build(BuildContext context) {
    final tiles = player.tilesBeatingAlgorithm;
    final medal = _medals[rank];
    return TableSheet(
      padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
      borderColor: isMe ? TableColors.hot : null,
      child: Row(
        children: [
          Tooltip(
            message: 'Rank $rank',
            child: SizedBox(
              width: 38,
              height: 48,
              child: FittedBox(
                child: TileView(
                  tile: Tile(
                    id: 'rank-$rank',
                    color: _tileColor(rank),
                    value: rank,
                  ),
                  look: TileLook.flat,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          if (medal != null) ...[
            Icon(Icons.emoji_events, size: 20, color: medal),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        player.displayName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: TableColors.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 8),
                      const TablePill('You', background: TablePill.gold),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${player.challengesBeaten} beat · '
                  '${player.challengesMatched} matched',
                  key: ValueKey('beat-match-$rank'),
                  style: const TextStyle(
                    color: TableColors.muted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$tiles tile${tiles == 1 ? '' : 's'}',
            style: const TextStyle(
              color: TableColors.wood,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
