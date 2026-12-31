import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/json_map.dart';
import '../models/models.dart';
import '../utils/user_messages.dart';
import 'vision_parser.dart';

class GameHistoryEntry {
  const GameHistoryEntry({
    required this.id,
    required this.userId,
    required this.tilesDropped,
    required this.beforeState,
    required this.afterState,
    this.timestamp,
    this.source = 'solver',
    this.challengeId,
    this.algorithmScore,
    this.algorithmAfterState,
    this.firstMeld = false,
    this.timedOut = false,
    this.solutionSteps = const [],
  });

  final String id;
  final String userId;
  final int tilesDropped;
  final GameState beforeState;
  final GameState afterState;
  final DateTime? timestamp;

  /// `solver` = system move, `arena` = human challenge attempt.
  final String source;
  final String? challengeId;
  final int? algorithmScore;

  /// The challenge's algorithm solution, stored with attempts saved since
  /// 2026-12-03; null for older attempts and for solver games.
  final GameState? algorithmAfterState;

  /// Solved, or played, under the 30-point first-meld rule.
  final bool firstMeld;

  /// The solve that produced this game stopped at its time limit, so the
  /// saved move may not be the best one. Stored as `timed_out` since
  /// 2026-12-08; records without the field were not timed out.
  final bool timedOut;

  /// The solver's walkthrough; empty for games saved before steps were
  /// stored and for challenge attempts.
  final List<SolutionStep> solutionSteps;
}

/// How a vision correction went, saved with `vision_corrections` for the
/// correction-time evaluation.
class CorrectionStats {
  const CorrectionStats({
    required this.durationMs,
    required this.edits,
    required this.tilesDetected,
    required this.tilesChanged,
  });

  final int durationMs;

  /// Edit count per kind (`edit`, `delete`, `add`, `move`, ...).
  final Map<String, int> edits;
  final int tilesDetected;
  final int tilesChanged;
}

/// A leaderboard row. Players are ranked by [tilesBeatingAlgorithm]: the
/// tiles they placed in challenges where they beat the algorithm (written by
/// the server, `score_records.py`).
class LeaderboardEntry {
  const LeaderboardEntry({
    required this.uid,
    required this.displayName,
    required this.tilesBeatingAlgorithm,
    this.challengesBeaten = 0,
    this.challengesMatched = 0,
  });

  factory LeaderboardEntry.fromUserDoc(String uid, Map<String, dynamic> data) =>
      LeaderboardEntry(
        uid: uid,
        displayName: (data['display_name'] as String?) ?? uid,
        tilesBeatingAlgorithm: _count(data['tiles_beating_algorithm']),
        challengesBeaten: _count(data['challenges_beaten']),
        challengesMatched: _count(data['challenges_matched']),
      );

  final String uid;
  final String displayName;
  final int tilesBeatingAlgorithm;

  /// Challenges where the player placed more tiles than the algorithm.
  final int challengesBeaten;

  /// Challenges where the player placed as many tiles as the algorithm.
  final int challengesMatched;
}

int _count(Object? value) => (value as num?)?.toInt() ?? 0;

/// The signed-in player's leaderboard row and rank: 1 + the players with
/// more tiles, so tied players share a rank.
class LeaderboardStanding {
  const LeaderboardStanding({required this.entry, required this.rank});

  final LeaderboardEntry entry;
  final int rank;
}

class UserProfile {
  const UserProfile({
    required this.uid,
    required this.displayName,
    required this.tilesBeatingAlgorithm,
  });

  final String uid;
  final String displayName;

  /// The player's leaderboard total (see [LeaderboardEntry]).
  final int tilesBeatingAlgorithm;
}

