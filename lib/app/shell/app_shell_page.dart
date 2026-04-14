import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:window_manager/window_manager.dart';

import '../../features/library/domain/models/document_item.dart';
import '../../features/library/domain/models/bookmark.dart';
import '../../features/viewer/application/models/document_workspace_state.dart';
import '../../features/viewer/application/models/document_tab_session.dart';
import '../../features/viewer/application/models/pdf_annotation_kind.dart';
import '../../features/viewer/application/models/pdf_document_annotation.dart';
import '../../features/viewer/application/models/reader_workspace_state.dart';
import '../../features/viewer/application/models/pdf_rendered_page_state.dart';
import '../theme/app_ui_tokens.dart';
import '../../features/viewer/application/services/reader_commands.dart';
import '../../features/viewer/application/services/pdf_viewer_engine.dart';
import '../../features/settings/domain/models/app_settings.dart';
import '../../features/viewer/presentation/widgets/document_viewer_pane.dart';
import '../../shared/widgets/rtl_aware_text.dart';
import '../../core/hebrew.dart';
import '../startup/app_startup_service.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/windows_single_instance_service.dart';

class AppShellPage extends ConsumerStatefulWidget {
  const AppShellPage({super.key});

  @override
  ConsumerState<AppShellPage> createState() => _AppShellPageState();
}

