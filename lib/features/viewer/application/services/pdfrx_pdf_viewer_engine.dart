import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../../app/theme/app_ui_tokens.dart';
import '../../../../app/startup/startup_diagnostics.dart';
import '../../../../core/diagnostics/runtime_diagnostics.dart';
import '../models/pdf_bitmap_cache_key.dart';
import '../models/pdf_document_annotation.dart';
import '../models/pdf_annotation_kind.dart';
import '../models/pdf_interaction_mode.dart';
import '../models/pdf_open_diagnostics.dart';
import '../models/pdf_render_diagnostics.dart';
import '../models/pdf_render_stage.dart';
import '../models/pdf_rendered_page_state.dart';
import '../models/pdf_session_state.dart';
import '../models/pdf_text_search_state.dart';
import '../models/pdf_view_fit_mode.dart';
import '../models/pdf_viewport_state.dart';
import '../models/pdf_visible_page.dart';
import '../../../settings/domain/models/app_settings.dart';
import 'pdf_bitmap_cache.dart';
import 'pdf_render_scheduler.dart';
import 'pdf_selection_text_formatter.dart';
import 'pdf_thumbnail_scheduler.dart';
import 'pdf_viewer_engine.dart';

const Color _kPdfSelectionColor = Color(0x402F6FED);
const Color _kPdfSelectionHandleColor = Color(0xFF2F6FED);

class PdfrxPdfViewerEngine implements PdfViewerEngine {
  PdfrxPdfViewerEngine({
    StartupDiagnosticsModel? startupDiagnostics,
    RuntimeDiagnosticsModel? runtimeDiagnostics,
    MouseWheelScrollSpeedPreset Function()? scrollSpeedResolver,
  }) : _startupDiagnostics = startupDiagnostics,
       _runtimeDiagnostics = runtimeDiagnostics,
       _scrollSpeedResolver =
           scrollSpeedResolver ?? (() => MouseWheelScrollSpeedPreset.standard);

  final StartupDiagnosticsModel? _startupDiagnostics;
  final RuntimeDiagnosticsModel? _runtimeDiagnostics;
  final MouseWheelScrollSpeedPreset Function() _scrollSpeedResolver;
  final PdfBitmapCache _bitmapCache = PdfBitmapCache();
  static bool _initialized = false;

  @override
  PdfViewerSession createSession({
    required int documentId,
    required String filePath,
    required int initialPageNumber,
    double? initialZoomLevel,
    String themeKey = 'default',
    PdfViewFitMode initialFitMode = PdfViewFitMode.fitWidth,
  }) {
    if (!_initialized) {
      _initialized = true;
      _startupDiagnostics?.startTask(
        'pdfrx-init',
        label: 'Initialize PDF engine',
      );
      unawaited(
        pdfrxFlutterInitialize(dismissPdfiumWasmWarnings: true)
            .then((_) {
              _startupDiagnostics?.finishTask('pdfrx-init');
              _startupDiagnostics?.mark(
                'pdf-engine-ready',
                label: 'PDF engine ready',
              );
            })
            .catchError((error, stackTrace) {
              _runtimeDiagnostics?.record(
                'pdf-engine-init',
                'Failed to initialize PDF engine.',
                error: error,
                stackTrace: stackTrace is StackTrace ? stackTrace : null,
              );
              _startupDiagnostics?.finishTask(
                'pdfrx-init',
                details: error.toString(),
              );
            }),
      );
    }
    return _PdfrxPdfViewerSession(
      documentId: documentId,
      filePath: filePath,
      initialPageNumber: initialPageNumber,
      initialZoomLevel: initialZoomLevel,
      initialFitMode: initialFitMode,
      themeKey: themeKey,
      bitmapCache: _bitmapCache,
      runtimeDiagnostics: _runtimeDiagnostics,
      scrollSpeedResolver: _scrollSpeedResolver,
    );
  }
}

class _PdfrxPdfViewerSession implements PdfViewerSession {
  _PdfrxPdfViewerSession({
    required this.documentId,
    required this.filePath,
    required this.initialPageNumber,
    required this.initialFitMode,
    required this.themeKey,
    required PdfBitmapCache bitmapCache,
    this.runtimeDiagnostics,
    this.initialZoomLevel,
    required this.scrollSpeedResolver,
  }) : _viewport = ValueNotifier(
         PdfViewportState(
           pageNumber: initialPageNumber,
           zoomLevel: initialZoomLevel,
           fitMode: initialFitMode,
         ),
       ),
       _sessionState = ValueNotifier(
         PdfSessionState(
           currentPage: initialPageNumber,
           zoom: initialZoomLevel ?? 1.0,
           fitMode: initialFitMode,
         ),
       ),
       _bitmapCache = bitmapCache,
       _diagnostics = ValueNotifier(const PdfRenderDiagnostics()) {
    _documentRef = PdfDocumentRefFile(filePath);
    _documentListenable = _documentRef.resolveListenable();
    _removeDocumentListener = _documentListenable.addListener(
      _handleDocumentChanged,
    );
    _controller.addListener(_handleControllerChanged);
    _scheduler = PdfRenderScheduler(
      cache: _bitmapCache,
      diagnostics: _diagnostics,
      onCompleted: _handleRenderCompleted,
      onFailed: _handleRenderFailed,
    );
    _thumbnailScheduler = PdfThumbnailScheduler(
      cache: _bitmapCache,
      diagnostics: _diagnostics,
      onCompleted: _handleRenderCompleted,
      onFailed: _handleRenderFailed,
      onQueueChanged: _handleThumbnailQueueChanged,
    );
    _openDiagnostics = ValueNotifier(
      PdfOpenDiagnostics(filePath: filePath).appendEvent(
        '${DateTime.now().toUtc().toIso8601String()} Session created',
      ),
    );
    unawaited(_verifyDocumentBeforeViewerLoad());
  }

  final int documentId;
  final String filePath;
  final int initialPageNumber;
  final double? initialZoomLevel;
  final PdfViewFitMode initialFitMode;
  final String themeKey;
  final RuntimeDiagnosticsModel? runtimeDiagnostics;
  final MouseWheelScrollSpeedPreset Function() scrollSpeedResolver;

  late final PdfDocumentRefFile _documentRef;
  late final PdfDocumentListenable _documentListenable;
  late final VoidCallback _removeDocumentListener;
  late final PdfRenderScheduler _scheduler;
  late final PdfThumbnailScheduler _thumbnailScheduler;
  late final ValueNotifier<PdfOpenDiagnostics> _openDiagnostics;
  PdfOpenDiagnostics? _pendingOpenDiagnostics;
  bool _openDiagnosticsFlushScheduled = false;
  PdfViewportState? _pendingViewportSelectionState;
  bool _viewportSelectionFlushScheduled = false;

  final PdfViewerController _controller = PdfViewerController();
  final PdfBitmapCache _bitmapCache;
  final Map<int, ValueNotifier<PdfRenderedPageState>> _visiblePageStates = {};
  final Map<int, ValueNotifier<PdfRenderedPageState>> _thumbnailStates = {};
  final Map<int, PdfBitmapHandle> _visiblePreviewHandles = {};
  final Map<int, PdfBitmapHandle> _visibleFullHandles = {};
  final Map<int, PdfBitmapHandle> _thumbnailHandles = {};
  final Set<int> _visiblePriorityPages = <int>{};
  final Set<int> _thumbnailTrackedPages = <int>{};
  List<PdfRenderRequest> _visibleRenderRequests = const <PdfRenderRequest>[];
  int _thumbnailVisibleStart = -1;
  int _thumbnailVisibleEnd = -1;
  int _thumbnailScrollDirection = 1;
  double _thumbnailLogicalWidth = _defaultThumbnailLogicalWidth;
  int _thumbnailSizeBucket = _defaultThumbnailSizeBucket;
  final ValueNotifier<PdfViewportState> _viewport;
  final ValueNotifier<PdfSessionState> _sessionState;
  final ValueNotifier<PdfRenderDiagnostics> _diagnostics;
  final ValueNotifier<PdfTextSearchState> _textSearchState = ValueNotifier(
    const PdfTextSearchState(isSupported: true),
  );
  final Completer<void> _viewerReady = Completer<void>();
  final Stopwatch _openStopwatch = Stopwatch()..start();

  PdfDocument? _document;
  PdfTextSearcher? _textSearcher;
  String? _lastViewerConstraintsSummary;
  bool _initialViewApplied = false;
  bool _disposed = false;
  bool _thumbnailPaneVisible = false;
  PdfViewFitMode _fitMode = PdfViewFitMode.fitWidth;
  bool _controllerRefreshScheduled = false;
  Future<List<PdfOutlineNode>>? _outlineFuture;
  List<PdfDocumentAnnotation> _documentAnnotations =
      const <PdfDocumentAnnotation>[];

  static const Duration _defaultAnimation = Duration.zero;
  static const Duration _fitReflowDebounceDuration = Duration(milliseconds: 90);
  static const Duration _controllerRetryDelay = Duration(milliseconds: 32);
  static const int _controllerRetryAttempts = 3;
  static const bool _enableMainPageBitmapWarmup = false;
  static const double _defaultThumbnailLogicalWidth = 170;
  static const int _defaultThumbnailSizeBucket = 4;
  static const double _scrollOverlayMargin = 8;
  static const BoxShadow _pageDropShadow = BoxShadow(
    color: Color(0x18000000),
    blurRadius: 18,
    spreadRadius: 0,
    offset: Offset(0, 6),
  );

  Future<void> _viewportOperationQueue = Future<void>.value();
  Timer? _fitReflowDebounce;
  Timer? _visibleFullQualityDebounce;
  String _searchQuery = '';
  double _lastPublishedScrollOffset = 0;
  DateTime? _lastScrollSampleAt;
  int? _lastScheduledPage;
  int? _lastScheduledZoomBucket;
  List<int> _lastScheduledVisiblePages = const <int>[];
  int _viewerPublishCount = 0;

  @override
  ValueListenable<PdfViewportState> get viewport => _viewport;

  @override
  ValueListenable<PdfSessionState> get sessionState => _sessionState;

  @override
  ValueListenable<PdfRenderDiagnostics> get diagnostics => _diagnostics;

  @override
  ValueListenable<PdfOpenDiagnostics> get openDiagnostics => _openDiagnostics;

  @override
  ValueListenable<PdfTextSearchState> get textSearchState => _textSearchState;

  @override
  bool get supportsTextSearch => true;

  @override
  ValueListenable<PdfRenderedPageState> renderedPageStateFor(int pageNumber) {
    return _visiblePageStates.putIfAbsent(
      pageNumber,
      () => ValueNotifier(const PdfRenderedPageState()),
    );
  }