/// Firestore client aligned with architecture collections.
class FirebaseService {
  FirebaseService({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _firestoreOverride = firestore,
        _authOverride = auth;

  // Resolved on first use, so building a screen that holds a FirebaseService
  // never touches Firebase (and widget tests can run without it).
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;

  User get _requireUser {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in.');
    }
    return user;
  }

  Future<void> ensureCurrentUser() async {
    final user = _auth.currentUser;
    if (user != null) await _ensuredUserDoc(user);
  }

  /// The `users` doc of [user], created at 0 the first time. One read, so a
  /// slow phone connection is waited for once.
  Future<Map<String, dynamic>> _ensuredUserDoc(User user) async {
    final ref = _firestore.collection('users').doc(user.uid);
    final data = (await ref.get()).data();
    if (data != null) return data;

    final created = {
      'display_name': _defaultDisplayName(user),
      'total_tiles_dropped': 0,
    };
    await ref.set(created);
    return created;
  }

  String _defaultDisplayName(User user) {
    final named = user.displayName;
    if (named != null && named.trim().isNotEmpty) return named.trim();
    final email = user.email;
    if (email != null && email.contains('@')) {
      return email.split('@').first;
    }
    return 'Player';
  }

  Future<UserProfile?> getCurrentUserProfile() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final data = await _ensuredUserDoc(user);
    return UserProfile(
      uid: user.uid,
      displayName:
          (data['display_name'] as String?) ?? _defaultDisplayName(user),
      tilesBeatingAlgorithm: _count(data['tiles_beating_algorithm']),
    );
  }

  /// The signed-in account's email, if it has one.
  String? get currentUserEmail => _auth.currentUser?.email;

  Future<void> signOut() => _auth.signOut();

