import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../config/vision_config.dart';
import '../models/models.dart';
import 'auth_token.dart';
import 'roboflow_debug_dump.dart';
import 'vision_image.dart';
import 'vision_parser.dart';

/// User-visible failure from the vision client.
class VisionException implements Exception {
  const VisionException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// The two photos of a turn.
enum VisionPhoto { table, rack }

/// Sends photos to the backend's `/vision/workflow` (local detector plus
/// classifier) over REST and maps the detections to tiles.
class VisionService {
  VisionService({
    http.Client? httpClient,
    String? workflowUrl,
    double? confidenceCutoff,
    this.timeout = const Duration(seconds: 60),
    this.maxAttempts = 3,
    IdTokenProvider? idToken,
  })  : _idToken = idToken ?? currentIdToken,
        _client = httpClient ?? http.Client(),
        _workflowUrl = workflowUrl ?? VisionConfig.url,
        _confidenceCutoff = confidenceCutoff ?? VisionConfig.confidenceCutoff;

  final IdTokenProvider _idToken;
  final http.Client _client;
  final String _workflowUrl;
  final double _confidenceCutoff;
  final Duration timeout;
  final int maxAttempts;

  final List<String> lastSummaries = [];
  RoboflowDebugDump? lastDump;

  /// Runs the workflow on [boardImage] and [rackImage], then builds a [GameState].
  Future<GameState> processBoardAndRack({
    required XFile boardImage,
    required XFile rackImage,
  }) async {
    return processBoardAndRackFromBytes(
      boardImage: await boardImage.readAsBytes(),
      rackImage: await rackImage.readAsBytes(),
    );
  }

  /// [onPhotoRead] is called with [VisionPhoto.table] or [VisionPhoto.rack]
  /// as each photo comes back, so the screen can show progress.
  Future<GameState> processBoardAndRackFromBytes({
    required Uint8List boardImage,
    required Uint8List rackImage,
    void Function(VisionPhoto photo)? onPhotoRead,
  }) async {
    lastSummaries.clear();
    Future<dynamic> read(Uint8List bytes, VisionPhoto photo) async {
      final response = await runWorkflow(bytes);
      onPhotoRead?.call(photo);
      return response;
    }

    // The photos are independent, so both uploads and both inferences
    // overlap: wall time is the slower photo, not the sum. eagerError reports
    // the first failure at once instead of waiting out the other retries.
    final raw = await Future.wait<dynamic>(
      [read(boardImage, VisionPhoto.table), read(rackImage, VisionPhoto.rack)],
      eagerError: true,
    );
    final boardRaw = raw[0];
    final rackRaw = raw[1];
    final List<TileDetection> boardAll;
    final List<TileDetection> rackAll;
    final int tableRawCount;
    try {
      boardAll = VisionParser.detectionsFromResponse(
        boardRaw,
        confidenceCutoff: _confidenceCutoff,
      );
      tableRawCount = VisionParser.lastRawCount;
      rackAll = VisionParser.detectionsFromResponse(
        rackRaw,
        confidenceCutoff: _confidenceCutoff,
      );
    } on FormatException catch (error) {
      throw VisionException(error.message);
    }
    // The dump references the photos instead of copying them: the bytes that
    // were sent exist once, in the capture screen.
    lastDump = RoboflowDebugDump(
      tableJpeg: boardImage,
      rackJpeg: rackImage,
      tableJson: workflowJsonForExport(boardRaw),
      rackJson: workflowJsonForExport(rackRaw),
      unfilteredSummary:
          'table raw=$tableRawCount kept=${boardAll.length} ${_fmt(boardAll)} | '
          'rack raw=${VisionParser.lastRawCount} kept=${rackAll.length} ${_fmt(rackAll)}',
      tableDetections: boardAll,
      rackDetections: rackAll,
    );
    lastSummaries.addAll([
      '${boardImage.length}B table raw=${boardAll.length} ${_fmt(boardAll)}',
      '${rackImage.length}B rack raw=${rackAll.length} ${_fmt(rackAll)}',
    ]);
    return VisionParser.gameStateFromPhotos(
      boardDetections: boardAll,
      rackDetections: rackAll,
    );
  }

  static String _fmt(List<TileDetection> detections) {
    return detections
        .take(12)
        .map((d) => '${d.color}${d.value}@${d.confidence.toStringAsFixed(2)}')
        .toList()
        .toString();
  }

  /// Detects tiles in a single photo via [runWorkflow].
  Future<List<TileDetection>> detectTiles(XFile image) async {
    final bytes = await image.readAsBytes();
    return detectTilesFromBytes(bytes);
  }

