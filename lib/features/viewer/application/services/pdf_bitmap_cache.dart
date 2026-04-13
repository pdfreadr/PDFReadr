import 'dart:collection';
import 'dart:ui' as ui;

import '../models/pdf_bitmap_cache_key.dart';
import '../models/pdf_render_stage.dart';

class PdfBitmapHandle {
  const PdfBitmapHandle._(this._cache, this._entry);

  final PdfBitmapCache _cache;
  final _PdfBitmapEntry _entry;

  ui.Image get image => _entry.image;
  PdfBitmapCacheKey get key => _entry.key;

  void release() {
    _cache._release(_entry.key);
  }
}

class PdfBitmapCacheSnapshot {
  const PdfBitmapCacheSnapshot({
    required this.previewBytes,
    required this.thumbnailBytes,
    required this.fullBytes,
    required this.previewCount,
    required this.thumbnailCount,
    required this.fullCount,
    required this.hits,
    required this.misses,
  });

  final int previewBytes;
  final int thumbnailBytes;
  final int fullBytes;
  final int previewCount;
  final int thumbnailCount;
  final int fullCount;
  final int hits;
  final int misses;
}

class PdfBitmapCache {
  PdfBitmapCache({
    this.previewBudgetBytes = 20 * 1024 * 1024,
    this.thumbnailBudgetBytes = 10 * 1024 * 1024,
    this.fullBudgetBytes = 120 * 1024 * 1024,
  });

  final int previewBudgetBytes;
  final int thumbnailBudgetBytes;
  final int fullBudgetBytes;

  final LinkedHashMap<PdfBitmapCacheKey, _PdfBitmapEntry> _previewEntries = LinkedHashMap();
  final LinkedHashMap<PdfBitmapCacheKey, _PdfBitmapEntry> _thumbnailEntries = LinkedHashMap();
  final LinkedHashMap<PdfBitmapCacheKey, _PdfBitmapEntry> _fullEntries = LinkedHashMap();
  int _hits = 0;
  int _misses = 0;

  PdfBitmapHandle? acquire(PdfBitmapCacheKey key) {
    final entry = _entryMapFor(key.stage)[key];
    if (entry == null) {
      _misses += 1;
      return null;
    }
    _hits += 1;
    _touch(entry);
    entry.refCount += 1;
    return PdfBitmapHandle._(this, entry);
  }

  bool contains(PdfBitmapCacheKey key) => _entryMapFor(key.stage).containsKey(key);

  void store(PdfBitmapCacheKey key, ui.Image image) {
    // Preview and full-size images use separate budgets so low-cost placeholders
    // stay available even when the full-page cache needs to evict aggressively.
    final map = _entryMapFor(key.stage);
    final existing = map.remove(key);
    if (existing != null) {
      existing.dispose();
    }
    map[key] = _PdfBitmapEntry(key: key, image: image);
    _evictIfNeeded(key.stage);
  }

  PdfBitmapCacheSnapshot snapshot() {
    return PdfBitmapCacheSnapshot(
      previewBytes: _previewEntries.values.fold(0, (sum, item) => sum + item.bytes),
      thumbnailBytes: _thumbnailEntries.values.fold(0, (sum, item) => sum + item.bytes),
      fullBytes: _fullEntries.values.fold(0, (sum, item) => sum + item.bytes),
      previewCount: _previewEntries.length,
      thumbnailCount: _thumbnailEntries.length,
      fullCount: _fullEntries.length,
      hits: _hits,
      misses: _misses,
    );
  }

  void clearDocument(int documentId) {
    final previewKeys = _previewEntries.keys.where((key) => key.documentId == documentId).toList(growable: false);
    final thumbnailKeys = _thumbnailEntries.keys.where((key) => key.documentId == documentId).toList(growable: false);
    final fullKeys = _fullEntries.keys.where((key) => key.documentId == documentId).toList(growable: false);
    for (final key in previewKeys) {
      _previewEntries.remove(key)?.dispose();
    }
    for (final key in thumbnailKeys) {
      _thumbnailEntries.remove(key)?.dispose();
    }
    for (final key in fullKeys) {
      _fullEntries.remove(key)?.dispose();
    }
  }

  void dispose() {
    for (final entry in _previewEntries.values) {
      entry.dispose();
    }
    for (final entry in _thumbnailEntries.values) {
      entry.dispose();
    }
    for (final entry in _fullEntries.values) {
      entry.dispose();
    }
    _previewEntries.clear();
    _thumbnailEntries.clear();
    _fullEntries.clear();
  }

  void _release(PdfBitmapCacheKey key) {
    final map = _entryMapFor(key.stage);
    final entry = map[key];
    if (entry == null) {
      return;
    }
    if (entry.refCount > 0) {
      entry.refCount -= 1;
    }
    _evictIfNeeded(key.stage);
  }

  LinkedHashMap<PdfBitmapCacheKey, _PdfBitmapEntry> _entryMapFor(PdfRenderStage stage) {
    return switch (stage) {
      PdfRenderStage.preview => _previewEntries,
      PdfRenderStage.thumbnail => _thumbnailEntries,
      PdfRenderStage.full => _fullEntries,
    };
  }

  void _touch(_PdfBitmapEntry entry) {
    final map = _entryMapFor(entry.key.stage);
    map.remove(entry.key);
    map[entry.key] = entry;
  }

  void _evictIfNeeded(PdfRenderStage stage) {
    final map = _entryMapFor(stage);
    final budget = switch (stage) {
      PdfRenderStage.preview => previewBudgetBytes,
      PdfRenderStage.thumbnail => thumbnailBudgetBytes,
      PdfRenderStage.full => fullBudgetBytes,
    };
    int totalBytes = map.values.fold(0, (sum, item) => sum + item.bytes);
    if (totalBytes <= budget) {
      return;
    }

    final keys = map.keys.toList(growable: false);
    for (final key in keys) {
      final entry = map[key];
      if (entry == null || entry.refCount > 0) {
        continue;
      }
      map.remove(key);
      totalBytes -= entry.bytes;
      entry.dispose();
      if (totalBytes <= budget) {
        break;
      }
    }
  }
}

class _PdfBitmapEntry {
  _PdfBitmapEntry({
    required this.key,
    required this.image,
  }) : bytes = image.width * image.height * 4;

  final PdfBitmapCacheKey key;
  final ui.Image image;
  final int bytes;
  int refCount = 0;

  void dispose() {
    image.dispose();
  }
}