  Future<void> updateDisplayName(String displayName) async {
    final user = _requireUser;
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      throw const UserFacingError('Display name cannot be empty.');
    }
    await _firestore.collection('users').doc(user.uid).set(
      {'display_name': trimmed},
      SetOptions(merge: true),
    );
    await user.updateDisplayName(trimmed);
  }

  // Scores are not written here: /solve (record: true) and /arena/submit
  // check each move on the server and write history, challenges, attempts
  // and the leaderboard with admin credentials (firestore.rules denies
  // those writes to the app). A solve that timed out is saved and published
  // like any other; only its history entry has `timed_out: true`
  // (`score_records.record_solve`).

  /// Stores a human correction of vision output for later model training,
  /// with the raw detections (box, label, scores and the tile id each became,
  /// matching the ids in both states) and how long the correction took.
  /// No identifying user fields (academic requirement).
  Future<void> saveVisionCorrection({
    required GameState visionOutput,
    required GameState userCorrectedOutput,
    CorrectionStats? stats,
    List<TileDetection> boardDetections = const [],
    List<TileDetection> rackDetections = const [],
  }) async {
    await _firestore.collection('vision_corrections').add({
      'vision_output': visionOutput.toJson(),
      'user_corrected_output': userCorrectedOutput.toJson(),
      'timestamp': FieldValue.serverTimestamp(),
      if (stats != null) ...{
        'duration_ms': stats.durationMs,
        'edits': stats.edits,
        'edit_count': stats.edits.values.fold<int>(0, (a, b) => a + b),
        'tiles_detected': stats.tilesDetected,
        'tiles_changed': stats.tilesChanged,
      },
      'detections': {
        'board': [for (final d in boardDetections) _detectionJson(d)],
        'rack': [for (final d in rackDetections) _detectionJson(d)],
      },
    });
  }

  static Map<String, dynamic> _detectionJson(TileDetection d) => {
        'tile_id': d.id,
        'x': d.x,
        'y': d.y,
        'width': d.width,
        'height': d.height,
        'color': d.color,
        'value': d.value,
        'confidence': d.confidence,
        if (d.classConfidence != null) 'class_confidence': d.classConfidence,
      };

  /// The top 10 by tiles placed in games that beat the algorithm. Players
  /// who have no Arena result yet have no such field and are not listed.
  Future<List<LeaderboardEntry>> getLeaderboard() async {
    final snapshot = await _firestore
        .collection('users')
        .orderBy('tiles_beating_algorithm', descending: true)
        .limit(10)
        .get();

    return [
      for (final doc in snapshot.docs)
        LeaderboardEntry.fromUserDoc(doc.id, doc.data()),
    ];
  }

  /// Where the signed-in player stands, also outside the top 10; null when
  /// signed out or before their `users` doc exists.
  Future<LeaderboardStanding?> getMyStanding() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final users = _firestore.collection('users');
    final data = (await users.doc(user.uid).get()).data();
    if (data == null) return null;
    final entry = LeaderboardEntry.fromUserDoc(user.uid, data);
    final ahead = await users
        .where('tiles_beating_algorithm',
            isGreaterThan: entry.tilesBeatingAlgorithm)
        .count()
        .get();
    return LeaderboardStanding(entry: entry, rank: (ahead.count ?? 0) + 1);
  }

  Future<List<GameHistoryEntry>> getRecentGames({int limit = 20}) async {
    final user = _requireUser;
    final snapshot = await _firestore
        .collection('games_history')
        .where('user_id', isEqualTo: user.uid)
        .get();

    final games = snapshot.docs.map(_historyFromDoc).toList();
    games.sort((a, b) {
      final aTime = a.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });
    return games.take(limit).toList();
  }

  GameHistoryEntry _historyFromDoc(
          QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
      historyEntryFromData(doc.id, doc.data());

  /// Reads one `games_history` record. Fields added over time (`first_meld`,
  /// `timed_out`, `solution_steps`, ...) may be missing from older records.
  @visibleForTesting
  static GameHistoryEntry historyEntryFromData(
    String id,
    Map<String, dynamic> data,
  ) {
    final timestamp = data['timestamp'];
    return GameHistoryEntry(
      id: id,
      userId: data['user_id'] as String? ?? '',
      tilesDropped: (data['tiles_dropped'] as num?)?.toInt() ?? 0,
      beforeState: GameState.fromJson(asStringKeyedMap(data['before_state'])),
      afterState: GameState.fromJson(asStringKeyedMap(data['after_state'])),
      timestamp: timestamp is Timestamp ? timestamp.toDate() : null,
      source: data['source'] as String? ?? 'solver',
      challengeId: data['challenge_id'] as String?,
      algorithmScore: (data['algorithm_score'] as num?)?.toInt(),
      algorithmAfterState: data['algorithm_after_state'] is Map
          ? GameState.fromJson(asStringKeyedMap(data['algorithm_after_state']))
          : null,
      firstMeld: data['first_meld'] == true,
      // Missing in every record saved before 2026-12-08: not timed out.
      timedOut: data['timed_out'] == true,
      solutionSteps: _stepsFromJson(data['solution_steps']),
    );
  }

  static List<SolutionStep> _stepsFromJson(Object? raw) {
    if (raw is! List) return const [];
    try {
      return [
        for (final step in raw) SolutionStep.fromJson(asStringKeyedMap(step)),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Solver-published challenges, the hardest (most tiles the algorithm
  /// dropped) first. Read-only: entries without a solver solution, and those
  /// where the algorithm placed nothing (nothing to play), are skipped.
  Future<List<ArenaChallenge>> getArenaChallenges() async {
    final snapshot = await _firestore.collection('global_arena').get();
    final challenges = snapshot.docs
        .map((doc) => ArenaChallenge.fromFirestore(doc.id, doc.data()))
        .where(isPlayableChallenge)
        .toList();
    challenges.sort((a, b) => b.algorithmScore.compareTo(a.algorithmScore));
    return challenges;
  }

  /// The signed-in player's best attempt per challenge id (rack tiles
  /// placed), for the marks on the challenge list; empty when signed out.
  Future<Map<String, int>> getMyBestAttempts() async {
    final user = _auth.currentUser;
    if (user == null) return const {};
    final snapshot = await _firestore
        .collection('arena_attempts')
        .where('user_id', isEqualTo: user.uid)
        .get();
    final best = <String, int>{};
    for (final doc in snapshot.docs) {
      final data = doc.data();
      final id = data['challenge_id'];
      final dropped = (data['tiles_dropped'] as num?)?.toInt();
      if (id is! String || dropped == null) continue;
      if (dropped > (best[id] ?? -1)) best[id] = dropped;
    }
    return best;
  }

  /// One challenge by id, for the details of an old attempt; null if it is
  /// gone or cannot be read.
  Future<ArenaChallenge?> getArenaChallenge(String id) async {
    final data =
        (await _firestore.collection('global_arena').doc(id).get()).data();
    return data == null ? null : ArenaChallenge.fromFirestore(id, data);
  }

  static bool isPlayableChallenge(ArenaChallenge challenge) {
    return challenge.source == 'solver' &&
        challenge.algorithmAfterState != null &&
        challenge.algorithmScore > 0;
  }
}
