import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/sample_challenge.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../utils/user_messages.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';
import 'correction_screen.dart';

/// Lists the positions published from solved boards (`global_arena` in
/// Firestore) as a plain list: the challenge's number, how many tiles the
/// algorithm placed, and whether the player matched or beat it. Picking one
/// opens the correction screen as a puzzle; its submit is scored in the app
/// against the algorithm.
class CommunityChallengeScreen extends StatefulWidget {
  const CommunityChallengeScreen({
    super.key,
    this.firebaseService,
    this.withSample = sampleChallengeOn,
  });

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  /// Test seam for [sampleChallengeOn].
  final bool withSample;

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

  Future<List<ArenaChallenge>> _loadChallenges() async {
    final loading =
        logFailure(_firebase.getArenaChallenges(), 'Loading challenges');
    if (!widget.withSample) return loading;
    // It can be played without the others too.
    return [
      sampleChallenge(),
      ...await loading.catchError((Object _) => <ArenaChallenge>[]),
    ];
  }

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

  Future<void> _play(ArenaChallenge challenge, int? number) async {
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
    if (challenge.id != sampleChallengeId) await _loadBest();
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
                if (index == 0) return const _Intro();
                final challenge = challenges[index - 1];
                final number = challenge.id == sampleChallengeId
                    ? null
                    : index - (widget.withSample ? 1 : 0);
                return _ChallengeRow(
                  key: ValueKey('challenge-${challenge.id}'),
                  number: number,
                  challenge: challenge,
                  best: _best[challenge.id],
                  onTap: () => _play(challenge, number),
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
    return const TableSheet(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Text(
        'Place at least as many rack tiles as the algorithm did.',
        style: TextStyle(color: TableColors.ink, fontSize: 14),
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

  /// Null for the sample.
  final int? number;
  final ArenaChallenge challenge;
  final VoidCallback onTap;

  /// The player's best attempt so far; null if not played yet.
  final int? best;

  @override
  Widget build(BuildContext context) {
    final target = challenge.algorithmScore;
    final best = this.best;
    final beaten = best != null && best > target;
    final matched = best != null && best == target && best > 0;

    return TableSheet(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  number == null ? challenge.title : 'Challenge #$number',
                  style: const TextStyle(
                    color: TableColors.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (challenge.firstMeld) const TablePill('First meld'),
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
                    icon: Icons.check,
                    background: TablePill.gold,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '$target to match',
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
