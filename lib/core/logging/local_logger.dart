import 'dart:collection';

enum LogLevel { debug, info, warning, error }

class LogEntry {
  const LogEntry({
    required this.timestamp,
    required this.level,
    required this.scope,
    required this.message,
  });

  final DateTime timestamp;
  final LogLevel level;
  final String scope;
  final String message;

  String format() {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    final s = timestamp.second.toString().padLeft(2, '0');
    return '[$h:$m:$s][${level.name.toUpperCase()}][$scope] $message';
  }
}

/// Strictly local in-memory ring-buffer logger. Never writes over a network.
class LocalLogger {
  LocalLogger({this.maxEntries = 500});

  final int maxEntries;
  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();

  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_entries);

  void log(LogLevel level, String scope, String message) {
    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      LogEntry(
        timestamp: DateTime.now(),
        level: level,
        scope: scope,
        message: message,
      ),
    );
  }

  void debug(String scope, String message) =>
      log(LogLevel.debug, scope, message);

  void info(String scope, String message) => log(LogLevel.info, scope, message);

  void warn(String scope, String message) =>
      log(LogLevel.warning, scope, message);

  void error(String scope, String message) =>
      log(LogLevel.error, scope, message);

  void clear() => _entries.clear();
}
