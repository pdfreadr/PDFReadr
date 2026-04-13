import 'package:flutter/foundation.dart';

class StartupMark {
  const StartupMark({
    required this.id,
    required this.label,
    required this.elapsedMs,
    this.details,
  });

  final String id;
  final String label;
  final int elapsedMs;
  final String? details;
}

class StartupTaskMeasurement {
  const StartupTaskMeasurement({
    required this.id,
    required this.label,
    required this.durationMs,
    this.details,
  });

  final String id;
  final String label;
  final int durationMs;
  final String? details;
}

class StartupDiagnosticsModel extends ChangeNotifier {
  StartupDiagnosticsModel({DateTime? launchedAt})
    : launchedAt = launchedAt ?? DateTime.now() {
    _stopwatch.start();
    mark('launch', label: 'Process launch');
  }

  final DateTime launchedAt;
  final Stopwatch _stopwatch = Stopwatch();
  final Map<String, StartupMark> _marks = <String, StartupMark>{};
  final Map<String, ({String label, int startedAtMs})> _inFlightTasks =
      <String, ({String label, int startedAtMs})>{};
  final List<StartupTaskMeasurement> _completedTasks = <StartupTaskMeasurement>[];

  List<StartupMark> get marks => _marks.values.toList(growable: false)
    ..sort((a, b) => a.elapsedMs.compareTo(b.elapsedMs));

  List<StartupTaskMeasurement> get completedTasks =>
      _completedTasks.toList(growable: false)
        ..sort((a, b) => b.durationMs.compareTo(a.durationMs));

  List<StartupTaskMeasurement> get topBottlenecks =>
      completedTasks.take(5).toList(growable: false);

  int get elapsedMs => _stopwatch.elapsedMilliseconds;

  void mark(String id, {String? label, String? details}) {
    _marks[id] = StartupMark(
      id: id,
      label: label ?? _friendlyLabel(id),
      elapsedMs: elapsedMs,
      details: details,
    );
    notifyListeners();
  }

  void startTask(String id, {required String label}) {
    _inFlightTasks[id] = (label: label, startedAtMs: elapsedMs);
    notifyListeners();
  }

  void finishTask(String id, {String? details}) {
    final task = _inFlightTasks.remove(id);
    if (task == null) {
      return;
    }
    _completedTasks.add(
      StartupTaskMeasurement(
        id: id,
        label: task.label,
        durationMs: elapsedMs - task.startedAtMs,
        details: details,
      ),
    );
    notifyListeners();
  }

  Future<T> measureAsync<T>(
    String id, {
    required String label,
    String? details,
    required Future<T> Function() action,
  }) async {
    startTask(id, label: label);
    try {
      return await action();
    } finally {
      finishTask(id, details: details);
    }
  }

  String _friendlyLabel(String id) {
    return id
        .split(RegExp(r'[-_]'))
        .where((part) => part.trim().isNotEmpty)
        .map(
          (part) =>
              '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}',
        )
        .join(' ');
  }
}
