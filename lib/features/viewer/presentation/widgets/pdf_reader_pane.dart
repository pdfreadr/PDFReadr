import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' show PdfRect;

import '../../../../app/theme/app_ui_tokens.dart';
import '../../../../core/providers/app_providers.dart';
import '../../../settings/domain/models/saved_signature.dart';
import '../../application/models/pdf_annotation_kind.dart';
import '../../application/models/pdf_document_annotation.dart';
import '../../application/models/reader_state.dart';
import '../../application/models/pdf_interaction_mode.dart';
import '../../application/models/pdf_open_diagnostics.dart';
import '../../application/models/pdf_text_search_state.dart';
import '../../application/models/pdf_view_fit_mode.dart';
import '../../application/models/pdf_viewport_state.dart';
import '../../application/models/reader_workspace_state.dart';
import '../../application/services/pdf_viewer_engine.dart';
import 'document_printing.dart';

class PdfReaderPane extends ConsumerStatefulWidget {
  const PdfReaderPane({super.key});

  @override
  ConsumerState<PdfReaderPane> createState() => _PdfReaderPaneState();
}

class _PdfReaderPaneState extends ConsumerState<PdfReaderPane> {
  static const double _overlayTopInset = 12;
  static const double _overlaySideInset = 44;
  static const double _overlayBottomInset = 24;
  static const double _scrollbarOverlayGutter = 33;

  PdfViewerSession? _activePdfSession;
  String? _activeTabId;
  PdfInteractionMode? _activeInteractionMode;
  final GlobalKey<_PdfInlineControlsState> _inlineControlsKey =
      GlobalKey<_PdfInlineControlsState>();
  bool _viewportSyncScheduled = false;
  bool _controlsAtBottom = false;
  _PendingSignaturePlacement? _pendingSignaturePlacement;
  _PendingCanvasTool? _pendingCanvasTool;
  int? _lastPublishedPageNumber;
  int? _lastPublishedPageCount;
  double? _lastPublishedZoomLevel;
  PdfViewFitMode? _lastPublishedFitMode;
  bool? _lastPublishedCanCopySelection;
  bool? _lastPublishedHasSelectedText;

  @override
  void initState() {
    super.initState();
    final initialWorkspace = ref.read(readerControllerProvider);
    _syncWorkspace(initialWorkspace);
  }