  @override
  Widget buildViewer({Key? key, EdgeInsets padding = EdgeInsets.zero}) {
    // Text selection depends on a real text layer from the PDF engine.
    // Image-only/scanned PDFs render fine, but they will not expose selectable text
    // or searchable text matches.
    return LayoutBuilder(
      builder: (context, constraints) {
        final isValid =
            constraints.hasBoundedWidth &&
            constraints.hasBoundedHeight &&
            constraints.maxWidth > 0 &&
            constraints.maxHeight > 0;
        final constraintsSummary =
            'min=${constraints.minWidth}x${constraints.minHeight}, '
            'max=${constraints.maxWidth}x${constraints.maxHeight}, '
            'bounded=${constraints.hasBoundedWidth}/${constraints.hasBoundedHeight}';
        if (_lastViewerConstraintsSummary != constraintsSummary) {
          _lastViewerConstraintsSummary = constraintsSummary;
          _updateOpenDiagnostics(
            (current) => current.copyWith(
              viewerBuildCount: current.viewerBuildCount + 1,
              lastConstraints: constraintsSummary,
            ),
            event: isValid
                ? 'Viewer built with valid constraints'
                : 'Viewer built with invalid constraints',
          );
        }
        if (isValid && _controller.isReady) {
          _scheduleControllerRefresh();
        }
        final fluentTheme = fluent.FluentTheme.of(context);
        final materialTheme = _buildViewerMaterialTheme(
          context,
          fluentTheme: fluentTheme,
        );
        return Theme(
          data: materialTheme,
          child: DefaultSelectionStyle(
            selectionColor: _kPdfSelectionColor,
            cursorColor: _kPdfSelectionHandleColor,
            child: Material(
              color: Colors.transparent,
              child: SizedBox.expand(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: padding.left,
                    top: padding.top,
                    right: padding.right,
                    bottom: padding.bottom,
                  ),
                  child: PdfViewer(
                    _documentRef,
                    key: key,
                    controller: _controller,
                    initialPageNumber: initialPageNumber,
                    params: PdfViewerParams(
                      backgroundColor: Colors.transparent,
                      loadingBannerBuilder:
                          (context, bytesDownloaded, totalBytes) {
                            final fluentTheme = fluent.FluentTheme.of(context);
                            return Center(
                              child: SizedBox(
                                width: 320,
                                child: Card(
                                  color: AppUiColors.toolbarFill(fluentTheme),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 16,
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                        SizedBox(width: 12),
                                        Expanded(
                                          child: Text(
                                            'Loading PDF document...',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                      errorBannerBuilder:
                          (context, error, stackTrace, documentRef) {
                            final fluentTheme = fluent.FluentTheme.of(context);
                            return Center(
                              child: SizedBox(
                                width: 460,
                                child: Card(
                                  color: AppUiColors.toolbarFill(fluentTheme),
                                  child: Padding(
                                    padding: const EdgeInsets.all(18),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Unable to open PDF',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          error.toString(),
                                          style: TextStyle(
                                            color:
                                                fluentTheme
                                                    .typography
                                                    .body
                                                    ?.color ??
                                                Colors.white70,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                      onDocumentLoadFinished: (documentRef, succeeded) {
                        _updateOpenDiagnostics(
                          (current) => current.copyWith(
                            documentLoadSucceeded: succeeded,
                          ),
                          event: succeeded
                              ? 'Document load finished'
                              : 'Document load failed',
                        );
                        if (!succeeded) {
                          _reportError(
                            'The PDF engine could not finish loading this document.',
                          );
                        }
                      },
                      margin: 18,
                      pageDropShadow: _pageDropShadow,
                      maxScale: 6.0,
                      panEnabled: true,
                      scaleEnabled: true,
                      progressivePageLoadEnabled: false,
                      maxImageBytesCachedOnMemory: 48 * 1024 * 1024,
                      horizontalCacheExtent: 0.2,
                      verticalCacheExtent: 0.35,
                      onePassRenderingScaleThreshold: 160 / 72,
                      onePassRenderingSizeThreshold: 1400,
                      behaviorControlParams: const PdfViewerBehaviorControlParams(
                        trailingPageLoadingDelay: Duration(milliseconds: 500),
                        enableLowResolutionPagePreview: true,
                        pageImageCachingDelay: Duration(milliseconds: 70),
                        partialImageLoadingDelay: Duration(milliseconds: 90),
                      ),
                      scrollByMouseWheel: _mouseWheelScrollFactor,
                      viewerOverlayBuilder: (context, size, handleLinkTap) => [
                        _PdfViewerScrollRail(
                          controller: _controller,
                          orientation: ScrollbarOrientation.right,
                          margin: _scrollOverlayMargin,
                        ),
                        _PdfViewerScrollRail(
                          controller: _controller,
                          orientation: ScrollbarOrientation.bottom,
                          margin: _scrollOverlayMargin,
                        ),
                        _PdfViewerScrollThumb(
                          controller: _controller,
                          orientation: ScrollbarOrientation.right,
                          margin: _scrollOverlayMargin,
                          thumbBuilder: _buildVerticalScrollThumb,
                        ),
                        _PdfViewerScrollThumb(
                          controller: _controller,
                          orientation: ScrollbarOrientation.bottom,
                          margin: _scrollOverlayMargin,
                          thumbBuilder: _buildHorizontalScrollThumb,
                        ),
                      ],
                      textSelectionParams: PdfTextSelectionParams(
                        enabled: true,
                        enableSelectionHandles: false,
                        onTextSelectionChange: (_) => _publishSelectionState(),
                      ),
                      buildContextMenu: _buildContextMenu,
                      onViewerReady: (document, controller) {
                        if (!_viewerReady.isCompleted) {
                          _viewerReady.complete();
                        }
                        _document = document;
                        _updateOpenDiagnostics(
                          (current) => current.copyWith(
                            viewerReady: true,
                            controllerReady: controller.isReady,
                            clearErrorMessage: true,
                          ),
                          event: 'Viewer ready',
                        );
                        _ensureTextSearcher();
                        _publishFromController(documentReady: true);
                        if (!_initialViewApplied) {
                          _initialViewApplied = true;
                          unawaited(_applyInitialView());
                        }
                      },
                      onPageChanged: (pageNumber) {
                        _publishFromController(pageNumberOverride: pageNumber);
                      },
                      onViewSizeChanged: (_, oldSize, controller) {
                        if (oldSize != null || controller.isReady) {
                          _publishFromController();
                          _scheduleFitReflow();
                        }
                      },
                      onInteractionEnd: (_) {
                        _publishFromController();
                      },
                      pagePaintCallbacks: [
                        _paintTextSearchMatches,
                        _paintDocumentAnnotations,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  ValueListenable<PdfRenderedPageState> thumbnailStateFor(int pageNumber) {
    return _thumbnailStates.putIfAbsent(
      pageNumber,
      () => ValueNotifier(const PdfRenderedPageState()),
    );
  }

  @override
  double pageAspectRatioFor(int pageNumber) {
    final document = _document;
    if (document == null ||
        pageNumber < 1 ||
        pageNumber > document.pages.length) {
      return 0.72;
    }
    final page = document.pages[pageNumber - 1];
    if (page.height == 0) {
      return 0.72;
    }
    return page.width / page.height;
  }

  ThemeData _buildViewerMaterialTheme(
    BuildContext context, {
    required fluent.FluentThemeData fluentTheme,
  }) {
    final baseTheme = Theme.of(context);
    final brightness = fluentTheme.brightness;
    final useWhiteTheme = AppUiColors.usesWhiteLightTheme(fluentTheme);
    final colorScheme = useWhiteTheme
        ? const ColorScheme(
            brightness: Brightness.light,
            primary: Color(0xFF6B7280),
            onPrimary: Colors.white,
            secondary: Color(0xFF9CA3AF),
            onSecondary: Color(0xFF111827),
            error: Color(0xFFB42318),
            onError: Colors.white,
            surface: Color(0xFFFFFFFF),
            onSurface: Color(0xFF111827),
          )
        : ColorScheme.fromSeed(
            seedColor: _kPdfSelectionHandleColor,
            brightness: brightness,
          );
    return baseTheme.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: Colors.transparent,
      cardColor: AppUiColors.toolbarFill(fluentTheme),
      shadowColor: AppUiColors.toolbarShadow(fluentTheme),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          final base = AppUiColors.scrollThumbFill(fluentTheme);
          if (states.contains(WidgetState.dragged)) {
            return base.withAlpha(245);
          }
          if (states.contains(WidgetState.hovered)) {
            return base.withAlpha(230);
          }
          return base.withAlpha(212);
        }),
        trackColor: WidgetStatePropertyAll(
          AppUiColors.scrollRailFill(fluentTheme),
        ),
        trackBorderColor: WidgetStatePropertyAll(
          AppUiColors.scrollRailStroke(fluentTheme),
        ),
      ),
      textSelectionTheme: const TextSelectionThemeData(
        selectionColor: _kPdfSelectionColor,
        cursorColor: _kPdfSelectionHandleColor,
        selectionHandleColor: _kPdfSelectionHandleColor,
      ),
    );
  }

  Widget? _buildContextMenu(
    BuildContext context,
    PdfViewerContextMenuBuilderParams params,
  ) {
    final items = <ContextMenuButtonItem>[
      if (params.isTextSelectionEnabled &&
          params.textSelectionDelegate.isCopyAllowed &&
          params.textSelectionDelegate.hasSelectedText)
        ContextMenuButtonItem(
          onPressed: () async {
            await _copySelectionText(params.textSelectionDelegate);
            params.dismissContextMenu();
            _publishSelectionState();
          },
          type: ContextMenuButtonType.copy,
        ),
      if (params.isTextSelectionEnabled &&
          !params.textSelectionDelegate.isSelectingAllText)
        ContextMenuButtonItem(
          onPressed: () async {
            await params.textSelectionDelegate.selectAllText();
            _publishSelectionState();
          },
          type: ContextMenuButtonType.selectAll,
        ),
    ];
    if (items.isEmpty) {
      return null;
    }
    return Align(
      alignment: Alignment.topLeft,
      child: AdaptiveTextSelectionToolbar.buttonItems(
        anchors: TextSelectionToolbarAnchors(
          primaryAnchor: params.anchorA,
          secondaryAnchor: params.anchorB,
        ),
        buttonItems: items,
      ),
    );
  }

  Future<bool> _copySelectionText(PdfTextSelectionDelegate selection) async {
    if (!selection.isCopyAllowed || !selection.hasSelectedText) {
      return false;
    }
    final ranges = await selection.getSelectedTextRanges();
    final text = PdfSelectionTextFormatter.formatRanges(ranges);
    if (text.isEmpty) {
      return false;
    }
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  }

  @override
  void updateThumbnailViewport({
    required int firstVisiblePage,
    required int lastVisiblePage,
    required int scrollDirection,
    required double thumbnailLogicalWidth,
  }) {
    final document = _document;
    if (document == null) {
      return;
    }
    final start = math.min(
      firstVisiblePage.clamp(1, document.pages.length),
      lastVisiblePage.clamp(1, document.pages.length),
    );
    final end = math.max(
      firstVisiblePage.clamp(1, document.pages.length),
      lastVisiblePage.clamp(1, document.pages.length),
    );
    _thumbnailPaneVisible = true;
    _thumbnailVisibleStart = start;
    _thumbnailVisibleEnd = end;
    _thumbnailScrollDirection = scrollDirection >= 0 ? 1 : -1;
    _thumbnailLogicalWidth =
        thumbnailLogicalWidth.isFinite && thumbnailLogicalWidth > 0
        ? thumbnailLogicalWidth
        : _defaultThumbnailLogicalWidth;
    _thumbnailSizeBucket = _thumbnailBucketForWidth(_thumbnailLogicalWidth);
    _scheduleThumbnailRenders();
  }

  @override
  void primeThumbnailBand({
    required int anchorPageNumber,
    int visiblePageCount = 8,
    double thumbnailLogicalWidth = 170,
  }) {
    final document = _document;
    if (document == null || document.pages.isEmpty) {
      return;
    }
    final pageCount = document.pages.length;
    final safeAnchor = anchorPageNumber.clamp(1, pageCount);
    final safeVisibleCount = visiblePageCount.clamp(1, pageCount);
    final halfBand = safeVisibleCount ~/ 2;
    final start = math.max(1, safeAnchor - halfBand);
    final end = math.min(pageCount, start + safeVisibleCount - 1);
    final normalizedStart = math.max(1, end - safeVisibleCount + 1);

    _thumbnailPaneVisible = true;
    _thumbnailVisibleStart = normalizedStart;
    _thumbnailVisibleEnd = end;
    _thumbnailScrollDirection = 1;
    _thumbnailLogicalWidth =
        thumbnailLogicalWidth.isFinite && thumbnailLogicalWidth > 0
        ? thumbnailLogicalWidth
        : _defaultThumbnailLogicalWidth;
    _thumbnailSizeBucket = _thumbnailBucketForWidth(_thumbnailLogicalWidth);
    _scheduleThumbnailRenders();
  }

  @override
  void suspendThumbnailRendering() {
    _thumbnailPaneVisible = false;
    _thumbnailVisibleStart = -1;
    _thumbnailVisibleEnd = -1;
    _thumbnailScrollDirection = 1;
    _thumbnailTrackedPages.clear();
    _thumbnailScheduler.clear();
    for (final handle in _thumbnailHandles.values) {
      handle.release();
    }
    _thumbnailHandles.clear();
    for (final notifier in _thumbnailStates.values) {
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(
          clearPreviewImage: true,
          isPreviewRendering: false,
        ),
      );
    }
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {..._scheduler.activeJobIds},
    );
  }

  @override
  Future<void> goToPage(int pageNumber) async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        final count = controller.pageCount;
        final target = pageNumber.clamp(1, math.max(1, count)) as int;
        await controller.goToPage(
          pageNumber: target,
          duration: _defaultAnimation,
        );
        _publishFromController(pageNumberOverride: target);
      }, fallback: null);
    });
  }

  @override
  Future<void> goToPreviousPage() async {
    final controller = await _awaitController();
    final current = controller.pageNumber ?? _sessionState.value.currentPage;
    await goToPage(current - 1);
  }

  @override
  Future<void> goToNextPage() async {
    final controller = await _awaitController();
    final current = controller.pageNumber ?? _sessionState.value.currentPage;
    await goToPage(current + 1);
  }

  @override
  Future<void> zoomIn() async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        _fitMode = PdfViewFitMode.custom;
        await controller.zoomUp(duration: _defaultAnimation);
        _publishFromController();
      }, fallback: null);
    });
  }

  @override
  Future<void> zoomOut() async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        _fitMode = PdfViewFitMode.custom;
        await controller.zoomDown(duration: _defaultAnimation);
        _publishFromController();
      }, fallback: null);
    });
  }

