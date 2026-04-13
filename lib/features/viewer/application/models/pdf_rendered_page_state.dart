import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

import 'pdf_bitmap_cache_key.dart';

class PdfRenderedPageState {
  const PdfRenderedPageState({
    this.previewImage,
    this.fullImage,
    this.previewImageKey,
    this.fullImageKey,
    this.isPreviewRendering = false,
    this.isFullRendering = false,
    this.error,
  });

  final ui.Image? previewImage;
  final ui.Image? fullImage;
  final PdfBitmapCacheKey? previewImageKey;
  final PdfBitmapCacheKey? fullImageKey;
  final bool isPreviewRendering;
  final bool isFullRendering;
  final String? error;

  ui.Image? get bestImage => fullImage ?? previewImage;

  void dispose() {
    _disposeImagesSafely([previewImage, fullImage]);
  }

  void disposeObsoleteComparedTo(PdfRenderedPageState next) {
    final obsoleteImages = <ui.Image?>[];
    if (!identical(previewImage, next.previewImage)) {
      obsoleteImages.add(previewImage);
    }
    if (!identical(fullImage, next.fullImage) &&
        !identical(fullImage, next.previewImage)) {
      obsoleteImages.add(fullImage);
    }
    _disposeImagesSafely(obsoleteImages);
  }

  PdfRenderedPageState copyWith({
    ui.Image? previewImage,
    ui.Image? fullImage,
    PdfBitmapCacheKey? previewImageKey,
    PdfBitmapCacheKey? fullImageKey,
    bool? isPreviewRendering,
    bool? isFullRendering,
    String? error,
    bool clearPreviewImage = false,
    bool clearFullImage = false,
    bool clearError = false,
  }) {
    return PdfRenderedPageState(
      previewImage: clearPreviewImage
          ? null
          : previewImage ?? this.previewImage,
      previewImageKey: clearPreviewImage
          ? null
          : previewImageKey ?? this.previewImageKey,
      fullImage: clearFullImage ? null : fullImage ?? this.fullImage,
      fullImageKey: clearFullImage ? null : fullImageKey ?? this.fullImageKey,
      isPreviewRendering: isPreviewRendering ?? this.isPreviewRendering,
      isFullRendering: isFullRendering ?? this.isFullRendering,
      error: clearError ? null : error ?? this.error,
    );
  }

  static void _disposeImagesSafely(Iterable<ui.Image?> images) {
    final pending = <ui.Image>[];
    for (final image in images) {
      if (image == null) {
        continue;
      }
      if (pending.any((candidate) => identical(candidate, image))) {
        continue;
      }
      pending.add(image);
    }
    if (pending.isEmpty) {
      return;
    }

    void disposePending(Duration _) {
      for (final image in pending) {
        image.dispose();
      }
    }

    final scheduler = SchedulerBinding.instance;
    switch (scheduler.schedulerPhase) {
      case SchedulerPhase.idle:
      case SchedulerPhase.postFrameCallbacks:
        scheduler.scheduleFrameCallback(disposePending);
      case SchedulerPhase.transientCallbacks:
      case SchedulerPhase.midFrameMicrotasks:
      case SchedulerPhase.persistentCallbacks:
        scheduler.addPostFrameCallback(disposePending);
    }
  }
}
