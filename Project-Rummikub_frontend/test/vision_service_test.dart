import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:rummikub_assistant/services/vision_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';

void main() {
  XFile fakeImage() => XFile.fromData(
        Uint8List(9000)..setAll(0, const [0xFF, 0xD8, 0xFF, 0xE0]),
        name: 'tile.jpg',
        mimeType: 'image/jpeg',
      );

  Map<String, dynamic> detectionPayload(String className) => {
        'outputs': [
          {
            'predictions': {
              'predictions': [
                {
                  'x': 10,
                  'y': 10,
                  'width': 20,
                  'height': 30,
                  'confidence': 0.9,
                  'class': className,
                },
              ],
            },
          },
        ],
      };

  const backendUrl = 'http://127.0.0.1:8000/vision/workflow';

  test('posts base64 JSON with no API key to the backend', () async {
    late http.Request captured;
    final service = VisionService(
      workflowUrl: backendUrl,
      httpClient: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode(detectionPayload('Red7')), 200);
      }),
    );

    final detections = await service.detectTiles(fakeImage());
    expect(detections, hasLength(1));
    expect(detections.first.color, 'RED');
    expect(detections.first.value, 7);
    expect(captured.url.toString(), backendUrl);
    expect(captured.headers['Content-Type'], 'application/json');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body.containsKey('api_key'), isFalse);
    expect(body['inputs']['image']['type'], 'base64');
    expect(body['inputs']['image']['value'], isNotEmpty);
  });

  test('retries server errors then throws instead of using mock tiles',
      () async {
    var calls = 0;
    final service = VisionService(
      workflowUrl: backendUrl,
      timeout: const Duration(seconds: 5),
      maxAttempts: 3,
      httpClient: MockClient((_) async {
        calls += 1;
        return http.Response('{"error":"unavailable"}', 500);
      }),
    );

    await expectLater(
      service.detectTiles(fakeImage()),
      throwsA(isA<VisionException>()),
    );
    expect(calls, 3);
  });

  test('recognition not configured is a plain message, not the server reason',
      () async {
    final service = VisionService(
      workflowUrl: backendUrl,
      maxAttempts: 1,
      httpClient: MockClient((_) async => http.Response(
            '{"detail":"Tile recognition is not configured: set CLS_WEIGHTS."}',
            503,
          )),
    );

    await expectLater(
      service.detectTiles(fakeImage()),
      throwsA(
        isA<VisionException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.message, 'message',
                UserMessages.recognitionUnavailable),
      ),
    );
  });

  test('Firebase HTML 200 (no vision route) is the "our side" message',
      () async {
    var calls = 0;
    final service = VisionService(
      workflowUrl: 'https://example.com/vision/workflow',
      maxAttempts: 3,
      httpClient: MockClient((_) async {
        calls += 1;
        return http.Response(
          '<!DOCTYPE html><html><body>flutter</body></html>',
          200,
          headers: const {'content-type': 'text/html; charset=utf-8'},
        );
      }),
    );

    await expectLater(
      service.detectTiles(fakeImage()),
      throwsA(
        isA<VisionException>()
            .having((e) => e.message, 'message', UserMessages.ourSide),
      ),
    );
    expect(calls, 1);
  });

  for (final (name, response, shown) in [
    ('a missing route', http.Response('{"detail":"Not Found"}', 404),
        UserMessages.ourSide),
    ('an answer that is not JSON', http.Response('not json', 200),
        UserMessages.ourSide),
    ('a 500', http.Response('{"detail":"Internal Server Error"}', 500),
        UserMessages.ourSide),
    ('a 413', http.Response('', 413), UserMessages.photoTooLarge),
  ]) {
    test('$name gives a plain message', () async {
      final service = VisionService(
        workflowUrl: backendUrl,
        maxAttempts: 1,
        httpClient: MockClient((_) async => response),
      );

      await expectLater(
        service.detectTiles(fakeImage()),
        throwsA(isA<VisionException>()
            .having((e) => e.message, 'message', shown)),
      );
    });
  }

  test('an unreachable server is the connection message', () async {
    final service = VisionService(
      workflowUrl: backendUrl,
      maxAttempts: 1,
      httpClient: MockClient(
          (_) async => throw http.ClientException('Connection refused')),
    );

    await expectLater(
      service.detectTiles(fakeImage()),
      throwsA(isA<VisionException>()
          .having((e) => e.message, 'message', UserMessages.network)),
    );
  });

  test('detections the app cannot use do not leak the parser text', () async {
    final service = VisionService(
      workflowUrl: backendUrl,
      maxAttempts: 1,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );

    await expectLater(
      service.detectTiles(fakeImage()),
      throwsA(isA<VisionException>()
          .having((e) => e.message, 'message', UserMessages.ourSide)),
    );
  });

  group('board and rack photos', () {
    final board = Uint8List(9000)..fillRange(4, 9000, 1);
    final rack = Uint8List(9000)..fillRange(4, 9000, 2);

    String payloadOf(http.Request request) =>
        (jsonDecode(request.body)['inputs']['image']['value']) as String;

    test('are uploaded at the same time, not one after the other', () async {
      final boardValue = base64Encode(board);
      final pending = <String, Completer<http.Response>>{};
      final service = VisionService(
        workflowUrl: backendUrl,
        httpClient: MockClient((request) {
          final done = Completer<http.Response>();
          pending[payloadOf(request) == boardValue ? 'board' : 'rack'] = done;
          return done.future;
        }),
      );

      final result = service.processBoardAndRackFromBytes(
          boardImage: board, rackImage: rack);
      await Future<void>.delayed(Duration.zero);

      // Both requests left before either answered.
      expect(pending.keys, unorderedEquals(['board', 'rack']));

      pending['rack']!.complete(
        http.Response(jsonEncode(detectionPayload('Blue7')), 200),
      );
      pending['board']!.complete(
        http.Response(jsonEncode(detectionPayload('Red3')), 200),
      );
      final state = await result;
      expect(state.rack.single.color, 'BLUE');
      expect(state.rack.single.value, 7);
      expect(state.board.single.tiles.single.color, 'RED');
    });

    test('a failure is reported without waiting for the other photo', () async {
      final rackStillRunning = Completer<http.Response>();
      final service = VisionService(
        workflowUrl: backendUrl,
        maxAttempts: 1,
        httpClient: MockClient((request) {
          return payloadOf(request) == base64Encode(board)
              ? Future.value(http.Response('{"error":"bad key"}', 401))
              : rackStillRunning.future;
        }),
      );

      await expectLater(
        service.processBoardAndRackFromBytes(
          boardImage: board,
          rackImage: rack,
        ),
        throwsA(
          isA<VisionException>().having(
            (e) => e.statusCode,
            'statusCode',
            401,
          ),
        ),
      );

      // The abandoned request finishing later must not surface anywhere.
      rackStillRunning.complete(http.Response('{}', 500));
      await Future<void>.delayed(Duration.zero);
    });
  });
}
