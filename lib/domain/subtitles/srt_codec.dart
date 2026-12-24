import '../models/subtitle_entry.dart';

/// Pure UTF-8 `.srt` subtitle parser and serializer (supports Kurdish Sorani,
/// Arabic, Persian, English, CRLF/LF, and UTF-8 BOM).
abstract final class SrtCodec {
  static final RegExp _timeRangeRegex = RegExp(
    r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})',
  );

  static List<SubtitleEntry> parse(
    String raw, {
    required String Function() idGenerator,
  }) {
    final cleaned = raw
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (cleaned.isEmpty) return const <SubtitleEntry>[];

    final blocks = cleaned.split(RegExp(r'\n\s*\n+'));
    final entries = <SubtitleEntry>[];

    for (final block in blocks) {
      final lines = block.split('\n').map((l) => l.trimRight()).toList();
      if (lines.length < 2) continue;

      var timingLineIdx = -1;
      RegExpMatch? match;
      for (var i = 0; i < lines.length && i < 3; i++) {
        final m = _timeRangeRegex.firstMatch(lines[i]);
        if (m != null) {
          timingLineIdx = i;
          match = m;
          break;
        }
      }
      if (timingLineIdx < 0 || match == null) continue;

      final startMs = _toMs(
        match.group(1)!,
        match.group(2)!,
        match.group(3)!,
        match.group(4)!,
      );
      final endMs = _toMs(
        match.group(5)!,
        match.group(6)!,
        match.group(7)!,
        match.group(8)!,
      );
      if (endMs <= startMs) continue;

      final text = lines.sublist(timingLineIdx + 1).join('\n').trim();
      if (text.isEmpty) continue;

      entries.add(
        SubtitleEntry(
          id: idGenerator(),
          startMs: startMs,
          endMs: endMs,
          text: text,
        ),
      );
    }

    entries.sort((a, b) => a.startMs.compareTo(b.startMs));
    return entries;
  }

  static String serialize(List<SubtitleEntry> entries) {
    final sorted = List<SubtitleEntry>.from(entries)
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    final buf = StringBuffer();
    for (var i = 0; i < sorted.length; i++) {
      final e = sorted[i];
      buf.writeln('${i + 1}');
      buf.writeln('${_formatTimestamp(e.startMs)} --> ${_formatTimestamp(e.endMs)}');
      buf.writeln(e.text.trim());
      if (i < sorted.length - 1) buf.writeln();
    }
    return buf.toString();
  }

  static int _toMs(String h, String m, String s, String ms) {
    final hours = int.parse(h);
    final minutes = int.parse(m);
    final seconds = int.parse(s);
    final millis = int.parse(ms.padRight(3, '0').substring(0, 3));
    return (((hours * 60 + minutes) * 60) + seconds) * 1000 + millis;
  }

  static String _formatTimestamp(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final hours = clamped ~/ 3600000;
    final minutes = (clamped % 3600000) ~/ 60000;
    final seconds = (clamped % 60000) ~/ 1000;
    final millis = clamped % 1000;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')},'
        '${millis.toString().padLeft(3, '0')}';
  }
}
