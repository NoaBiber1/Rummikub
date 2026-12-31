import 'solver_config.dart';

/// Tile-recognition client settings.
///
/// Every build sends photos to the backend's `/vision/workflow`, next to
/// `/solve` (see [SolverConfig]): the local two-stage pipeline runs there.
/// Override with `--dart-define=VISION_URL=https://example.com/vision/workflow`.
class VisionConfig {
  static const urlOverride = String.fromEnvironment('VISION_URL');

  static String get url =>
      urlOverride.isNotEmpty ? urlOverride : SolverConfig.visionUrl;

  static const _confidenceCutoffRaw = String.fromEnvironment(
    'VISION_CONFIDENCE_CUTOFF',
    defaultValue: '0.15',
  );

  static double get confidenceCutoff =>
      double.tryParse(_confidenceCutoffRaw) ?? 0.15;

  static const _lowConfidenceRaw = String.fromEnvironment(
    'VISION_LOW_CONFIDENCE',
    defaultValue: '0.6',
  );

  /// Recognized tiles below this confidence are outlined on the correction
  /// screen, and a tap on one asks whether it is right.
  static double get lowConfidence => double.tryParse(_lowConfidenceRaw) ?? 0.6;

  /// `--dart-define=VISION_DEBUG=true` shows the recognition summary and a
  /// button that downloads the exact JPEGs and workflow JSON of the last
  /// recognition on the correction screen. Off by default.
  static const debugDump = bool.fromEnvironment('VISION_DEBUG');
}