class _AppShellPageState extends ConsumerState<AppShellPage>
    with WindowListener {
  _ShellBanner? _banner;
  StreamSubscription<WindowsActivationRequest>? _singleInstanceSubscription;
  bool _isDragOver = false;
  bool _startupFlowRan = false;
  late final AppStartupPlan _startupPlan;
  bool _isRestoringStartupSession = false;
  bool _windowFullscreenSyncInFlight = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    final singleInstanceService = ref.read(
      windowsSingleInstanceServiceProvider,
    );
    _singleInstanceSubscription = singleInstanceService?.requests.listen(
      _handleExternalActivationRequest,
    );
    for (final request
        in singleInstanceService?.takePendingRequests() ??
            const <WindowsActivationRequest>[]) {
      unawaited(_handleExternalActivationRequest(request));
    }
    _startupPlan = ref.read(appStartupServiceProvider).buildPlan();
    _isRestoringStartupSession =
        _startupPlan.launchPaths.isEmpty &&
        _startupPlan.restoreLastSession &&
        _startupPlan.sessionPaths.isNotEmpty;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(startupDiagnosticsProvider)
          .mark('shell-interactive', label: 'Interactive shell');
      _runStartupFlow();
    });
  }

  @override
  void dispose() {
    _singleInstanceSubscription?.cancel();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(readerControllerProvider, (previous, next) {
      final paths = next.sessions
          .map((item) => item.filePath)
          .whereType<String>()
          .toList(growable: false);
      final previousPaths =
          previous?.sessions
              .map((item) => item.filePath)
              .whereType<String>()
              .toList(growable: false) ??
          const <String>[];
      final previousActivePath = previous?.activeSession?.filePath;
      final previousSessionIds =
          previous?.sessions.map((item) => item.id).toList(growable: false) ??
          const <String>[];
      final nextSessionIds = next.sessions
          .map((item) => item.id)
          .toList(growable: false);
      final pdfSessionIds = next.sessions
          .where((item) => item.readerState.isPdf)
          .map((item) => item.id)
          .toSet();
      if (!_sameStringLists(previousSessionIds, nextSessionIds)) {
        ref
            .read(documentWorkspaceControllerProvider.notifier)
            .syncSessions(nextSessionIds, pdfSessionIds: pdfSessionIds);
      }
      if (_sameStringLists(paths, previousPaths) &&
          previousActivePath == next.activeSession?.filePath) {
        final previousReaderFullscreen = previous?.readerFullscreen ?? false;
        final nextReaderFullscreen = next.readerFullscreen;
        if (previousReaderFullscreen != nextReaderFullscreen) {
          unawaited(_syncWindowFullscreen(nextReaderFullscreen));
        }
        return;
      }
      ref
          .read(settingsControllerProvider)
          .saveSessionPaths(paths, activePath: next.activeSession?.filePath);
      final previousReaderFullscreen = previous?.readerFullscreen ?? false;
      final nextReaderFullscreen = next.readerFullscreen;
      if (previousReaderFullscreen != nextReaderFullscreen) {
        unawaited(_syncWindowFullscreen(nextReaderFullscreen));
      }
    });

    final shellReader = ref.watch(
      readerControllerProvider.select(_ShellReaderSnapshot.fromWorkspace),
    );
    final readerWorkspaceUi = ref.watch(documentWorkspaceControllerProvider);
    final hasOpenDocument = shellReader.hasOpenDocument;
    final distractionFree = shellReader.distractionFree;
    final readerFullscreen = shellReader.readerFullscreen;
    final showStartupRestorePane =
        _isRestoringStartupSession && !hasOpenDocument;
    final activeReaderIsPdf = ref.watch(
      activeReaderStateProvider.select((state) => state.isPdf),
    );
    final activePane = readerWorkspaceUi
        .chromeFor(shellReader.activeSessionId)
        .activePane;
    final showReaderPane =
        !distractionFree &&
        !readerFullscreen &&
        hasOpenDocument &&
        activePane != DocumentWorkspacePane.none;

    if (distractionFree) {
      return NavigationView(content: const DocumentViewerPane());
    }

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyO, control: true):
            _OpenFileIntent(),
        SingleActivator(LogicalKeyboardKey.keyO, control: true, shift: true):
            _OpenRecentIntent(),
        SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _QuickOpenIntent(),
        SingleActivator(LogicalKeyboardKey.comma, control: true):
            _OpenSettingsIntent(),
        SingleActivator(LogicalKeyboardKey.keyR, control: true, shift: true):
            _RestoreSessionIntent(),
        SingleActivator(LogicalKeyboardKey.tab, control: true):
            _NextTabIntent(),
        SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true):
            _PreviousTabIntent(),
        SingleActivator(LogicalKeyboardKey.keyW, control: true):
            _CloseTabIntent(),
        SingleActivator(LogicalKeyboardKey.keyT, control: true, shift: true):
            _ReopenTabIntent(),
        SingleActivator(LogicalKeyboardKey.keyB, control: true):
            _ToggleBookmarksIntent(),
        SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true):
            _ToggleDistractionFreeIntent(),
        SingleActivator(LogicalKeyboardKey.f11): _ToggleFullscreenIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _OpenRecentIntent: CallbackAction<_OpenRecentIntent>(
            onInvoke: (_) => _showRecentOpenDialog(),
          ),
          _OpenFileIntent: CallbackAction<_OpenFileIntent>(
            onInvoke: (_) => _openFilesFromPicker(),
          ),
          _QuickOpenIntent: CallbackAction<_QuickOpenIntent>(
            onInvoke: (_) => _showQuickOpenDialog(),
          ),
          _OpenSettingsIntent: CallbackAction<_OpenSettingsIntent>(
            onInvoke: (_) => _showSettingsDialog(),
          ),
          _RestoreSessionIntent: CallbackAction<_RestoreSessionIntent>(
            onInvoke: (_) => _restoreSavedSession(),
          ),
          _NextTabIntent: CallbackAction<_NextTabIntent>(
            onInvoke: (_) {
              ref.read(readerCommandsProvider).activateNextTab();
              return null;
            },
          ),
          _PreviousTabIntent: CallbackAction<_PreviousTabIntent>(
            onInvoke: (_) {
              ref.read(readerCommandsProvider).activatePreviousTab();
              return null;
            },
          ),
          _CloseTabIntent: CallbackAction<_CloseTabIntent>(
            onInvoke: (_) {
              unawaited(ref.read(readerCommandsProvider).closeActiveTab());
              return null;
            },
          ),
          _ReopenTabIntent: CallbackAction<_ReopenTabIntent>(
            onInvoke: (_) {
              unawaited(ref.read(readerCommandsProvider).reopenLastClosedTab());
              return null;
            },
          ),
          _ToggleBookmarksIntent: CallbackAction<_ToggleBookmarksIntent>(
            onInvoke: (_) =>
                ref.read(readerCommandsProvider).toggleBookmarksPane(),
          ),
          _ToggleDistractionFreeIntent:
              CallbackAction<_ToggleDistractionFreeIntent>(
                onInvoke: (_) =>
                    ref.read(readerCommandsProvider).toggleDistractionFree(),
              ),
          _ToggleFullscreenIntent: CallbackAction<_ToggleFullscreenIntent>(
            onInvoke: (_) =>
                ref.read(readerCommandsProvider).toggleReaderFullscreen(),
          ),
        },
        child: Focus(
          autofocus: true,
          child: DropTarget(
            onDragEntered: (_) => setState(() => _isDragOver = true),
            onDragExited: (_) => setState(() => _isDragOver = false),
            onDragDone: (detail) => _openDroppedFiles(
              detail.files.map((file) => file.path).toList(growable: false),
            ),
            child: Stack(
              children: [
                NavigationView(
                  content: Column(
                    children: [
                      if (!readerFullscreen)
                        _ShellTopBar(
                          banner: _banner,
                          onDismissBanner: _clearBanner,
                          onOpenFile: _openFilesFromPicker,
                          onOpenRecent: _showRecentOpenDialog,
                          onOpenSettings: _showSettingsDialog,
                        ),
                      _DocumentTabStrip(
                        sessions: shellReader.sessions,
                        activeSessionId: shellReader.activeSessionId,
                      ),
                      Expanded(
                        child: _ShellWorkspace(
                          showReaderPane: showReaderPane,
                          readerPaneWidth: readerWorkspaceUi.documentPaneWidth,
                          readerPaneKind: activePane,
                          showThumbnailEdgeToggle:
                              activeReaderIsPdf &&
                              activePane == DocumentWorkspacePane.none,
                          onResizeReaderPane: (delta) {
                            ref
                                .read(readerCommandsProvider)
                                .setDocumentPaneWidth(
                                  readerWorkspaceUi.documentPaneWidth + delta,
                                );
                          },
                          onShowThumbnails: () => ref
                              .read(readerCommandsProvider)
                              .toggleThumbnailsPane(),
                          showStartupRestorePane: showStartupRestorePane,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isDragOver)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        color: FluentTheme.of(
                          context,
                        ).accentColor.withAlpha(28),
                        alignment: Alignment.center,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            color: FluentTheme.of(context).micaBackgroundColor,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: FluentTheme.of(
                                context,
                              ).accentColor.withAlpha(120),
                            ),
                          ),
                          child: const Text('Drop PDF files here to open them'),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _sameStringLists(List<String> a, List<String> b) {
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

  Future<void> _openFilesFromPicker() async {
    final result = await ref.read(readerCommandsProvider).openFilesFromPicker();
    _handleOpenResult(result, showSuccessBanner: true);
  }

  Future<void> _handleExternalActivationRequest(
    WindowsActivationRequest request,
  ) async {
    await _focusWindowForActivation();
    if (!mounted || request.arguments.isEmpty) {
      return;
    }
    await _openPaths(
      request.arguments,
      preferredActivePath: _firstSupportedPath(request.arguments),
      showSuccessBanner: false,
    );
  }

  Future<void> _openDroppedFiles(List<String> paths) async {
    if (mounted) {
      setState(() => _isDragOver = false);
    }
    final result = await ref.read(readerCommandsProvider).openPaths(paths);
    _handleOpenResult(result, showSuccessBanner: true);
  }

  Future<void> _openPaths(
    List<String> paths, {
    String? preferredActivePath,
    bool showSuccessBanner = true,
  }) async {
    if (!mounted) {
      return;
    }
    final result = await ref
        .read(readerCommandsProvider)
        .openPaths(paths, preferredActivePath: preferredActivePath);
    _handleOpenResult(result, showSuccessBanner: showSuccessBanner);
  }

  Future<void> _focusWindowForActivation() async {
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  String? _firstSupportedPath(List<String> paths) {
    for (final path in paths) {
      final trimmed = path.trim();
      final lower = trimmed.toLowerCase();
      if (lower.endsWith('.pdf') || lower.endsWith('.txt')) {
        return trimmed;
      }
    }
    return null;
  }

  void _handleOpenResult(
    ReaderOpenCommandResult openResult, {
    required bool showSuccessBanner,
  }) {
    if (!mounted) {
      return;
    }
    if (openResult.rejectedPaths.isNotEmpty) {
      final unsupportedMessage =
          'Only PDF and TXT documents can be opened.\n${openResult.rejectedPaths.join('\n')}';
      if (openResult.result.openedDocuments.isNotEmpty) {
        _setBanner(
          _ShellBanner(
            severity: InfoBarSeverity.warning,
            title: 'Opened with warnings',
            message: unsupportedMessage,
          ),
        );
        return;
      }
      _setBanner(
        _ShellBanner(
          severity: InfoBarSeverity.warning,
          title: 'Supported files only',
          message: unsupportedMessage,
        ),
      );
      return;
    }
    if (openResult.result.hasErrors) {
      _setBanner(
        _ShellBanner(
          severity: openResult.result.hasSuccess
              ? InfoBarSeverity.warning
              : InfoBarSeverity.error,
          title: openResult.result.hasSuccess
              ? 'Opened with warnings'
              : 'Open failed',
          message: openResult.result.errors.join('\n'),
        ),
      );
      return;
    }
    if (showSuccessBanner && openResult.result.openedDocuments.length > 1) {
      _setBanner(
        _ShellBanner(
          severity: InfoBarSeverity.success,
          title: 'Files opened',
          message:
              'Opened ${openResult.result.openedDocuments.length} files. Active tab: "${openResult.result.openedDocuments.last.effectiveTitle}".',
        ),
      );
      return;
    }
    _clearBanner();
  }

  void _setBanner(_ShellBanner banner) {
    if (!mounted) {
      return;
    }
    setState(() => _banner = banner);
  }

  void _clearBanner() {
    if (!mounted) {
      return;
    }
    setState(() => _banner = null);
  }

  Future<void> _runStartupFlow() async {
    if (_startupFlowRan || !mounted) {
      return;
    }
    _startupFlowRan = true;
    final diagnostics = ref.read(startupDiagnosticsProvider);
    diagnostics.startTask('startup-flow', label: 'Startup flow');
    final plan = _startupPlan;
    try {
      if (plan.launchPaths.isNotEmpty) {
        await diagnostics.measureAsync(
          'startup-shell-open',
          label: 'Open files from Windows shell',
          action: () => _openStartupLaunchPaths(plan),
        );
      }
      if (plan.restoreLastSession && plan.sessionPaths.isNotEmpty) {
        final hasOpenSession = ref
            .read(readerControllerProvider)
            .sessions
            .isNotEmpty;
        if (hasOpenSession) {
          unawaited(_restoreStartupSession(plan));
        } else {
          await diagnostics.measureAsync(
            'startup-session-restore',
            label: 'Restore active session',
            action: () => _restoreStartupSession(plan),
          );
        }
      }
    } finally {
      if (mounted && _isRestoringStartupSession) {
        setState(() => _isRestoringStartupSession = false);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        diagnostics.mark(
          'first-meaningful-paint',
          label: 'First meaningful paint',
          details: ref.read(readerControllerProvider).hasActiveSession
              ? 'Reader workspace visible'
              : 'Reader shell visible',
        );
      });
      diagnostics.finishTask('startup-flow');
    }
  }

  Future<void> _openStartupLaunchPaths(AppStartupPlan plan) async {
    if (plan.launchPaths.isEmpty) {
      return;
    }
    await _openPaths(
      plan.launchPaths,
      preferredActivePath: plan.launchPaths.first,
      showSuccessBanner: false,
    );
  }

  Future<void> _restoreStartupSession(AppStartupPlan plan) async {
    final rawPaths = plan.sessionPaths
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    final openPaths = ref
        .read(readerControllerProvider)
        .sessions
        .map((item) => item.filePath?.toLowerCase())
        .whereType<String>()
        .toSet();
    final pendingPaths = rawPaths
        .where((path) => !openPaths.contains(path.toLowerCase()))
        .toList(growable: false);
    if (pendingPaths.isEmpty) {
      if (mounted) {
        setState(() => _isRestoringStartupSession = false);
      }
      return;
    }

    if (ref.read(readerControllerProvider).hasActiveSession) {
      if (mounted && _isRestoringStartupSession) {
        setState(() => _isRestoringStartupSession = false);
      }
      unawaited(_restoreBackgroundTabs(pendingPaths));
      return;
    }

    final activePath = pendingPaths.contains(plan.activeSessionPath)
        ? plan.activeSessionPath
        : pendingPaths.last;
    final prioritizedPaths = <String>[];
    if (activePath != null) {
      prioritizedPaths.add(activePath);
    }
    prioritizedPaths.addAll(pendingPaths.where((path) => path != activePath));
    final activeResult = await ref
        .read(documentOpeningServiceProvider)
        .resolveFiles([prioritizedPaths.first]);
    if (!mounted) {
      return;
    }

    if (activeResult.openedDocuments.isNotEmpty) {
      await ref
          .read(readerControllerProvider.notifier)
          .openDocument(activeResult.openedDocuments.first);
      ref.invalidate(commandPaletteDocumentsProvider);
    }

    if (mounted) {
      setState(() => _isRestoringStartupSession = false);
    }

    final remainingPaths = prioritizedPaths.skip(1).toList(growable: false);
    if (remainingPaths.isNotEmpty) {
      unawaited(_restoreBackgroundTabs(remainingPaths));
    }

    if (activeResult.hasErrors && activeResult.openedDocuments.isEmpty) {
      _setBanner(
        _ShellBanner(
          severity: InfoBarSeverity.warning,
          title: 'Session restore warning',
          message: activeResult.errors.join('\n'),
        ),
      );
    }
  }

  Future<void> _restoreBackgroundTabs(List<String> paths) async {
    final diagnostics = ref.read(startupDiagnosticsProvider);
    await diagnostics.measureAsync(
      'background-session-restore',
      label: 'Restore background tabs',
      action: () async {
        final result = await ref
            .read(documentOpeningServiceProvider)
            .resolveFiles(paths);
        if (!mounted) {
          return;
        }
        var shouldActivateFirst = !ref
            .read(readerControllerProvider)
            .hasActiveSession;
        for (final document in result.openedDocuments) {
          await ref
              .read(readerControllerProvider.notifier)
              .restoreDocumentTab(document, makeActive: shouldActivateFirst);
          shouldActivateFirst = false;
        }
        if (result.openedDocuments.isNotEmpty) {
          ref.invalidate(commandPaletteDocumentsProvider);
        }
        if (result.hasErrors && !_isRestoringStartupSession && mounted) {
          _setBanner(
            _ShellBanner(
              severity: InfoBarSeverity.warning,
              title: 'Some tabs were not restored',
              message: result.errors.join('\n'),
            ),
          );
        }
      },
    );
  }

  Future<void> _showQuickOpenDialog() async {
    final documents = await ref
        .read(readerCommandsProvider)
        .loadQuickOpenDocuments();
    if (!mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (context) => _QuickOpenDialog(
        title: 'Quick open',
        documents: documents,
        onOpen: (item) async {
          Navigator.pop(context);
          await ref.read(readerCommandsProvider).openDocument(item);
        },
      ),
    );
  }

  Future<void> _showRecentOpenDialog() async {
    final documents = await ref
        .read(readerCommandsProvider)
        .loadRecentDocuments(limit: 30);
    if (!mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (context) => _QuickOpenDialog(
        title: 'Open recent',
        documents: documents,
        onOpen: (item) async {
          Navigator.pop(context);
          await ref.read(readerCommandsProvider).openDocument(item);
        },
      ),
    );
  }

  Future<void> _restoreSavedSession() async {
    final status = ref
        .read(readerCommandsProvider)
        .statusFor(ReaderCommandId.restoreSession);
    if (!status.enabled) {
      _setBanner(
        _ShellBanner(
          severity: InfoBarSeverity.warning,
          title: 'Restore unavailable',
          message: status.disabledReason ?? 'No saved session available.',
        ),
      );
      return;
    }
    final result = await ref.read(readerCommandsProvider).restoreSavedSession();
    _handleOpenResult(result, showSuccessBanner: false);
    if (result.result.openedDocuments.isNotEmpty && !result.result.hasErrors) {
      _setBanner(
        _ShellBanner(
          severity: InfoBarSeverity.success,
          title: 'Session restored',
          message: 'Restored ${result.result.openedDocuments.length} tab(s).',
        ),
      );
    }
  }

  Future<void> _showSettingsDialog() async {
    final settingsController = ref.read(settingsControllerProvider);
    final themeService = ref.read(themeServiceProvider);
    await showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: const Text('Reader settings'),
        content: SizedBox(
          width: 520,
          child: Consumer(
            builder: (context, ref, _) {
              final settings = ref.watch(settingsControllerProvider).settings;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Appearance'),
                  const SizedBox(height: 6),
                  ComboBox<AppThemePreference>(
                    value: themeService.themePreference,
                    isExpanded: true,
                    items: const [
                      ComboBoxItem(
                        value: AppThemePreference.system,
                        child: Text('System'),
                      ),
                      ComboBoxItem(
                        value: AppThemePreference.light,
                        child: Text('Light'),
                      ),
                      ComboBoxItem(
                        value: AppThemePreference.white,
                        child: Text('White'),
                      ),
                      ComboBoxItem(
                        value: AppThemePreference.dark,
                        child: Text('Dark'),
                      ),
                      ComboBoxItem(
                        value: AppThemePreference.black,
                        child: Text('Black'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        themeService.setThemePreference(value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Viewer background'),
                  const SizedBox(height: 6),
                  ComboBox<ViewerBackgroundPreference>(
                    value: settings.viewerBackground,
                    isExpanded: true,
                    items: const [
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.system,
                        child: Text('System'),
                      ),
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.light,
                        child: Text('Light'),
                      ),
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.white,
                        child: Text('White'),
                      ),
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.dark,
                        child: Text('Dark'),
                      ),
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.black,
                        child: Text('Black'),
                      ),
                      ComboBoxItem(
                        value: ViewerBackgroundPreference.sepia,
                        child: Text('Sepia'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        settingsController.setViewerBackground(value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Default zoom mode'),
                  const SizedBox(height: 6),
                  ComboBox<DefaultPdfZoomMode>(
                    value: settings.defaultPdfZoomMode,
                    isExpanded: true,
                    items: const [
                      ComboBoxItem(
                        value: DefaultPdfZoomMode.rememberLast,
                        child: Text('Remember last'),
                      ),
                      ComboBoxItem(
                        value: DefaultPdfZoomMode.fitWidth,
                        child: Text('Fit width'),
                      ),
                      ComboBoxItem(
                        value: DefaultPdfZoomMode.fitPage,
                        child: Text('Fit page'),
                      ),
                      ComboBoxItem(
                        value: DefaultPdfZoomMode.actualSize,
                        child: Text('Actual size'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        settingsController.setDefaultPdfZoomMode(value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Mouse wheel scroll speed'),
                  const SizedBox(height: 6),
                  ComboBox<MouseWheelScrollSpeedPreset>(
                    value: settings.mouseWheelScrollSpeed,
                    isExpanded: true,
                    items: const [
                      ComboBoxItem(
                        value: MouseWheelScrollSpeedPreset.relaxed,
                        child: Text('Relaxed'),
                      ),
                      ComboBoxItem(
                        value: MouseWheelScrollSpeedPreset.standard,
                        child: Text('Standard'),
                      ),
                      ComboBoxItem(
                        value: MouseWheelScrollSpeedPreset.fast,
                        child: Text('Fast'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        settingsController.setMouseWheelScrollSpeed(value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Checkbox(
                    checked: settings.rememberReadingPosition,
                    content: const Text('Remember reading position'),
                    onChanged: (value) => settingsController
                        .setRememberReadingPosition(value ?? true),
                  ),
                  const SizedBox(height: 12),
                  const Text('Startup behavior'),
                  const SizedBox(height: 6),
                  ComboBox<StartupBehavior>(
                    value: settings.startupBehavior,
                    isExpanded: true,
                    items: const [
                      ComboBoxItem(
                        value: StartupBehavior.openHomeScreen,
                        child: Text('Open reader shell'),
                      ),
                      ComboBoxItem(
                        value: StartupBehavior.openLastSession,
                        child: Text('Restore last session'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        settingsController.setStartupBehavior(value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text('Saved signatures'),
                  const SizedBox(height: 6),
                  if (settingsController.savedSignatures.isEmpty)
                    const Text(
                      'No saved handwritten signatures yet. Save one from the reader annotate bar.',
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: settingsController.savedSignatures.length,
                        itemBuilder: (context, index) {
                          final signature =
                              settingsController.savedSignatures[index];
                          return ListTile.selectable(
                            title: Text(signature.label),
                            subtitle: Text(
                              'Saved ${signature.createdAt.toLocal()}',
                            ),
                            trailing: IconButton(
                              icon: const Icon(FluentIcons.delete),
                              onPressed: () => settingsController
                                  .deleteSavedSignature(signature.id),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void onWindowEnterFullScreen() {
    unawaited(_syncReaderFullscreenState(true));
  }

  @override
  void onWindowLeaveFullScreen() {
    unawaited(_syncReaderFullscreenState(false));
  }

  Future<void> _syncWindowFullscreen(bool enabled) async {
    if (_windowFullscreenSyncInFlight) {
      return;
    }
    _windowFullscreenSyncInFlight = true;
    try {
      if (await windowManager.isFullScreen() == enabled) {
        return;
      }
      await windowManager.setFullScreen(enabled);
    } finally {
      _windowFullscreenSyncInFlight = false;
    }
  }

  Future<void> _syncReaderFullscreenState(bool enabled) async {
    if (_windowFullscreenSyncInFlight) {
      return;
    }
    final workspace = ref.read(readerControllerProvider);
    if (workspace.activeSession == null ||
        workspace.readerFullscreen == enabled) {
      return;
    }
    await ref.read(readerCommandsProvider).setReaderFullscreen(enabled);
  }
}

class _ShellWorkspace extends ConsumerWidget {
  const _ShellWorkspace({
    required this.showReaderPane,
    required this.readerPaneWidth,
    required this.readerPaneKind,
    required this.showThumbnailEdgeToggle,
    required this.onResizeReaderPane,
    required this.onShowThumbnails,
    required this.showStartupRestorePane,
  });

  final bool showReaderPane;
  final double readerPaneWidth;
  final DocumentWorkspacePane readerPaneKind;
  final bool showThumbnailEdgeToggle;
  final ValueChanged<double> onResizeReaderPane;
  final VoidCallback onShowThumbnails;
  final bool showStartupRestorePane;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final settings = ref.watch(settingsControllerProvider).settings;
    final workspaceBackground = AppUiColors.viewerBackgroundForPreference(
      settings.viewerBackground,
      theme,
    );

    if (showStartupRestorePane) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: workspaceBackground,
          border: Border(
            top: BorderSide(color: AppUiColors.shellBorder(theme)),
          ),
        ),
        child: const _StartupRestorePane(),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: workspaceBackground,
        border: Border(top: BorderSide(color: AppUiColors.shellBorder(theme))),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 920;
              final veryNarrow = constraints.maxWidth < 620;
              final compactPaneHeight = veryNarrow ? 176.0 : 220.0;
              final maxPaneWidth = (constraints.maxWidth * 0.55).clamp(
                220.0,
                620.0,
              );
              final effectivePaneWidth = readerPaneWidth.clamp(
                220.0,
                maxPaneWidth,
              );

              if (narrow) {
                return Column(
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: showReaderPane
                          ? SizedBox(
                              height: compactPaneHeight,
                              child: AnimatedSlide(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                offset: Offset.zero,
                                child: _ReaderSidePane(kind: readerPaneKind),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const Expanded(child: DocumentViewerPane()),
                  ],
                );
              }

              return Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    width: showReaderPane ? effectivePaneWidth.toDouble() : 0,
                    child: ClipRect(
                      child: showReaderPane
                          ? AnimatedSlide(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              offset: Offset.zero,
                              child: _ReaderSidePane(kind: readerPaneKind),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  if (showReaderPane)
                    _ResizeHandle(onHorizontalDragUpdate: onResizeReaderPane),
                  const Expanded(child: DocumentViewerPane()),
                ],
              );
            },
          ),
          if (showThumbnailEdgeToggle)
            Positioned(
              left: -1,
              top: 20,
              child: _EdgePaneToggleButton(onPressed: onShowThumbnails),
            ),
        ],
      ),
    );
  }
}

class _ShellTopBar extends ConsumerStatefulWidget {
  const _ShellTopBar({
    required this.banner,
    required this.onOpenFile,
    required this.onOpenRecent,
    required this.onOpenSettings,
    required this.onDismissBanner,
  });

  final _ShellBanner? banner;
  final Future<void> Function() onOpenFile;
  final VoidCallback onOpenRecent;
  final VoidCallback onOpenSettings;
  final VoidCallback onDismissBanner;

  @override
  ConsumerState<_ShellTopBar> createState() => _ShellTopBarState();
}

class _ShellTopBarState extends ConsumerState<_ShellTopBar> {
  static const _appBarIconAsset = 'assets/icon/generated/icon_64x64.png';

  @override
  Widget build(BuildContext context) {
    final document = ref.watch(
      activeReaderStateProvider.select((state) => state.document),
    );
    final theme = FluentTheme.of(context);
    final title = document?.effectiveTitle ?? 'PDFReadr';
    final subtitle = document?.filePath ?? 'Fast local document reader';
    final accentColor = theme.accentColor.defaultBrushFor(theme.brightness);
    final useNeutralTopBarAccent = AppUiColors.usesWhiteLightTheme(theme);
    final topBarBubbleFill = useNeutralTopBarAccent
        ? AppUiColors.shellSurfaceAlt(theme)
        : accentColor.withAlpha(28);
    final topBarBubbleBorder = useNeutralTopBarAccent
        ? const Color(0x26070A0D)
        : accentColor.withAlpha(88);
    final titleBubbleLabel = document == null ? 'Ready to read' : title;
    final locationBubbleLabel = document == null
        ? 'Open a PDF or TXT file to begin'
        : subtitle;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppUiColors.shellSurface(theme),
            AppUiColors.shellSurfaceAlt(theme).withAlpha(246),
          ],
        ),
        border: Border(
          bottom: BorderSide(color: AppUiColors.shellBorder(theme)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(18),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final actionWidth = constraints.maxWidth < 1200
                  ? constraints.maxWidth
                  : 294.0;
              final bubbleWidth = constraints.maxWidth < 1200
                  ? constraints.maxWidth
                  : (constraints.maxWidth - actionWidth - 20).clamp(
                      280.0,
                      constraints.maxWidth,
                    );
              final useModernLayout = constraints.maxWidth >= 20000;
              if (useModernLayout) {
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppUiColors.toolbarFill(theme).withAlpha(196),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppUiColors.shellBorder(theme).withAlpha(116),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset(
                              _appBarIconAsset,
                              width: 40,
                              height: 40,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'PDFReadr',
                                style: theme.typography.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                document == null
                                    ? 'Modern PDF workspace'
                                    : 'Current document',
                                style: theme.typography.caption,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: bubbleWidth.toDouble(),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _ShellInfoBubble(
                            label: 'Title',
                            backgroundColor: topBarBubbleFill,
                            borderColor: topBarBubbleBorder,
                            child: RtlAwareText(
                              titleBubbleLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.bodyStrong?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          _ShellInfoBubble(
                            label: 'Location',
                            compact: true,
                            backgroundColor: AppUiColors.shellSurfaceAlt(theme),
                            borderColor: AppUiColors.shellBorder(
                              theme,
                            ).withAlpha(92),
                            child: Text(
                              locationBubbleLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.caption?.copyWith(
                                color: theme.inactiveColor,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: actionWidth.toDouble(),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton(
                            onPressed: () => widget.onOpenFile(),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(FluentIcons.folder_open, size: 14),
                                SizedBox(width: 8),
                                Text('Open'),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Recent',
                            child: IconButton(
                              icon: const Icon(FluentIcons.history),
                              onPressed: widget.onOpenRecent,
                            ),
                          ),
                          Tooltip(
                            message: 'Settings',
                            child: IconButton(
                              icon: const Icon(FluentIcons.settings),
                              onPressed: widget.onOpenSettings,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      _appBarIconAsset,
                      width: 34,
                      height: 34,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 90),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'PDFReadr',
                          style: theme.typography.bodyStrong?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          document == null ? 'Ready to read' : 'Document',
                          style: theme.typography.caption?.copyWith(
                            color: theme.inactiveColor.withAlpha(220),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Container(
                      padding: EdgeInsets.zero,
                      decoration: const BoxDecoration(),
                      child: Row(
                        children: [
                          const SizedBox.shrink(),
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  fit: FlexFit.loose,
                                  child: RtlAwareText(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.typography.bodyStrong
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text('•', style: theme.typography.caption),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.typography.caption?.copyWith(
                                      color: theme.inactiveColor.withAlpha(220),
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: () => widget.onOpenFile(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(FluentIcons.folder_open, size: 14),
                        SizedBox(width: 8),
                        Text('Open'),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Recent',
                    child: IconButton(
                      icon: const Icon(FluentIcons.history),
                      onPressed: widget.onOpenRecent,
                    ),
                  ),
                  Tooltip(
                    message: 'Settings',
                    child: IconButton(
                      icon: const Icon(FluentIcons.settings),
                      onPressed: widget.onOpenSettings,
                    ),
                  ),
                ],
              );
            },
          ),
          if (widget.banner != null) ...[
            const SizedBox(height: 8),
            InfoBar(
              title: Text(widget.banner!.title),
              content: _ShellBannerContent(message: widget.banner!.message),
              severity: widget.banner!.severity,
              isLong: true,
              action: IconButton(
                icon: const Icon(FluentIcons.chrome_close),
                onPressed: widget.onDismissBanner,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShellInfoBubble extends StatelessWidget {
  const _ShellInfoBubble({
    required this.label,
    required this.backgroundColor,
    required this.borderColor,
    required this.child,
    this.compact = false,
  });

  final String label;
  final Color backgroundColor;
  final Color borderColor;
  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Container(
      constraints: BoxConstraints(
        minWidth: compact ? 180 : 260,
        maxWidth: compact ? 440 : 680,
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 7 : 10,
      ),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(compact ? 14 : 18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.typography.caption?.copyWith(
              color: theme.inactiveColor,
              fontSize: compact ? 10.5 : null,
            ),
          ),
          const SizedBox(height: 2),
          child,
        ],
      ),
    );
  }
}

class _ShellBannerContent extends StatelessWidget {
  const _ShellBannerContent({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final lines = message
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    if (lines.length <= 1) {
      return SelectableText(message.trim());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SelectableText(lines.first),
        const SizedBox(height: 6),
        for (final line in lines.skip(1))
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: SelectableText('- $line'),
          ),
      ],
    );
  }
}

class _DocumentTabStrip extends ConsumerStatefulWidget {
  const _DocumentTabStrip({
    required this.sessions,
    required this.activeSessionId,
  });

  final List<_ShellTabItem> sessions;
  final String? activeSessionId;

  @override
  ConsumerState<_DocumentTabStrip> createState() => _DocumentTabStripState();
}

class _DocumentTabStripState extends ConsumerState<_DocumentTabStrip> {
  final ScrollController _tabsScrollController = ScrollController();

  @override
  void dispose() {
    _tabsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final commands = ref.read(readerCommandsProvider);
    final canPreviousTab = commands
        .statusFor(ReaderCommandId.previousTab)
        .enabled;
    final canNextTab = commands.statusFor(ReaderCommandId.nextTab).enabled;
    return Container(
      height: 50,
      decoration: BoxDecoration(
        color: AppUiColors.shellSurfaceAlt(theme),
        border: Border(
          bottom: BorderSide(color: AppUiColors.shellBorder(theme)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: widget.sessions.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 25),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('No open documents'),
                    ),
                  )
                : ScrollbarTheme(
                    data: ScrollbarThemeData(
                      thickness: 3.0,
                      hoveringThickness: 5.0,
                      backgroundColor: AppUiColors.scrollRailFill(theme),
                      // scrollbarColor: AppUiColors.scrollThumbFill(theme),
                      // scrollbarPressingColor: AppUiColors.scrollThumbFill(theme),
                      // ),
                      radius: const Radius.circular(100),
                      hoveringRadius: const Radius.circular(100),
                      mainAxisMargin: 2.0,
                      crossAxisMargin: 0.0,
                    ),
                    child: Scrollbar(
                      controller: _tabsScrollController,
                      scrollbarOrientation: ScrollbarOrientation.bottom,
                      child: ReorderableListView.builder(
                        scrollController: _tabsScrollController,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 9),
                        buildDefaultDragHandles: false,
                        onReorder: (oldIndex, newIndex) =>
                            unawaited(commands.reorderTab(oldIndex, newIndex)),
                        itemCount: widget.sessions.length,
                        proxyDecorator: (child, index, animation) {
                          return FadeTransition(
                            opacity: animation.drive(
                              Tween<double>(begin: 0.75, end: 1),
                            ),
                            child: child,
                          );
                        },
                        itemBuilder: (context, index) {
                          final session = widget.sessions[index];
                          return Padding(
                            key: ValueKey(session.id),
                            padding: EdgeInsets.only(
                              right: index == widget.sessions.length - 1 ? 0 : 6,
                            ),
                            child: ReorderableDragStartListener(
                              index: index,
                              child: _DocumentTabChip(
                                session: session,
                                isActive: session.id == widget.activeSessionId,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
          if (widget.sessions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(FluentIcons.navigate_back),
                    onPressed: canPreviousTab
                        ? () => commands.activatePreviousTab()
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(FluentIcons.navigate_forward),
                    onPressed: canNextTab
                        ? () => commands.activateNextTab()
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DocumentTabChip extends ConsumerStatefulWidget {
  const _DocumentTabChip({required this.session, required this.isActive});

  final _ShellTabItem session;
  final bool isActive;

  @override
  ConsumerState<_DocumentTabChip> createState() => _DocumentTabChipState();
}

class _DocumentTabChipState extends ConsumerState<_DocumentTabChip> {
  final _flyoutController = FlyoutController();

  @override
  void dispose() {
    _flyoutController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final isActive = widget.isActive;
    final tabFill = isActive
        ? AppUiColors.shellSurfaceAlt(theme)
        : AppUiColors.shellSurface(theme);
    final tabBorder = isActive
        ? AppUiColors.shellBorder(theme).withAlpha(112)
        : AppUiColors.shellBorder(theme);
    final titleColor = isActive
        ? theme.typography.bodyStrong?.color
        : theme.typography.body?.color;

    return FlyoutTarget(
      controller: _flyoutController,
      child: Tooltip(
        message: widget.session.filePath.isEmpty
            ? widget.session.title
            : widget.session.filePath,
        child: GestureDetector(
          onTap: () =>
              ref.read(readerCommandsProvider).activateTab(widget.session.id),
          onTertiaryTapUp: (_) => unawaited(
            ref.read(readerCommandsProvider).closeTab(widget.session.id),
          ),
          onSecondaryTapUp: (_) => _showContextMenu(),
          child: Container(
            width: 228,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: tabFill,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: tabBorder, width: isActive ? 1.2 : 1),
            ),
            child: Row(
              children: [
                Icon(
                  widget.session.isPdf
                      ? FluentIcons.pdf
                      : FluentIcons.text_document,
                  size: 14,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: RtlAwareText(
                    widget.session.compactTitle,
                    style: theme.typography.body?.copyWith(color: titleColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.session.extension.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    widget.session.extension,
                    style: theme.typography.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(FluentIcons.chrome_close, size: 10),
                  onPressed: () => unawaited(
                    ref
                        .read(readerCommandsProvider)
                        .closeTab(widget.session.id),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showContextMenu() {
    final commands = ref.read(readerCommandsProvider);
    final canCloseOthers = commands
        .statusFor(ReaderCommandId.closeOtherTabs)
        .enabled;
    final canCloseAll = commands
        .statusFor(ReaderCommandId.closeAllTabs)
        .enabled;
    final canReopen = commands
        .statusFor(ReaderCommandId.reopenClosedTab)
        .enabled;
    return _flyoutController.showFlyout<void>(
      builder: (context) => MenuFlyout(
        items: [
          MenuFlyoutItem(
            text: const Text('Activate tab'),
            onPressed: () => commands.activateTab(widget.session.id),
          ),
          MenuFlyoutItem(
            text: const Text('Close tab'),
            onPressed: () => unawaited(commands.closeTab(widget.session.id)),
          ),
          MenuFlyoutItem(
            text: const Text('Close other tabs'),
            onPressed: canCloseOthers
                ? () => unawaited(commands.closeOtherTabs(widget.session.id))
                : null,
          ),
          MenuFlyoutItem(
            text: const Text('Close all tabs'),
            onPressed: canCloseAll
                ? () => unawaited(commands.closeAllTabs())
                : null,
          ),
          MenuFlyoutItem(
            text: const Text('Reopen last closed tab'),
            onPressed: canReopen
                ? () => unawaited(commands.reopenLastClosedTab())
                : null,
          ),
        ],
      ),
    );
  }
}

class _StartupRestorePane extends StatelessWidget {
  const _StartupRestorePane();

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Center(
      child: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ProgressRing(),
            const SizedBox(height: 18),
            Text(
              'Restoring your reading workspace',
              style: theme.typography.title,
            ),
            const SizedBox(height: 10),
            Text(
              'The active document is shown first. Remaining tabs continue restoring in the background.',
              textAlign: TextAlign.center,
              style: theme.typography.body,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderSidePane extends ConsumerWidget {
  const _ReaderSidePane({required this.kind});

  final DocumentWorkspacePane kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final settings = ref.watch(settingsControllerProvider).settings;
    final workspaceBackground = AppUiColors.viewerBackgroundForPreference(
      settings.viewerBackground,
      theme,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: workspaceBackground,
        border: Border(
          // right: BorderSide(color: AppUiColors.shellBorder(theme)),
        ),
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          final offset = Tween<Offset>(
            begin: const Offset(-0.04, 0),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(kind),
          child: switch (kind) {
            DocumentWorkspacePane.none => const SizedBox.shrink(),
            DocumentWorkspacePane.bookmarks => const _BookmarksPane(),
            DocumentWorkspacePane.annotations => const _AnnotationsPane(),
            DocumentWorkspacePane.contents => const _PdfContentsPane(),
            DocumentWorkspacePane.thumbnails => const _PdfThumbnailsPane(),
          },
        ),
      ),
    );
  }
}

class _BookmarksPane extends ConsumerWidget {
  const _BookmarksPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(
      activeReaderStateProvider.select((state) => state.bookmarks),
    );
    final theme = FluentTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ReaderPaneHeader(),
        Expanded(
          child: bookmarks.isEmpty
              ? const _UnavailablePane(
                  title: 'No bookmarks yet',
                  message:
                      'Add bookmarks from the toolbar to keep important pages close.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: bookmarks.length,
                  itemBuilder: (context, index) {
                    final bookmark = bookmarks[index];
                    final page = bookmark.pageNumber;
                    final pageLabel = page == null ? null : 'Page $page';
                    final showSnippet =
                        bookmark.snippet != null &&
                        bookmark.snippet!.trim().isNotEmpty &&
                        bookmark.snippet!.trim() != bookmark.label.trim();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppUiColors.shellSurfaceAlt(theme),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppUiColors.shellBorder(theme),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (bookmark.thumbnailPath != null &&
                                  bookmark.thumbnailPath!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: _BookmarkThumbnail(
                                    path: bookmark.thumbnailPath!,
                                  ),
                                ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      bookmark.label,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.typography.bodyStrong,
                                    ),
                                    if (pageLabel != null) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        pageLabel,
                                        style: theme.typography.caption,
                                      ),
                                    ],
                                    const SizedBox(height: 4),
                                    Text(
                                      _bookmarkTimestampLabel(bookmark),
                                      style: theme.typography.caption,
                                    ),
                                    if (showSnippet) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        bookmark.snippet!,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.typography.caption,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (page != null)
                                Button(
                                  onPressed: () => ref
                                      .read(readerCommandsProvider)
                                      .jumpToPdfPage(page),
                                  child: const Text('Go'),
                                ),
                              const Spacer(),
                              IconButton(
                                icon: const Icon(FluentIcons.delete),
                                onPressed: () => ref
                                    .read(readerCommandsProvider)
                                    .deleteBookmark(bookmark.id),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

String _bookmarkTimestampLabel(Bookmark bookmark) {
  final savedAt = bookmark.updatedAt.toLocal();
  final month = savedAt.month.toString().padLeft(2, '0');
  final day = savedAt.day.toString().padLeft(2, '0');
  final hour = savedAt.hour.toString().padLeft(2, '0');
  final minute = savedAt.minute.toString().padLeft(2, '0');
  return 'Saved $month/$day at $hour:$minute';
}

class _BookmarkThumbnail extends StatelessWidget {
  const _BookmarkThumbnail({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    if (!file.existsSync()) {
      return const SizedBox.shrink();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.file(
        file,
        width: 46,
        height: 62,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

class _PdfContentsPane extends ConsumerWidget {
  const _PdfContentsPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(activePdfSessionProvider);
    if (session == null) {
      return const _UnavailablePane(
        title: 'Contents',
        message: 'Open a PDF to browse its table of contents here.',
      );
    }

    return FutureBuilder<List<PdfOutlineNode>>(
      future: session.loadOutline(),
      builder: (context, snapshot) {
        final outline = snapshot.data ?? const <PdfOutlineNode>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _ReaderPaneHeader(),
            Expanded(
              child: snapshot.connectionState != ConnectionState.done
                  ? const Center(child: ProgressRing())
                  : outline.isEmpty
                  ? const _UnavailablePane(
                      title: 'No table of contents',
                      message:
                          'This PDF does not expose outline entries or chapter headings.',
                    )
                  : Scrollbar(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(8, 0, 12, 12),
                        children: [
                          for (final node in outline)
                            _PdfOutlineNodeTile(node: node, depth: 0),
                        ],
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PdfOutlineNodeTile extends ConsumerStatefulWidget {
  const _PdfOutlineNodeTile({required this.node, required this.depth});

  final PdfOutlineNode node;
  final int depth;

  @override
  ConsumerState<_PdfOutlineNodeTile> createState() =>
      _PdfOutlineNodeTileState();
}

class _PdfOutlineNodeTileState extends ConsumerState<_PdfOutlineNodeTile> {
  late bool _expanded = widget.depth < 1;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final node = widget.node;
    final hasChildren = node.children.isNotEmpty;
    final pageNumber = node.dest?.pageNumber;
    final inset = 8.0 + (widget.depth * 14.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: inset, bottom: 4),
          child: HoverButton(
            onPressed: pageNumber == null
                ? (hasChildren
                      ? () => setState(() => _expanded = !_expanded)
                      : null)
                : () => ref
                      .read(readerCommandsProvider)
                      .jumpToPdfPage(pageNumber),
            builder: (context, states) {
              final hovered = states.isHovered;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(
                  color: hovered
                      ? AppUiColors.shellSurfaceAlt(theme).withAlpha(170)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    if (hasChildren)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _expanded = !_expanded),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(
                            _expanded
                                ? FluentIcons.chevron_down_small
                                : FluentIcons.chevron_right_small,
                            size: 12,
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 18),
                    Expanded(
                      child: Text(
                        node.title.trim().isEmpty
                            ? 'Untitled section'
                            : node.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.body,
                      ),
                    ),
                    if (pageNumber != null) ...[
                      const SizedBox(width: 8),
                      Text('$pageNumber', style: theme.typography.caption),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        if (hasChildren && _expanded)
          for (final child in node.children)
            _PdfOutlineNodeTile(node: child, depth: widget.depth + 1),
      ],
    );
  }
}

class _PdfThumbnailsPane extends ConsumerStatefulWidget {
  const _PdfThumbnailsPane();

  @override
  ConsumerState<_PdfThumbnailsPane> createState() => _PdfThumbnailsPaneState();
}

class _PdfThumbnailsPaneState extends ConsumerState<_PdfThumbnailsPane> {
  static const double _itemExtent = 168;
  static const double _thumbnailWidthBucketStep = 24;
  static const double _thumbnailLogicalWidth = 136;

  final ScrollController _scrollController = ScrollController();
  final Map<PdfViewerSession, double> _scrollOffsetBySession =
      <PdfViewerSession, double>{};
  PdfViewerSession? _lastSession;
  int _lastAutoSyncedPage = -1;
  int _lastVisibleBandStart = -1;
  int _lastVisibleBandEnd = -1;
  int _lastReportedScrollDirection = 1;
  int _lastReportedThumbnailWidthBucket = -1;
  double _lastObservedScrollOffset = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncVisibleBand);
  }

  @override
  void dispose() {
    _suspendThumbnailRenderingSafely(_lastSession);
    _lastSession = null;
    _scrollController.removeListener(_syncVisibleBand);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(activePdfSessionProvider);
    final readerPageNumber = ref.watch(
      activeReaderStateProvider.select((state) => state.pdfPageNumber),
    );
    final readerPageCount = ref.watch(
      activeReaderStateProvider.select((state) => state.pdfPageCount),
    );
    if (session == null) {
      return const _UnavailablePane(
        title: 'Pages',
        message: 'Open a PDF to browse pages here.',
      );
    }
    if (!identical(_lastSession, session)) {
      _suspendThumbnailRenderingSafely(_lastSession);
      _lastSession = session;
      _lastAutoSyncedPage = -1;
      _lastVisibleBandStart = -1;
      _lastVisibleBandEnd = -1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        _restoreScrollForSession(session);
        _syncVisibleBand();
      });
    }

    return ValueListenableBuilder(
      valueListenable: session.viewport,
      builder: (context, viewport, _) {
        final pageCount = viewport.pageCount ?? readerPageCount ?? 0;
        final currentPage = viewport.pageNumber ?? readerPageNumber;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          _syncVisibleBand();
          _ensureCurrentPageVisible(currentPage, pageCount);
        });
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _ReaderPaneHeader(),
            Expanded(
              child: pageCount <= 0
                  ? const Center(child: ProgressRing())
                  : Scrollbar(
                      controller: _scrollController,
                      child: ListView.builder(
                        controller: _scrollController,
                        physics: const ClampingScrollPhysics(),
                        cacheExtent: _itemExtent * 2,
                        itemExtent: _itemExtent,
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        itemCount: pageCount,
                        itemBuilder: (context, index) {
                          final page = index + 1;
                          return _PdfThumbnailTile(
                            key: ValueKey(page),
                            session: session,
                            pageNumber: page,
                            isActive: page == currentPage,
                            onPressed: () => ref
                                .read(readerCommandsProvider)
                                .jumpToPdfPage(page),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  void _suspendThumbnailRenderingSafely(PdfViewerSession? session) {
    if (session == null) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        session.suspendThumbnailRendering();
      });
      return;
    }
    session.suspendThumbnailRendering();
  }

  void _restoreScrollForSession(PdfViewerSession session) {
    if (!_scrollController.hasClients) {
      return;
    }
    final saved = _scrollOffsetBySession[session] ?? 0;
    final position = _scrollController.position;
    final target = saved.clamp(0, position.maxScrollExtent);
    _scrollController.jumpTo(target.toDouble());
  }

  void _syncVisibleBand() {
    final session = ref.read(activePdfSessionProvider);
    if (session == null || !_scrollController.hasClients) {
      return;
    }
    _scrollOffsetBySession[session] = _scrollController.offset;
    final delta = _scrollController.offset - _lastObservedScrollOffset;
    final scrollDirection = delta.abs() < 0.5
        ? _lastReportedScrollDirection
        : delta.isNegative
        ? -1
        : 1;
    _lastObservedScrollOffset = _scrollController.offset;
    final position = _scrollController.position;
    final firstVisible = (_scrollController.offset / _itemExtent).floor() + 1;
    final visibleCount = (position.viewportDimension / _itemExtent).ceil() + 1;
    final lastVisible = firstVisible + visibleCount;
    final thumbnailWidthBucket = _thumbnailWidthBucketFor(
      _thumbnailLogicalWidth,
    );
    final hasMissingVisibleThumbnail = _visibleBandHasMissingThumbnails(
      session,
      firstVisible,
      lastVisible,
    );
    if (firstVisible == _lastVisibleBandStart &&
        lastVisible == _lastVisibleBandEnd &&
        scrollDirection == _lastReportedScrollDirection &&
        thumbnailWidthBucket == _lastReportedThumbnailWidthBucket &&
        !hasMissingVisibleThumbnail) {
      return;
    }
    _lastVisibleBandStart = firstVisible;
    _lastVisibleBandEnd = lastVisible;
    _lastReportedScrollDirection = scrollDirection;
    _lastReportedThumbnailWidthBucket = thumbnailWidthBucket;
    session.updateThumbnailViewport(
      firstVisiblePage: firstVisible,
      lastVisiblePage: lastVisible,
      scrollDirection: scrollDirection,
      thumbnailLogicalWidth: _thumbnailLogicalWidth,
    );
  }

  bool _visibleBandHasMissingThumbnails(
    PdfViewerSession session,
    int firstVisible,
    int lastVisible,
  ) {
    for (var page = firstVisible; page <= lastVisible; page++) {
      final state = session.thumbnailStateFor(page).value;
      if (state.bestImage == null && !state.isPreviewRendering) {
        return true;
      }
    }
    return false;
  }

  void _ensureCurrentPageVisible(int currentPage, int pageCount) {
    if (!_scrollController.hasClients || pageCount <= 0) {
      return;
    }
    if (_lastAutoSyncedPage == currentPage) {
      return;
    }
    final position = _scrollController.position;
    final currentOffset = _scrollController.offset;
    final minVisiblePage = (currentOffset / _itemExtent).floor() + 1;
    final maxVisiblePage =
        minVisiblePage + (position.viewportDimension / _itemExtent).floor();
    if (currentPage >= minVisiblePage && currentPage <= maxVisiblePage) {
      _lastAutoSyncedPage = currentPage;
      return;
    }

    final centeredOffset =
        ((currentPage - 1) * _itemExtent) -
        ((position.viewportDimension - _itemExtent) / 2);
    final target = centeredOffset.clamp(0, position.maxScrollExtent);
    _lastAutoSyncedPage = currentPage;
    _scrollController.animateTo(
      target.toDouble(),
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
    );
  }

  int _thumbnailWidthBucketFor(double logicalWidth) {
    return (logicalWidth / _thumbnailWidthBucketStep).round().clamp(1, 24);
  }
}

class _PdfThumbnailTile extends StatefulWidget {
  const _PdfThumbnailTile({
    super.key,
    required this.session,
    required this.pageNumber,
    required this.isActive,
    required this.onPressed,
  });

  final PdfViewerSession session;
  final int pageNumber;
  final bool isActive;
  final VoidCallback onPressed;

  @override
  State<_PdfThumbnailTile> createState() => _PdfThumbnailTileState();
}

class _PdfThumbnailTileState extends State<_PdfThumbnailTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final aspectRatio = widget.session.pageAspectRatioFor(widget.pageNumber);
    final placeholderTop = AppUiColors.shellSurfaceAlt(theme).withAlpha(214);
    final placeholderBottom = AppUiColors.shellSurface(theme).withAlpha(184);
    final activeTileFill = theme.brightness == Brightness.light
        ? AppUiColors.usesWhiteLightTheme(theme)
              ? const Color(0xFFE3E7EC)
              : const Color(0xFFE6DFD3)
        : AppUiColors.usesBlackTheme(theme)
        ? const Color(0xFF181E27)
        : const Color(0xFF2A313E);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.topCenter,
        child: FractionallySizedBox(
          widthFactor: 0.76,
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: widget.isActive ? activeTileFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: aspectRatio,
                          child: ValueListenableBuilder<PdfRenderedPageState>(
                            valueListenable: widget.session.thumbnailStateFor(
                              widget.pageNumber,
                            ),
                            builder: (context, thumbState, _) {
                              final image = thumbState.bestImage;
                              final placeholder = DecoratedBox(
                                key: ValueKey(
                                  'placeholder-${widget.pageNumber}',
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(9),
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [placeholderTop, placeholderBottom],
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    '${widget.pageNumber}',
                                    style: theme.typography.title,
                                  ),
                                ),
                              );
                              return DecoratedBox(
                                decoration: BoxDecoration(
                                  color: widget.isActive
                                      ? AppUiColors.shellSurfaceAlt(
                                          theme,
                                        ).withAlpha(208)
                                      : _hovered
                                      ? AppUiColors.shellSurfaceAlt(
                                          theme,
                                        ).withAlpha(188)
                                      : AppUiColors.shellSurface(
                                          theme,
                                        ).withAlpha(176),
                                  border: Border.all(
                                    color: widget.isActive
                                        ? AppUiColors.shellBorder(
                                            theme,
                                          ).withAlpha(148)
                                        : AppUiColors.shellBorder(
                                            theme,
                                          ).withAlpha(80),
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withAlpha(
                                        widget.isActive ? 32 : 16,
                                      ),
                                      blurRadius: widget.isActive ? 16 : 10,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      AppUiColors.shellSurfaceAlt(
                                        theme,
                                      ).withAlpha(widget.isActive ? 144 : 116),
                                      AppUiColors.shellSurface(
                                        theme,
                                      ).withAlpha(widget.isActive ? 106 : 84),
                                    ],
                                  ),
                                ),
                                child: RepaintBoundary(
                                  child: image == null
                                      ? placeholder
                                      : ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            9,
                                          ),
                                          child: RawImage(
                                            image: image,
                                            fit: BoxFit.cover,
                                            filterQuality: FilterQuality.medium,
                                          ),
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        '${widget.pageNumber}',
                        textAlign: TextAlign.center,
                        style: theme.typography.bodyStrong?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReaderPaneHeader extends StatelessWidget {
  const _ReaderPaneHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(
        children: const [
          _PaneBackButton(),
          SizedBox(width: 6),
          Flexible(child: _PaneIconSwitcher()),
        ],
      ),
    );
  }
}

class _AnnotationsPane extends ConsumerWidget {
  const _AnnotationsPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final annotations = ref.watch(
      activeReaderStateProvider.select((state) => state.pdfAnnotations),
    );
    final visualSignatures = annotations
        .where((item) => item.isSignature)
        .length;
    final inkCount = annotations.where((item) => item.isInk).length;
    final shapeCount = annotations.where((item) => item.isShape).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ReaderPaneHeader(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _AnnotationStatusCard(
            totalCount: annotations.length,
            visualSignatureCount: visualSignatures,
            inkCount: inkCount,
            shapeCount: shapeCount,
          ),
        ),
        Expanded(
          child: annotations.isEmpty
              ? const _UnavailablePane(
                  title: 'No annotations yet',
                  message:
                      'Use the compact annotate menu in the PDF overlay to add highlights, notes, and signatures.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: annotations.length,
                  itemBuilder: (context, index) {
                    final annotation = annotations[index];
                    return _AnnotationListCard(annotation: annotation);
                  },
                ),
        ),
      ],
    );
  }
}

class _AnnotationStatusCard extends StatelessWidget {
  const _AnnotationStatusCard({
    required this.totalCount,
    required this.visualSignatureCount,
    required this.inkCount,
    required this.shapeCount,
  });

  final int totalCount;
  final int visualSignatureCount;
  final int inkCount;
  final int shapeCount;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppUiColors.shellSurfaceAlt(theme),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Signature and Annotation Status',
            style: theme.typography.bodyStrong,
          ),
          const SizedBox(height: 8),
          Text(
            'Digital signature status: none detected or applied.',
            style: theme.typography.caption,
          ),
          const SizedBox(height: 4),
          Text(
            'Visual signatures are appearance-only and stay clearly separate from future certificate-based signing.',
            style: theme.typography.caption,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatusPill(label: '$totalCount total'),
              _StatusPill(label: '$visualSignatureCount visual signatures'),
              _StatusPill(label: '$inkCount ink'),
              _StatusPill(label: '$shapeCount shapes'),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.resources.solidBackgroundFillColorSecondary,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Text(label, style: theme.typography.caption),
    );
  }
}

class _AnnotationListCard extends ConsumerWidget {
  const _AnnotationListCard({required this.annotation});

  final PdfDocumentAnnotation annotation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final pageLabel = 'Page ${annotation.pageNumber}';
    final noteLabel = annotation.note?.trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppUiColors.shellSurfaceAlt(theme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppUiColors.shellBorder(theme)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: Color(annotation.colorValue),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  annotation.kind.label,
                  style: theme.typography.bodyStrong,
                ),
              ),
              IconButton(
                icon: const Icon(FluentIcons.delete),
                onPressed: () => ref
                    .read(readerCommandsProvider)
                    .deleteAnnotation(annotation.id),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(pageLabel, style: theme.typography.caption),
          if (annotation.selectedText != null &&
              annotation.selectedText!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              annotation.selectedText!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.caption,
            ),
          ],
          if (noteLabel != null && noteLabel.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(noteLabel, style: theme.typography.body),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Button(
                onPressed: () => ref
                    .read(readerCommandsProvider)
                    .jumpToPdfPage(annotation.pageNumber),
                child: const Text('Go'),
              ),
              Button(
                onPressed: () =>
                    _showAnnotationNoteDialog(context, ref, annotation),
                child: Text(
                  noteLabel == null || noteLabel.isEmpty
                      ? 'Add note'
                      : 'Edit note',
                ),
              ),
              for (final color in const [
                0xFFFFD54F,
                0xFF81C784,
                0xFFFF8A65,
                0xFF64B5F6,
              ])
                Button(
                  onPressed: () => ref
                      .read(readerCommandsProvider)
                      .updateAnnotationColor(annotation.id, color),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Color(color),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _showAnnotationNoteDialog(
  BuildContext context,
  WidgetRef ref,
  PdfDocumentAnnotation annotation,
) async {
  final controller = TextEditingController(text: annotation.note ?? '');
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return ContentDialog(
        title: const Text('Annotation note'),
        content: TextBox(
          controller: controller,
          maxLines: 6,
          minLines: 4,
          placeholder: 'Add a note or comment',
        ),
        actions: [
          Button(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      );
    },
  );
  if (result == null) {
    return;
  }
  await ref
      .read(readerCommandsProvider)
      .updateAnnotationNote(annotation.id, result);
}

class _PaneBackButton extends ConsumerWidget {
  const _PaneBackButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commands = ref.read(readerCommandsProvider);
    return Tooltip(
      message: 'Hide panel',
      child: SizedBox(
        width: 36,
        height: 36,
        child: IconButton(
          icon: const Icon(FluentIcons.back, size: 14),
          onPressed: () => commands.showPane(DocumentWorkspacePane.none),
        ),
      ),
    );
  }
}

class _PaneIconSwitcher extends StatelessWidget {
  const _PaneIconSwitcher();

  @override
  Widget build(BuildContext context) {
    return const Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _PaneIconButton(
          pane: DocumentWorkspacePane.contents,
          icon: FluentIcons.bulleted_tree_list,
          tooltip: 'Contents',
        ),
        _PaneIconButton(
          pane: DocumentWorkspacePane.thumbnails,
          icon: FluentIcons.picture_library,
          tooltip: 'Pages',
        ),
        _PaneIconButton(
          pane: DocumentWorkspacePane.bookmarks,
          icon: FluentIcons.bookmarks,
          tooltip: 'Bookmarks',
        ),
        _PaneIconButton(
          pane: DocumentWorkspacePane.annotations,
          icon: FluentIcons.edit_create,
          tooltip: 'Annotations',
        ),
      ],
    );
  }
}

class _PaneIconButton extends ConsumerWidget {
  const _PaneIconButton({
    required this.pane,
    required this.icon,
    required this.tooltip,
  });

  final DocumentWorkspacePane pane;
  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = FluentTheme.of(context);
    final activeSessionId = ref.watch(
      readerControllerProvider.select((state) => state.activeSessionId),
    );
    final activePane = ref.watch(
      documentWorkspaceControllerProvider.select(
        (state) => state.chromeFor(activeSessionId).activePane,
      ),
    );
    final selected = activePane == pane;
    final commands = ref.read(readerCommandsProvider);
    final accent = theme.accentColor.defaultBrushFor(theme.brightness);
    final iconColor = selected
        ? theme.typography.bodyStrong?.color
        : theme.typography.caption?.color;

    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: () => selected
            ? commands.showPane(DocumentWorkspacePane.none)
            : commands.showPane(pane),
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: iconColor),
              const SizedBox(height: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                width: 18,
                height: 2,
                decoration: BoxDecoration(
                  color: selected ? accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EdgePaneToggleButton extends StatelessWidget {
  const _EdgePaneToggleButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final buttonFillTop = AppUiColors.shellSurfaceAlt(theme).withAlpha(220);
    final buttonFillBottom = AppUiColors.shellSurface(theme).withAlpha(204);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          width: 28,
          height: 92,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [buttonFillTop, buttonFillBottom],
            ),
            border: Border.all(color: AppUiColors.shellBorder(theme)),
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(14),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(18),
                blurRadius: 10,
                offset: const Offset(2, 3),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(FluentIcons.chevron_right, size: 12),
              const SizedBox(height: 8),
              RotatedBox(
                quarterTurns: 3,
                child: Text(
                  'Pages',
                  style: theme.typography.caption?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnavailablePane extends StatelessWidget {
  const _UnavailablePane({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: AppUiSpacing.dialogContentPadding,
      child: InfoBar(
        title: Text(title),
        content: Text(message),
        severity: InfoBarSeverity.info,
        isLong: true,
      ),
    );
  }
}

class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({required this.onHorizontalDragUpdate});

  final ValueChanged<double> onHorizontalDragUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    final trackColor = AppUiColors.shellSurfaceAlt(theme).withAlpha(224);
    final gripColor = theme.brightness == Brightness.dark
        ? const Color(0x8AFFFFFF)
        : const Color(0x66070A0D);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) =>
            onHorizontalDragUpdate(details.delta.dx),
        child: SizedBox(
          width: 12,
          child: Center(
            child: Container(
              width: 4,
              height: 68,
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppUiColors.shellToolBorder(theme)),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(
                    3,
                    (_) => Container(
                      width: 14,
                      height: 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      decoration: BoxDecoration(
                        color: gripColor.withAlpha(76),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickOpenDialog extends StatefulWidget {
  const _QuickOpenDialog({
    required this.title,
    required this.documents,
    required this.onOpen,
  });

  final String title;
  final List<DocumentItem> documents;
  final ValueChanged<DocumentItem> onOpen;

  @override
  State<_QuickOpenDialog> createState() => _QuickOpenDialogState();
}

class _QuickOpenDialogState extends State<_QuickOpenDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = FluentTheme.of(context);
    return ContentDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextBox(
              controller: _controller,
              autofocus: true,
              placeholder: 'Type title or path',
              unfocusedColor: Colors.transparent,
              highlightColor: Colors.transparent,
              decoration: WidgetStateProperty.resolveWith(
                (states) => _searchFieldDecoration(theme, states),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                final results = _filteredDocuments;
                if (results.isNotEmpty) {
                  widget.onOpen(results.first);
                }
              },
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: _filteredDocuments.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('No matching documents'),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: _filteredDocuments.length,
                      itemBuilder: (context, index) {
                        final item = _filteredDocuments[index];
                        return ListTile.selectable(
                          title: Text(item.effectiveTitle),
                          subtitle: Text(item.filePath),
                          onPressed: () => widget.onOpen(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  BoxDecoration _searchFieldDecoration(
    FluentThemeData theme,
    Set<WidgetState> states,
  ) {
    final focused = states.contains(WidgetState.focused);
    final hovered = states.contains(WidgetState.hovered);
    final borderColor = focused
        ? theme.accentColor.defaultBrushFor(theme.brightness)
        : hovered
        ? AppUiColors.shellBorder(theme).withAlpha(140)
        : AppUiColors.shellBorder(theme);
    return BoxDecoration(
      color: AppUiColors.shellSurfaceAlt(theme),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: borderColor, width: focused ? 1.2 : 1),
    );
  }

  List<DocumentItem> get _filteredDocuments {
    final query = HebrewNormalizer.normalize(_controller.text).folded;
    return widget.documents
        .where((item) {
          if (query.isEmpty) {
            return true;
          }
          final normalizedTitle = HebrewNormalizer.normalize(
            item.effectiveTitle,
          ).folded;
          final normalizedPath = HebrewNormalizer.normalize(
            item.filePath,
          ).folded;
          return normalizedTitle.contains(query) ||
              normalizedPath.contains(query);
        })
        .take(18)
        .toList(growable: false);
  }
}

class _OpenFileIntent extends Intent {
  const _OpenFileIntent();
}

class _OpenRecentIntent extends Intent {
  const _OpenRecentIntent();
}

class _QuickOpenIntent extends Intent {
  const _QuickOpenIntent();
}

class _OpenSettingsIntent extends Intent {
  const _OpenSettingsIntent();
}

class _RestoreSessionIntent extends Intent {
  const _RestoreSessionIntent();
}

class _NextTabIntent extends Intent {
  const _NextTabIntent();
}

class _PreviousTabIntent extends Intent {
  const _PreviousTabIntent();
}

class _CloseTabIntent extends Intent {
  const _CloseTabIntent();
}

class _ReopenTabIntent extends Intent {
  const _ReopenTabIntent();
}

class _ToggleBookmarksIntent extends Intent {
  const _ToggleBookmarksIntent();
}

class _ToggleDistractionFreeIntent extends Intent {
  const _ToggleDistractionFreeIntent();
}

class _ToggleFullscreenIntent extends Intent {
  const _ToggleFullscreenIntent();
}

class _ShellReaderSnapshot {
  const _ShellReaderSnapshot({
    required this.sessions,
    required this.activeSessionId,
    required this.hasOpenDocument,
    required this.distractionFree,
    required this.readerFullscreen,
  });

  final List<_ShellTabItem> sessions;
  final String? activeSessionId;
  final bool hasOpenDocument;
  final bool distractionFree;
  final bool readerFullscreen;

  factory _ShellReaderSnapshot.fromWorkspace(ReaderWorkspaceState workspace) {
    final active = workspace.activeReaderState;
    return _ShellReaderSnapshot(
      sessions: workspace.sessions
          .map(_ShellTabItem.fromSession)
          .toList(growable: false),
      activeSessionId: workspace.activeSession?.id ?? workspace.activeSessionId,
      hasOpenDocument: workspace.sessions.isNotEmpty,
      distractionFree: active.distractionFree && active.hasDocument,
      readerFullscreen: workspace.readerFullscreen && active.hasDocument,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is _ShellReaderSnapshot &&
        _sameTabItems(sessions, other.sessions) &&
        activeSessionId == other.activeSessionId &&
        hasOpenDocument == other.hasOpenDocument &&
        distractionFree == other.distractionFree &&
        readerFullscreen == other.readerFullscreen;
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(sessions),
    activeSessionId,
    hasOpenDocument,
    distractionFree,
    readerFullscreen,
  );

  static bool _sameTabItems(List<_ShellTabItem> a, List<_ShellTabItem> b) {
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

class _ShellTabItem {
  const _ShellTabItem({
    required this.id,
    required this.title,
    required this.filePath,
    required this.extension,
    required this.isPdf,
  });

  final String id;
  final String title;
  final String filePath;
  final String extension;
  final bool isPdf;

  String get compactTitle {
    if (title.length <= 34) {
      return title;
    }
    return '${title.substring(0, 31)}...';
  }

  factory _ShellTabItem.fromSession(DocumentTabSession session) {
    final document = session.readerState.document;
    return _ShellTabItem(
      id: session.id,
      title: document?.effectiveTitle ?? 'Document',
      filePath: document?.filePath ?? '',
      extension: document?.extensionLabel ?? '',
      isPdf: document?.fileType.name == 'pdf',
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is _ShellTabItem &&
        id == other.id &&
        title == other.title &&
        filePath == other.filePath &&
        extension == other.extension &&
        isPdf == other.isPdf;
  }

  @override
  int get hashCode => Object.hash(id, title, filePath, extension, isPdf);
}

class _ShellBanner {
  const _ShellBanner({
    required this.severity,
    required this.title,
    required this.message,
  });

  final InfoBarSeverity severity;
  final String title;
  final String message;
}