  @override
  void dispose() {
    _detachActiveSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(readerControllerProvider, (previous, next) {
      _syncWorkspace(next);
    });

    final hasPdfDocument = ref.watch(
      activeReaderStateProvider.select(
        (state) => state.hasDocument && state.isPdf,
      ),
    );
    if (!hasPdfDocument) {
      return const SizedBox.shrink();
    }

    final theme = FluentTheme.of(context);

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent || _activePdfSession == null) {
          return KeyEventResult.ignored;
        }
        final isPrimaryPressed =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed;
        final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
        if (event.logicalKey == LogicalKeyboardKey.pageDown ||
            event.logicalKey == LogicalKeyboardKey.arrowRight) {
          unawaited(ref.read(readerCommandsProvider).nextPage());
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.pageUp ||
            event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          unawaited(ref.read(readerCommandsProvider).previousPage());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.digit1) {
          unawaited(ref.read(readerCommandsProvider).fitWidth());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.digit0) {
          unawaited(ref.read(readerCommandsProvider).fitPage());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.digit2) {
          unawaited(ref.read(readerCommandsProvider).actualSize());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.keyC) {
          unawaited(ref.read(readerCommandsProvider).copySelection());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.keyF) {
          _inlineControlsKey.currentState?.openFind();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.f3 ||
            (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.keyG)) {
          if (isShiftPressed) {
            _inlineControlsKey.currentState?.goToPreviousFindMatch();
          } else {
            _inlineControlsKey.currentState?.goToNextFindMatch();
          }
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed && event.logicalKey == LogicalKeyboardKey.keyP) {
          _inlineControlsKey.currentState?.openPrintDialog();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          if (_pendingCanvasTool != null ||
              _pendingSignaturePlacement != null) {
            _cancelPendingTool();
            return KeyEventResult.handled;
          }
          final closedAnnotate =
              _inlineControlsKey.currentState?.closeAnnotate() ?? false;
          final closedFind =
              _inlineControlsKey.currentState?.closeFind() ?? false;
          final isReaderFullscreen = ref.read(readerFullscreenProvider);
          if (!closedAnnotate && !closedFind && isReaderFullscreen) {
            unawaited(
              ref.read(readerCommandsProvider).toggleReaderFullscreen(),
            );
          } else if (!closedAnnotate && !closedFind) {
            unawaited(ref.read(readerCommandsProvider).clearSelection());
          }
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed &&
            (event.logicalKey == LogicalKeyboardKey.equal ||
                event.logicalKey == LogicalKeyboardKey.numpadAdd)) {
          unawaited(ref.read(readerCommandsProvider).zoomIn());
          return KeyEventResult.handled;
        }
        if (isPrimaryPressed &&
            (event.logicalKey == LogicalKeyboardKey.minus ||
                event.logicalKey == LogicalKeyboardKey.numpadSubtract)) {
          unawaited(ref.read(readerCommandsProvider).zoomOut());
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SizedBox.expand(
        child: Container(
          color: Colors.transparent,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.transparent,
              border: Border(
                top: BorderSide(
                  color: theme.resources.cardStrokeColorDefault.withAlpha(40),
                ),
              ),
            ),
            child: _buildPdfContent(_activePdfSession),
          ),
        ),
      ),
    );
  }

  Widget _buildPdfContent(PdfViewerSession? session) {
    if (session == null) {
      return const SizedBox.shrink();
    }
    final viewer = Positioned.fill(
      child: session.buildViewer(key: ValueKey(_activeTabId)),
    );

    return ValueListenableBuilder<PdfOpenDiagnostics>(
      valueListenable: session.openDiagnostics,
      builder: (context, diagnostics, _) {
        return ValueListenableBuilder<PdfViewportState>(
          valueListenable: session.viewport,
          builder: (context, viewport, _) {
            if (viewport.error != null) {
              return _PdfDeveloperErrorState(
                message: viewport.error!,
                diagnostics: diagnostics,
              );
            }
            final screenWidth = MediaQuery.sizeOf(context).width;
            final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
            final sideInset = screenWidth < 640
                ? 12.0
                : screenWidth < 960
                ? 20.0
                : _overlaySideInset;
            final toolbarRightInset = viewport.hasVerticalScrollbar
                ? _scrollbarOverlayGutter
                : 0.0;
            return Stack(
              fit: StackFit.expand,
              children: [
                viewer,
                if (_pendingSignaturePlacement != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTapUp: (details) => _placePendingSignature(
                        session,
                        details.localPosition,
                      ),
                      onSecondaryTapUp: (_) => _cancelSignaturePlacement(),
                    ),
                  ),
                if (_pendingCanvasTool != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onPanStart: (details) => _handleCanvasToolPanStart(
                        session,
                        details.localPosition,
                      ),
                      onPanUpdate: (details) => _handleCanvasToolPanUpdate(
                        session,
                        details.localPosition,
                      ),
                      onPanEnd: (_) => _handleCanvasToolPanEnd(session),
                      onPanCancel: _cancelPendingTool,
                      child: CustomPaint(
                        painter: _PendingCanvasToolPainter(
                          tool: _pendingCanvasTool!,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: _controlsAtBottom ? null : _overlayTopInset,
                  left: sideInset,
                  right: sideInset + toolbarRightInset,
                  bottom: _controlsAtBottom
                      ? safeBottom + _overlayBottomInset
                      : null,
                  child: _PdfInlineControls(
                    key: _inlineControlsKey,
                    session: session,
                    viewport: viewport,
                    readerState: ref.read(activeReaderStateProvider),
                    readerFullscreen: ref.read(readerFullscreenProvider),
                    controlsAtBottom: _controlsAtBottom,
                    onCreateTextAnnotation: _createTextAnnotation,
                    onBeginCanvasTool: _beginCanvasTool,
                    onBeginSignaturePlacement: _beginSignaturePlacement,
                    onReturnToTextSelection: _returnToTextSelection,
                    onToggleControlPosition: () =>
                        setState(() => _controlsAtBottom = !_controlsAtBottom),
                  ),
                ),
                if (_pendingSignaturePlacement != null)
                  Positioned(
                    left: sideInset,
                    right: sideInset + toolbarRightInset,
                    bottom: safeBottom + 12,
                    child: _SignaturePlacementBanner(
                      onCancel: _cancelSignaturePlacement,
                    ),
                  ),
                if (_pendingCanvasTool != null)
                  Positioned(
                    left: sideInset,
                    right: sideInset + toolbarRightInset,
                    bottom: safeBottom + 12,
                    child: _CanvasPlacementBanner(
                      kind: _pendingCanvasTool!.kind,
                      onCancel: _cancelPendingTool,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  void _syncWorkspace(ReaderWorkspaceState workspace) {
    final previousTabId = _activeTabId;
    final nextActiveTab = workspace.activeSession;
    final shouldDetachBeforeSync =
        nextActiveTab == null ||
        !nextActiveTab.readerState.isPdf ||
        _activeTabId != nextActiveTab.id ||
        !workspace.sessions.any((session) => session.id == _activeTabId);
    if (shouldDetachBeforeSync) {
      _detachActiveSession(notifyProvider: true);
    }

    final manager = ref.read(pdfTabSessionManagerProvider);
    manager.syncWorkspace(workspace);

    final activeTab = nextActiveTab;
    if (activeTab == null || !activeTab.readerState.isPdf) {
      return;
    }

    final nextSession = manager.ensureSessionForTab(activeTab);
    if (!identical(nextSession, _activePdfSession)) {
      _detachActiveSession(notifyProvider: false);
      _activePdfSession = nextSession;
      _activeTabId = activeTab.id;
      _activePdfSession?.viewport.addListener(_handleViewportChanged);
      _scheduleSetActivePdfSession(_activePdfSession);
      _scheduleViewportSync();
      if (mounted) {
        setState(() {});
      }
    }

    if (previousTabId != activeTab.id && _activePdfSession != null) {
      unawaited(
        _activePdfSession!.restoreView(
          pageNumber: activeTab.readerState.pdfPageNumber,
          zoomLevel: activeTab.readerState.pdfZoomLevel,
          fitMode: activeTab.readerState.pdfFitMode,
        ),
      );
    }

    _activePdfSession?.setDocumentAnnotations(
      activeTab.readerState.pdfAnnotations,
    );
    _activePdfSession?.refreshOverlays();

    const interactionMode = PdfInteractionMode.textSelection;
    if (_activePdfSession != null &&
        _activeInteractionMode != interactionMode) {
      _activeInteractionMode = interactionMode;
      unawaited(_activePdfSession!.setInteractionMode(interactionMode));
      if (activeTab.readerState.pdfInteractionMode != interactionMode) {
        unawaited(
          ref
              .read(readerControllerProvider.notifier)
              .setPdfInteractionMode(interactionMode),
        );
      }
    }
  }

  void _detachActiveSession({bool notifyProvider = true}) {
    _activePdfSession?.viewport.removeListener(_handleViewportChanged);
    _activePdfSession = null;
    _activeTabId = null;
    _activeInteractionMode = null;
    _lastPublishedPageNumber = null;
    _lastPublishedPageCount = null;
    _lastPublishedZoomLevel = null;
    _lastPublishedFitMode = null;
    _lastPublishedCanCopySelection = null;
    _lastPublishedHasSelectedText = null;
    if (notifyProvider) {
      _scheduleSetActivePdfSession(null);
    }
  }

  void _handleViewportChanged() {
    _scheduleViewportSync();
  }

  void _scheduleSetActivePdfSession(PdfViewerSession? session) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref.read(activePdfSessionProvider.notifier).state = session;
    });
  }

  void _scheduleViewportSync() {
    if (_viewportSyncScheduled) {
      return;
    }
    _viewportSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportSyncScheduled = false;
      if (!mounted) {
        return;
      }
      _publishViewportToController();
    });
  }

  void _publishViewportToController() {
    final viewport = _activePdfSession?.viewport.value;
    if (viewport == null) {
      return;
    }
    final pageChanged = _lastPublishedPageNumber != viewport.pageNumber;
    final pageCountChanged = _lastPublishedPageCount != viewport.pageCount;
    final fitChanged = _lastPublishedFitMode != viewport.fitMode;
    final copyChanged =
        _lastPublishedCanCopySelection != viewport.canCopySelection;
    final selectionChanged =
        _lastPublishedHasSelectedText != viewport.hasSelectedText;
    final zoomChanged =
        _lastPublishedZoomLevel == null ||
        viewport.zoomLevel == null ||
        (_lastPublishedZoomLevel! - viewport.zoomLevel!).abs() >= 0.02;
    if (!pageChanged &&
        !pageCountChanged &&
        !fitChanged &&
        !copyChanged &&
        !selectionChanged &&
        !zoomChanged) {
      return;
    }
    _lastPublishedPageNumber = viewport.pageNumber;
    _lastPublishedPageCount = viewport.pageCount;
    _lastPublishedZoomLevel = viewport.zoomLevel;
    _lastPublishedFitMode = viewport.fitMode;
    _lastPublishedCanCopySelection = viewport.canCopySelection;
    _lastPublishedHasSelectedText = viewport.hasSelectedText;
    ref
        .read(readerControllerProvider.notifier)
        .updatePdfViewport(
          pageNumber: viewport.pageNumber,
          pageCount: viewport.pageCount,
          zoomLevel: viewport.zoomLevel,
          fitMode: viewport.fitMode,
          canCopySelection: viewport.canCopySelection,
          hasSelectedText: viewport.hasSelectedText,
        );
    if (viewport.pageCount != null) {
      ref
          .read(readerControllerProvider.notifier)
          .registerPdfDocumentReady(viewport.pageCount!);
    }
  }

  Future<void> _createTextAnnotation(
    PdfAnnotationKind kind, {
    required int colorValue,
    required double strokeWidth,
  }) async {
    final commands = ref.read(readerCommandsProvider);
    final created = await commands.addAnnotationFromSelection(
      kind,
      colorValue: colorValue,
      strokeWidth: strokeWidth,
    );
    if (!mounted || created) {
      return;
    }
    displayInfoBar(
      context,
      builder: (context, close) => const InfoBar(
        title: Text('Select text first'),
        content: Text('Choose text in the PDF, then apply the annotation.'),
        severity: InfoBarSeverity.warning,
      ),
    );
  }

  Future<void> _beginSignaturePlacement(_SignatureDraft draft) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingCanvasTool = null;
      _pendingSignaturePlacement = _PendingSignaturePlacement(draft: draft);
    });
  }

  void _cancelSignaturePlacement() {
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingSignaturePlacement = null;
    });
  }

  Future<void> _beginCanvasTool(
    _CanvasToolKind kind, {
    required int colorValue,
    required double strokeWidth,
  }) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingSignaturePlacement = null;
      _pendingCanvasTool = _PendingCanvasTool(
        kind: kind,
        colorValue: colorValue,
        strokeWidth: strokeWidth,
      );
    });
  }

  Future<void> _returnToTextSelection() async {
    _cancelPendingTool();
    await ref
        .read(readerCommandsProvider)
        .setInteractionMode(PdfInteractionMode.textSelection);
  }

  void _cancelPendingTool() {
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingSignaturePlacement = null;
      _pendingCanvasTool = null;
    });
  }

  Future<void> _placePendingSignature(
    PdfViewerSession session,
    Offset localPosition,
  ) async {
    final pending = _pendingSignaturePlacement;
    if (pending == null) {
      return;
    }
    final hit = session.hitTestViewerPosition(localPosition);
    if (hit == null) {
      return;
    }
    final width = math.min(hit.page.width * 0.34, 190.0);
    final height = math.max(44.0, width * 0.34);
    final left = (hit.offset.x - (width / 2)).clamp(
      0.0,
      hit.page.width - width,
    );
    final bottom = (hit.offset.y - (height / 2)).clamp(
      0.0,
      hit.page.height - height,
    );
    await ref
        .read(readerCommandsProvider)
        .addSignatureAnnotation(
          pageNumber: hit.page.pageNumber,
          rect: PdfRect(left, bottom + height, left + width, bottom),
          colorValue: pending.draft.colorValue,
          strokes: pending.draft.strokes,
          strokeWidth: pending.draft.strokeWidth,
          note: 'Visual signature',
        );
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingSignaturePlacement = null;
    });
  }

  void _handleCanvasToolPanStart(
    PdfViewerSession session,
    Offset localPosition,
  ) {
    final tool = _pendingCanvasTool;
    if (tool == null) {
      return;
    }
    final hit = session.hitTestViewerPosition(localPosition);
    if (hit == null) {
      return;
    }
    setState(() {
      tool.start(
        localPoint: localPosition,
        documentPoint: Offset(hit.offset.x, hit.offset.y),
        pageNumber: hit.page.pageNumber,
      );
    });
  }

  void _handleCanvasToolPanUpdate(
    PdfViewerSession session,
    Offset localPosition,
  ) {
    final tool = _pendingCanvasTool;
    if (tool == null || tool.pageNumber == null) {
      return;
    }
    final hit = session.hitTestViewerPosition(localPosition);
    if (hit == null || hit.page.pageNumber != tool.pageNumber) {
      return;
    }
    setState(() {
      tool.addPoint(
        localPoint: localPosition,
        documentPoint: Offset(hit.offset.x, hit.offset.y),
      );
    });
  }

  Future<void> _handleCanvasToolPanEnd(PdfViewerSession session) async {
    final tool = _pendingCanvasTool;
    if (tool == null || tool.pageNumber == null || !tool.hasGeometry) {
      return;
    }
    final pageNumber = tool.pageNumber!;
    switch (tool.kind) {
      case _CanvasToolKind.ink:
        final normalized = _normalizeCanvasStroke(tool.documentPoints);
        if (normalized == null) {
          break;
        }
        await ref
            .read(readerCommandsProvider)
            .addInkAnnotation(
              pageNumber: pageNumber,
              rect: normalized.rect,
              colorValue: tool.colorValue,
              strokes: [normalized.stroke],
              strokeWidth: tool.strokeWidth,
            );
      case _CanvasToolKind.rectangle:
      case _CanvasToolKind.ellipse:
        final rect = _shapeRectFromPoints(tool.documentPoints);
        if (rect == null) {
          break;
        }
        await ref
            .read(readerCommandsProvider)
            .addShapeAnnotation(
              kind: tool.kind == _CanvasToolKind.rectangle
                  ? PdfAnnotationKind.rectangle
                  : PdfAnnotationKind.ellipse,
              pageNumber: pageNumber,
              rect: rect,
              colorValue: tool.colorValue,
              strokeWidth: tool.strokeWidth,
            );
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _pendingCanvasTool = _PendingCanvasTool(
        kind: tool.kind,
        colorValue: tool.colorValue,
        strokeWidth: tool.strokeWidth,
      );
    });
  }

  ({PdfRect rect, List<PdfSignatureStrokePoint> stroke})?
  _normalizeCanvasStroke(List<Offset> points) {
    if (points.length < 2) {
      return null;
    }
    var minX = points.first.dx;
    var maxX = points.first.dx;
    var minY = points.first.dy;
    var maxY = points.first.dy;
    for (final point in points.skip(1)) {
      minX = math.min(minX, point.dx);
      maxX = math.max(maxX, point.dx);
      minY = math.min(minY, point.dy);
      maxY = math.max(maxY, point.dy);
    }
    final width = math.max(1.0, maxX - minX);
    final height = math.max(1.0, maxY - minY);
    return (
      rect: PdfRect(minX, maxY, maxX, minY),
      stroke: points
          .map(
            (point) => PdfSignatureStrokePoint(
              x: (point.dx - minX) / width,
              y: (maxY - point.dy) / height,
            ),
          )
          .toList(growable: false),
    );
  }

  PdfRect? _shapeRectFromPoints(List<Offset> points) {
    if (points.length < 2) {
      return null;
    }
    final start = points.first;
    final end = points.last;
    final left = math.min(start.dx, end.dx);
    final right = math.max(start.dx, end.dx);
    final bottom = math.min(start.dy, end.dy);
    final top = math.max(start.dy, end.dy);
    if ((right - left).abs() < 4 || (top - bottom).abs() < 4) {
      return null;
    }
    return PdfRect(left, top, right, bottom);
  }
}

