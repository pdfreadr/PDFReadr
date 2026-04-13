class ReadingProgress {
  const ReadingProgress({
    required this.itemId,
    required this.progressType,
    required this.updatedAt,
    this.pageNumber,
    this.charOffset,
    this.scrollOffset,
    this.zoomLevel,
    this.viewMode,
  });

  final int itemId;
  final String progressType;
  final int? pageNumber;
  final int? charOffset;
  final double? scrollOffset;
  final double? zoomLevel;
  final String? viewMode;
  final DateTime updatedAt;
}
