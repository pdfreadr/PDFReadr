import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/pdf_render_diagnostics.dart';
import 'pdf_bitmap_cache.dart';
import 'pdf_render_scheduler.dart';

class PdfThumbnailSchedulePlan {
  const PdfThumbnailSchedulePlan({
    required this.requests,
    required this.trackedPages,
    required this.cacheHits,
    required this.cacheMisses,
    this.priorityTargetPage,
  });

  final List<PdfRenderRequest> requests;
  final Set<int> trackedPages;
  final int cacheHits;
  final int cacheMisses;
  final int? priorityTargetPage;
}

class PdfThumbnailScheduler {
  PdfThumbnailScheduler({
    required PdfBitmapCache cache,
    required PdfRenderCompletedCallback onCompleted,
    required PdfRenderFailedCallback onFailed,
    VoidCallback? onQueueChanged,
    ValueNotifier<PdfRenderDiagnostics>? diagnostics,
    this.maxConcurrentJobs = 1,
    this.enableDiagnostics = kDebugMode,
  }) : _cache = cache,
       _onCompleted = onCompleted,
       _onFailed = onFailed,
       _onQueueChanged = onQueueChanged,
       diagnostics = diagnostics ?? ValueNotifier(const PdfRenderDiagnostics()),
       _ownsDiagnostics = diagnostics == null;

  final PdfBitmapCache _cache;
  final PdfRenderCompletedCallback _onCompleted;
  final PdfRenderFailedCallback _onFailed;
  final VoidCallback? _onQueueChanged;
  final ValueNotifier<PdfRenderDiagnostics> diagnostics;
  final bool _ownsDiagnostics;
  final int maxConcurrentJobs;
  final bool enableDiagnostics;

  final _ThumbnailJobPriorityQueue _queue = _ThumbnailJobPriorityQueue();
  final Map<String, _QueuedThumbnailJob> _queuedById =
      <String, _QueuedThumbnailJob>{};
  final Map<String, _RunningThumbnailJob> _running =
      <String, _RunningThumbnailJob>{};
  final Set<String> _desiredJobIds = <String>{};

  int _completedJobs = 0;
  int _totalRenderTimeMs = 0;
  int _cacheHits = 0;
  int _cacheMisses = 0;
  int? _priorityTargetPage;

  Set<String> get activeJobIds => {..._queuedById.keys, ..._running.keys};

  void updatePlan(PdfThumbnailSchedulePlan plan) {
    _priorityTargetPage = plan.priorityTargetPage;
    _cacheHits = plan.cacheHits;
    _cacheMisses = plan.cacheMisses;
    _desiredJobIds
      ..clear()
      ..addAll(plan.requests.map((request) => request.key.id));

    _rebuildQueue(plan.requests);
    _cancelStaleRunning();
    _publishDiagnostics();
    _pump();
    _notifyQueueChanged();
  }

  void clear() {
    _desiredJobIds.clear();
    _queue.clear();
    _queuedById.clear();
    for (final job in _running.values) {
      job.cancel();
    }
    _running.clear();
    _priorityTargetPage = null;
    _publishDiagnostics(clearPriorityTarget: true);
    _notifyQueueChanged();
  }

  void dispose() {
    clear();
    if (_ownsDiagnostics) {
      diagnostics.dispose();
    }
  }

  void _rebuildQueue(List<PdfRenderRequest> requests) {
    _queue.clear();
    _queuedById.clear();
    for (final request in requests) {
      if (_cache.contains(request.key) ||
          _running.containsKey(request.key.id)) {
        continue;
      }
      final job = _QueuedThumbnailJob(request);
      _queue.add(job);
      _queuedById[request.key.id] = job;
    }
  }

  void _cancelStaleRunning() {
    final staleJobIds = _running.keys
        .where((id) => !_desiredJobIds.contains(id))
        .toList(growable: false);
    for (final jobId in staleJobIds) {
      _running.remove(jobId)?.cancel();
      _recordCancellation();
    }
  }

  void _pump() {
    while (_running.length < maxConcurrentJobs && _queue.isNotEmpty) {
      final next = _queue.removeFirst();
      if (next == null) {
        break;
      }
      final request = next.request;
      _queuedById.remove(request.key.id);
      if (!_desiredJobIds.contains(request.key.id) ||
          _cache.contains(request.key)) {
        continue;
      }
      final running = _RunningThumbnailJob(request);
      _running[request.key.id] = running;
      _publishDiagnostics();
      unawaited(_runJob(running));
    }
  }

