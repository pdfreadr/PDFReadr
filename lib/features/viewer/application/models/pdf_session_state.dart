import 'pdf_view_fit_mode.dart';
import 'pdf_visible_page.dart';

class PdfSessionState {
  const PdfSessionState({
    this.currentPage = 1,
    this.scrollOffset = 0,
    this.zoom = 1,
    this.viewportWidth = 0,
    this.viewportHeight = 0,
    this.scrollDirection = 1,
    this.scrollVelocity = 0,
    this.pageCount = 0,
    this.visiblePages = const [],
    this.currentRenderRequests = const {},
    this.fitMode = PdfViewFitMode.fitWidth,
    this.documentReady = false,
    this.error,
  });

  final int currentPage;
  final double scrollOffset;
  final double zoom;
  final double viewportWidth;
  final double viewportHeight;
  final int scrollDirection;
  final double scrollVelocity;
  final int pageCount;
  final List<PdfVisiblePage> visiblePages;
  final Set<String> currentRenderRequests;
  final PdfViewFitMode fitMode;
  final bool documentReady;
  final String? error;

  PdfSessionState copyWith({
    int? currentPage,
    double? scrollOffset,
    double? zoom,
    double? viewportWidth,
    double? viewportHeight,
    int? scrollDirection,
    double? scrollVelocity,
    int? pageCount,
    List<PdfVisiblePage>? visiblePages,
    Set<String>? currentRenderRequests,
    PdfViewFitMode? fitMode,
    bool? documentReady,
    String? error,
    bool clearError = false,
  }) {
    return PdfSessionState(
      currentPage: currentPage ?? this.currentPage,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      zoom: zoom ?? this.zoom,
      viewportWidth: viewportWidth ?? this.viewportWidth,
      viewportHeight: viewportHeight ?? this.viewportHeight,
      scrollDirection: scrollDirection ?? this.scrollDirection,
      scrollVelocity: scrollVelocity ?? this.scrollVelocity,
      pageCount: pageCount ?? this.pageCount,
      visiblePages: visiblePages ?? this.visiblePages,
      currentRenderRequests: currentRenderRequests ?? this.currentRenderRequests,
      fitMode: fitMode ?? this.fitMode,
      documentReady: documentReady ?? this.documentReady,
      error: clearError ? null : error ?? this.error,
    );
  }
}
