import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/services/vision_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';

void main() {
  group('userMessageFor', () {
    test('a network error is the connection message', () {
      expect(userMessageFor(http.ClientException('Connection refused')),
          UserMessages.network);
      expect(userMessageFor(TimeoutException('slow')), UserMessages.network);
      expect(
        userMessageFor(FirebaseException(
            plugin: 'cloud_firestore', code: 'unavailable')),
        UserMessages.network,
      );
    });

    test('invalid JSON and anything unknown is the "our side" message', () {
      expect(userMessageFor(const FormatException('Unexpected character')),
          UserMessages.ourSide);
      expect(userMessageFor(StateError('boom')), UserMessages.ourSide);
      expect(userMessageFor(Exception('raw')), UserMessages.ourSide);
    });

    test('a Firestore exception never leaks its code or message', () {
      final error = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Missing or insufficient permissions.',
      );
      final text = userMessageFor(error);

      expect(text, UserMessages.ourSide);
      expect(text, isNot(contains('cloud_firestore')));
      expect(text, isNot(contains('permission')));
    });

    test('plain exceptions keep their own message', () {
      expect(userMessageFor(const SolverException('Sign in again.')),
          'Sign in again.');
      expect(userMessageFor(const VisionException('Too blurry.')),
          'Too blurry.');
      expect(
          userMessageFor(
              const UserFacingError('Display name cannot be empty.')),
          'Display name cannot be empty.');
    });
  });

  group('userMessageForStatus', () {
    test('a missing route and 5xx answers are the "our side" message', () {
      for (final status in [404, 500, 502, 503, 504]) {
        expect(userMessageForStatus(status), UserMessages.ourSide,
            reason: '$status');
      }
    });

    test('a request time-out is the connection message', () {
      expect(userMessageForStatus(408), UserMessages.network);
    });
  });

  group('plainServerReason', () {
    String shown(String? reason) => plainServerReason(reason, where: 'test');

    test('plain rule reasons are shown as they are', () {
      for (final reason in [
        'Tiles that were on the board cannot be removed.',
        'A tile appears more than once on the board.',
        'Set 2 is invalid: a set must contain at least 3 tiles (found 2).',
        'Set 1 is not a valid RUN: all non-Joker tiles must be the same '
            'color (found [RED, BLUE]).',
        'Set 3 is not a valid GROUP: colors must be strictly unique '
            '(duplicate BLACK).',
        'The first meld must be worth at least 30 points (this one is '
            'worth 24).',
        'Set 1 is not a valid RUN: Joker placement would require a tile '
            'with value 14, which is outside the valid range 1-13.',
        'Found 3 copies of RED 7; a Rummikub set has only 2.',
      ]) {
        expect(shown(reason), reason);
      }
    });

    test('the two reasons that name a tile id get a plain spelling', () {
      expect(
        shown('Tile id 3f2a9c1e-0b7d-4e5f-9a8b-1c2d3e4f5a6b appears more '
            'than once in the game state.'),
        UserMessages.duplicateTile,
      );
      expect(shown('Tile t9 is not part of this challenge.'),
          UserMessages.tileNotInChallenge);
    });

    test('ids are never shown', () {
      for (final reason in [
        'Tile 3f2a9c1e-0b7d-4e5f-9a8b-1c2d3e4f5a6b is invalid.',
        'Set 9f86d081884c7d65 is broken.',
        'Bad token a1b2c3d4e5f6g7h8i9j0 here.',
        'Challenge sol_RED:7,RED:8,RED:9|| not found.',
      ]) {
        expect(shown(reason), UserMessages.ourSide, reason: reason);
      }
    });

    test('URLs, hosts, ports and paths are never shown', () {
      for (final reason in [
        'See https://example.com/docs.',
        'Could not reach 127.0.0.1.',
        'Start the API on localhost first.',
        'Listening on :8000 only.',
        'No route /vision/workflow.',
        r'Missing C:\weights\best.pt.',
        'Error in main.py.',
      ]) {
        expect(shown(reason), UserMessages.ourSide, reason: reason);
      }
    });

    test('ALL_CAPS_NAMES and technical words are never shown', () {
      for (final reason in [
        'Tile recognition is not configured: set DETECTOR_WEIGHTS.',
        'rack_bottom_fraction must be between 0 and 1.',
        'Body is not valid JSON.',
        'The backend is down.',
        'Firestore said no.',
        'Traceback (most recent call last).',
      ]) {
        expect(shown(reason), UserMessages.ourSide, reason: reason);
      }
    });

    test('a missing reason is the "our side" message', () {
      expect(shown(null), UserMessages.ourSide);
      expect(shown('  '), UserMessages.ourSide);
    });
  });

  group('logging', () {
    late List<String> lines;
    late DebugPrintCallback original;

    setUp(() {
      lines = [];
      original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => lines.add('$message');
    });
    tearDown(() => debugPrint = original);

    test('an HTTP failure logs status, URL and a truncated body', () {
      final body = 'x ' * 2000;
      logHttpError(
        'Solve',
        'https://example.com/solve?key=secret',
        http.Response(body, 500),
      );

      final line = lines.single;
      expect(line, contains('HTTP 500'));
      expect(line, contains('https://example.com/solve'));
      expect(line, isNot(contains('secret')));
      expect(line.length, lessThan(700));
    });

    test('tokens and image data are never logged', () {
      final image = 'A' * 5000;
      logError('Upload',
          Exception('Authorization: Bearer eyJhbGciOi.payload.sig $image'));

      final line = lines.join('\n');
      expect(line, isNot(contains('eyJhbGciOi')));
      expect(line, isNot(contains('A' * 200)));
    });

    test('a logged failure is passed on unchanged', () async {
      final error = StateError('boom');
      await expectLater(
        logFailure<int>(Future.error(error), 'Loading'),
        throwsA(same(error)),
      );
      expect(lines.first, contains('Loading'));
    });
  });
}