class _PdfInlineControls extends StatefulWidget {
  const _PdfInlineControls({
    super.key,
    required this.session,
    required this.viewport,
    required this.readerState,
    required this.readerFullscreen,
    required this.controlsAtBottom,
    required this.onCreateTextAnnotation,
    required this.onBeginCanvasTool,
    required this.onBeginSignaturePlacement,
    required this.onReturnToTextSelection,
    required this.onToggleControlPosition,
  });

  final PdfViewerSession session;
  final PdfViewportState viewport;
  final ReaderState readerState;
  final bool readerFullscreen;
  final bool controlsAtBottom;
  final Future<void> Function(
    PdfAnnotationKind kind, {
    required int colorValue,
    required double strokeWidth,
  })
  onCreateTextAnnotation;
  final Future<void> Function(
    _CanvasToolKind kind, {
    required int colorValue,
    required double strokeWidth,
  })
  onBeginCanvasTool;
  final Future<void> Function(_SignatureDraft draft) onBeginSignaturePlacement;
  final Future<void> Function() onReturnToTextSelection;
  final VoidCallback onToggleControlPosition;

  @override
  State<_PdfInlineControls> createState() => _PdfInlineControlsState();
}

class _PdfInlineControlsState extends State<_PdfInlineControls> {
  static const XTypeGroup _annotatedPdfTypeGroup = XTypeGroup(
    label: 'PDF document',
    extensions: <String>['pdf'],
  );

