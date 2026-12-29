import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../logic/set_validator.dart' show SetValidator;
import '../models/models.dart' show GameState;

/// Every error text the player can see, in one place. Screens never build
/// error text from an exception: they call [userMessageFor], and the
/// technical detail goes to the debug log ([logError]) only.
class UserMessages {
  UserMessages._();

  /// No connection, a time-out, or the server could not be reached.
  static const network =
      "Can't reach the server. Check your connection and try again.";

  /// Anything else that went wrong on the server side.
  static const ourSide =
      'Something went wrong on our side. Try again in a moment.';

  static const saveFailed =
      "Couldn't save this game. It will still show here, but not in your history.";

  static const historyLoadFailed =
      "Couldn't load your history. Try again in a moment.";
  static const challengesLoadFailed =
      "Couldn't load the challenges. Try again in a moment.";
  static const leaderboardLoadFailed =
      "Couldn't load the leaderboard. Try again in a moment.";

  static const challengeGone = 'This challenge is no longer available.';

  static const recognitionUnavailable =
      'Tile recognition is unavailable right now. Enter the tiles manually.';
  static const photoTooLarge =
      'This photo is too large. Try a closer shot or a smaller image.';

  static const duplicateTile =
      'A tile appears twice. Check the tiles and try again.';
  static const tileNotInChallenge = 'A tile is not part of this challenge.';

  /// What keeps [state] from being solved (or submitted), a line for each
  /// thing to fix; empty when it is ready. Tiles there are too many of are
  /// not in it: the screen points at one instead.
  static List<String> problemsWith(GameState state) {
    final sets = state.board.where((set) => set.isInvalid).length;
    return [
      if (sets == 1)
        "The set outlined in red isn't a run or a group."
      else if (sets > 1)
        "The $sets sets outlined in red aren't runs or groups."
      else if (!SetValidator.isBoardValid(state.board))
        "One of the sets isn't a run or a group.",
      if (SetValidator.tileCountConflicts(state).isEmpty &&
          !SetValidator.validateTileCounts(state).$1)
        "One of the tiles isn't a Rummikub tile.",
    ];
  }
}

/// An exception whose [message] is already plain text for the player.
abstract interface class UserFacingException implements Exception {
  String get message;
}

/// A plain error raised by the app itself (for example a form check).
class UserFacingError implements UserFacingException {
  const UserFacingError(this.message);

  @override
  final String message;

  @override
  String toString() => message;
}

const _networkFirebaseCodes = {
  'unavailable',
  'network-request-failed',
  'deadline-exceeded',
};

/// The plain message for [error]. Never contains the exception's own text,
/// unless the exception is a [UserFacingException].
String userMessageFor(Object error) {
  if (error is UserFacingException) return error.message;
  if (error is TimeoutException || error is http.ClientException) {
    return UserMessages.network;
  }
  if (error is FirebaseException &&
      _networkFirebaseCodes.contains(error.code)) {
    return UserMessages.network;
  }
  return UserMessages.ourSide;
}

/// The plain message for an HTTP answer the app has no specific text for.
String userMessageForStatus(int statusCode) =>
    statusCode == 408 ? UserMessages.network : UserMessages.ourSide;

/// A reason the server gave (a 400's `detail`), if it is safe to show.
///
/// The two reasons that name a tile id get a plain spelling. Any other text
/// that looks technical ([looksTechnical]) becomes [UserMessages.ourSide];
/// the original is logged.
String plainServerReason(String? reason, {required String where}) {
  if (reason == null || reason.trim().isEmpty) return UserMessages.ourSide;
  final text = reason.trim();
  String? plain;
  if (RegExp(r'^Tile id \S+ appears more than once').hasMatch(text)) {
    plain = UserMessages.duplicateTile;
  } else if (RegExp(r'^Tile \S+ is not part of this challenge').hasMatch(text)) {
    plain = UserMessages.tileNotInChallenge;
  } else if (looksTechnical(text)) {
    plain = UserMessages.ourSide;
  }
  if (plain == null) return text;
  debugPrint('[error] $where: server reason not shown: ${_sanitize(text)}');
  return plain;
}

final _technicalPatterns = [
  // A uuid, a long hex string, or a long token of letters and digits.
  RegExp(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
      caseSensitive: false),
  RegExp(r'\b[0-9a-f]{12,}\b', caseSensitive: false),
  RegExp(r'\b(?=[A-Za-z_-]*\d)(?=[\d_-]*[A-Za-z])[A-Za-z0-9_-]{16,}\b'),
  // ALL_CAPS_NAME, snake_case, and position ids (`sol_RED:7,...`).
  RegExp(r'\b[A-Za-z0-9]+_[A-Za-z0-9_]+\b'),
  RegExp(r'\b[A-Z]+:\d'),
  // A URL, a host or port, a path, a source file.
  RegExp(r'[a-z][a-z0-9+.-]*://|\bwww\.', caseSensitive: false),
  RegExp(r'\blocalhost\b|\b\d{1,3}(\.\d{1,3}){3}\b|:\d{2,5}\b'),
  RegExp(r'''(^|[\s("'])/[\w.-]+'''),
  RegExp(r'[A-Za-z]:\\|\\\w'),
  RegExp(r'\b\w+\.(py|dart|js|json|html)\b'),
  // Words a player has no use for.
  RegExp(
    r'\b(json|backend|firestore|firebase|traceback|exception|stack ?trace|'
    r'http|api|uid|token|null)\b',
    caseSensitive: false,
  ),
];

/// Whether [text] looks like it was written for developers: an id, a URL, a
/// path, an ALL_CAPS_NAME or technical vocabulary.
bool looksTechnical(String text) =>
    _technicalPatterns.any((pattern) => pattern.hasMatch(text));

const _maxLogText = 500;

/// Logs a caught error for developers. Never shown to the player.
void logError(String where, Object error, [StackTrace? stack]) {
  debugPrint('[error] $where: ${error.runtimeType}: ${_sanitize('$error')}');
  if (stack != null) debugPrint('$stack');
}

/// Logs an HTTP answer the app could not use: status code, URL and the start
/// of the body. Headers (with the ID token) and request bodies (photos) are
/// never logged.
void logHttpError(String where, String url, http.Response response) {
  debugPrint('[error] $where: HTTP ${response.statusCode} from '
      '${_stripQuery(url)}: ${_sanitize(response.body)}');
}

/// [future], with its failure logged under [where]. The failure itself is
/// passed on unchanged.
Future<T> logFailure<T>(Future<T> future, String where) {
  return future.catchError((Object error, StackTrace stack) {
    logError(where, error, stack);
    Error.throwWithStackTrace(error, stack);
  });
}

String _stripQuery(String url) {
  final index = url.indexOf('?');
  return index < 0 ? url : url.substring(0, index);
}

/// Truncates [text] and blanks out anything that could be a token or image.
String _sanitize(String text) {
  var safe = text
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer <hidden>')
      .replaceAll(RegExp(r'[A-Za-z0-9+/=_-]{200,}'), '<data>');
  if (safe.length > _maxLogText) {
    safe = '${safe.substring(0, _maxLogText)}… (${text.length} chars)';
  }
  return safe;
}
