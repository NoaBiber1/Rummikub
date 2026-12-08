import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../logic/game_state_fingerprint.dart';
import '../models/json_map.dart';
import '../models/models.dart';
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

class LeaderboardEntry {
  const LeaderboardEntry({
    required this.uid,
    required this.displayName,
    required this.totalTilesDropped,
  });

  final String uid;
  final String displayName;
  final int totalTilesDropped;
}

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
    required this.totalTilesDropped,
  });

  final String uid;
  final String displayName;
  final int totalTilesDropped;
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
    if (user == null) return;

    final ref = _firestore.collection('users').doc(user.uid);
    final snapshot = await ref.get();
    if (snapshot.exists) return;

    await ref.set({
      'display_name': _defaultDisplayName(user),
      'total_tiles_dropped': 0,
    });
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
    await ensureCurrentUser();
    final snapshot = await _firestore.collection('users').doc(user.uid).get();
    final data = snapshot.data() ?? {};
    return UserProfile(
      uid: user.uid,
      displayName:
          (data['display_name'] as String?) ?? _defaultDisplayName(user),
      totalTilesDropped: (data['total_tiles_dropped'] as num?)?.toInt() ?? 0,
    );
  }

  /// The signed-in account's email, if it has one.
  String? get currentUserEmail => _auth.currentUser?.email;

  Future<void> signOut() => _auth.signOut();

  Future<void> updateDisplayName(String displayName) async {
    final user = _requireUser;
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      throw Exception('Display name cannot be empty.');
    }
    await _firestore.collection('users').doc(user.uid).set(
      {'display_name': trimmed},
      SetOptions(merge: true),
    );
    await user.updateDisplayName(trimmed);
  }

  /// Solver output: personal history, global arena puzzle, leaderboard.
  ///
  /// A move that places nothing is not published: it would be a challenge
  /// with nothing to do. A move found by a solve that [timedOut] is saved
  /// to history with that flag and is not published either. The leaderboard counts each position once per
  /// player, by its best solve, so solving the same position again adds
  /// nothing.
  Future<void> saveSolverSolution({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    List<SolutionStep> solutionSteps = const [],
    bool firstMeld = false,
    bool timedOut = false,
  }) async {
    final user = _requireUser;
    await ensureCurrentUser();

    await _writeHistory(
      userId: user.uid,
      beforeState: beforeState,
      afterState: afterState,
      tilesDropped: tilesDropped,
      source: 'solver',
      firstMeld: firstMeld,
      timedOut: timedOut,
      solutionSteps: solutionSteps,
    );
    // After a time-out the move may not be the best one, so its tile count
    // is not published as the score to beat (the backend's
    // `challenge_scoring.py` refuses a partial answer in the same way).
    if (tilesDropped > 0 && !timedOut) {
      try {
        await _publishSolverChallenge(
          beforeState: beforeState,
          afterState: afterState,
          tilesDropped: tilesDropped,
          firstMeld: firstMeld,
        );
      } on FirebaseException catch (error) {
        // The rules refuse to lower a published score (an old challenge
        // stored without its solution); the player's own save goes on.
        if (error.code != 'permission-denied') rethrow;
      }
    }

    // Also marks the position as seen: playing it as a challenge afterwards
    // is practice, since the player has seen the algorithm's answer.
    final position = _positionRef(user.uid, beforeState);
    final previousBest =
        ((await position.get()).data()?['solver_best'] as num?)?.toInt() ?? 0;
    await position.set(
      {
        'solver_best':
            tilesDropped > previousBest ? tilesDropped : previousBest,
        'updated_at': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    if (tilesDropped > previousBest) {
      await _addToLeaderboard(user.uid, tilesDropped - previousBest);
    }
  }

  /// Human arena attempt: history + `arena_attempts`. Does not publish a
  /// puzzle. Tiles dropped count toward the leaderboard once per challenge:
  /// only a new best for this challenge adds the difference, so replaying a
  /// challenge cannot farm points. A position the player solved with Solve
  /// (and so has seen the answer to) counts nothing.
  ///
  /// Returns whether the attempt could count toward the leaderboard (false for
  /// such a seen position).
  Future<bool> saveArenaAttempt({
    required String challengeId,
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    required int algorithmScore,
    GameState? algorithmAfterState,
    bool firstMeld = false,
  }) async {
    final user = _requireUser;
    await ensureCurrentUser();

    final seen = (await _positionRef(user.uid, beforeState).get()).exists;
    final previous = await _firestore
        .collection('arena_attempts')
        .where('user_id', isEqualTo: user.uid)
        .where('challenge_id', isEqualTo: challengeId)
        .get();
    var previousBest = 0;
    for (final doc in previous.docs) {
      final dropped = (doc.data()['tiles_dropped'] as num?)?.toInt() ?? 0;
      if (dropped > previousBest) previousBest = dropped;
    }

    await _writeHistory(
      userId: user.uid,
      beforeState: beforeState,
      afterState: afterState,
      tilesDropped: tilesDropped,
      source: 'arena',
      challengeId: challengeId,
      algorithmScore: algorithmScore,
      algorithmAfterState: algorithmAfterState,
      firstMeld: firstMeld,
    );

    await _firestore.collection('arena_attempts').add({
      'challenge_id': challengeId,
      'user_id': user.uid,
      'timestamp': FieldValue.serverTimestamp(),
      'tiles_dropped': tilesDropped,
      'algorithm_score': algorithmScore,
      'beat_algorithm': tilesDropped > algorithmScore,
      'matched_algorithm': tilesDropped >= algorithmScore,
      'practice': seen,
      'before_state': beforeState.toJson(),
      'after_state': afterState.toJson(),
    });

    if (!seen && tilesDropped > previousBest) {
      await _addToLeaderboard(user.uid, tilesDropped - previousBest);
    }
    return !seen;
  }

  DocumentReference<Map<String, dynamic>> _positionRef(
    String uid,
    GameState state,
  ) =>
      _firestore
          .collection('users')
          .doc(uid)
          .collection('positions')
          .doc(GameStateFingerprint.positionId(state));

  Future<void> _addToLeaderboard(String uid, int tiles) =>
      _firestore.collection('users').doc(uid).set(
        {'total_tiles_dropped': FieldValue.increment(tiles)},
        SetOptions(merge: true),
      );

  Future<void> _writeHistory({
    required String userId,
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    required String source,
    String? challengeId,
    int? algorithmScore,
    GameState? algorithmAfterState,
    bool firstMeld = false,
    bool timedOut = false,
    List<SolutionStep> solutionSteps = const [],
  }) async {
    await _firestore.collection('games_history').add({
      ...historyRecord(
        userId: userId,
        beforeState: beforeState,
        afterState: afterState,
        tilesDropped: tilesDropped,
        source: source,
        challengeId: challengeId,
        algorithmScore: algorithmScore,
        algorithmAfterState: algorithmAfterState,
        firstMeld: firstMeld,
        timedOut: timedOut,
        solutionSteps: solutionSteps,
      ),
      'timestamp': FieldValue.serverTimestamp(),
    });
  }

  /// The fields of one `games_history` record, without the server timestamp.
  /// Optional fields are written only when they say something, so a record
  /// without `first_meld` or `timed_out` means false.
  @visibleForTesting
  static Map<String, dynamic> historyRecord({
    required String userId,
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    required String source,
    String? challengeId,
    int? algorithmScore,
    GameState? algorithmAfterState,
    bool firstMeld = false,
    bool timedOut = false,
    List<SolutionStep> solutionSteps = const [],
  }) =>
      {
        'user_id': userId,
        'tiles_dropped': tilesDropped,
        'before_state': beforeState.toJson(),
        'after_state': afterState.toJson(),
        'source': source,
        if (challengeId != null) 'challenge_id': challengeId,
        if (algorithmScore != null) 'algorithm_score': algorithmScore,
        if (algorithmAfterState != null)
          'algorithm_after_state': algorithmAfterState.toJson(),
        if (firstMeld) 'first_meld': true,
        if (timedOut) 'timed_out': true,
        if (solutionSteps.isNotEmpty)
          'solution_steps': [for (final step in solutionSteps) step.toJson()],
      };

  Future<void> _publishSolverChallenge({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    required bool firstMeld,
  }) async {
    final id =
        GameStateFingerprint.challengeId(beforeState, firstMeld: firstMeld);
    final ref = _firestore.collection('global_arena').doc(id);
    final existing = await ref.get();
    final data = existing.data();
    final previousScore = (data?['algorithm_score'] as num?)?.toInt() ?? -1;
    // A better solution is already published: keep it, with the position as
    // it was stored (its tile ids are the ones its solution uses).
    if (previousScore > tilesDropped &&
        data?['algorithm_after_state'] != null) {
      return;
    }

    await ref.set(
      {
        'title': _solverChallengeTitle(beforeState, tilesDropped),
        'initial_state': beforeState.toJson(),
        'algorithm_score': tilesDropped,
        'algorithm_after_state': afterState.toJson(),
        'source': 'solver',
        if (firstMeld) 'first_meld': true,
        'fingerprint': GameStateFingerprint.canonical(beforeState),
        'updated_at': FieldValue.serverTimestamp(),
        if (!existing.exists) 'created_at': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  String _solverChallengeTitle(GameState beforeState, int tilesDropped) {
    return 'Solver: ${beforeState.numberOfSets} sets, '
        '${beforeState.rackSize} rack → $tilesDropped';
  }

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

  Future<List<LeaderboardEntry>> getLeaderboard() async {
    final snapshot = await _firestore
        .collection('users')
        .orderBy('total_tiles_dropped', descending: true)
        .limit(10)
        .get();

    return snapshot.docs.map((doc) {
      final data = doc.data();
      return LeaderboardEntry(
        uid: doc.id,
        displayName: (data['display_name'] as String?) ?? doc.id,
        totalTilesDropped: (data['total_tiles_dropped'] as num?)?.toInt() ?? 0,
      );
    }).toList();
  }

  /// Where the signed-in player stands, also outside the top 10; null when
  /// signed out or before their `users` doc exists.
  Future<LeaderboardStanding?> getMyStanding() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    final users = _firestore.collection('users');
    final data = (await users.doc(user.uid).get()).data();
    if (data == null) return null;
    final total = (data['total_tiles_dropped'] as num?)?.toInt() ?? 0;
    final ahead = await users
        .where('total_tiles_dropped', isGreaterThan: total)
        .count()
        .get();
    return LeaderboardStanding(
      entry: LeaderboardEntry(
        uid: user.uid,
        displayName: (data['display_name'] as String?) ?? user.uid,
        totalTilesDropped: total,
      ),
      rank: (ahead.count ?? 0) + 1,
    );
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
