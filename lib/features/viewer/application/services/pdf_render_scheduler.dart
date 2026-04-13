import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/pdf_bitmap_cache_key.dart';
import '../models/pdf_render_diagnostics.dart';
import 'pdf_bitmap_cache.dart';

typedef PdfRenderCompletedCallback = void Function(PdfBitmapCacheKey key);
typedef PdfRenderFailedCallback =
    void Function(PdfBitmapCacheKey key, Object error);

class PdfRenderRequest {
  const PdfRenderRequest({
    required this.page,
    required this.key,
    required this.priority,
    required this.targetWidth,
    required this.targetHeight,
  });

  final PdfPage page;
  final PdfBitmapCacheKey key;
  final int priority;
  final double targetWidth;
  final double targetHeight;
}

class PdfRenderScheduler {
  PdfRenderScheduler({
    required PdfBitmapCache cache,
    required PdfRenderCompletedCallback onCompleted,
    required PdfRenderFailedCallback onFailed,
    ValueNotifier<PdfRenderDiagnostics>? diagnostics,
    this.maxConcurrentJobs = 2,
    this.enableDiagnostics = kDebugMode,
  }) : _cache = cache,
       _onCompleted = onCompleted,
       _onFailed = onFailed,
       diagnostics = diagnostics ?? ValueNotifier(const PdfRenderDiagnostics()),
       _ownsDiagnostics = diagnostics == null;

  final PdfBitmapCache _cache;
  final PdfRenderCompletedCallback _onCompleted;
  final PdfRenderFailedCallback _onFailed;
  final ValueNotifier<PdfRenderDiagnostics> diagnostics;
  final bool _ownsDiagnostics;
  final int maxConcurrentJobs;
  final bool enableDiagnostics;

  final List<_QueuedRenderJob> _queue = [];
  final Map<String, _RunningRenderJob> _running = {};
  final Set<String> _desiredJobIds = {};
  int _completedJobs = 0;
  int _totalRenderTimeMs = 0;

  Set<String> get activeJobIds => {
    ..._queue.map((job) => job.request.key.id),
    ..._running.keys,
  };

  void updateRequests(List<PdfRenderRequest> requests) {
    // The scheduler keeps only the current viewport window plus a tiny prefetch band.
    // Fast scroll updates replace the desired set and cancel stale work immediately.
    final desired = requests.map((item) => item.key.id).toSet();
    _desiredJobIds
      ..clear()
      ..addAll(desired);

    _cancelStaleJobs();

    for (final request in requests) {
      if (_cache.contains(request.key) ||
          _running.containsKey(request.key.id) ||
          _containsQueued(request.key.id)) {
        continue;
      }
      _queue.add(_QueuedRenderJob(request));
    }

    _queue.sort((a, b) => b.request.priority.compareTo(a.request.priority));
    _publishDiagnostics();
    _pump();
  }

  void clearDocument(int documentId) {
    _queue.removeWhere((job) => job.request.key.documentId == documentId);
    final runningKeys = _running.keys
        .where((key) => _running[key]!.request.key.documentId == documentId)
        .toList(growable: false);
    for (final key in runningKeys) {
      _running.remove(key)?.cancel();
    }
    _publishDiagnostics();
  }

  void dispose() {
    for (final job in _running.values) {
      job.cancel();
    }
    _running.clear();
    _queue.clear();
    _desiredJobIds.clear();
    if (_ownsDiagnostics) {
      diagnostics.dispose();
    }
  }

  bool _containsQueued(String id) =>
      _queue.any((job) => job.request.key.id == id);

  void _cancelStaleJobs() {
    _queue.removeWhere((job) => !_desiredJobIds.contains(job.request.key.id));
    final staleRunning = _running.keys
        .where((id) => !_desiredJobIds.contains(id))
        .toList(growable: false);
    for (final id in staleRunning) {
      _running.remove(id)?.cancel();
      _recordCancellation();
    }
  }

  void _pump() {
    while (_running.length < maxConcurrentJobs && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      if (!_desiredJobIds.contains(job.request.key.id) ||
          _cache.contains(job.request.key)) {
        continue;
      }
      final running = _RunningRenderJob(job.request);
      _running[job.request.key.id] = running;
      _publishDiagnostics();
      unawaited(_runJob(running));
    }
  }

  Future<void> _runJob(_RunningRenderJob job) async {
    final watch = Stopwatch()..start();
    try {
      // Rendering happens off the widget build path and is always cancellation-aware.
      final rendered = await job.request.page.render(
        fullWidth: job.request.targetWidth,
        fullHeight: job.request.targetHeight,
        cancellationToken: job.token,
      );
      if (rendered == null ||
          job.isCanceled ||
          !_desiredJobIds.contains(job.request.key.id)) {
        if (rendered != null) {
          rendered.dispose();
        }
        _recordCancellation();
        return;
      }
      final image = await rendered.createImage();
      rendered.dispose();
      if (job.isCanceled || !_desiredJobIds.contains(job.request.key.id)) {
        image.dispose();
        _recordCancellation();
        return;
      }
      _cache.store(job.request.key, image);
      _completedJobs += 1;
      _totalRenderTimeMs += watch.elapsedMilliseconds;
      _onCompleted(job.request.key);
    } catch (error) {
      if (!job.isCanceled) {
        _onFailed(job.request.key, error);
      } else {
        _recordCancellation();
      }
    } finally {
      _running.remove(job.request.key.id);
      _publishDiagnostics();
      _pump();
    }
  }

  void _recordCancellation() {
    if (!enableDiagnostics) {
      return;
    }
    diagnostics.value = diagnostics.value.copyWith(
      canceledJobs: diagnostics.value.canceledJobs + 1,
    );
  }

  void _publishDiagnostics() {
    if (!enableDiagnostics) {
      return;
    }
    final cache = _cache.snapshot();
    diagnostics.value = diagnostics.value.copyWith(
      queueLength: _queue.length + _running.length,
      cacheHits: cache.hits,
      cacheMisses: cache.misses,
      completedJobs: _completedJobs,
      averageRenderTimeMs: _completedJobs == 0
          ? 0
          : (_totalRenderTimeMs / _completedJobs).round(),
    );
  }
}

class _QueuedRenderJob {
  const _QueuedRenderJob(this.request);

  final PdfRenderRequest request;
}

class _RunningRenderJob {
  _RunningRenderJob(this.request)
    : token = request.page.createCancellationToken();

  final PdfRenderRequest request;
  final PdfPageRenderCancellationToken token;
  bool isCanceled = false;

  void cancel() {
    isCanceled = true;
    token.cancel();
  }
}
