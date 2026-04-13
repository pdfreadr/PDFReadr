import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/pdf_document_annotation.dart';
import '../models/pdf_view_fit_mode.dart';
import '../models/pdf_interaction_mode.dart';
import '../models/pdf_open_diagnostics.dart';
import '../models/pdf_render_diagnostics.dart';
import '../models/pdf_rendered_page_state.dart';
import '../models/pdf_session_state.dart';
import '../models/pdf_text_search_state.dart';
import '../models/pdf_viewport_state.dart';

abstract class PdfViewerEngine {
  PdfViewerSession createSession({
    required int documentId,
    required String filePath,
    required int initialPageNumber,
    double? initialZoomLevel,
    String themeKey = 'default',
    PdfViewFitMode initialFitMode = PdfViewFitMode.fitWidth,
  });
}

abstract class PdfViewerSession {
  ValueListenable<PdfViewportState> get viewport;
  ValueListenable<PdfSessionState> get sessionState;
  ValueListenable<PdfOpenDiagnostics> get openDiagnostics;
  ValueListenable<PdfRenderDiagnostics> get diagnostics;
  ValueListenable<PdfRenderedPageState> renderedPageStateFor(int pageNumber);
  ValueListenable<PdfTextSearchState> get textSearchState;
  bool get supportsTextSearch;

  Widget buildViewer({Key? key, EdgeInsets padding = EdgeInsets.zero});
  ValueListenable<PdfRenderedPageState> thumbnailStateFor(int pageNumber);
  double pageAspectRatioFor(int pageNumber);
  void updateThumbnailViewport({
    required int firstVisiblePage,
    required int lastVisiblePage,
    required int scrollDirection,
    required double thumbnailLogicalWidth,
  });
  void primeThumbnailBand({
    required int anchorPageNumber,
    int visiblePageCount = 8,
    double thumbnailLogicalWidth = 170,
  });
  void suspendThumbnailRendering();

  Future<void> goToPage(int pageNumber);
  Future<void> goToPreviousPage();
  Future<void> goToNextPage();
  Future<void> zoomIn();
  Future<void> zoomOut();
  Future<void> fitWidth();
  Future<void> fitPage();
  Future<void> actualSize();
  Future<void> restoreView({
    required int pageNumber,
    double? zoomLevel,
    required PdfViewFitMode fitMode,
  });
  Future<void> setInteractionMode(PdfInteractionMode mode);
  Future<bool> copySelection();
  Future<void> clearSelection();
  Future<String> selectedText();
  Future<List<PdfPageTextRange>> selectedTextRanges();
  Future<void> startTextSearch(
    String query, {
    bool caseInsensitive = true,
    bool goToFirstMatch = true,
  });
  Future<int?> goToNextMatch();
  Future<int?> goToPreviousMatch();
  Future<List<PdfOutlineNode>> loadOutline();
  void resetTextSearch();
  PdfPageHitTestResult? hitTestViewerPosition(Offset localPosition);
  void setDocumentAnnotations(List<PdfDocumentAnnotation> annotations);
  void refreshOverlays();

  void dispose();
}
