import 'package:flutter/material.dart';

import '../logic/challenge_scoring.dart';
import '../logic/plural.dart';
import '../models/models.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';
import 'results_screen.dart';

/// Lists recently saved games from Firestore for the signed-in user: when each
/// was played, how many tiles it took off the rack, and a trophy for a win.
/// The rest is on the game's details page.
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

class _GameRow extends StatelessWidget {
  const _GameRow({super.key, required this.game, required this.onTap});

  final GameHistoryEntry game;
  final VoidCallback onTap;

  /// The rack was emptied, or a challenge's algorithm was beaten.
  bool get _won {
    if (game.source == 'arena') {
      final target = game.algorithmScore;
      return target != null && game.tilesDropped > target;
    }
    return game.afterState.isRackEmpty && game.tilesDropped > 0;
  }

  @override
  Widget build(BuildContext context) {
    final (day, time) = formatGameTime(game.timestamp, DateTime.now());
    return TableSheet(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                text: day,
                children: [
                  if (time != null)
                    TextSpan(
                      text: '  $time',
                      style: const TextStyle(
                        color: TableColors.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
              style: const TextStyle(
                color: TableColors.ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (_won) ...[
            const Icon(
              Icons.emoji_events,
              key: ValueKey('history-win'),
              size: 22,
              color: Color(0xFFD4A017),
              semanticLabel: 'Win',
            ),
            const SizedBox(width: 10),
          ],
          Text(
            countOf(game.tilesDropped, 'tile'),
            style: const TextStyle(
              color: TableColors.wood,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const Icon(Icons.chevron_right, color: TableColors.dash),
        ],
      ),
    );
  }
}

/// The day of a game and, while it is recent, its time: "Today" and "14:03",
/// "Yesterday" and "09:12", then only "Dec 1", with the year once it is not
/// this one. A game whose server timestamp has not come back yet is
/// "Just now".
@visibleForTesting
(String day, String? time) formatGameTime(DateTime? value, DateTime now) {
  if (value == null) return ('Just now', null);
  final date = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  // Calendar days in UTC, so a daylight-saving change cannot shorten one.
  final local = now.toLocal();
  final today = DateTime.utc(local.year, local.month, local.day);
  final day = DateTime.utc(date.year, date.month, date.day);
  final daysAgo = today.difference(day).inDays;
  if (daysAgo == 0) return ('Today', time);
  if (daysAgo == 1) return ('Yesterday', time);
  final short = '${_months[date.month - 1]} ${date.day}';
  return (date.year == local.year ? short : '$short, ${date.year}', null);
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
