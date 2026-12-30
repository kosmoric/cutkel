import '../constants/editor_constants.dart';

/// Builds a valid FFmpeg `atempo` filter chain for any playback speed in
/// `[EditorConstants.minSpeed, maxSpeed]` (default 0.25x..4.0x; up to 8.0x for
/// Speed Ramping).
///
/// FFmpeg's `atempo` filter accepts values strictly inside `[0.5, 2.0]` per
/// stage, so speeds outside that range must be factored into chained stages
/// (e.g., `0.25x -> atempo=0.5,atempo=0.5`, `8.0x -> atempo=2,atempo=2,atempo=2`).
String buildAtempoChain(
  double speed, {
  double maxSpeed = EditorConstants.maxSpeed,
}) {
  var remaining = speed.clamp(
    EditorConstants.minSpeed,
    maxSpeed,
  );
  final factors = <double>[];

  while (remaining < 0.5 - 1e-9) {
    factors.add(0.5);
    remaining /= 0.5;
  }
  while (remaining > 2.0 + 1e-9) {
    factors.add(2.0);
    remaining /= 2.0;
  }

  // Clamp residual rounding noise strictly into [0.5, 2.0].
  factors.add(remaining.clamp(0.5, 2.0));

  return factors.map((f) => 'atempo=${_formatFactor(f)}').join(',');
}

String _formatFactor(double value) {
  final fixed = value.toStringAsFixed(4);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
