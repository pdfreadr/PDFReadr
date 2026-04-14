class PdfRenderDiagnostics {
  const PdfRenderDiagnostics({
    this.queueLength = 0,
    this.cacheHits = 0,
    this.cacheMisses = 0,
    this.canceledJobs = 0,
    this.completedJobs = 0,
    this.averageRenderTimeMs = 0,
    this.visiblePages = const [],
    this.viewerPublishCount = 0,
    this.activeRenderPlanPageCount = 0,
    this.offscreenRenderCompletions = 0,
    this.thumbnailQueueLength = 0,
    this.thumbnailCacheHits = 0,
    this.thumbnailCacheMisses = 0,
    this.thumbnailCanceledJobs = 0,
    this.thumbnailCompletedJobs = 0,
    this.thumbnailAverageRenderTimeMs = 0,
    this.thumbnailPriorityTargetPage,
  });

  final int queueLength;
  final int cacheHits;
  final int cacheMisses;
  final int canceledJobs;
  final int completedJobs;
  final int averageRenderTimeMs;
  final List<int> visiblePages;
  final int viewerPublishCount;
  final int activeRenderPlanPageCount;
  final int offscreenRenderCompletions;
  final int thumbnailQueueLength;
  final int thumbnailCacheHits;
  final int thumbnailCacheMisses;
  final int thumbnailCanceledJobs;
  final int thumbnailCompletedJobs;
  final int thumbnailAverageRenderTimeMs;
  final int? thumbnailPriorityTargetPage;

  PdfRenderDiagnostics copyWith({
    int? queueLength,
    int? cacheHits,
    int? cacheMisses,
    int? canceledJobs,
    int? completedJobs,
    int? averageRenderTimeMs,
    List<int>? visiblePages,
    int? viewerPublishCount,
    int? activeRenderPlanPageCount,
    int? offscreenRenderCompletions,
    int? thumbnailQueueLength,
    int? thumbnailCacheHits,
    int? thumbnailCacheMisses,
    int? thumbnailCanceledJobs,
    int? thumbnailCompletedJobs,
    int? thumbnailAverageRenderTimeMs,
    int? thumbnailPriorityTargetPage,
    bool clearThumbnailPriorityTargetPage = false,
  }) {
    return PdfRenderDiagnostics(
      queueLength: queueLength ?? this.queueLength,
      cacheHits: cacheHits ?? this.cacheHits,
      cacheMisses: cacheMisses ?? this.cacheMisses,
      canceledJobs: canceledJobs ?? this.canceledJobs,
      completedJobs: completedJobs ?? this.completedJobs,
      averageRenderTimeMs: averageRenderTimeMs ?? this.averageRenderTimeMs,
      visiblePages: visiblePages ?? this.visiblePages,
      viewerPublishCount: viewerPublishCount ?? this.viewerPublishCount,
      activeRenderPlanPageCount:
          activeRenderPlanPageCount ?? this.activeRenderPlanPageCount,
      offscreenRenderCompletions:
          offscreenRenderCompletions ?? this.offscreenRenderCompletions,
      thumbnailQueueLength: thumbnailQueueLength ?? this.thumbnailQueueLength,
      thumbnailCacheHits: thumbnailCacheHits ?? this.thumbnailCacheHits,
      thumbnailCacheMisses:
          thumbnailCacheMisses ?? this.thumbnailCacheMisses,
      thumbnailCanceledJobs:
          thumbnailCanceledJobs ?? this.thumbnailCanceledJobs,
      thumbnailCompletedJobs:
          thumbnailCompletedJobs ?? this.thumbnailCompletedJobs,
      thumbnailAverageRenderTimeMs:
          thumbnailAverageRenderTimeMs ?? this.thumbnailAverageRenderTimeMs,
      thumbnailPriorityTargetPage: clearThumbnailPriorityTargetPage
          ? null
          : thumbnailPriorityTargetPage ?? this.thumbnailPriorityTargetPage,
    );
  }
}