  final TextEditingController _pageController = TextEditingController();
  final FocusNode _pageFocusNode = FocusNode();
  final TextEditingController _findController = TextEditingController();
  final FocusNode _findFocusNode = FocusNode();
  final FlyoutController _moreController = FlyoutController();
  Timer? _findDebounce;
  bool _showFind = false;
  bool _showAnnotate = false;
  bool _isSavingAnnotatedPdf = false;
  int _annotationColorValue = 0xFFFFD54F;
  double _annotationStrokeWidth = 2.4;
  String? _selectedSavedSignatureId;
  String? _annotateStatusMessage;

  @override
  void initState() {
    super.initState();
    _pageFocusNode.addListener(_handlePageFocusChanged);
  }

  @override
  void dispose() {
    _findDebounce?.cancel();
    _pageFocusNode.removeListener(_handlePageFocusChanged);
    _pageFocusNode.dispose();
    _pageController.dispose();
    _findFocusNode.dispose();
    _findController.dispose();
    _moreController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final findTextDirection = _containsRtlScript(_findController.text)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final zoomLabel = widget.viewport.zoomLevel == null
        ? '--%'
        : '${(widget.viewport.zoomLevel! * 100).round()}%';
    final pageLabel = widget.viewport.pageCount == null
        ? '?'
        : '${widget.viewport.pageCount}';
    final currentPage = widget.viewport.pageNumber ?? 1;
    final currentPageText = '$currentPage';
    if (!_pageFocusNode.hasFocus && _pageController.text != currentPageText) {
      _pageController.value = TextEditingValue(
        text: currentPageText,
        selection: TextSelection.collapsed(offset: currentPageText.length),
      );
    }

    return Align(
      alignment: widget.controlsAtBottom
          ? Alignment.bottomCenter
          : Alignment.topCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: widget.controlsAtBottom
            ? [
                if (_showAnnotate) ...[
                  _buildAnnotateToolbar(theme),
                  const SizedBox(height: 8),
                ],
                if (_showFind) ...[
                  _buildFindToolbar(theme, findTextDirection),
                  const SizedBox(height: 8),
                ],
                _buildMainToolbar(theme, pageLabel, zoomLabel),
              ]
            : [
                _buildMainToolbar(theme, pageLabel, zoomLabel),
                if (_showAnnotate) ...[
                  const SizedBox(height: 8),
                  _buildAnnotateToolbar(theme),
                ],
                if (_showFind) ...[
                  const SizedBox(height: 8),
                  _buildFindToolbar(theme, findTextDirection),
                ],
              ],
      ),
    );
  }

  Widget _buildMainToolbar(
    FluentThemeData theme,
    String pageLabel,
    String zoomLabel,
  ) {
    return _buildToolbarShell(
      theme: theme,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final compact = maxWidth < 680;
          final useMoreMenu = maxWidth < 760;
          final stacked = maxWidth < 620;

          if (!stacked) {
            return Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _buildLeadingControls(theme, compact: compact),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _buildCenterControls(
                    theme,
                    pageLabel,
                    compact: compact,
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _buildTrailingControls(
                      theme,
                      zoomLabel,
                      compact: compact,
                      useMoreMenu: useMoreMenu,
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.center,
                child: _buildCenterControls(theme, pageLabel, compact: compact),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildLeadingControls(theme, compact: compact),
                      const SizedBox(width: 16),
                      _buildTrailingControls(
                        theme,
                        zoomLabel,
                        compact: compact,
                        useMoreMenu: true,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFindToolbar(
    FluentThemeData theme,
    TextDirection findTextDirection,
  ) {
    return _buildToolbarShell(
      theme: theme,
      child: _buildFindControls(theme, findTextDirection),
    );
  }

  Widget _buildAnnotateToolbar(FluentThemeData theme) {
    return _buildToolbarShell(
      theme: theme,
      child: _buildAnnotateControls(theme),
    );
  }

  Widget _buildToolbarShell({
    required FluentThemeData theme,
    required Widget child,
  }) {
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppUiColors.toolbarFill(theme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppUiColors.shellBorder(theme)),
          boxShadow: [
            BoxShadow(
              color: AppUiColors.toolbarShadow(theme),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: child,
        ),
      ),
    );
  }

  Widget _buildLeadingControls(FluentThemeData theme, {required bool compact}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Button(
          onPressed: () => unawaited(widget.session.fitWidth()),
          child: Text(compact ? 'Width' : 'Fit Width'),
        ),
        const SizedBox(width: 6),
        Button(
          onPressed: () => unawaited(widget.session.fitPage()),
          child: Text(compact ? 'Page' : 'Fit Page'),
        ),
        const SizedBox(width: 6),
        Button(
          onPressed: () => unawaited(widget.session.actualSize()),
          child: const Text('Actual'),
        ),
      ],
    );
  }

  Widget _buildCenterControls(
    FluentThemeData theme,
    String pageLabel, {
    required bool compact,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(FluentIcons.chevron_left_small),
          onPressed: () => unawaited(widget.session.goToPreviousPage()),
        ),
        SizedBox(
          width: compact ? 46 : 54,
          child: TextBox(
            controller: _pageController,
            focusNode: _pageFocusNode,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.center,
            unfocusedColor: Colors.transparent,
            highlightColor: Colors.transparent,
            decoration: WidgetStateProperty.resolveWith(
              (states) => _pageFieldDecoration(theme, states),
            ),
            onSubmitted: _submitPageJump,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text('/ $pageLabel', style: theme.typography.caption),
        ),
        IconButton(
          icon: const Icon(FluentIcons.chevron_right_small),
          onPressed: () => unawaited(widget.session.goToNextPage()),
        ),
      ],
    );
  }

  Widget _buildTrailingControls(
    FluentThemeData theme,
    String zoomLabel, {
    required bool compact,
    required bool useMoreMenu,
  }) {
    final commands = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(readerCommandsProvider);
    final highPriorityActions = <Widget>[
      Tooltip(
        message: 'Add bookmark',
        child: IconButton(
          icon: const Icon(FluentIcons.add_bookmark),
          onPressed: () => unawaited(commands.addBookmark()),
        ),
      ),
      Tooltip(
        message: 'Annotate',
        child: IconButton(
          icon: const Icon(FluentIcons.highlight),
          onPressed: () => setState(() => _showAnnotate = !_showAnnotate),
        ),
      ),
      Tooltip(
        message: widget.readerFullscreen
            ? 'Exit reader fullscreen (F11)'
            : 'Enter reader fullscreen (F11)',
        child: IconButton(
          icon: Icon(
            widget.readerFullscreen
                ? FluentIcons.back_to_window
                : FluentIcons.full_screen,
          ),
          onPressed: () => unawaited(commands.toggleReaderFullscreen()),
        ),
      ),
      if (!useMoreMenu)
        Tooltip(
          message: 'Copy',
          child: IconButton(
            icon: const Icon(FluentIcons.copy),
            onPressed:
                widget.viewport.canCopySelection &&
                    widget.viewport.hasSelectedText
                ? () => unawaited(widget.session.copySelection())
                : null,
          ),
        ),
      Tooltip(
        message: _showFind ? 'Hide find' : 'Find',
        child: IconButton(
          icon: const Icon(FluentIcons.search),
          onPressed: () => setState(() => _showFind = !_showFind),
        ),
      ),
    ];

    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        IconButton(
          icon: const Icon(FluentIcons.skype_minus),
          onPressed: () => unawaited(widget.session.zoomOut()),
        ),
        SizedBox(
          width: compact ? 46 : 54,
          child: Center(
            child: Text(zoomLabel, style: theme.typography.caption),
          ),
        ),
        IconButton(
          icon: const Icon(FluentIcons.circle_plus),
          onPressed: () => unawaited(widget.session.zoomIn()),
        ),
        ...highPriorityActions,
        if (useMoreMenu)
          FlyoutTarget(
            controller: _moreController,
            child: Tooltip(
              message: 'More',
              child: IconButton(
                icon: const Icon(FluentIcons.more),
                onPressed: _showMoreMenu,
              ),
            ),
          )
        else ...[
          Tooltip(
            message: 'Print',
            child: IconButton(
              icon: const Icon(FluentIcons.print),
              onPressed: openPrintDialog,
            ),
          ),
          Tooltip(
            message: widget.controlsAtBottom
                ? 'Move bar to top'
                : 'Move bar to bottom',
            child: IconButton(
              icon: Icon(
                widget.controlsAtBottom
                    ? FluentIcons.align_vertical_top
                    : FluentIcons.align_vertical_bottom,
              ),
              onPressed: widget.onToggleControlPosition,
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _showMoreMenu() {
    final commands = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(readerCommandsProvider);
    return _moreController.showFlyout<void>(
      builder: (context) => MenuFlyout(
        items: [
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.add_bookmark),
            text: const Text('Add bookmark'),
            onPressed: () => unawaited(commands.addBookmark()),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.highlight),
            text: const Text('Annotate or sign'),
            onPressed: openAnnotate,
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.undo),
            text: const Text('Undo last annotation change'),
            onPressed: () => unawaited(commands.undoAnnotationChange()),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.redo),
            text: const Text('Redo last annotation change'),
            onPressed: () => unawaited(commands.redoAnnotationChange()),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.edit_create),
            text: const Text('Open annotations pane'),
            onPressed: commands.toggleAnnotationsPane,
          ),
          MenuFlyoutItem(
            leading: Icon(
              widget.readerFullscreen
                  ? FluentIcons.back_to_window
                  : FluentIcons.full_screen,
            ),
            text: Text(
              widget.readerFullscreen
                  ? 'Exit reader fullscreen'
                  : 'Enter reader fullscreen',
            ),
            onPressed: () => unawaited(commands.toggleReaderFullscreen()),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.copy),
            text: const Text('Copy selected text'),
            onPressed:
                widget.viewport.canCopySelection &&
                    widget.viewport.hasSelectedText
                ? () => unawaited(widget.session.copySelection())
                : null,
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.print),
            text: const Text('Print'),
            onPressed: openPrintDialog,
          ),
          MenuFlyoutItem(
            leading: Icon(
              widget.controlsAtBottom
                  ? FluentIcons.align_vertical_top
                  : FluentIcons.align_vertical_bottom,
            ),
            text: Text(
              widget.controlsAtBottom
                  ? 'Move bar to top'
                  : 'Move bar to bottom',
            ),
            onPressed: widget.onToggleControlPosition,
          ),
        ],
      ),
    );
  }

  Widget _buildAnnotateControls(FluentThemeData theme) {
    final commands = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(readerCommandsProvider);
    final savedSignatures = commands.loadSavedSignatures();
    final selectedSavedSignature = _findSavedSignature(savedSignatures);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        _annotationTextButton(
          label: 'Text select',
          icon: FluentIcons.edit_create,
          onPressed: () => unawaited(widget.onReturnToTextSelection()),
        ),
        _buildAnnotateDivider(theme, label: 'Text'),
        _annotationTextButton(
          label: 'Highlight',
          icon: FluentIcons.highlight,
          onPressed: () => _applyTextAnnotation(PdfAnnotationKind.highlight),
        ),
        _annotationTextButton(
          label: 'Underline',
          icon: FluentIcons.underline,
          onPressed: () => _applyTextAnnotation(PdfAnnotationKind.underline),
        ),
        _annotationTextButton(
          label: 'Strikeout',
          icon: FluentIcons.strikethrough,
          onPressed: () => _applyTextAnnotation(PdfAnnotationKind.strikeout),
        ),
        _annotationTextButton(
          label: 'Squiggly',
          icon: FluentIcons.pen_workspace,
          onPressed: () => _applyTextAnnotation(PdfAnnotationKind.squiggly),
        ),
        _buildAnnotateDivider(theme, label: 'Markup'),
        _annotationIconButton(
          tooltip: 'Draw ink',
          icon: FluentIcons.pen_workspace,
          onPressed: () => _armCanvasTool(_CanvasToolKind.ink),
        ),
        _annotationIconButton(
          tooltip: 'Place rectangle',
          icon: FluentIcons.stop,
          onPressed: () => _armCanvasTool(_CanvasToolKind.rectangle),
        ),
        _annotationIconButton(
          tooltip: 'Place ellipse',
          icon: FluentIcons.circle_ring,
          onPressed: () => _armCanvasTool(_CanvasToolKind.ellipse),
        ),
        _annotationIconButton(
          tooltip: 'Place handwritten signature',
          icon: FluentIcons.edit,
          onPressed: _composeSignature,
        ),
        if (savedSignatures.isNotEmpty)
          SizedBox(
            width: 150,
            child: ComboBox<String>(
              value: selectedSavedSignature?.id,
              placeholder: const Text('Saved signature'),
              items: savedSignatures
                  .map(
                    (signature) => ComboBoxItem<String>(
                      value: signature.id,
                      child: Text(signature.label),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) {
                setState(() => _selectedSavedSignatureId = value);
              },
            ),
          ),
        if (savedSignatures.isNotEmpty)
          Button(
            onPressed: selectedSavedSignature == null
                ? null
                : () => widget.onBeginSignaturePlacement(
                    _SignatureDraft(
                      strokes: selectedSavedSignature.strokes,
                      colorValue: selectedSavedSignature.colorValue,
                      strokeWidth: _annotationStrokeWidth,
                    ),
                  ),
            child: const Text('Place saved'),
          ),
        Button(
          onPressed: _pickAnnotationColor,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: Color(_annotationColorValue),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppUiColors.shellBorder(theme)),
                ),
              ),
              const SizedBox(width: 8),
              const Text('Color'),
            ],
          ),
        ),
        SizedBox(
          width: 132,
          child: ComboBox<double>(
            value: _annotationStrokeWidth,
            items: _annotationStrokeWidths
                .map(
                  (value) => ComboBoxItem<double>(
                    value: value,
                    child: Text(_strokeWidthLabel(value)),
                  ),
                )
                .toList(growable: false),
            onChanged: (value) {
              if (value == null) {
                return;
              }
              setState(() => _annotationStrokeWidth = value);
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: theme.resources.subtleFillColorSecondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppUiColors.shellBorder(theme)),
          ),
          child: const Text('Local autosave on'),
        ),
        Button(
          onPressed: commands.toggleAnnotationsPane,
          child: const Text('List'),
        ),
        Button(
          onPressed: () => unawaited(commands.undoAnnotationChange()),
          child: const Text('Undo'),
        ),
        Button(
          onPressed: () => unawaited(commands.redoAnnotationChange()),
          child: const Text('Redo'),
        ),
        Button(
          onPressed: () =>
              unawaited(commands.cancelCurrentSessionAnnotationChanges()),
          child: const Text('Cancel session'),
        ),
        FilledButton(
          onPressed: _isSavingAnnotatedPdf ? null : _saveAnnotatedPdf,
          child: Text(_isSavingAnnotatedPdf ? 'Saving...' : 'Save PDF'),
        ),
        Tooltip(
          message: 'Close annotate',
          child: IconButton(
            icon: const Icon(FluentIcons.chrome_close),
            onPressed: closeAnnotate,
          ),
        ),
        if (_isSavingAnnotatedPdf)
          const SizedBox(width: 18, child: ProgressRing(strokeWidth: 2.2)),
        if (_annotateStatusMessage != null)
          Text(_annotateStatusMessage!, style: theme.typography.caption),
      ],
    );
  }

  SavedSignature? _findSavedSignature(List<SavedSignature> signatures) {
    final selectedId = _selectedSavedSignatureId;
    if (selectedId == null) {
      return null;
    }
    for (final signature in signatures) {
      if (signature.id == selectedId) {
        return signature;
      }
    }
    return null;
  }

  Widget _annotationTextButton({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Button(
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 14), const SizedBox(width: 8), Text(label)],
      ),
    );
  }

  Widget _annotationIconButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: IconButton(icon: Icon(icon), onPressed: onPressed),
    );
  }

  Widget _buildAnnotateDivider(FluentThemeData theme, {required String label}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 1, height: 24, color: AppUiColors.shellBorder(theme)),
        const SizedBox(width: 8),
        Text(label, style: theme.typography.caption),
      ],
    );
  }

  Future<void> _applyTextAnnotation(PdfAnnotationKind kind) async {
    await widget.onCreateTextAnnotation(
      kind,
      colorValue: _annotationColorValue,
      strokeWidth: _annotationStrokeWidth,
    );
  }

  Future<void> _composeSignature() async {
    final draft = await showDialog<_SignatureDraft>(
      context: context,
      builder: (context) => _SignatureComposerDialog(
        colorValue: _annotationColorValue,
        strokeWidth: _annotationStrokeWidth,
      ),
    );
    if (draft == null) {
      return;
    }
    await widget.onBeginSignaturePlacement(draft);
  }

  Future<void> _armCanvasTool(_CanvasToolKind kind) async {
    await widget.onBeginCanvasTool(
      kind,
      colorValue: _annotationColorValue,
      strokeWidth: _annotationStrokeWidth,
    );
  }

  Future<void> _pickAnnotationColor() async {
    final picked = await showColorPickerDialog(
      context,
      Color(_annotationColorValue),
      title: const Text('Choose annotation color'),
      actionButtons: const ColorPickerActionButtons(
        okButton: true,
        closeButton: true,
        dialogActionButtons: false,
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() => _annotationColorValue = picked.toARGB32());
  }

  String _strokeWidthLabel(double value) {
    return switch (value) {
      <= 1.5 => 'Thin',
      <= 2.5 => 'Medium',
      <= 4.5 => 'Bold',
      _ => 'Heavy',
    };
  }

  Widget _buildFindControls(
    FluentThemeData theme,
    TextDirection findTextDirection,
  ) {
    return ValueListenableBuilder<PdfTextSearchState>(
      valueListenable: widget.session.textSearchState,
      builder: (context, findState, _) {
        final hasMatches = findState.totalMatches > 0;
        final statusText = _findStatusText(findState);
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            SizedBox(
              width: 220,
              child: Directionality(
                textDirection: findTextDirection,
                child: TextBox(
                  controller: _findController,
                  focusNode: _findFocusNode,
                  placeholder: 'Find text',
                  onChanged: _scheduleFind,
                  onSubmitted: (_) => goToNextFindMatch(),
                ),
              ),
            ),
            _buildFindStatusChip(theme, statusText, findState),
            Button(
              onPressed: hasMatches ? goToPreviousFindMatch : null,
              child: const Text('Previous'),
            ),
            FilledButton(
              onPressed: hasMatches ? goToNextFindMatch : null,
              child: const Text('Next'),
            ),
            Tooltip(
              message: 'Close find',
              child: IconButton(
                icon: const Icon(FluentIcons.chrome_close),
                onPressed: closeFind,
              ),
            ),
          ],
        );
      },
    );
  }

  void _handlePageFocusChanged() {
    if (!_pageFocusNode.hasFocus) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageFocusNode.hasFocus) {
        return;
      }
      _pageController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _pageController.text.length,
      );
    });
  }

  BoxDecoration _pageFieldDecoration(
    FluentThemeData theme,
    Set<WidgetState> states,
  ) {
    final focused = states.contains(WidgetState.focused);
    final hovered = states.contains(WidgetState.hovered);
    final borderColor = focused
        ? theme.accentColor.defaultBrushFor(theme.brightness)
        : hovered
        ? theme.resources.controlStrokeColorSecondary
        : theme.resources.controlStrokeColorDefault;
    return BoxDecoration(
      color: theme.resources.controlFillColorDefault,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: borderColor, width: focused ? 1.2 : 1),
    );
  }

  void _scheduleFind(String query) {
    setState(() {});
    _findDebounce?.cancel();
    _findDebounce = Timer(const Duration(milliseconds: 220), () {
      if (query.trim().isEmpty) {
        widget.session.resetTextSearch();
        return;
      }
      unawaited(widget.session.startTextSearch(query.trim()));
    });
  }

  void _submitPageJump(String value) {
    final parsed = int.tryParse(value.trim());
    final pageCount = widget.viewport.pageCount;
    if (parsed == null) {
      final current = widget.viewport.pageNumber ?? 1;
      _pageController.value = TextEditingValue(
        text: '$current',
        selection: TextSelection.collapsed(offset: '$current'.length),
      );
      return;
    }
    final target = parsed.clamp(1, pageCount ?? parsed).toInt();
    _pageController.value = TextEditingValue(
      text: '$target',
      selection: TextSelection.collapsed(offset: '$target'.length),
    );
    _pageFocusNode.unfocus();
    unawaited(widget.session.goToPage(target));
  }

  void openFind() {
    if (!_showFind) {
      setState(() => _showFind = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _findFocusNode.requestFocus();
      _findController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _findController.text.length,
      );
    });
  }

  void openAnnotate() {
    if (_showAnnotate) {
      return;
    }
    setState(() => _showAnnotate = true);
  }

  bool closeAnnotate() {
    if (!_showAnnotate) {
      return false;
    }
    setState(() => _showAnnotate = false);
    return true;
  }

  bool closeFind() {
    if (!_showFind) {
      return false;
    }
    _findDebounce?.cancel();
    widget.session.resetTextSearch();
    _findFocusNode.unfocus();
    setState(() => _showFind = false);
    return true;
  }

  void goToNextFindMatch() {
    if (!_showFind) {
      openFind();
      return;
    }
    if (_findController.text.trim().isEmpty) {
      _findFocusNode.requestFocus();
      return;
    }
    unawaited(widget.session.goToNextMatch());
  }

  void goToPreviousFindMatch() {
    if (!_showFind) {
      openFind();
      return;
    }
    if (_findController.text.trim().isEmpty) {
      _findFocusNode.requestFocus();
      return;
    }
    unawaited(widget.session.goToPreviousMatch());
  }

