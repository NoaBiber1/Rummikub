import 'package:flutter/material.dart';

import '../logic/challenge_scoring.dart';
import '../models/models.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';
import 'results_screen.dart';

/// Lists recently saved games from Firestore for the signed-in user, each on
/// a cream sheet with the tiles it took off the rack.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.firebaseService});

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late final FirebaseService _firebase =
      widget.firebaseService ?? FirebaseService();
  late Future<List<GameHistoryEntry>> _gamesFuture;

  @override
  void initState() {
    super.initState();
    _gamesFuture = _loadGames();
  }

  Future<List<GameHistoryEntry>> _loadGames() =>
      logFailure(_firebase.getRecentGames(), 'Loading history');

  Future<void> _reload() async {
    final future = _loadGames();
    setState(() {
      _gamesFuture = future;
    });
    await future.then((_) {}, onError: (Object _) {});
  }

  Future<void> _open(GameHistoryEntry game) async {
    // Attempts saved before the algorithm's solution was stored with them
    // look it up in the challenge, if it is still there.
    var algorithmAfter = game.algorithmAfterState;
    var firstMeld = game.firstMeld;
    final challengeId = game.challengeId;
    if (game.source == 'arena' &&
        algorithmAfter == null &&
        challengeId != null) {
      try {
        final challenge = await _firebase.getArenaChallenge(challengeId);
        algorithmAfter = challenge?.algorithmAfterState;
        firstMeld = firstMeld || (challenge?.firstMeld ?? false);
      } catch (_) {
        // The details still open, without the algorithm's board.
      }
      if (!mounted) return;
    }
    final target = game.algorithmScore;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ResultsScreen(
          beforeState: game.beforeState,
          // The saved move, as the page's single move.
          moves: [
            SolveMove(
              state: game.afterState,
              tilesUsedFromRack: game.tilesDropped,
              solutionSteps: game.solutionSteps,
            ),
          ],
          timedOut: game.timedOut,
          algorithmScore: target,
          challengeId: challengeId,
          algorithmAfterState: algorithmAfter,
          relativeScore: target == null
              ? null
              : ChallengeScoring.score(game.tilesDropped, target),
          firstMeld: firstMeld,
          readOnly: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TablePage(
      title: 'History',
      builder: (context, padding) => FutureBuilder<List<GameHistoryEntry>>(
        future: _gamesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return TableMessage(
              icon: Icons.cloud_off,
              text: UserMessages.historyLoadFailed,
              onRetry: _reload,
            );
          }

          final games = snapshot.data ?? [];
          if (games.isEmpty) {
            return RefreshIndicator(
              onRefresh: _reload,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: SizedBox(
                    height: constraints.maxHeight,
                    child: const TableMessage(
                      icon: Icons.history,
                      text: 'No games yet.\nPlay a game from the main '
                          'screen, then pull to refresh.',
                    ),
                  ),
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              itemCount: games.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _GameRow(
                key: ValueKey('game-${games[index].id}'),
                game: games[index],
                onTap: () => _open(games[index]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// How a saved game went, for its row's title and badge.
enum _Outcome { win, solved, beat, matched, under, challenge }

class _GameRow extends StatelessWidget {
  const _GameRow({super.key, required this.game, required this.onTap});

  final GameHistoryEntry game;
  final VoidCallback onTap;

  /// Shown before the rest are summed up as "+N".
  static const _maxTiles = 9;

  _Outcome get _outcome {
    if (game.source == 'arena') {
      final target = game.algorithmScore;
      if (target == null) return _Outcome.challenge;
      if (game.tilesDropped > target) return _Outcome.beat;
      if (game.tilesDropped == target) return _Outcome.matched;
      return _Outcome.under;
    }
    return game.afterState.isRackEmpty && game.tilesDropped > 0
        ? _Outcome.win
        : _Outcome.solved;
  }

  /// Rack tiles that ended up on the board, in rack order.
  List<Tile> get _placed {
    final kept = game.afterState.rack.map((tile) => tile.id).toSet();
    return game.beforeState.rack
        .where((tile) => !kept.contains(tile.id))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final outcome = _outcome;
    final (title, icon) = switch (outcome) {
      _Outcome.win => ('Win', Icons.emoji_events),
      _Outcome.solved => ('Solved', Icons.check_circle_outline),
      _Outcome.beat => ('Beat the algorithm', Icons.emoji_events),
      _Outcome.matched => ('Matched the algorithm', Icons.handshake_outlined),
      _Outcome.under => ('Challenge attempt', Icons.extension_outlined),
      _Outcome.challenge => ('Challenge', Icons.extension_outlined),
    };
    final golden = outcome == _Outcome.win || outcome == _Outcome.beat;
    final arena = game.source == 'arena';
    final placed = _placed;
    final dropped = game.tilesDropped;

    return TableSheet(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: golden ? TablePill.gold : TableColors.tan,
            child: Icon(icon, size: 22, color: TableColors.wood),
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
                      title,
                      style: const TextStyle(
                        color: TableColors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (arena && game.algorithmScore != null)
                      TablePill('Algorithm: ${game.algorithmScore}'),
                    if (game.firstMeld)
                      const TablePill('First meld', background: TablePill.gold),
                    // The solve hit its time limit: the saved move may not
                    // be the best one.
                    if (game.timedOut)
                      const TablePill(
                        'Solved with timeout',
                        key: ValueKey('timed-out-pill'),
                        icon: Icons.timer_off_outlined,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  formatGameTime(game.timestamp, DateTime.now()),
                  style:
                      const TextStyle(color: TableColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 8),
                if (placed.isEmpty)
                  const Text(
                    'No tiles placed',
                    style: TextStyle(
                      color: TableColors.muted,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else
                  Wrap(
                    key: const ValueKey('history-placed'),
                    spacing: 3,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final tile in placed.take(_maxTiles))
                        SizedBox(
                          width: 28,
                          height: 35,
                          child: FittedBox(
                            child: TileView(tile: tile, look: TileLook.flat),
                          ),
                        ),
                      if (placed.length > _maxTiles)
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            '+${placed.length - _maxTiles}',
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
          Column(
            children: [
              Text(
                '$dropped',
                style: const TextStyle(
                  color: TableColors.wood,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  height: 1,
                ),
              ),
              Text(
                dropped == 1 ? 'tile' : 'tiles',
                style: const TextStyle(color: TableColors.muted, fontSize: 12),
              ),
            ],
          ),
          const Icon(Icons.chevron_right, color: TableColors.dash),
        ],
      ),
    );
  }
}

/// "Today 14:03", "Yesterday 09:12", else "2026-12-01 14:03"; a game whose
/// server timestamp has not come back yet is "Just now".
@visibleForTesting
String formatGameTime(DateTime? value, DateTime now) {
  if (value == null) return 'Just now';
  final date = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  // Calendar days in UTC, so a daylight-saving change cannot shorten one.
  final local = now.toLocal();
  final today = DateTime.utc(local.year, local.month, local.day);
  final day = DateTime.utc(date.year, date.month, date.day);
  final daysAgo = today.difference(day).inDays;
  if (daysAgo == 0) return 'Today $time';
  if (daysAgo == 1) return 'Yesterday $time';
  return '${date.year}-${two(date.month)}-${two(date.day)} $time';
}
