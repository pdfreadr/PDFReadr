import 'pdf_view_fit_mode.dart';

class PdfViewportState {
  const PdfViewportState({
    this.pageNumber,
    this.pageCount,
    this.zoomLevel,
    this.fitMode = PdfViewFitMode.fitWidth,
    this.isReady = false,
    this.hasVerticalScrollbar = false,
    this.hasHorizontalScrollbar = false,
    this.canCopySelection = false,
    this.hasSelectedText = false,
    this.error,
  });

  final int? pageNumber;
  final int? pageCount;
  final double? zoomLevel;
  final PdfViewFitMode fitMode;
  final bool isReady;
  final bool hasVerticalScrollbar;
  final bool hasHorizontalScrollbar;
  final bool canCopySelection;
  final bool hasSelectedText;
  final String? error;

  PdfViewportState copyWith({
    int? pageNumber,
    int? pageCount,
    double? zoomLevel,
    PdfViewFitMode? fitMode,
    bool? isReady,
    bool? hasVerticalScrollbar,
    bool? hasHorizontalScrollbar,
    bool? canCopySelection,
    bool? hasSelectedText,
    String? error,
    bool clearError = false,
  }) {
    return PdfViewportState(
      pageNumber: pageNumber ?? this.pageNumber,
      pageCount: pageCount ?? this.pageCount,
      zoomLevel: zoomLevel ?? this.zoomLevel,
      fitMode: fitMode ?? this.fitMode,
      isReady: isReady ?? this.isReady,
      hasVerticalScrollbar:
          hasVerticalScrollbar ?? this.hasVerticalScrollbar,
      hasHorizontalScrollbar:
          hasHorizontalScrollbar ?? this.hasHorizontalScrollbar,
      canCopySelection: canCopySelection ?? this.canCopySelection,
      hasSelectedText: hasSelectedText ?? this.hasSelectedText,
      error: clearError ? null : error ?? this.error,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PdfViewportState &&
        other.pageNumber == pageNumber &&
        other.pageCount == pageCount &&
        other.zoomLevel == zoomLevel &&
        other.fitMode == fitMode &&
        other.isReady == isReady &&
        other.hasVerticalScrollbar == hasVerticalScrollbar &&
        other.hasHorizontalScrollbar == hasHorizontalScrollbar &&
        other.canCopySelection == canCopySelection &&
        other.hasSelectedText == hasSelectedText &&
        other.error == error;
  }

  @override
  int get hashCode => Object.hash(
    pageNumber,
    pageCount,
    zoomLevel,
    fitMode,
    isReady,
    hasVerticalScrollbar,
    hasHorizontalScrollbar,
    canCopySelection,
    hasSelectedText,
    error,
  );
}