  Future<void> _runJob(_RunningThumbnailJob job) async {
    final watch = Stopwatch()..start();
    try {
      final rendered = await job.request.page.render(
        fullWidth: job.request.targetWidth,
        fullHeight: job.request.targetHeight,
        cancellationToken: job.token,
      );
      if (rendered == null ||
          job.isCanceled ||
          !_desiredJobIds.contains(job.request.key.id)) {
        rendered?.dispose();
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
      if (job.isCanceled) {
        _recordCancellation();
      } else {
        _onFailed(job.request.key, error);
      }
    } finally {
      _running.remove(job.request.key.id);
      _publishDiagnostics();
      _pump();
      _notifyQueueChanged();
    }
  }

  void _recordCancellation() {
    if (!enableDiagnostics) {
      return;
    }
    diagnostics.value = diagnostics.value.copyWith(
      thumbnailCanceledJobs: diagnostics.value.thumbnailCanceledJobs + 1,
    );
  }

  void _publishDiagnostics({bool clearPriorityTarget = false}) {
    if (!enableDiagnostics) {
      return;
    }
    diagnostics.value = diagnostics.value.copyWith(
      thumbnailQueueLength: _queuedById.length + _running.length,
      thumbnailCacheHits: _cacheHits,
      thumbnailCacheMisses: _cacheMisses,
      thumbnailCompletedJobs: _completedJobs,
      thumbnailAverageRenderTimeMs: _completedJobs == 0
          ? 0
          : (_totalRenderTimeMs / _completedJobs).round(),
      thumbnailPriorityTargetPage: _priorityTargetPage,
      clearThumbnailPriorityTargetPage: clearPriorityTarget,
    );
  }

  void _notifyQueueChanged() {
    _onQueueChanged?.call();
  }
}

class _QueuedThumbnailJob {
  const _QueuedThumbnailJob(this.request);

  final PdfRenderRequest request;
}

class _RunningThumbnailJob {
  _RunningThumbnailJob(this.request)
    : token = request.page.createCancellationToken();

  final PdfRenderRequest request;
  final PdfPageRenderCancellationToken token;
  bool isCanceled = false;

  void cancel() {
    isCanceled = true;
    token.cancel();
  }
}

class _ThumbnailJobPriorityQueue {
  final List<_QueuedThumbnailJob> _heap = <_QueuedThumbnailJob>[];

  bool get isNotEmpty => _heap.isNotEmpty;

  void add(_QueuedThumbnailJob job) {
    _heap.add(job);
    _siftUp(_heap.length - 1);
  }

  _QueuedThumbnailJob? removeFirst() {
    if (_heap.isEmpty) {
      return null;
    }
    final first = _heap.first;
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      _heap[0] = last;
      _siftDown(0);
    }
    return first;
  }

  void clear() {
    _heap.clear();
  }

  void _siftUp(int index) {
    var child = index;
    while (child > 0) {
      final parent = (child - 1) ~/ 2;
      if (_compare(_heap[child], _heap[parent]) <= 0) {
        break;
      }
      _swap(child, parent);
      child = parent;
    }
  }

  void _siftDown(int index) {
    var parent = index;
    while (true) {
      final left = (parent * 2) + 1;
      final right = left + 1;
      var candidate = parent;

      if (left < _heap.length && _compare(_heap[left], _heap[candidate]) > 0) {
        candidate = left;
      }
      if (right < _heap.length &&
          _compare(_heap[right], _heap[candidate]) > 0) {
        candidate = right;
      }
      if (candidate == parent) {
        return;
      }
      _swap(parent, candidate);
      parent = candidate;
    }
  }

  int _compare(_QueuedThumbnailJob a, _QueuedThumbnailJob b) {
    final byPriority = a.request.priority.compareTo(b.request.priority);
    if (byPriority != 0) {
      return byPriority;
    }
    return b.request.key.pageNumber.compareTo(a.request.key.pageNumber);
  }

  void _swap(int a, int b) {
    final value = _heap[a];
    _heap[a] = _heap[b];
    _heap[b] = value;
  }
}