Future<void> openPrintDialog() async {
  final document = widget.readerState.document;
  final filePath = document?.filePath;
  if (filePath == null || filePath.isEmpty) {
    return;
  }

  final pageCount =
      widget.viewport.pageCount ?? widget.readerState.pdfPageCount ?? 0;

  final request = await showDialog<DocumentPrintRequest>(
    context: context,
    builder: (context) => DocumentPrintDialog(
      title: document?.effectiveTitle ?? 'PDF document',
      filePath: filePath,
      currentPage:
          widget.viewport.pageNumber ?? widget.readerState.pdfPageNumber,
      pageCount: pageCount,
    ),
  );

  if (request == null || !mounted) {
    return;
  }

  switch (request.mode) {
    case DocumentPrintSubmitMode.appControlled:
      await printPdfFileAppControlled(
        context: context,
        filePath: filePath,
        title: document?.effectiveTitle ?? 'PDF document',
        pageCount: pageCount,
        options: request.options,
      );
      break;

    case DocumentPrintSubmitMode.systemDialog:
      await printPdfFileSystemDialog(
        context: context,
        filePath: filePath,
        title: document?.effectiveTitle ?? 'PDF document',
      );
      break;
  }
}
 
  Future<void> _saveAnnotatedPdf() async {
    final document = widget.readerState.document;
    final inputPath = document?.filePath;
    final writer = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(pdfAnnotationPdfWriterProvider);
    if (document == null ||
        inputPath == null ||
        inputPath.isEmpty ||
        _isSavingAnnotatedPdf) {
      return;
    }

    final location = await getSaveLocation(
      suggestedName: p.basename(inputPath),
      confirmButtonText: 'Save PDF',
      acceptedTypeGroups: const <XTypeGroup>[_annotatedPdfTypeGroup],
    );
    if (location == null) {
      return;
    }
    if (!mounted) {
      return;
    }

    final outputPath = _ensureExportExtension(location.path, '.pdf');
    setState(() {
      _isSavingAnnotatedPdf = true;
      _annotateStatusMessage = 'Embedding annotations into PDF...';
    });
    try {
      await writer.saveAnnotatedPdf(
        inputPath: inputPath,
        outputPath: outputPath,
        annotations: widget.readerState.pdfAnnotations,
      );
      if (!mounted) {
        return;
      }
      setState(() => _annotateStatusMessage = 'Saved to $outputPath');
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _annotateStatusMessage = 'Save failed: $error');
    } finally {
      if (mounted) {
        setState(() => _isSavingAnnotatedPdf = false);
      }
    }
  }

  String _ensureExportExtension(String path, String extension) {
    return p.extension(path).isEmpty ? '$path$extension' : path;
  }

  bool _containsRtlScript(String value) {
    return value.runes.any(
      (rune) =>
          (rune >= 0x0590 && rune <= 0x08FF) ||
          (rune >= 0xFB1D && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF),
    );
  }

  String _findStatusText(PdfTextSearchState state) {
    if (state.error case final error? when error.trim().isNotEmpty) {
      return 'Find unavailable';
    }
    if (!state.hasQuery) {
      return 'Type to search';
    }
    if (state.isSearching) {
      return 'Searching...';
    }
    if (!state.hasMatches) {
      return 'No matches';
    }
    final current = state.currentMatchIndex ?? 1;
    return '$current of ${state.totalMatches}';
  }

  Widget _buildFindStatusChip(
    FluentThemeData theme,
    String statusText,
    PdfTextSearchState state,
  ) {
    final Color backgroundColor;
    final Color borderColor;
    if (state.error != null) {
      backgroundColor = AppUiColors.semanticErrorFill(theme);
      borderColor = AppUiColors.semanticErrorStroke(theme);
    } else if (state.hasQuery && !state.isSearching && !state.hasMatches) {
      backgroundColor = AppUiColors.semanticWarningFill(theme);
      borderColor = AppUiColors.semanticWarningStroke(theme);
    } else {
      backgroundColor = theme.resources.subtleFillColorSecondary;
      borderColor = AppUiColors.shellBorder(theme);
    }
    return Tooltip(
      message:
          state.error ??
          'Use Enter, F3, or Ctrl+G for next; Shift+F3 or Ctrl+Shift+G for previous.',
      child: Container(
        constraints: const BoxConstraints(minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          statusText,
          style: theme.typography.caption,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
class _PdfDeveloperErrorState extends StatelessWidget {
  const _PdfDeveloperErrorState({
    required this.message,
    required this.diagnostics,
  });

  final String message;
  final PdfOpenDiagnostics diagnostics;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: InfoBar(
            title: const Text('Unable to load PDF'),
            content: SelectableText(message.trim()),
            severity: InfoBarSeverity.error,
            isLong: true,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _PdfDiagnosticsPanel(diagnostics: diagnostics),
        ),
        const Spacer(),
      ],
    );
  }
}

class _PdfDiagnosticsPanel extends StatelessWidget {
  const _PdfDiagnosticsPanel({required this.diagnostics});

  final PdfOpenDiagnostics diagnostics;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final lines = <String>[
      'filePath: ${diagnostics.filePath}',
      'fileExists: ${diagnostics.fileExists}',
      'fileSizeBytes: ${diagnostics.fileSizeBytes}',
      'nativeRuntimePath: ${diagnostics.nativeRuntimePath}',
      'nativeRuntimeExists: ${diagnostics.nativeRuntimeExists}',
      'documentLoadStarted: ${diagnostics.documentLoadStarted}',
      'documentLoadSucceeded: ${diagnostics.documentLoadSucceeded}',
      'viewerReady: ${diagnostics.viewerReady}',
      'controllerReady: ${diagnostics.controllerReady}',
      'viewerBuildCount: ${diagnostics.viewerBuildCount}',
      'lastConstraints: ${diagnostics.lastConstraints}',
      if (diagnostics.errorMessage != null)
        'error: ${diagnostics.errorMessage}',
      if (diagnostics.events.isNotEmpty) ...['events:', ...diagnostics.events],
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.resources.solidBackgroundFillColorSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: theme.resources.cardStrokeColorDefault.withAlpha(80),
        ),
      ),
      child: Text(
        lines.join('\n'),
        style: theme.typography.caption?.copyWith(fontFamily: 'Consolas'),
      ),
    );
  }
}