  @override
  Future<void> fitWidth() async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        final page = controller.pageNumber ?? _sessionState.value.currentPage;
        final matrix = controller.calcMatrixFitWidthForPage(pageNumber: page);
        _fitMode = PdfViewFitMode.fitWidth;
        await controller.goTo(matrix, duration: _defaultAnimation);
        _publishFromController(pageNumberOverride: page);
      }, fallback: null);
    });
  }

  @override
  Future<void> fitPage() async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        final page = controller.pageNumber ?? _sessionState.value.currentPage;
        final matrix = controller.calcMatrixForFit(pageNumber: page);
        _fitMode = PdfViewFitMode.fitPage;
        await controller.goTo(matrix, duration: _defaultAnimation);
        _publishFromController(pageNumberOverride: page);
      }, fallback: null);
    });
  }

  @override
  Future<void> actualSize() async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        final page = controller.pageNumber ?? _sessionState.value.currentPage;
        final pageRect = controller.layout.pageLayouts[page - 1];
        _fitMode = PdfViewFitMode.actualSize;
        await controller.goTo(
          controller.calcMatrixFor(pageRect.center, zoom: 1.0),
          duration: _defaultAnimation,
        );
        _publishFromController(pageNumberOverride: page);
      }, fallback: null);
    });
  }

  @override
  Future<void> restoreView({
    required int pageNumber,
    double? zoomLevel,
    required PdfViewFitMode fitMode,
  }) async {
    await _enqueueViewportOperation(() async {
      await _withOperationalController<void>((controller) async {
        await _clearSelectionBeforeViewportMutation(controller);
        final target =
            pageNumber.clamp(1, math.max(1, controller.pageCount)) as int;
        switch (fitMode) {
          case PdfViewFitMode.fitWidth:
            _fitMode = PdfViewFitMode.fitWidth;
            await controller.goTo(
              controller.calcMatrixFitWidthForPage(pageNumber: target),
              duration: Duration.zero,
            );
          case PdfViewFitMode.fitPage:
            _fitMode = PdfViewFitMode.fitPage;
            await controller.goTo(
              controller.calcMatrixForFit(pageNumber: target),
              duration: Duration.zero,
            );
          case PdfViewFitMode.actualSize:
            final pageRect = controller.layout.pageLayouts[target - 1];
            _fitMode = PdfViewFitMode.actualSize;
            await controller.goTo(
              controller.calcMatrixFor(pageRect.center, zoom: 1.0),
              duration: Duration.zero,
            );
          case PdfViewFitMode.custom:
            _fitMode = PdfViewFitMode.custom;
            await controller.goToPage(
              pageNumber: target,
              duration: Duration.zero,
            );
            await controller.setZoom(
              controller.centerPosition,
              zoomLevel ?? controller.currentZoom,
              duration: Duration.zero,
            );
        }
        _publishFromController(pageNumberOverride: target);
      }, fallback: null);
    });
  }

  @override
  Future<void> setInteractionMode(PdfInteractionMode mode) async {
    _publishSelectionState();
  }

  @override
  Future<bool> copySelection() async {
    final result = await _withOperationalController<bool>(
      (controller) => _copySelectionText(controller.textSelectionDelegate),
      fallback: false,
    );
    _publishSelectionState();
    return result;
  }

  @override
  Future<void> clearSelection() async {
    await _withOperationalController<void>((controller) async {
      await controller.textSelectionDelegate.clearTextSelection();
    }, fallback: null);
    _publishSelectionState();
  }

  @override
  Future<String> selectedText() async {
    return _withOperationalController<String>(
      (controller) => controller.textSelectionDelegate.getSelectedText(),
      fallback: '',
    );
  }

  @override
  Future<List<PdfPageTextRange>> selectedTextRanges() async {
    return _withOperationalController<List<PdfPageTextRange>>(
      (controller) => controller.textSelectionDelegate.getSelectedTextRanges(),
      fallback: const <PdfPageTextRange>[],
    );
  }

  @override
  Future<void> startTextSearch(
    String query, {
    bool caseInsensitive = true,
    bool goToFirstMatch = true,
  }) async {
    await _withOperationalController<void>(
      (controller) async {},
      fallback: null,
    );
    final normalized = query.trim();
    if (normalized.isEmpty) {
      resetTextSearch();
      return;
    }
    _searchQuery = normalized;
    final textSearcher = _ensureTextSearcher();
    if (textSearcher == null) {
      _textSearchState.value = _textSearchState.value.copyWith(
        query: _searchQuery,
        isSearching: false,
        totalMatches: 0,
        clearCurrentMatchIndex: true,
        error: 'Text search is not available until the PDF viewer is ready.',
      );
      return;
    }
    textSearcher.startTextSearch(
      _searchPatternForQuery(normalized),
      caseInsensitive: caseInsensitive,
      goToFirstMatch: goToFirstMatch,
      searchImmediately: true,
    );
    _handleTextSearcherChanged();
  }

  Pattern _searchPatternForQuery(String query) {
    if (!_containsRtlScript(query)) {
      return query;
    }
    final forward = _rtlSearchRegexSource(query);
    final reversed = _rtlSearchRegexSource(_reverseByRunes(query));
    final source = forward == reversed ? forward : '(?:$forward)|(?:$reversed)';
    return RegExp(source, caseSensitive: false, unicode: true);
  }

  String _rtlSearchRegexSource(String query) {
    final buffer = StringBuffer();
    var lastWasFlexibleGap = false;
    for (final rune in query.runes) {
      final char = String.fromCharCode(rune);
      if (_isBidiControl(rune) || _isRtlCombiningMark(rune)) {
        continue;
      }
      if (_isFlexibleSearchSeparator(rune)) {
        if (!lastWasFlexibleGap && buffer.isNotEmpty) {
          buffer.write(_flexibleSearchSeparatorPattern);
          lastWasFlexibleGap = true;
        }
        continue;
      }
      buffer.write(_regexSourceForRtlChar(char));
      buffer.write(_rtlCombiningMarksPattern);
      lastWasFlexibleGap = false;
    }
    return buffer.isEmpty ? RegExp.escape(query) : buffer.toString();
  }

  String _regexSourceForRtlChar(String char) {
    return switch (char) {
      '\u05DA' || '\u05DB' => '[\u05DA\u05DB]',
      '\u05DD' || '\u05DE' => '[\u05DD\u05DE]',
      '\u05DF' || '\u05E0' => '[\u05DF\u05E0]',
      '\u05E3' || '\u05E4' => '[\u05E3\u05E4]',
      '\u05E5' || '\u05E6' => '[\u05E5\u05E6]',
      _ => RegExp.escape(char),
    };
  }

  String _reverseByRunes(String value) {
    return String.fromCharCodes(value.runes.toList(growable: false).reversed);
  }

  bool _containsRtlScript(String value) {
    return value.runes.any(_isRtlScript);
  }

  bool _isRtlScript(int rune) {
    return (rune >= 0x0590 && rune <= 0x08FF) ||
        (rune >= 0xFB1D && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF);
  }

  bool _isRtlCombiningMark(int rune) {
    return (rune >= 0x0591 && rune <= 0x05C7) ||
        (rune >= 0x0610 && rune <= 0x061A) ||
        (rune >= 0x064B && rune <= 0x065F) ||
        (rune >= 0x0670 && rune <= 0x0670) ||
        (rune >= 0x06D6 && rune <= 0x06ED);
  }

  bool _isBidiControl(int rune) {
    return rune == 0x200E ||
        rune == 0x200F ||
        (rune >= 0x202A && rune <= 0x202E) ||
        (rune >= 0x2066 && rune <= 0x2069);
  }

  bool _isFlexibleSearchSeparator(int rune) {
    return rune <= 0x20 ||
        rune == 0x00A0 ||
        rune == 0x05BE ||
        rune == 0x05F3 ||
        rune == 0x05F4 ||
        rune == 0x0022 ||
        rune == 0x0027 ||
        rune == 0x2018 ||
        rune == 0x2019 ||
        rune == 0x201C ||
        rune == 0x201D ||
        rune == 0x002D ||
        (rune >= 0x2010 && rune <= 0x2015);
  }

  static const String _rtlCombiningMarksPattern =
      r'[\u0591-\u05C7\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED]*';
  static const String _flexibleSearchSeparatorPattern =
      r"""[\s\u00A0\u05BE\u05F3\u05F4"'\u2018\u2019\u201C\u201D\u2010-\u2015-]*""";

  @override
  Future<int?> goToNextMatch() async {
    if (_searchQuery.isEmpty) {
      return null;
    }
    final textSearcher = _textSearcher;
    if (textSearcher == null) {
      return null;
    }
    final index = await textSearcher.goToNextMatch();
    _handleTextSearcherChanged();
    return index;
  }

  @override
  Future<int?> goToPreviousMatch() async {
    if (_searchQuery.isEmpty) {
      return null;
    }
    final textSearcher = _textSearcher;
    if (textSearcher == null) {
      return null;
    }
    final index = await textSearcher.goToPrevMatch();
    _handleTextSearcherChanged();
    return index;
  }

  @override
  Future<List<PdfOutlineNode>> loadOutline() {
    return _outlineFuture ??= _loadOutlineInternal();
  }

  Future<List<PdfOutlineNode>> _loadOutlineInternal() async {
    try {
      if (_document == null) {
        await _viewerReady.future;
      }
      if (_disposed || _document == null) {
        return const <PdfOutlineNode>[];
      }
      return List<PdfOutlineNode>.unmodifiable(await _document!.loadOutline());
    } catch (error, stackTrace) {
      runtimeDiagnostics?.record(
        'pdf-outline-load',
        'Failed to load the PDF outline.',
        error: error,
        stackTrace: stackTrace,
      );
      return const <PdfOutlineNode>[];
    }
  }

  @override
  void resetTextSearch() {
    _searchQuery = '';
    _textSearcher?.resetTextSearch();
    _textSearchState.value = _textSearchState.value.copyWith(
      query: '',
      totalMatches: 0,
      isSearching: false,
      clearCurrentMatchIndex: true,
      clearError: true,
    );
  }

  @override
  PdfPageHitTestResult? hitTestViewerPosition(Offset localPosition) {
    if (!_controller.isReady) {
      return null;
    }
    return _controller.getPdfPageHitTestResult(
      localPosition,
      useDocumentLayoutCoordinates: false,
    );
  }

  @override
  void setDocumentAnnotations(List<PdfDocumentAnnotation> annotations) {
    _documentAnnotations = List<PdfDocumentAnnotation>.unmodifiable(
      annotations,
    );
  }

  @override
  void refreshOverlays() {
    if (_controller.isReady) {
      _controller.invalidate();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pendingViewportSelectionState = null;
    _visibleFullQualityDebounce?.cancel();
    _fitReflowDebounce?.cancel();
    _controller.removeListener(_handleControllerChanged);
    _removeDocumentListener();
    _textSearcher?.removeListener(_handleTextSearcherChanged);
    _textSearcher?.dispose();
    _scheduler.dispose();
    _thumbnailScheduler.dispose();
    for (final notifier in _visiblePageStates.values) {
      notifier.value.dispose();
    }
    for (final handle in _visiblePreviewHandles.values) {
      handle.release();
    }
    for (final handle in _visibleFullHandles.values) {
      handle.release();
    }
    for (final notifier in _thumbnailStates.values) {
      notifier.value.dispose();
    }
    for (final handle in _thumbnailHandles.values) {
      handle.release();
    }
    _visiblePreviewHandles.clear();
    _visibleFullHandles.clear();
    _thumbnailHandles.clear();
  }

  Future<void> _verifyDocumentBeforeViewerLoad() async {
    _updateOpenDiagnostics(
      (current) => current.copyWith(documentLoadStarted: true),
      event: 'Starting document preflight',
    );
    try {
      final file = File(filePath);
      final exists = await file.exists();
      final size = exists ? await file.length() : null;
      _updateOpenDiagnostics(
        (current) => current.copyWith(fileExists: exists, fileSizeBytes: size),
        event: exists ? 'Verified file exists' : 'File path does not exist',
      );
      if (!exists) {
        _reportError('The PDF file does not exist: $filePath');
        return;
      }

      _updateOpenDiagnostics(
        (current) => current.copyWith(clearErrorMessage: true),
        event: 'File preflight passed; PdfViewer owns document loading',
      );
    } catch (error, stackTrace) {
      _reportError(
        'PDF initialization failed for "$filePath": $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<PdfViewerController> _awaitController() async {
    if (_controller.isReady) {
      return _controller;
    }
    await _viewerReady.future;
    return _controller;
  }

  Future<void> _applyInitialView() async {
    switch (initialFitMode) {
      case PdfViewFitMode.fitWidth:
        await fitWidth();
      case PdfViewFitMode.fitPage:
        await fitPage();
      case PdfViewFitMode.actualSize:
        await actualSize();
      case PdfViewFitMode.custom:
        final controller = await _awaitController();
        final zoom = initialZoomLevel ?? controller.currentZoom;
        final center = controller.centerPosition;
        _fitMode = PdfViewFitMode.custom;
        await controller.setZoom(center, zoom, duration: Duration.zero);
        _publishFromController();
    }
  }

  void _scheduleControllerRefresh() {
    if (_controllerRefreshScheduled || _disposed) {
      return;
    }
    _controllerRefreshScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _controllerRefreshScheduled = false;
      if (_disposed ||
          !_controller.isReady ||
          !_isControllerOperational(_controller)) {
        return;
      }
      _publishFromController(documentReady: true);
    });
  }

  void _handleDocumentChanged() {
    final error = _documentListenable.error;
    if (error != null) {
      _reportError(
        'The PDF engine reported a document load error: $error',
        error: error,
        stackTrace: _documentListenable.stackTrace,
      );
      return;
    }

    final document = _documentListenable.document;
    if (document == null) {
      return;
    }
    _document = document;
    _updateOpenDiagnostics(
      (current) => current.copyWith(
        documentLoadSucceeded: true,
        clearErrorMessage: true,
      ),
      event: 'Document object available (${document.pages.length} pages)',
    );
    _publishFromController(documentReady: _controller.isReady);
  }

  void _handleControllerChanged() {
    _publishFromController();
  }

  double get _mouseWheelScrollFactor {
    return switch (scrollSpeedResolver()) {
      MouseWheelScrollSpeedPreset.relaxed => 0.18,
      MouseWheelScrollSpeedPreset.standard => 0.24,
      MouseWheelScrollSpeedPreset.fast => 0.30,
    };
  }

  Widget _buildScrollThumbShell(BuildContext context) {
    final theme = fluent.FluentTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppUiColors.scrollThumbFill(theme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppUiColors.scrollThumbStroke(theme)),
        boxShadow: [
          BoxShadow(
            color: AppUiColors.toolbarShadow(theme),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: const SizedBox.expand(),
    );
  }

  Widget _buildVerticalScrollThumb(
    BuildContext context,
    Size thumbSize,
    int? pageNumber,
    PdfViewerController controller,
  ) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildScrollThumbShell(context),
        Center(
          child: Text(
            pageNumber?.toString() ?? '',
            style: TextStyle(
              color: AppUiColors.scrollThumbText(
                fluent.FluentTheme.of(context),
              ),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHorizontalScrollThumb(
    BuildContext context,
    Size thumbSize,
    int? pageNumber,
    PdfViewerController controller,
  ) {
    return _buildScrollThumbShell(context);
  }

  PdfTextSearcher? _ensureTextSearcher() {
    if (_textSearcher != null) {
      return _textSearcher;
    }
    if (!_controller.isReady) {
      return null;
    }
    final textSearcher = PdfTextSearcher(_controller);
    textSearcher.addListener(_handleTextSearcherChanged);
    _textSearcher = textSearcher;
    return textSearcher;
  }

  void _handleTextSearcherChanged() {
    final textSearcher = _textSearcher;
    if (textSearcher == null) {
      _textSearchState.value = _textSearchState.value.copyWith(
        query: _searchQuery,
        isSearching: false,
        totalMatches: 0,
        clearCurrentMatchIndex: true,
        clearError: true,
      );
      return;
    }
    final totalMatches = textSearcher.matches.length;
    final currentIndex = textSearcher.currentIndex;
    _textSearchState.value = _textSearchState.value.copyWith(
      query: _searchQuery,
      isSearching: textSearcher.isSearching,
      totalMatches: totalMatches,
      currentMatchIndex: currentIndex == null ? null : currentIndex + 1,
      clearCurrentMatchIndex: currentIndex == null,
      clearError: true,
    );
  }

  void _paintTextSearchMatches(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    _textSearcher?.pageTextMatchPaintCallback(canvas, pageRect, page);
  }

  void _paintDocumentAnnotations(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
  ) {
    for (final annotation in _documentAnnotations) {
      if (annotation.pageNumber != page.pageNumber) {
        continue;
      }
      switch (annotation.kind) {
        case PdfAnnotationKind.highlight:
          _paintHighlight(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.underline:
          _paintUnderline(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.strikeout:
          _paintStrikeout(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.squiggly:
          _paintSquiggly(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.note:
          _paintNoteMarker(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.ink:
          _paintInk(canvas, pageRect, page, annotation);
          break;
        case PdfAnnotationKind.rectangle:
          _paintShape(canvas, pageRect, page, annotation, isEllipse: false);
          break;
        case PdfAnnotationKind.ellipse:
          _paintShape(canvas, pageRect, page, annotation, isEllipse: true);
          break;
        case PdfAnnotationKind.signature:
          _paintSignature(canvas, pageRect, page, annotation);
          break;
      }
    }
  }

  void _paintHighlight(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    final paint = Paint()..color = Color(annotation.colorValue).withAlpha(92);
    for (final rect in annotation.rects) {
      canvas.drawRect(_annotationRectToCanvas(rect, pageRect, page), paint);
    }
  }

  void _paintUnderline(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    final paint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = annotation.strokeWidth
      ..style = PaintingStyle.stroke;
    for (final rect in annotation.rects) {
      final target = _annotationRectToCanvas(rect, pageRect, page);
      final y = target.bottom - 1.5;
      canvas.drawLine(Offset(target.left, y), Offset(target.right, y), paint);
    }
  }

  void _paintStrikeout(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    final paint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = annotation.strokeWidth
      ..style = PaintingStyle.stroke;
    for (final rect in annotation.rects) {
      final target = _annotationRectToCanvas(rect, pageRect, page);
      final y = target.center.dy;
      canvas.drawLine(Offset(target.left, y), Offset(target.right, y), paint);
    }
  }

  void _paintSquiggly(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    final paint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = annotation.strokeWidth
      ..style = PaintingStyle.stroke;
    for (final rect in annotation.rects) {
      final target = _annotationRectToCanvas(rect, pageRect, page);
      final path = Path();
      const step = 6.0;
      final baseY = target.bottom - 2.5;
      var x = target.left;
      var up = true;
      path.moveTo(x, baseY);
      while (x < target.right) {
        final nextX = math.min(target.right, x + step);
        path.lineTo(nextX, baseY + (up ? -2.5 : 2.5));
        x = nextX;
        up = !up;
      }
      canvas.drawPath(path, paint);
    }
  }

  void _paintNoteMarker(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    if (annotation.rects.isEmpty) {
      return;
    }
    final rect = _annotationRectToCanvas(
      annotation.rects.first,
      pageRect,
      page,
    );
    final markerRect = Rect.fromLTWH(rect.left, rect.top, 14, 14);
    final fill = Paint()..color = Color(annotation.colorValue);
    canvas.drawRRect(
      RRect.fromRectAndRadius(markerRect, const Radius.circular(3)),
      fill,
    );
  }

  void _paintInk(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    if (annotation.rects.isEmpty || annotation.signatureStrokes.isEmpty) {
      return;
    }
    final target = _annotationRectToCanvas(
      annotation.rects.first,
      pageRect,
      page,
    );
    final paint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = annotation.strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in annotation.signatureStrokes) {
      if (stroke.isEmpty) {
        continue;
      }
      if (stroke.length == 1) {
        canvas.drawCircle(
          Offset(
            target.left + (stroke.first.x * target.width),
            target.top + (stroke.first.y * target.height),
          ),
          annotation.strokeWidth * 0.5,
          Paint()..color = Color(annotation.colorValue),
        );
        continue;
      }
      final path = Path()
        ..moveTo(
          target.left + (stroke.first.x * target.width),
          target.top + (stroke.first.y * target.height),
        );
      for (final point in stroke.skip(1)) {
        path.lineTo(
          target.left + (point.x * target.width),
          target.top + (point.y * target.height),
        );
      }
      canvas.drawPath(path, paint);
    }
  }

  void _paintShape(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation, {
    required bool isEllipse,
  }) {
    if (annotation.rects.isEmpty) {
      return;
    }
    final target = _annotationRectToCanvas(
      annotation.rects.first,
      pageRect,
      page,
    );
    final paint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = annotation.strokeWidth
      ..style = PaintingStyle.stroke;
    if (isEllipse) {
      canvas.drawOval(target, paint);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(target, const Radius.circular(8)),
        paint,
      );
    }
  }

  void _paintSignature(
    ui.Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfDocumentAnnotation annotation,
  ) {
    if (annotation.rects.isEmpty || annotation.signatureStrokes.isEmpty) {
      return;
    }
    final target = _annotationRectToCanvas(
      annotation.rects.first,
      pageRect,
      page,
    );
    final framePaint = Paint()
      ..color = Color(annotation.colorValue).withAlpha(70)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRRect(
      RRect.fromRectAndRadius(target, const Radius.circular(6)),
      framePaint,
    );
    final strokePaint = Paint()
      ..color = Color(annotation.colorValue)
      ..strokeWidth = math.max(1.4, target.height * 0.03)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in annotation.signatureStrokes) {
      if (stroke.length < 2) {
        continue;
      }
      final path = Path()
        ..moveTo(
          target.left + (stroke.first.x * target.width),
          target.top + (stroke.first.y * target.height),
        );
      for (final point in stroke.skip(1)) {
        path.lineTo(
          target.left + (point.x * target.width),
          target.top + (point.y * target.height),
        );
      }
      canvas.drawPath(path, strokePaint);
    }
  }

  Rect _annotationRectToCanvas(
    PdfAnnotationRectData rect,
    Rect pageRect,
    PdfPage page,
  ) {
    return PdfRect(rect.left, rect.top, rect.right, rect.bottom)
        .toRect(page: page, scaledPageSize: pageRect.size)
        .translate(pageRect.left, pageRect.top);
  }

  void _publishFromController({bool? documentReady, int? pageNumberOverride}) {
    final controller = _controller;
    final document = _document;
    _viewerPublishCount += 1;
    final pageCount = document?.pages.length ?? _sessionState.value.pageCount;
    final visiblePages = controller.isReady
        ? _visiblePagesForController(controller)
        : _sessionState.value.visiblePages;
    final controllerPage = controller.isReady ? controller.pageNumber : null;
    final currentPage =
        pageNumberOverride ??
        controllerPage ??
        (visiblePages.isNotEmpty
            ? visiblePages.first.pageNumber
            : _sessionState.value.currentPage);
    final zoom = controller.isReady
        ? controller.currentZoom
        : (_viewport.value.zoomLevel ?? _sessionState.value.zoom);
    final visibleRect = controller.isReady ? controller.visibleRect : Rect.zero;
    final boundaryMargin = controller.isReady
        ? controller.params.boundaryMargin
        : null;
    final documentSize = controller.isReady
        ? controller.documentSize
        : Size.zero;
    final verticalDocumentExtent = !controller.isReady
        ? 0.0
        : boundaryMargin == null || boundaryMargin.vertical.isInfinite
        ? documentSize.height
        : documentSize.height + boundaryMargin.vertical;
    final horizontalDocumentExtent = !controller.isReady
        ? 0.0
        : boundaryMargin == null || boundaryMargin.horizontal.isInfinite
        ? documentSize.width
        : documentSize.width + boundaryMargin.horizontal;
    final hasVerticalScrollbar =
        controller.isReady && verticalDocumentExtent > visibleRect.height;
    final hasHorizontalScrollbar =
        controller.isReady && horizontalDocumentExtent > visibleRect.width;
    final nextOffset = visibleRect.top;
    final now = DateTime.now();
    final elapsedMs = _lastScrollSampleAt == null
        ? 0
        : now.difference(_lastScrollSampleAt!).inMilliseconds;
    final deltaOffset = nextOffset - _lastPublishedScrollOffset;
    final scrollDirection = deltaOffset.abs() < 0.5
        ? _sessionState.value.scrollDirection
        : deltaOffset.isNegative
        ? -1
        : 1;
    final scrollVelocity = elapsedMs <= 0
        ? 0.0
        : (deltaOffset.abs() / elapsedMs) * 1000;
    _lastPublishedScrollOffset = nextOffset;
    _lastScrollSampleAt = now;
    _sessionState.value = _sessionState.value.copyWith(
      currentPage: currentPage,
      zoom: zoom,
      pageCount: pageCount,
      visiblePages: visiblePages,
      scrollOffset: nextOffset,
      viewportWidth: controller.isReady
          ? controller.viewSize.width
          : _sessionState.value.viewportWidth,
      viewportHeight: controller.isReady
          ? controller.viewSize.height
          : _sessionState.value.viewportHeight,
      scrollDirection: scrollDirection,
      scrollVelocity: scrollVelocity,
      fitMode: _fitMode,
      documentReady: documentReady ?? controller.isReady,
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
      clearError: true,
    );
    final nextViewport = _viewport.value.copyWith(
      pageNumber: currentPage,
      pageCount: pageCount,
      zoomLevel: zoom,
      fitMode: _fitMode,
      isReady: documentReady ?? controller.isReady,
      hasVerticalScrollbar: hasVerticalScrollbar,
      hasHorizontalScrollbar: hasHorizontalScrollbar,
      clearError: true,
    );
    if (nextViewport != _viewport.value) {
      _viewport.value = nextViewport;
    }
    _updateOpenDiagnostics(
      (current) => current.copyWith(
        controllerReady: controller.isReady,
        viewerReady: documentReady ?? controller.isReady,
        clearErrorMessage: true,
      ),
    );
    _publishSelectionState();
    _diagnostics.value = _diagnostics.value.copyWith(
      visiblePages: visiblePages
          .map((item) => item.pageNumber)
          .toList(growable: false),
      viewerPublishCount: _viewerPublishCount,
    );
    _maybeWarmMainPageBitmaps(
      visiblePages: visiblePages,
      currentPage: currentPage,
      zoom: zoom,
    );
    if (_thumbnailPaneVisible) {
      _scheduleThumbnailRenders();
    }
  }

  void _reportError(String message, {Object? error, StackTrace? stackTrace}) {
    runtimeDiagnostics?.record(
      'pdf-open',
      message,
      error: error,
      stackTrace: stackTrace,
    );
    _updateOpenDiagnostics(
      (current) => current.copyWith(errorMessage: message),
      event: message,
    );
    _viewport.value = _viewport.value.copyWith(error: message);
    _sessionState.value = _sessionState.value.copyWith(error: message);
  }

  void _updateOpenDiagnostics(
    PdfOpenDiagnostics Function(PdfOpenDiagnostics current) transform, {
    String? event,
  }) {
    if (_disposed) {
      return;
    }
    var next = transform(_pendingOpenDiagnostics ?? _openDiagnostics.value);
    if (event != null && event.isNotEmpty) {
      next = next.appendEvent(
        '${DateTime.now().toUtc().toIso8601String()} '
        '+${_openStopwatch.elapsedMilliseconds}ms $event',
      );
    }
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _pendingOpenDiagnostics = next;
      if (_openDiagnosticsFlushScheduled) {
        return;
      }
      _openDiagnosticsFlushScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _openDiagnosticsFlushScheduled = false;
        if (_disposed) {
          _pendingOpenDiagnostics = null;
          return;
        }
        final pending = _pendingOpenDiagnostics;
        _pendingOpenDiagnostics = null;
        if (pending != null) {
          _openDiagnostics.value = pending;
        }
      });
      return;
    }
    _pendingOpenDiagnostics = null;
    _openDiagnostics.value = next;
  }

  Future<void> _enqueueViewportOperation(Future<void> Function() operation) {
    _viewportOperationQueue = _viewportOperationQueue
        .catchError((_) {})
        .then((_) => operation());
    return _viewportOperationQueue;
  }

  Future<T> _withOperationalController<T>(
    Future<T> Function(PdfViewerController controller) action, {
    required T fallback,
  }) async {
    Object? lastError;
    StackTrace? lastStackTrace;
    for (var attempt = 0; attempt < _controllerRetryAttempts; attempt++) {
      final controller = await _awaitController();
      if (!_isControllerOperational(controller)) {
        await _waitForControllerRetry();
        continue;
      }
      try {
        return await action(controller);
      } catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;
        if (attempt + 1 < _controllerRetryAttempts) {
          await _waitForControllerRetry();
          continue;
        }
      }
    }
    if (lastError != null) {
      runtimeDiagnostics?.record(
        'pdf-controller-transition',
        'PDF controller operation failed after retries.',
        error: lastError,
        stackTrace: lastStackTrace,
      );
    }
    _scheduleControllerRefresh();
    return fallback;
  }

  bool _isControllerOperational(PdfViewerController controller) {
    if (!controller.isReady) {
      return false;
    }
    final viewSize = controller.viewSize;
    if (viewSize.isEmpty) {
      return false;
    }
    if (_document == null || controller.layout.pageLayouts.isEmpty) {
      return false;
    }
    return true;
  }

  Future<void> _waitForControllerRetry() async {
    await SchedulerBinding.instance.endOfFrame;
    if (_controllerRetryDelay > Duration.zero) {
      await Future<void>.delayed(_controllerRetryDelay);
    }
  }

  Future<void> _clearSelectionBeforeViewportMutation(
    PdfViewerController controller,
  ) async {
    try {
      if (!controller.textSelectionDelegate.hasSelectedText) {
        return;
      }
      await controller.textSelectionDelegate.clearTextSelection();
    } catch (_) {
      // If text selection state is temporarily unavailable, continue with the
      // viewport change instead of aborting page navigation.
      return;
    }
    _publishSelectionState();
  }

  void _scheduleFitReflow() {
    if (!_controller.isReady || !_initialViewApplied) {
      return;
    }
    if (_fitMode != PdfViewFitMode.fitWidth &&
        _fitMode != PdfViewFitMode.fitPage) {
      return;
    }
    _fitReflowDebounce?.cancel();
    _fitReflowDebounce = Timer(_fitReflowDebounceDuration, () {
      unawaited(
        _enqueueViewportOperation(() async {
          final controller = await _awaitController();
          final page = controller.pageNumber ?? _sessionState.value.currentPage;
          final matrix = _fitMode == PdfViewFitMode.fitWidth
              ? controller.calcMatrixFitWidthForPage(pageNumber: page)
              : controller.calcMatrixForFit(pageNumber: page);
          await controller.goTo(matrix, duration: Duration.zero);
          _publishFromController(pageNumberOverride: page);
        }),
      );
    });
  }

  void _publishSelectionState() {
    final nextState = !_controller.isReady
        ? _viewport.value.copyWith(
            canCopySelection: false,
            hasSelectedText: false,
          )
        : (() {
            try {
              final selection = _controller.textSelectionDelegate;
              return _viewport.value.copyWith(
                canCopySelection: selection.isCopyAllowed,
                hasSelectedText: selection.hasSelectedText,
              );
            } catch (_) {
              return _viewport.value.copyWith(
                canCopySelection: false,
                hasSelectedText: false,
              );
            }
          })();
    if (_disposed) {
      return;
    }
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _pendingViewportSelectionState = nextState;
      if (_viewportSelectionFlushScheduled) {
        return;
      }
      _viewportSelectionFlushScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _viewportSelectionFlushScheduled = false;
        if (_disposed) {
          _pendingViewportSelectionState = null;
          return;
        }
        final pending = _pendingViewportSelectionState;
        _pendingViewportSelectionState = null;
        if (pending != null && pending != _viewport.value) {
          _viewport.value = pending;
        }
      });
      return;
    }
    _pendingViewportSelectionState = null;
    if (nextState != _viewport.value) {
      _viewport.value = nextState;
    }
  }

  List<PdfVisiblePage> _visiblePagesForController(
    PdfViewerController controller,
  ) {
    if (!controller.isReady) {
      return const <PdfVisiblePage>[];
    }
    final visibleRect = controller.visibleRect;
    final center = visibleRect.center;
    final pages = <PdfVisiblePage>[];
    for (var i = 0; i < controller.layout.pageLayouts.length; i++) {
      final rect = controller.layout.pageLayouts[i];
      final intersection = rect.intersect(visibleRect);
      if (intersection.isEmpty) {
        continue;
      }
      final fraction =
          (intersection.width * intersection.height) /
          (rect.width * rect.height);
      pages.add(
        PdfVisiblePage(
          pageNumber: i + 1,
          visibleFraction: fraction.clamp(0, 1).toDouble(),
          centerDistance: (rect.center - center).distance,
          extentBefore: rect.top - visibleRect.top,
          extentAfter: rect.bottom - visibleRect.bottom,
        ),
      );
    }
    pages.sort((a, b) {
      final byFraction = b.visibleFraction.compareTo(a.visibleFraction);
      if (byFraction != 0) {
        return byFraction;
      }
      return a.centerDistance.compareTo(b.centerDistance);
    });
    return pages;
  }

  void _scheduleThumbnailRenders() {
    final document = _document;
    if (document == null || !_thumbnailPaneVisible) {
      _thumbnailTrackedPages.clear();
      _thumbnailScheduler.clear();
      return;
    }
    final pageCount = document.pages.length;
    final currentPage = _sessionState.value.currentPage
        .clamp(1, pageCount)
        .toInt();
    final visibleStart = _thumbnailVisibleStart.clamp(1, pageCount).toInt();
    final visibleEnd = _thumbnailVisibleEnd.clamp(1, pageCount).toInt();
    final visiblePages = <int>[
      for (var page = visibleStart; page <= visibleEnd; page++) page,
    ];
    final trackedPages = <int>{currentPage};
    trackedPages.addAll(visiblePages);
    final leadStart = _thumbnailScrollDirection >= 0
        ? visibleEnd + 1
        : visibleStart - 3;
    final trailStart = _thumbnailScrollDirection >= 0
        ? visibleStart - 1
        : visibleEnd + 1;
    for (var delta = 0; delta < 3; delta++) {
      final leadPage = leadStart + delta;
      if (leadPage >= 1 && leadPage <= pageCount) {
        trackedPages.add(leadPage);
      }
    }
    for (var delta = 0; delta < 1; delta++) {
      final trailPage = trailStart + delta;
      if (trailPage >= 1 && trailPage <= pageCount) {
        trackedPages.add(trailPage);
      }
    }

    final requests = <PdfRenderRequest>[];
    var cacheHits = 0;
    var cacheMisses = 0;
    final targetWidth = _thumbnailTargetWidthForLogicalWidth(
      _thumbnailLogicalWidth,
    );

    void addRequest(int pageNumber, int priority) {
      if (!trackedPages.contains(pageNumber) ||
          pageNumber < 1 ||
          pageNumber > pageCount) {
        return;
      }
      final key = _cacheKeyFor(
        pageNumber,
        PdfRenderStage.thumbnail,
        _thumbnailSizeBucket,
      );
      if (_bitmapCache.contains(key)) {
        cacheHits += 1;
        return;
      }
      if (_runningOrQueued(
        _thumbnailScheduler.activeJobIds,
        requests,
        key.id,
      )) {
        return;
      }
      cacheMisses += 1;
      final page = document.pages[pageNumber - 1];
      final targetHeight = (targetWidth * (page.height / page.width))
          .clamp(140, 460)
          .toDouble();
      requests.add(
        PdfRenderRequest(
          page: page,
          key: key,
          priority: priority,
          targetWidth: targetWidth,
          targetHeight: targetHeight,
        ),
      );
    }

    addRequest(currentPage, 3000);

    for (final pageNumber in visiblePages) {
      if (pageNumber == currentPage) {
        continue;
      }
      final distance = (pageNumber - currentPage).abs();
      addRequest(pageNumber, distance <= 1 ? 2200 : 2000 - (distance * 40));
    }

    for (final pageNumber in trackedPages) {
      if (pageNumber == currentPage || visiblePages.contains(pageNumber)) {
        continue;
      }
      final isAhead = _thumbnailScrollDirection >= 0
          ? pageNumber > visibleEnd
          : pageNumber < visibleStart;
      final distance = (pageNumber - currentPage).abs();
      addRequest(
        pageNumber,
        (isAhead ? 1800 : 1500) - (distance * 35),
      );
    }

    _thumbnailTrackedPages
      ..clear()
      ..addAll(trackedPages);
    _trimRetainedThumbnailPages(trackedPages);
    _thumbnailScheduler.updatePlan(
      PdfThumbnailSchedulePlan(
        requests: requests,
        trackedPages: trackedPages,
        cacheHits: cacheHits,
        cacheMisses: cacheMisses,
        priorityTargetPage: currentPage,
      ),
    );
    _syncThumbnailImages(trackedPages);
    _syncThumbnailActivity();
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
    );
  }

  void _scheduleVisiblePageRenders({
    required List<PdfVisiblePage> visiblePages,
    required int currentPage,
    required double zoom,
    required bool includeFullQuality,
  }) {
    final document = _document;
    if (document == null) {
      _visiblePriorityPages.clear();
      _visibleRenderRequests = const <PdfRenderRequest>[];
      _diagnostics.value = _diagnostics.value.copyWith(
        activeRenderPlanPageCount: 0,
      );
      _applyVisibleRenderRequests();
      return;
    }

    final pageCount = document.pages.length;
    final zoomBucket = _zoomBucket(zoom);
    final requests = <PdfRenderRequest>[];
    final visiblePageSet = visiblePages.isEmpty
        ? <int>{currentPage.clamp(1, pageCount).toInt()}
        : visiblePages.map((item) => item.pageNumber).toSet();
    final priorityPages = <int>{...visiblePageSet};
    for (final page in visiblePageSet) {
      for (var delta = 1; delta <= 2; delta++) {
        final before = page - delta;
        final after = page + delta;
        if (before >= 1) {
          priorityPages.add(before);
        }
        if (after <= pageCount) {
          priorityPages.add(after);
        }
      }
    }
    _visiblePriorityPages
      ..clear()
      ..addAll(priorityPages);

    for (final pageNumber in priorityPages) {
      if (pageNumber < 1 || pageNumber > pageCount) {
        continue;
      }
      final page = document.pages[pageNumber - 1];
      final distance = (pageNumber - currentPage).abs();
      final isVisible = visiblePageSet.contains(pageNumber);
      PdfVisiblePage? pageVisible;
      for (final item in visiblePages) {
        if (item.pageNumber == pageNumber) {
          pageVisible = item;
          break;
        }
      }
      final visibleBonus = ((pageVisible?.visibleFraction ?? 0) * 120).round();

      final previewKey = _cacheKeyFor(
        pageNumber,
        PdfRenderStage.preview,
        zoomBucket,
      );
      final previewPriority = isVisible
          ? 1000 + visibleBonus
          : distance <= 1
          ? 820
          : distance <= 2
          ? 700 - (distance * 40)
          : 200;
      if (!_bitmapCache.contains(previewKey) &&
          !_runningOrQueued(_scheduler.activeJobIds, requests, previewKey.id)) {
        final previewWidth =
            (_controller.isReady ? _controller.viewSize.width : 960.0) *
            ui.PlatformDispatcher.instance.views.first.devicePixelRatio *
            0.42;
        final previewTargetWidth = previewWidth.clamp(260, 760).toDouble();
        final previewTargetHeight =
            (previewTargetWidth * (page.height / page.width))
                .clamp(320, 1040)
                .toDouble();
        requests.add(
          PdfRenderRequest(
            page: page,
            key: previewKey,
            priority: previewPriority,
            targetWidth: previewTargetWidth,
            targetHeight: previewTargetHeight,
          ),
        );
      }

      if (!includeFullQuality) {
        continue;
      }
      if (!isVisible) {
        continue;
      }
      final fullKey = _cacheKeyFor(pageNumber, PdfRenderStage.full, zoomBucket);
      final fullPriority = isVisible
          ? 640 + visibleBonus
          : 480 - (distance * 30);
      if (_bitmapCache.contains(fullKey) ||
          _runningOrQueued(_scheduler.activeJobIds, requests, fullKey.id)) {
        continue;
      }
      final fullWidth =
          (_controller.isReady ? _controller.viewSize.width : 1240.0) *
          ui.PlatformDispatcher.instance.views.first.devicePixelRatio *
          0.92;
      final fullTargetWidth = fullWidth.clamp(640, 1800).toDouble();
      final fullTargetHeight = (fullTargetWidth * (page.height / page.width))
          .clamp(780, 2500)
          .toDouble();
      requests.add(
        PdfRenderRequest(
          page: page,
          key: fullKey,
          priority: fullPriority,
          targetWidth: fullTargetWidth,
          targetHeight: fullTargetHeight,
        ),
      );
    }

    _trimRetainedVisiblePages(priorityPages);
    _visibleRenderRequests = requests;
    _diagnostics.value = _diagnostics.value.copyWith(
      activeRenderPlanPageCount: priorityPages.length,
    );
    _applyVisibleRenderRequests();
    _syncVisiblePageActivity(zoomBucket);
  }

  void _maybeWarmMainPageBitmaps({
    required List<PdfVisiblePage> visiblePages,
    required int currentPage,
    required double zoom,
  }) {
    if (!_enableMainPageBitmapWarmup) {
      if (_visibleRenderRequests.isEmpty) {
        return;
      }
      _visibleFullQualityDebounce?.cancel();
      _visiblePriorityPages.clear();
      _visibleRenderRequests = const <PdfRenderRequest>[];
      _applyVisibleRenderRequests();
      return;
    }

    final visiblePageNumbers = visiblePages
        .map((item) => item.pageNumber)
        .toList(growable: false);
    final zoomBucket = _zoomBucket(zoom);
    final shouldRescheduleVisibleRenders =
        _lastScheduledPage != currentPage ||
        _lastScheduledZoomBucket != zoomBucket ||
        !_sameIntLists(_lastScheduledVisiblePages, visiblePageNumbers);
    if (!shouldRescheduleVisibleRenders) {
      return;
    }
    _lastScheduledPage = currentPage;
    _lastScheduledZoomBucket = zoomBucket;
    _lastScheduledVisiblePages = visiblePageNumbers;
    _scheduleVisiblePageRenders(
      visiblePages: visiblePages,
      currentPage: currentPage,
      zoom: zoom,
      includeFullQuality: false,
    );
    _visibleFullQualityDebounce?.cancel();
    _visibleFullQualityDebounce = Timer(
      const Duration(milliseconds: 240),
      () => _scheduleVisiblePageRenders(
        visiblePages: visiblePages,
        currentPage: currentPage,
        zoom: zoom,
        includeFullQuality: true,
      ),
    );
  }

  bool _runningOrQueued(
    Set<String> activeJobIds,
    List<PdfRenderRequest> requests,
    String keyId,
  ) {
    if (activeJobIds.contains(keyId)) {
      return true;
    }
    return requests.any((item) => item.key.id == keyId);
  }

  double _thumbnailTargetWidthForLogicalWidth(double logicalWidth) {
    final targetWidth =
        logicalWidth *
        ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    return targetWidth.clamp(96, 360).toDouble();
  }

  int _thumbnailBucketForWidth(double logicalWidth) {
    return (logicalWidth / 24).round().clamp(1, 24);
  }

  void _trimRetainedThumbnailPages(Set<int> desiredPages) {
    if (desiredPages.isEmpty) {
      final stale = _thumbnailHandles.keys.toList(growable: false);
      for (final page in stale) {
        _thumbnailHandles.remove(page)?.release();
        final notifier = _thumbnailStates[page];
        if (notifier == null) {
          continue;
        }
        _setRenderedPageState(
          notifier,
          notifier.value.copyWith(
            clearPreviewImage: true,
            isPreviewRendering: false,
          ),
        );
      }
      return;
    }
    final minDesired = desiredPages.reduce(math.min);
    final maxDesired = desiredPages.reduce(math.max);
    final retainedMin = math.max(1, minDesired - 6);
    final retainedMax = maxDesired + 6;
    final stale = _thumbnailHandles.keys
        .where((page) => page < retainedMin || page > retainedMax)
        .toList(growable: false);
    for (final page in stale) {
      _thumbnailHandles.remove(page)?.release();
      final notifier = _thumbnailStates[page];
      if (notifier == null) {
        continue;
      }
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(
          clearPreviewImage: true,
          isPreviewRendering: false,
        ),
      );
    }
  }

  void _trimRetainedVisiblePages(Set<int> desiredPages) {
    final stalePreview = _visiblePreviewHandles.keys
        .where((page) => !desiredPages.contains(page))
        .toList(growable: false);
    for (final page in stalePreview) {
      _visiblePreviewHandles.remove(page)?.release();
      final notifier = _visiblePageStates[page];
      if (notifier == null) {
        continue;
      }
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(clearPreviewImage: true),
      );
    }
    final staleFull = _visibleFullHandles.keys
        .where((page) => !desiredPages.contains(page))
        .toList(growable: false);
    for (final page in staleFull) {
      _visibleFullHandles.remove(page)?.release();
      final notifier = _visiblePageStates[page];
      if (notifier == null) {
        continue;
      }
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(clearFullImage: true),
      );
    }
  }

  void _applyVisibleRenderRequests() {
    _scheduler.updateRequests(_visibleRenderRequests);
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
    );
  }

  void _handleRenderCompleted(PdfBitmapCacheKey key) {
    if (key.stage != PdfRenderStage.thumbnail &&
        !_visiblePriorityPages.contains(key.pageNumber)) {
      _diagnostics.value = _diagnostics.value.copyWith(
        offscreenRenderCompletions:
            _diagnostics.value.offscreenRenderCompletions + 1,
      );
    }
    if (key.stage == PdfRenderStage.thumbnail) {
      _syncThumbnailImage(key.pageNumber);
      _syncThumbnailActivity();
      _sessionState.value = _sessionState.value.copyWith(
        currentRenderRequests: {
          ..._scheduler.activeJobIds,
          ..._thumbnailScheduler.activeJobIds,
        },
      );
      return;
    }
    if (key.stage == PdfRenderStage.preview ||
        key.stage == PdfRenderStage.full) {
      _syncVisiblePageImage(key.pageNumber, key.zoomBucket);
      _syncVisiblePageActivity(key.zoomBucket);
    }
    _syncThumbnailActivity();
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
    );
  }

  void _handleRenderFailed(PdfBitmapCacheKey key, Object error) {
    if (_disposed) {
      return;
    }
    if (key.stage == PdfRenderStage.preview ||
        key.stage == PdfRenderStage.full) {
      final notifier = _visiblePageStates.putIfAbsent(
        key.pageNumber,
        () => ValueNotifier(const PdfRenderedPageState()),
      );
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(
          error: error.toString(),
          isPreviewRendering: false,
          isFullRendering: false,
        ),
      );
      return;
    }
    if (key.stage != PdfRenderStage.thumbnail) {
      return;
    }
    final notifier = _thumbnailStates.putIfAbsent(
      key.pageNumber,
      () => ValueNotifier(const PdfRenderedPageState()),
    );
    _setRenderedPageState(
      notifier,
      notifier.value.copyWith(
        error: error.toString(),
        isPreviewRendering: false,
        isFullRendering: false,
      ),
    );
    _syncThumbnailActivity();
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
    );
  }

  void _handleThumbnailQueueChanged() {
    if (_disposed) {
      return;
    }
    _syncThumbnailActivity();
    _sessionState.value = _sessionState.value.copyWith(
      currentRenderRequests: {
        ..._scheduler.activeJobIds,
        ..._thumbnailScheduler.activeJobIds,
      },
    );
  }

  void _syncThumbnailImages(Set<int> pages) {
    for (final page in pages) {
      _syncThumbnailImage(page);
    }
  }

  void _syncThumbnailImage(int pageNumber) {
    if (_disposed) {
      return;
    }
    final notifier = _thumbnailStates.putIfAbsent(
      pageNumber,
      () => ValueNotifier(const PdfRenderedPageState()),
    );
    final key = _cacheKeyFor(
      pageNumber,
      PdfRenderStage.thumbnail,
      _thumbnailSizeBucket,
    );
    final handle = _bitmapCache.acquire(key);
    _thumbnailHandles.remove(pageNumber)?.release();
    if (handle != null) {
      _thumbnailHandles[pageNumber] = handle;
    }
    final current = notifier.value;
    final nextPreviewKey = handle?.key;
    final nextPreviewImage =
        nextPreviewKey != null &&
            current.previewImage != null &&
            current.previewImageKey == nextPreviewKey
        ? current.previewImage
        : handle?.image.clone();
    final isRendering = _thumbnailScheduler.activeJobIds.contains(key.id);
    _setRenderedPageState(
      notifier,
      current.copyWith(
        previewImage: nextPreviewImage ?? current.previewImage,
        previewImageKey: nextPreviewKey ?? current.previewImageKey,
        isPreviewRendering: isRendering,
        clearError: true,
        clearPreviewImage:
            nextPreviewKey == null &&
            current.previewImage == null &&
            !isRendering,
      ),
    );
  }

  void _syncThumbnailActivity() {
    if (_disposed) {
      return;
    }
    final active = _thumbnailScheduler.activeJobIds;
    for (final page in _thumbnailTrackedPages) {
      final notifier = _thumbnailStates.putIfAbsent(
        page,
        () => ValueNotifier(const PdfRenderedPageState()),
      );
      final key = _cacheKeyFor(
        page,
        PdfRenderStage.thumbnail,
        _thumbnailSizeBucket,
      );
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(isPreviewRendering: active.contains(key.id)),
      );
    }
  }

  void _syncVisiblePageImage(int pageNumber, int zoomBucket) {
    if (_disposed) {
      return;
    }
    final notifier = _visiblePageStates.putIfAbsent(
      pageNumber,
      () => ValueNotifier(const PdfRenderedPageState()),
    );
    final previewKey = _cacheKeyFor(
      pageNumber,
      PdfRenderStage.preview,
      zoomBucket,
    );
    final fullKey = _cacheKeyFor(pageNumber, PdfRenderStage.full, zoomBucket);
    final previewHandle = _bitmapCache.acquire(previewKey);
    final fullHandle = _bitmapCache.acquire(fullKey);

    _replacePageHandle(
      handles: _visiblePreviewHandles,
      pageNumber: pageNumber,
      next: previewHandle,
      expectedKey: previewKey,
    );
    _replacePageHandle(
      handles: _visibleFullHandles,
      pageNumber: pageNumber,
      next: fullHandle,
      expectedKey: fullKey,
    );

    final current = notifier.value;
    final nextPreviewKey = _visiblePreviewHandles[pageNumber]?.key;
    final nextFullKey = _visibleFullHandles[pageNumber]?.key;
    final nextPreviewImage =
        nextPreviewKey != null &&
            current.previewImage != null &&
            current.previewImageKey == nextPreviewKey
        ? current.previewImage
        : _visiblePreviewHandles[pageNumber]?.image.clone();
    final nextFullImage =
        nextFullKey != null &&
            current.fullImage != null &&
            current.fullImageKey == nextFullKey
        ? current.fullImage
        : _visibleFullHandles[pageNumber]?.image.clone();
    _setRenderedPageState(
      notifier,
      current.copyWith(
        previewImage: nextPreviewImage,
        previewImageKey: nextPreviewKey,
        fullImage: nextFullImage,
        fullImageKey: nextFullKey,
        clearError: true,
        clearPreviewImage: nextPreviewKey == null,
        clearFullImage: nextFullKey == null,
      ),
    );
  }

  void _replacePageHandle({
    required Map<int, PdfBitmapHandle> handles,
    required int pageNumber,
    required PdfBitmapHandle? next,
    required PdfBitmapCacheKey expectedKey,
  }) {
    final existing = handles[pageNumber];
    if (existing != null && existing.key == expectedKey) {
      next?.release();
      return;
    }
    existing?.release();
    if (next == null) {
      handles.remove(pageNumber);
      return;
    }
    handles[pageNumber] = next;
  }

  void _syncVisiblePageActivity(int zoomBucket) {
    if (_disposed) {
      return;
    }
    final active = _scheduler.activeJobIds;
    for (final page in _visiblePriorityPages) {
      final notifier = _visiblePageStates.putIfAbsent(
        page,
        () => ValueNotifier(const PdfRenderedPageState()),
      );
      final previewKey = _cacheKeyFor(page, PdfRenderStage.preview, zoomBucket);
      final fullKey = _cacheKeyFor(page, PdfRenderStage.full, zoomBucket);
      _setRenderedPageState(
        notifier,
        notifier.value.copyWith(
          isPreviewRendering: active.contains(previewKey.id),
          isFullRendering: active.contains(fullKey.id),
        ),
      );
    }
  }

  void _setRenderedPageState(
    ValueNotifier<PdfRenderedPageState> notifier,
    PdfRenderedPageState next,
  ) {
    final previous = notifier.value;
    notifier.value = next;
    previous.disposeObsoleteComparedTo(next);
  }

  int _zoomBucket(double zoom) {
    final bounded = zoom.clamp(0.25, 6.0);
    return (bounded * 8).round();
  }

  PdfBitmapCacheKey _cacheKeyFor(
    int pageNumber,
    PdfRenderStage stage,
    int zoomBucket,
  ) {
    return PdfBitmapCacheKey(
      documentId: documentId,
      pageNumber: pageNumber,
      zoomBucket: zoomBucket,
      themeKey: themeKey,
      stage: stage,
    );
  }

  bool _sameIntLists(List<int> a, List<int> b) {
    if (identical(a, b)) {
      return true;
    }
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

class _PdfViewerScrollRail extends StatelessWidget {
  const _PdfViewerScrollRail({
    required this.controller,
    required this.orientation,
    this.margin = 8,
  });

  final PdfViewerController controller;
  final ScrollbarOrientation orientation;
  final double margin;

  bool get _isVertical =>
      orientation == ScrollbarOrientation.left ||
      orientation == ScrollbarOrientation.right;

  @override
  Widget build(BuildContext context) {
    final theme = fluent.FluentTheme.of(context);
    return ValueListenableBuilder<Matrix4>(
      valueListenable: controller,
      builder: (context, _, _) {
        if (!controller.isReady) {
          return const SizedBox.shrink();
        }
        final view = controller.visibleRect;
        final all = controller.documentSize;
        final boundaryMargin = controller.params.boundaryMargin;
        final docExtent = _isVertical
            ? (boundaryMargin == null || boundaryMargin.vertical.isInfinite
                  ? all.height
                  : all.height + boundaryMargin.vertical)
            : (boundaryMargin == null || boundaryMargin.horizontal.isInfinite
                  ? all.width
                  : all.width + boundaryMargin.horizontal);
        final viewExtent = _isVertical ? view.height : view.width;
        if (docExtent <= viewExtent) {
          return const SizedBox.shrink();
        }

        return Positioned(
          top: _isVertical ? margin : null,
          bottom: margin,
          left: _isVertical
              ? (orientation == ScrollbarOrientation.left ? margin : null)
              : margin,
          right: _isVertical
              ? (orientation == ScrollbarOrientation.right ? margin : null)
              : margin,
          width: _isVertical ? 25 : null,
          height: _isVertical ? null : 25,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppUiColors.scrollRailFill(theme),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppUiColors.scrollRailStroke(theme)),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PdfViewerScrollThumb extends StatefulWidget {
  const _PdfViewerScrollThumb({
    required this.controller,
    this.orientation = ScrollbarOrientation.right,
    this.margin = 2,
    this.thumbBuilder,
  });

  final PdfViewerController controller;
  final ScrollbarOrientation orientation;
  final double margin;
  final Widget? Function(
    BuildContext context,
    Size thumbSize,
    int? pageNumber,
    PdfViewerController controller,
  )?
  thumbBuilder;

  bool get isVertical =>
      orientation == ScrollbarOrientation.left ||
      orientation == ScrollbarOrientation.right;

  @override
  State<_PdfViewerScrollThumb> createState() => _PdfViewerScrollThumbState();
}

class _PdfViewerScrollThumbState extends State<_PdfViewerScrollThumb> {
  double _panStartOffset = 0;

  @override
  Widget build(BuildContext context) {
    if (!widget.controller.isReady) {
      return const SizedBox.shrink();
    }
    return widget.isVertical
        ? _buildVertical(context)
        : _buildHorizontal(context);
  }

  Widget _buildVertical(BuildContext context) {
    const thumbSize = Size(25, 40);
    final view = widget.controller.visibleRect;
    final all = widget.controller.documentSize;
    final boundaryMargin = widget.controller.params.boundaryMargin;

    final effectiveDocHeight =
        boundaryMargin == null || boundaryMargin.vertical.isInfinite
        ? all.height
        : all.height + boundaryMargin.vertical;

    if (effectiveDocHeight <= view.height) {
      return const SizedBox.shrink();
    }

    final scrollRange = effectiveDocHeight - view.height;
    final minScrollY =
        boundaryMargin == null || boundaryMargin.vertical.isInfinite
        ? 0.0
        : -boundaryMargin.top;
    final trackHeight =
        (view.height * widget.controller.currentZoom) - (widget.margin * 2);
    final travelHeight = math.max(0.0, trackHeight - thumbSize.height);
    final scrollProgress = scrollRange <= 0
        ? 0.0
        : ((-widget.controller.value.y - minScrollY) / scrollRange).clamp(
            0.0,
            1.0,
          );
    final top = widget.margin + (scrollProgress * travelHeight);

    return Positioned(
      left: widget.orientation == ScrollbarOrientation.left
          ? widget.margin
          : null,
      right: widget.orientation == ScrollbarOrientation.right
          ? widget.margin
          : null,
      top: top,
      width: thumbSize.width,
      height: thumbSize.height,
      child: GestureDetector(
        child:
            widget.thumbBuilder?.call(
              context,
              thumbSize,
              widget.controller.pageNumber,
              widget.controller,
            ) ??
            const SizedBox.shrink(),
        onPanStart: (details) {
          _panStartOffset = top - details.localPosition.dy;
        },
        onPanUpdate: (details) {
          if (travelHeight <= 0 || scrollRange <= 0) {
            return;
          }
          final topWithinTrack =
              (_panStartOffset + details.localPosition.dy - widget.margin)
                  .clamp(0.0, travelHeight);
          final scrollProgress = topWithinTrack / travelHeight;
          final matrix = widget.controller.value.clone();
          matrix.y = -(scrollProgress * scrollRange + minScrollY);
          widget.controller.value = matrix;
        },
      ),
    );
  }

  Widget _buildHorizontal(BuildContext context) {
    const thumbSize = Size(40, 25);
    final view = widget.controller.visibleRect;
    final all = widget.controller.documentSize;
    final boundaryMargin = widget.controller.params.boundaryMargin;

    final effectiveDocWidth =
        boundaryMargin == null || boundaryMargin.horizontal.isInfinite
        ? all.width
        : all.width + boundaryMargin.horizontal;

    if (effectiveDocWidth <= view.width) {
      return const SizedBox.shrink();
    }

    final scrollRange = effectiveDocWidth - view.width;
    final minScrollX =
        boundaryMargin == null || boundaryMargin.horizontal.isInfinite
        ? 0.0
        : -boundaryMargin.left;
    final trackWidth =
        (view.width * widget.controller.currentZoom) - (widget.margin * 2);
    final travelWidth = math.max(0.0, trackWidth - thumbSize.width);
    final scrollProgress = scrollRange <= 0
        ? 0.0
        : ((-widget.controller.value.x - minScrollX) / scrollRange).clamp(
            0.0,
            1.0,
          );
    final left = widget.margin + (scrollProgress * travelWidth);

    return Positioned(
      top: widget.orientation == ScrollbarOrientation.top
          ? widget.margin
          : null,
      bottom: widget.orientation == ScrollbarOrientation.bottom
          ? widget.margin
          : null,
      left: left,
      width: thumbSize.width,
      height: thumbSize.height,
      child: GestureDetector(
        child:
            widget.thumbBuilder?.call(
              context,
              thumbSize,
              widget.controller.pageNumber,
              widget.controller,
            ) ??
            const SizedBox.shrink(),
        onPanStart: (details) {
          _panStartOffset = left - details.localPosition.dx;
        },
        onPanUpdate: (details) {
          if (travelWidth <= 0 || scrollRange <= 0) {
            return;
          }
          final leftWithinTrack =
              (_panStartOffset + details.localPosition.dx - widget.margin)
                  .clamp(0.0, travelWidth);
          final scrollProgress = leftWithinTrack / travelWidth;
          final matrix = widget.controller.value.clone();
          matrix.x = -(scrollProgress * scrollRange + minScrollX);
          widget.controller.value = matrix;
        },
      ),
    );
  }
}
