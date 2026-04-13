import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/startup/app_startup_service.dart';
import '../../app/startup/startup_diagnostics.dart';
import '../../core/database/app_database.dart';
import '../../core/diagnostics/runtime_diagnostics.dart';
import '../../core/services/desktop_file_picker_service.dart';
import '../../core/services/file_explorer_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/theme_service.dart';
import '../../core/services/windows_single_instance_service.dart';
import '../../features/library/data/repositories/bookmark_repository.dart';
import '../../features/library/data/repositories/document_repository.dart';
import '../../features/library/data/repositories/favorites_repository.dart';
import '../../features/library/data/repositories/impl/sqlite_bookmark_repository.dart';
import '../../features/library/data/repositories/impl/sqlite_document_repository.dart';
import '../../features/library/data/repositories/impl/sqlite_favorites_repository.dart';
import '../../features/library/data/repositories/impl/sqlite_reading_progress_repository.dart';
import '../../features/library/data/repositories/impl/sqlite_recents_repository.dart';
import '../../features/library/data/repositories/reading_progress_repository.dart';
import '../../features/library/data/repositories/recents_repository.dart';
import '../../features/viewer/application/controllers/document_workspace_controller.dart';
import '../../features/viewer/application/controllers/reader_controller.dart';
import '../../features/viewer/application/models/document_workspace_state.dart';
import '../../features/viewer/application/models/reader_workspace_state.dart';
import '../../features/viewer/application/services/document_opening_service.dart';
import '../../features/viewer/application/services/pdf_annotation_pdf_writer.dart';
import '../../features/viewer/application/services/pdf_tab_session_manager.dart';
import '../../features/viewer/application/services/pdf_viewer_engine.dart';
import '../../features/viewer/application/services/pdfrx_pdf_viewer_engine.dart';
import '../../features/viewer/application/services/reader_commands.dart';
import '../../features/viewer/data/repositories/impl/sidecar_pdf_annotation_repository.dart';
import '../../features/viewer/data/repositories/pdf_annotation_repository.dart';
import '../../features/settings/application/settings_controller.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('Initialized in main provider override.');
});

final appLaunchArgumentsProvider = Provider<List<String>>(
  (ref) => const <String>[],
);

final windowsSingleInstanceServiceProvider =
    Provider<WindowsSingleInstanceService?>((ref) => null);

final settingsSnapshotProvider = Provider<SettingsSnapshot?>((ref) => null);

final startupDiagnosticsProvider = Provider<StartupDiagnosticsModel>((ref) {
  return StartupDiagnosticsModel();
});

final runtimeDiagnosticsProvider = Provider<RuntimeDiagnosticsModel>((ref) {
  return RuntimeDiagnosticsModel();
});

final settingsServiceProvider = Provider<SettingsService>((ref) {
  return SettingsService(ref.watch(appDatabaseProvider));
});

final themeServiceProvider = ChangeNotifierProvider<ThemeService>((ref) {
  final snapshot = ref.watch(settingsSnapshotProvider);
  return ThemeService(
    ref.watch(settingsServiceProvider),
    initialThemePreference: snapshot?.themePreference,
    initialLocale: snapshot?.locale,
  );
});

final settingsControllerProvider = ChangeNotifierProvider<SettingsController>((
  ref,
) {
  final snapshot = ref.watch(settingsSnapshotProvider);
  return SettingsController(
    ref.watch(settingsServiceProvider),
    initialSettings: snapshot?.appSettings,
    initialSessionPaths: snapshot?.savedSessionPaths,
    initialActiveSessionPath: snapshot?.savedActiveSessionPath,
  );
});

final appStartupServiceProvider = Provider<AppStartupService>((ref) {
  return AppStartupService(
    ref.watch(settingsControllerProvider),
    ref.watch(appLaunchArgumentsProvider),
  );
});

final documentRepositoryProvider = Provider<DocumentRepository>((ref) {
  return SqliteDocumentRepository(ref.watch(appDatabaseProvider));
});

final bookmarkRepositoryProvider = Provider<BookmarkRepository>((ref) {
  return SqliteBookmarkRepository(ref.watch(appDatabaseProvider));
});

final pdfAnnotationRepositoryProvider = Provider<PdfAnnotationRepository>((
  ref,
) {
  return SidecarPdfAnnotationRepository(ref.watch(appDatabaseProvider));
});

final favoritesRepositoryProvider = Provider<FavoritesRepository>((ref) {
  return SqliteFavoritesRepository(ref.watch(appDatabaseProvider));
});

final recentsRepositoryProvider = Provider<RecentsRepository>((ref) {
  return SqliteRecentsRepository(ref.watch(appDatabaseProvider));
});

final readingProgressRepositoryProvider = Provider<ReadingProgressRepository>((
  ref,
) {
  return SqliteReadingProgressRepository(ref.watch(appDatabaseProvider));
});

final pdfViewerEngineProvider = Provider<PdfViewerEngine>((ref) {
  return PdfrxPdfViewerEngine(
    startupDiagnostics: ref.watch(startupDiagnosticsProvider),
    runtimeDiagnostics: ref.watch(runtimeDiagnosticsProvider),
    scrollSpeedResolver: () =>
        ref.read(settingsControllerProvider).settings.mouseWheelScrollSpeed,
  );
});

final pdfTabSessionManagerProvider = Provider<PdfTabSessionManager>((ref) {
  final manager = PdfTabSessionManager(ref.watch(pdfViewerEngineProvider));
  ref.onDispose(manager.disposeAll);
  return manager;
});

final activePdfSessionProvider = StateProvider<PdfViewerSession?>(
  (ref) => null,
);

final fileExplorerServiceProvider = Provider<FileExplorerService>((ref) {
  return FileExplorerService();
});

final desktopFilePickerServiceProvider = Provider<DesktopFilePickerService>((
  ref,
) {
  return DesktopFilePickerService();
});

final documentOpeningServiceProvider = Provider<DocumentOpeningService>((ref) {
  return DocumentOpeningService(ref.watch(documentRepositoryProvider));
});

final pdfAnnotationPdfWriterProvider = Provider<PdfAnnotationPdfWriter>((ref) {
  return PdfAnnotationPdfWriter();
});

final readerCommandsProvider = Provider<ReaderCommands>((ref) {
  return ReaderCommands(ref);
});

final readerControllerProvider =
    StateNotifierProvider<ReaderController, ReaderWorkspaceState>((ref) {
      return ReaderController(
        ref.watch(documentRepositoryProvider),
        ref.watch(recentsRepositoryProvider),
        ref.watch(favoritesRepositoryProvider),
        ref.watch(readingProgressRepositoryProvider),
        ref.watch(bookmarkRepositoryProvider),
        ref.watch(pdfAnnotationRepositoryProvider),
        ref.read(settingsControllerProvider),
      );
    });

final documentWorkspaceControllerProvider =
    StateNotifierProvider<DocumentWorkspaceController, DocumentWorkspaceState>((
      ref,
    ) {
      return DocumentWorkspaceController();
    });

final activeReaderStateProvider = Provider((ref) {
  return ref.watch(readerControllerProvider).activeReaderState;
});

final readerFullscreenProvider = Provider<bool>((ref) {
  final workspace = ref.watch(readerControllerProvider);
  return workspace.readerFullscreen && workspace.activeSession != null;
});

final commandPaletteDocumentsProvider = FutureProvider((ref) {
  return ref
      .watch(documentRepositoryProvider)
      .listDocuments(
        query: const DocumentQuery(
          includeHidden: false,
          includeArchived: false,
          includeMissing: true,
          limit: 2000,
        ),
      );
});
