import 'package:path/path.dart' as p;

import '../../features/settings/application/settings_controller.dart';
import '../../features/settings/domain/models/app_settings.dart';

class AppStartupPlan {
  const AppStartupPlan({
    required this.restoreLastSession,
    required this.sessionPaths,
    required this.launchPaths,
    this.activeSessionPath,
  });

  final bool restoreLastSession;
  final List<String> sessionPaths;
  final List<String> launchPaths;
  final String? activeSessionPath;
}

class AppStartupService {
  const AppStartupService(this._settingsController, this._launchArguments);

  final SettingsController _settingsController;
  final List<String> _launchArguments;

  AppStartupPlan buildPlan() {
    final settings = _settingsController.settings;
    final shouldRestore =
        settings.startupBehavior == StartupBehavior.openLastSession;
    return AppStartupPlan(
      restoreLastSession: shouldRestore,
      sessionPaths: shouldRestore
          ? _settingsController.loadSavedSessionPaths()
          : const [],
      launchPaths: _normalizeLaunchPaths(_launchArguments),
      activeSessionPath: shouldRestore
          ? _settingsController.loadSavedActiveSessionPath()
          : null,
    );
  }

  List<String> _normalizeLaunchPaths(List<String> rawArguments) {
    final deduped = <String>[];
    final seen = <String>{};
    for (final raw in rawArguments) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) {
        continue;
      }
      final normalized = p.normalize(trimmed);
      final extension = p.extension(normalized).toLowerCase();
      if (extension != '.pdf' && extension != '.txt') {
        continue;
      }
      final key = normalized.toLowerCase();
      if (seen.add(key)) {
        deduped.add(normalized);
      }
    }
    return List<String>.unmodifiable(deduped);
  }
}
