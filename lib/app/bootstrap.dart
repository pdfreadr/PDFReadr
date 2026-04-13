import 'dart:io';
import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:window_manager/window_manager.dart';

import '../core/database/app_database.dart';
import '../core/diagnostics/runtime_diagnostics.dart';
import '../core/providers/app_providers.dart';
import '../core/services/settings_service.dart';
import '../core/services/windows_single_instance_service.dart';
import '../features/settings/domain/models/app_settings.dart';
import 'startup/startup_diagnostics.dart';
import 'app.dart';
import 'theme/app_theme.dart';

Future<void> bootstrap({
  List<String> launchArguments = const [],
  WindowsSingleInstanceService? windowsSingleInstanceService,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  unawaited(pdfrxFlutterInitialize(dismissPdfiumWasmWarnings: true));
  runApp(
    _BootstrapHostApp(
      startupDiagnostics: StartupDiagnosticsModel(),
      launchArguments: launchArguments,
      runtimeDiagnostics: RuntimeDiagnosticsModel(),
      windowsSingleInstanceService: windowsSingleInstanceService,
    ),
  );
}

class _BootstrapHostApp extends StatefulWidget {
  const _BootstrapHostApp({
    required this.startupDiagnostics,
    required this.launchArguments,
    required this.runtimeDiagnostics,
    required this.windowsSingleInstanceService,
  });

  final StartupDiagnosticsModel startupDiagnostics;
  final List<String> launchArguments;
  final RuntimeDiagnosticsModel runtimeDiagnostics;
  final WindowsSingleInstanceService? windowsSingleInstanceService;

  @override
  State<_BootstrapHostApp> createState() => _BootstrapHostAppState();
}

class _BootstrapHostAppState extends State<_BootstrapHostApp> {
  AppDatabase? _database;
  SettingsSnapshot? _settingsSnapshot;
  Object? _startupError;

  @override
  void initState() {
    super.initState();
    final previousFlutterErrorHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      if (_shouldSuppressFrameworkKeyboardAssertion(details.exception)) {
        widget.runtimeDiagnostics.record(
          'flutter-warning',
          details.exceptionAsString(),
          error: details.exception,
          stackTrace: details.stack,
        );
        return;
      }
      widget.runtimeDiagnostics.record(
        'flutter-error',
        details.exceptionAsString(),
        error: details.exception,
        stackTrace: details.stack,
      );
      if (previousFlutterErrorHandler != null) {
        previousFlutterErrorHandler(details);
      } else {
        FlutterError.presentError(details);
      }
    };
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      if (_shouldSuppressFrameworkKeyboardAssertion(error)) {
        widget.runtimeDiagnostics.record(
          'platform-warning',
          error.toString(),
          error: error,
          stackTrace: stackTrace,
        );
        return true;
      }
      widget.runtimeDiagnostics.record(
        'platform-error',
        error.toString(),
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    };
    _initialize();
  }

  @override
  void dispose() {
    unawaited(widget.windowsSingleInstanceService?.dispose());
    _database?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_database != null && _settingsSnapshot != null) {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(_database!),
          settingsSnapshotProvider.overrideWithValue(_settingsSnapshot),
          startupDiagnosticsProvider.overrideWithValue(
            widget.startupDiagnostics,
          ),
          runtimeDiagnosticsProvider.overrideWithValue(
            widget.runtimeDiagnostics,
          ),
          appLaunchArgumentsProvider.overrideWithValue(
            List<String>.unmodifiable(widget.launchArguments),
          ),
          windowsSingleInstanceServiceProvider.overrideWithValue(
            widget.windowsSingleInstanceService,
          ),
        ],
        child: const ReadPdfApp(),
      );
    }

    if (_startupError != null) {
      return _buildBootstrapApp(
        child: NavigationView(
          content: Center(
            child: SizedBox(
              width: 520,
              child: ContentDialog(
                title: const Text('Startup issue'),
                content: Text(
                  'The app could not open its local database.\n\n$_startupError',
                ),
                actions: [
                  FilledButton(
                    onPressed: () => exit(1),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _buildBootstrapApp(
      child: NavigationView(
        content: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              ProgressRing(),
              SizedBox(height: 16),
              Text('Launching PDFReadr...'),
            ],
          ),
        ),
      ),
    );
  }

  FluentApp _buildBootstrapApp({required Widget child}) {
    final snapshot = _settingsSnapshot;
    final themePreference =
        snapshot?.themePreference ?? AppThemePreference.system;
    final themeMode = switch (themePreference) {
      AppThemePreference.light || AppThemePreference.white => ThemeMode.light,
      AppThemePreference.dark || AppThemePreference.black => ThemeMode.dark,
      AppThemePreference.system => ThemeMode.system,
    };
    final lightVariant =
        themePreference == AppThemePreference.white ||
            themePreference == AppThemePreference.system
        ? AppLightThemeVariant.white
        : AppLightThemeVariant.warm;
    final darkVariant = themePreference == AppThemePreference.black
        ? AppDarkThemeVariant.black
        : AppDarkThemeVariant.slate;
    final locale = snapshot?.locale ?? const Locale('en');

    return FluentApp(
      debugShowCheckedModeBanner: false,
      title: 'PDFReadr',
      themeMode: themeMode,
      theme: buildFluentTheme(Brightness.light, lightVariant: lightVariant),
      darkTheme: buildFluentTheme(Brightness.dark, darkVariant: darkVariant),
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('he')],
      localizationsDelegates: FluentLocalizations.localizationsDelegates,
      builder: (context, childWidget) {
        final direction = locale.languageCode == 'he'
            ? TextDirection.rtl
            : TextDirection.ltr;
        return Directionality(
          textDirection: direction,
          child: childWidget ?? const SizedBox.shrink(),
        );
      },
      home: child,
    );
  }

  Future<void> _initialize() async {
    try {
      widget.startupDiagnostics.startTask(
        'database-open',
        label: 'Open local database',
      );
      final database = await AppDatabase.open();
      widget.startupDiagnostics.finishTask('database-open');

      widget.startupDiagnostics.startTask(
        'settings-snapshot',
        label: 'Load startup settings snapshot',
      );
      final settingsSnapshot = SettingsService(database).loadSnapshot();
      widget.startupDiagnostics.finishTask('settings-snapshot');
      if (!mounted) {
        database.close();
        return;
      }
      setState(() {
        _database = database;
        _settingsSnapshot = settingsSnapshot;
      });
      widget.startupDiagnostics.mark(
        'bootstrap-ready',
        label: 'Bootstrap ready',
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      widget.startupDiagnostics.mark(
        'bootstrap-error',
        label: 'Bootstrap error',
        details: error.toString(),
      );
      setState(() {
        _startupError = error;
      });
    }
  }

  bool _shouldSuppressFrameworkKeyboardAssertion(Object error) {
    if (!Platform.isWindows) {
      return false;
    }
    final message = error.toString();
    return message.contains(
          'Attempted to send a key down event when no keys are in keysPressed.',
        ) &&
        message.contains('RawKeyEventDataWindows') &&
        message.contains('Alt Left');
  }
}
