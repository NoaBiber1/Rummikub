import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import 'correction_screen.dart';

/// Lists the positions published from solved boards (`global_arena` in
/// Firestore). Picking one opens the correction screen as a puzzle; its
/// submit is scored in the app against the algorithm.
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
    setState(() => _future = future);
    await future.catchError((Object _) => <ArenaChallenge>[]);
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
    return Scaffold(
      appBar: AppBar(title: const Text('Community challenges')),
      body: FutureBuilder<List<ArenaChallenge>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Could not load challenges.\n${snapshot.error}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: _reload, child: const Text('Retry')),
                  ],
                ),
              ),
            );
          }

          final challenges = snapshot.data ?? [];
          if (challenges.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No community challenges yet.\n'
                  'Solve a board from Play to publish the position here.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: challenges.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final challenge = challenges[index];
                return Card(
                  child: ListTile(
                    key: ValueKey('challenge-${challenge.id}'),
                    title: Text('Challenge #${index + 1}'),
                    subtitle: Text(
                      'Algorithm placed ${challenge.algorithmScore}  ·  '
                      '${challenge.initialState.rackSize} on the rack'
                      '${challenge.firstMeld ? '  ·  first meld' : ''}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _play(challenge),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
