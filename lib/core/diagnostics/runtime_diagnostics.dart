import 'package:flutter/foundation.dart';

class RuntimeDiagnosticEntry {
  const RuntimeDiagnosticEntry({
    required this.timestamp,
    required this.scope,
    required this.message,
    this.error,
    this.stackTrace,
  });

  final DateTime timestamp;
  final String scope;
  final String message;
  final Object? error;
  final StackTrace? stackTrace;
}

class RuntimeDiagnosticsModel extends ChangeNotifier {
  final List<RuntimeDiagnosticEntry> _entries = <RuntimeDiagnosticEntry>[];

  List<RuntimeDiagnosticEntry> get entries =>
      List<RuntimeDiagnosticEntry>.unmodifiable(_entries);

  RuntimeDiagnosticEntry? get latest =>
      _entries.isEmpty ? null : _entries.last;

  void record(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = RuntimeDiagnosticEntry(
      timestamp: DateTime.now().toUtc(),
      scope: scope,
      message: message,
      error: error,
      stackTrace: stackTrace,
    );
    _entries.add(entry);
    if (_entries.length > 50) {
      _entries.removeAt(0);
    }
    debugPrint(
      '[runtime][$scope] $message${error == null ? '' : ' | error: $error'}',
    );
    if (stackTrace != null) {
      debugPrint('$stackTrace');
    }
    notifyListeners();
  }
}