const List<double> _annotationStrokeWidths = [1.4, 2.4, 4.0, 6.0];

class _PendingSignaturePlacement {
  const _PendingSignaturePlacement({required this.draft});

  final _SignatureDraft draft;
}

enum _CanvasToolKind { ink, rectangle, ellipse }

extension _CanvasToolKindX on _CanvasToolKind {
  String get label => switch (this) {
    _CanvasToolKind.ink => 'Ink',
    _CanvasToolKind.rectangle => 'Rectangle',
    _CanvasToolKind.ellipse => 'Ellipse',
  };
}

class _PendingCanvasTool {
  _PendingCanvasTool({
    required this.kind,
    required this.colorValue,
    required this.strokeWidth,
  });

  final _CanvasToolKind kind;
  final int colorValue;
  final double strokeWidth;
  int? pageNumber;
  final List<Offset> localPoints = <Offset>[];
  final List<Offset> documentPoints = <Offset>[];

  bool get hasGeometry => documentPoints.length >= 2;

  void start({
    required Offset localPoint,
    required Offset documentPoint,
    required int pageNumber,
  }) {
    this.pageNumber = pageNumber;
    localPoints
      ..clear()
      ..add(localPoint);
    documentPoints
      ..clear()
      ..add(documentPoint);
  }

