import 'package:flutter/material.dart';

import '../services/firebase_service.dart';

/// Ranks players by the tiles they dropped (`users.total_tiles_dropped`):
/// their solved turns plus their best result on each community challenge.
class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key, this.firebaseService});

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  late final FirebaseService _firebase =
      widget.firebaseService ?? FirebaseService();
  late Future<List<LeaderboardEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = _firebase.getLeaderboard();
  }

  Future<void> _reload() async {
    final future = _firebase.getLeaderboard();
    setState(() => _future = future);
    await future.catchError((Object _) => <LeaderboardEntry>[]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Leaderboard')),
      body: FutureBuilder<List<LeaderboardEntry>>(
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
                      'Could not load leaderboard.\n${snapshot.error}',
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

          final players = snapshot.data ?? [];
          if (players.isEmpty) {
            return const Center(
              child: Text('No tiles dropped yet.'),
            );
          }

          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: players.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final player = players[index];
                final rank = index + 1;
                return Card(
                  child: ListTile(
                    key: ValueKey('rank-$rank'),
                    leading: CircleAvatar(child: Text('$rank')),
                    title: Text(player.displayName),
                    trailing: Text(
                      '${player.totalTilesDropped} '
                      'tile${player.totalTilesDropped == 1 ? '' : 's'}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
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