  Future<List<TileDetection>> detectTilesFromBytes(Uint8List bytes) async {
    final decoded = await runWorkflow(bytes);
    try {
      final detections = VisionParser.detectionsFromResponse(
        decoded,
        confidenceCutoff: _confidenceCutoff,
      );
      lastSummaries.add(
        '${bytes.length}B raw=${VisionParser.lastRawCount} '
        'kept=${detections.length} '
        '${detections.take(8).map((d) => '${d.color}${d.value}').toList()}',
      );
      return detections;
    } on FormatException catch (error) {
      lastSummaries.add('${bytes.length}B parse-error: ${error.message}');
      throw VisionException(error.message);
    }
  }

  /// Posts one image to the workflow endpoint with timeout and retries.
  Future<dynamic> runWorkflow(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      throw const VisionException('The selected photo could not be read.');
    }
    if (imageBytes.length < minVisionPhotoBytes) {
      throw const VisionException(
        'That photo was empty or too small to recognize. Try again, or pick from the gallery.',
      );
    }

    final payload = jsonEncode({
      'inputs': {
        'image': {
          'type': 'base64',
          'value': base64Encode(imageBytes),
        },
      },
    });

    http.Response? lastResponse;
    Object? lastError;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final response = await _client
            .post(
              Uri.parse(_workflowUrl),
              headers: await backendHeaders(_idToken),
              body: payload,
            )
            .timeout(timeout);
        lastResponse = response;

        if (_shouldRetryStatus(response.statusCode) &&
            attempt < maxAttempts - 1) {
          await Future<void>.delayed(_backoff(attempt));
          continue;
        }

        return _decodeSuccess(response);
      } on VisionException {
        rethrow;
      } on TimeoutException catch (error) {
        lastError = error;
        if (attempt >= maxAttempts - 1) break;
        await Future<void>.delayed(_backoff(attempt));
      } on http.ClientException catch (error) {
        lastError = error;
        if (attempt >= maxAttempts - 1) break;
        await Future<void>.delayed(_backoff(attempt));
      } catch (error) {
        lastError = error;
        if (attempt >= maxAttempts - 1) break;
        await Future<void>.delayed(_backoff(attempt));
      }
    }

    if (lastResponse != null) {
      throw _exceptionForResponse(lastResponse);
    }
    if (lastError is TimeoutException) {
      throw const VisionException(
        'Tile recognition timed out. Try a smaller photo or try again.',
      );
    }
    throw const VisionException(
      'Could not reach the vision backend. Check your connection, or start '
      'the Python API on port 8000, and try again.',
    );
  }

  dynamic _decodeSuccess(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _exceptionForResponse(response);
    }
    if (_isHtmlResponse(response)) {
      throw const VisionException(
        'Vision proxy is not available on this host. Deploy the backend and try again.',
        statusCode: 200,
      );
    }
    if (response.body.isEmpty) {
      throw const VisionException(
          'The vision backend returned an empty response.');
    }
    try {
      return jsonDecode(response.body);
    } on FormatException {
      throw const VisionException(
        'The vision backend returned a response that is not valid JSON.',
      );
    }
  }

  VisionException _exceptionForResponse(http.Response response) {
    final detail = _shortErrorMessage(response.body);
    switch (response.statusCode) {
      case 401:
        return const VisionException(signInAgainMessage, statusCode: 401);
      case 404:
        return const VisionException(
          'The backend has no /vision/workflow route. Check SOLVER_URL / VISION_URL.',
          statusCode: 404,
        );
      case 413:
        return const VisionException(
          'Photo is too large for the vision backend. Try a closer shot or a smaller image.',
          statusCode: 413,
        );
      case 429:
        return const VisionException(
          'Too many recognition requests. Try again in a moment.',
          statusCode: 429,
        );
      case 503:
        return VisionException(
          detail ??
              'Tile recognition is unavailable on the backend. Enter the tiles manually.',
          statusCode: 503,
        );
      default:
        if (response.statusCode == 200 && _isHtmlResponse(response)) {
          return const VisionException(
            'Vision proxy is not available on this host. Deploy the backend and try again.',
            statusCode: 200,
          );
        }
        return VisionException(
          detail ?? 'Tile recognition failed (${response.statusCode}).',
          statusCode: response.statusCode,
        );
    }
  }

  static bool _isHtmlResponse(http.Response response) {
    final contentType = response.headers['content-type'] ?? '';
    if (contentType.contains('text/html')) return true;
    final trimmed = response.body.trimLeft().toLowerCase();
    return trimmed.startsWith('<!doctype html') || trimmed.startsWith('<html');
  }

  static bool _shouldRetryStatus(int statusCode) {
    return statusCode == 408 || statusCode == 429 || statusCode >= 500;
  }

  static Duration _backoff(int attempt) {
    return Duration(milliseconds: 400 * (1 << attempt));
  }

  static String? _shortErrorMessage(String body) {
    if (body.isEmpty || body.length > 8000) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      for (final key in ['error', 'message', 'detail']) {
        final value = decoded[key];
        if (value is String && value.isNotEmpty && value.length < 400) {
          return value;
        }
      }
    } catch (_) {}
    return null;
  }
}