  void addPoint({required Offset localPoint, required Offset documentPoint}) {
    localPoints.add(localPoint);
    documentPoints.add(documentPoint);
  }
}

class _SignatureDraft {
  const _SignatureDraft({
    required this.strokes,
    required this.colorValue,
    required this.strokeWidth,
  });

  final List<List<PdfSignatureStrokePoint>> strokes;
  final int colorValue;
  final double strokeWidth;
}

class _SignaturePlacementBanner extends StatelessWidget {
  const _SignaturePlacementBanner({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Card(
      backgroundColor: AppUiColors.toolbarFill(theme),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(FluentIcons.edit),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Click a page to place the handwritten signature. This is visual only and is not a cryptographic digital signature.',
              ),
            ),
            Button(onPressed: onCancel, child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }
}

class _CanvasPlacementBanner extends StatelessWidget {
  const _CanvasPlacementBanner({required this.kind, required this.onCancel});

  final _CanvasToolKind kind;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final body = switch (kind) {
      _CanvasToolKind.ink =>
        'Drag on a single page to draw an ink annotation. Release to save.',
      _CanvasToolKind.rectangle =>
        'Drag on a single page to place a rectangle annotation.',
      _CanvasToolKind.ellipse =>
        'Drag on a single page to place an ellipse annotation.',
    };
    return Card(
      backgroundColor: AppUiColors.toolbarFill(theme),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(FluentIcons.edit),
            const SizedBox(width: 10),
            Expanded(child: Text('${kind.label} tool armed. $body')),
            Button(onPressed: onCancel, child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }
}

class _PendingCanvasToolPainter extends CustomPainter {
  const _PendingCanvasToolPainter({required this.tool});

  final _PendingCanvasTool tool;

  @override
  void paint(Canvas canvas, Size size) {
    if (tool.localPoints.isEmpty) {
      return;
    }
    final color = Color(tool.colorValue);
    final paint = Paint()
      ..color = color
      ..strokeWidth = tool.strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (tool.kind) {
      case _CanvasToolKind.ink:
        final path = Path()
          ..moveTo(tool.localPoints.first.dx, tool.localPoints.first.dy);
        for (final point in tool.localPoints.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(path, paint);
        break;
      case _CanvasToolKind.rectangle:
      case _CanvasToolKind.ellipse:
        if (tool.localPoints.length < 2) {
          return;
        }
        final start = tool.localPoints.first;
        final end = tool.localPoints.last;
        final rect = Rect.fromLTRB(
          math.min(start.dx, end.dx),
          math.min(start.dy, end.dy),
          math.max(start.dx, end.dx),
          math.max(start.dy, end.dy),
        );
        if (tool.kind == _CanvasToolKind.ellipse) {
          canvas.drawOval(rect, paint);
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(8)),
            paint,
          );
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _PendingCanvasToolPainter oldDelegate) {
    return oldDelegate.tool != tool ||
        oldDelegate.tool.localPoints.length != tool.localPoints.length;
  }
}

class _SignatureComposerDialog extends StatefulWidget {
  const _SignatureComposerDialog({
    required this.colorValue,
    required this.strokeWidth,
  });

  final int colorValue;
  final double strokeWidth;

  @override
  State<_SignatureComposerDialog> createState() =>
      _SignatureComposerDialogState();
}

class _SignatureComposerDialogState extends State<_SignatureComposerDialog> {
  final List<List<Offset>> _strokes = <List<Offset>>[];
  final TextEditingController _labelController = TextEditingController(
    text: 'Signature',
  );
  List<Offset>? _activeStroke;
  bool _savePreset = false;

  bool get _hasInk =>
      _strokes.any((stroke) => stroke.length > 1) ||
      (_activeStroke?.length ?? 0) > 1;

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      title: const Text('Handwritten signature'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Draw the visual signature, then click a page to place it. You can cancel placement before saving.',
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              height: 180,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.withAlpha(90)),
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (details) {
                  setState(() {
                    _activeStroke = [details.localPosition];
                    _strokes.add(_activeStroke!);
                  });
                },
                onPanUpdate: (details) {
                  setState(() {
                    _activeStroke?.add(details.localPosition);
                  });
                },
                onPanEnd: (_) {
                  _activeStroke = null;
                },
                child: CustomPaint(
                  painter: _SignaturePadPainter(
                    strokes: _strokes,
                    color: Color(widget.colorValue),
                    strokeWidth: widget.strokeWidth,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Checkbox(
              checked: _savePreset,
              content: const Text('Save as reusable signature preset'),
              onChanged: (value) =>
                  setState(() => _savePreset = value ?? false),
            ),
            if (_savePreset) ...[
              const SizedBox(height: 8),
              TextBox(
                controller: _labelController,
                placeholder: 'Signature label',
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'This app keeps handwritten signatures separate from future certificate-based digital signing.',
            ),
          ],
        ),
      ),
      actions: [
        Button(
          onPressed: () {
            setState(() {
              _strokes.clear();
              _activeStroke = null;
            });
          },
          child: const Text('Clear'),
        ),
        Button(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _hasInk
              ? () {
                  final normalized = _normalizeStrokes(_strokes);
                  if (_savePreset) {
                    ProviderScope.containerOf(context, listen: false)
                        .read(readerCommandsProvider)
                        .saveSignaturePreset(
                          label: _labelController.text,
                          colorValue: widget.colorValue,
                          strokes: normalized,
                        );
                  }
                  Navigator.of(context).pop(
                    _SignatureDraft(
                      strokes: normalized,
                      colorValue: widget.colorValue,
                      strokeWidth: widget.strokeWidth,
                    ),
                  );
                }
              : null,
          child: const Text('Place on PDF'),
        ),
      ],
    );
  }

  List<List<PdfSignatureStrokePoint>> _normalizeStrokes(
    List<List<Offset>> strokes,
  ) {
    final allPoints = strokes
        .expand((stroke) => stroke)
        .toList(growable: false);
    if (allPoints.isEmpty) {
      return const <List<PdfSignatureStrokePoint>>[];
    }
    var minX = allPoints.first.dx;
    var maxX = allPoints.first.dx;
    var minY = allPoints.first.dy;
    var maxY = allPoints.first.dy;
    for (final point in allPoints.skip(1)) {
      minX = math.min(minX, point.dx);
      maxX = math.max(maxX, point.dx);
      minY = math.min(minY, point.dy);
      maxY = math.max(maxY, point.dy);
    }
    final width = math.max(1.0, maxX - minX);
    final height = math.max(1.0, maxY - minY);
    return strokes
        .where((stroke) => stroke.length > 1)
        .map(
          (stroke) => stroke
              .map(
                (point) => PdfSignatureStrokePoint(
                  x: (point.dx - minX) / width,
                  y: (point.dy - minY) / height,
                ),
              )
              .toList(growable: false),
        )
        .toList(growable: false);
  }
}

class _SignaturePadPainter extends CustomPainter {
  const _SignaturePadPainter({
    required this.strokes,
    required this.color,
    required this.strokeWidth,
  });

  final List<List<Offset>> strokes;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in strokes) {
      if (stroke.isEmpty) {
        continue;
      }
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, 1.3, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (final point in stroke.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) {
    return oldDelegate.strokes != strokes ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
