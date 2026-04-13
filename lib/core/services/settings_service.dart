import 'dart:convert';

import 'package:fluent_ui/fluent_ui.dart';

import 'app_setting_keys.dart';
import '../database/app_database.dart';
import '../../features/settings/domain/models/app_settings.dart';
import '../../features/settings/domain/models/saved_signature.dart';

class SettingsSnapshot {
  const SettingsSnapshot({
    required this.themePreference,
    required this.locale,
    required this.appSettings,
    required this.savedSessionPaths,
    this.savedActiveSessionPath,
  });

  final AppThemePreference themePreference;
  final Locale locale;
  final AppSettings appSettings;
  final List<String> savedSessionPaths;
  final String? savedActiveSessionPath;
}

class SettingsService {
  SettingsService(this._database);

  final AppDatabase _database;

  String? readString(String key) {
    final result = _database.connection.select(
      'SELECT value FROM app_settings WHERE key = ?',
      [key],
    );
    if (result.isEmpty) {
      return null;
    }
    return result.first['value'] as String;
  }

  void writeString(String key, String value) {
    final timestamp = DateTime.now().toIso8601String();
    _database.connection.execute(
      '''
      INSERT INTO app_settings(key, value, updated_at)
      VALUES(?, ?, ?)
      ON CONFLICT(key) DO UPDATE SET
        value = excluded.value,
        updated_at = excluded.updated_at
      ''',
      [key, value, timestamp],
    );
  }

  bool? readBool(String key) {
    final value = readString(key);
    if (value == null) {
      return null;
    }
    return value == 'true';
  }

  void writeBool(String key, bool value) {
    writeString(key, value.toString());
  }

  int? readInt(String key) {
    final value = readString(key);
    return value == null ? null : int.tryParse(value);
  }

  void writeInt(String key, int value) {
    writeString(key, value.toString());
  }

  double? readDouble(String key) {
    final value = readString(key);
    return value == null ? null : double.tryParse(value);
  }

  void writeDouble(String key, double value) {
    writeString(key, value.toString());
  }

  List<String> readStringList(String key) {
    final value = readString(key);
    if (value == null || value.isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      return const [];
    }
    return decoded.whereType<String>().toList(growable: false);
  }

  void writeStringList(String key, List<String> values) {
    writeString(key, jsonEncode(values));
  }

  void delete(String key) {
    _database.connection.execute('DELETE FROM app_settings WHERE key = ?', [
      key,
    ]);
  }

  void clearAll() {
    _database.connection.execute('DELETE FROM app_settings');
  }

  AppThemePreference loadThemePreference() {
    final value = readString(AppSettingKeys.themeMode);
    return switch (value) {
      'light' => AppThemePreference.light,
      'white' => AppThemePreference.white,
      'dark' => AppThemePreference.dark,
      'black' => AppThemePreference.black,
      _ => AppThemePreference.system,
    };
  }

  void saveThemePreference(AppThemePreference preference) {
    final value = switch (preference) {
      AppThemePreference.light => 'light',
      AppThemePreference.white => 'white',
      AppThemePreference.dark => 'dark',
      AppThemePreference.black => 'black',
      AppThemePreference.system => 'system',
    };
    writeString(AppSettingKeys.themeMode, value);
  }

  Locale loadLocale() {
    final value = readString(AppSettingKeys.locale);
    return switch (value) {
      'he' => const Locale('he'),
      _ => const Locale('en'),
    };
  }

  void saveLocale(Locale locale) {
    writeString(AppSettingKeys.locale, locale.languageCode);
  }

  SettingsSnapshot loadSnapshot() {
    final values = _loadAllValues();
    return SettingsSnapshot(
      themePreference: _themePreferenceFromStorage(
        values[AppSettingKeys.themeMode],
      ),
      locale: _localeFromStorage(values[AppSettingKeys.locale]),
      appSettings: _appSettingsFromValues(values),
      savedSessionPaths: _readStringListFromValue(
        values[AppSettingKeys.savedSessionPaths],
      ),
      savedActiveSessionPath: values[AppSettingKeys.savedActiveSessionPath],
    );
  }

  AppSettings loadAppSettings() {
    return _appSettingsFromValues(_loadAllValues());
  }

  List<String> loadSavedSessionPaths() {
    return readStringList(AppSettingKeys.savedSessionPaths);
  }

  String? loadSavedActiveSessionPath() {
    return readString(AppSettingKeys.savedActiveSessionPath);
  }

  void saveSavedSessionPaths(List<String> paths, {String? activePath}) {
    writeStringList(AppSettingKeys.savedSessionPaths, paths);
    if (activePath == null || activePath.isEmpty) {
      delete(AppSettingKeys.savedActiveSessionPath);
    } else {
      writeString(AppSettingKeys.savedActiveSessionPath, activePath);
    }
  }

  List<SavedSignature> loadSavedSignatures() {
    final value = readString(AppSettingKeys.savedSignatures);
    if (value == null || value.isEmpty) {
      return const <SavedSignature>[];
    }
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      return const <SavedSignature>[];
    }
    return decoded
        .whereType<Map<String, Object?>>()
        .map(SavedSignature.fromJson)
        .toList(growable: false);
  }

  void saveSavedSignatures(List<SavedSignature> signatures) {
    writeString(
      AppSettingKeys.savedSignatures,
      jsonEncode(
        signatures.map((signature) => signature.toJson()).toList(growable: false),
      ),
    );
  }

  ViewerBackgroundPreference _viewerBackgroundFromStorage(String? value) {
    return switch (value) {
      'light' => ViewerBackgroundPreference.light,
      'white' => ViewerBackgroundPreference.white,
      'dark' => ViewerBackgroundPreference.dark,
      'black' => ViewerBackgroundPreference.black,
      'sepia' => ViewerBackgroundPreference.sepia,
      _ => ViewerBackgroundPreference.system,
    };
  }

  DefaultPdfZoomMode _pdfZoomModeFromStorage(String? value) {
    return switch (value) {
      'fit_width' => DefaultPdfZoomMode.fitWidth,
      'fit_page' => DefaultPdfZoomMode.fitPage,
      'actual_size' => DefaultPdfZoomMode.actualSize,
      _ => DefaultPdfZoomMode.rememberLast,
    };
  }

  MouseWheelScrollSpeedPreset _mouseWheelScrollSpeedFromStorage(String? value) {
    return switch (value) {
      'relaxed' => MouseWheelScrollSpeedPreset.relaxed,
      'fast' => MouseWheelScrollSpeedPreset.fast,
      _ => MouseWheelScrollSpeedPreset.standard,
    };
  }

  StartupBehavior _startupBehaviorFromStorage(String? value) {
    return switch (value) {
      'open_last_session' => StartupBehavior.openLastSession,
      _ => StartupBehavior.openLastSession,
    };
  }

  Map<String, String> _loadAllValues() {
    final results = _database.connection.select(
      'SELECT key, value FROM app_settings',
    );
    return {
      for (final row in results) row['key']! as String: row['value']! as String,
    };
  }

  List<String> _readStringListFromValue(String? value) {
    if (value == null || value.isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      return const [];
    }
    return decoded.whereType<String>().toList(growable: false);
  }

  bool? _readBoolFromValues(Map<String, String> values, String key) {
    final value = values[key];
    if (value == null) {
      return null;
    }
    return value == 'true';
  }

  AppSettings _appSettingsFromValues(Map<String, String> values) {
    return AppSettings(
      viewerBackground: _viewerBackgroundFromStorage(
        values[AppSettingKeys.viewerBackground],
      ),
      defaultPdfZoomMode: _pdfZoomModeFromStorage(
        values[AppSettingKeys.defaultPdfZoomMode],
      ),
      mouseWheelScrollSpeed: _mouseWheelScrollSpeedFromStorage(
        values[AppSettingKeys.mouseWheelScrollSpeed],
      ),
      rememberReadingPosition:
          _readBoolFromValues(values, AppSettingKeys.rememberReadingPosition) ??
          true,
      startupBehavior: _startupBehaviorFromStorage(
        values[AppSettingKeys.startupBehavior],
      ),
    );
  }

  AppThemePreference _themePreferenceFromStorage(String? value) {
    return switch (value) {
      'light' => AppThemePreference.light,
      'white' => AppThemePreference.white,
      'dark' => AppThemePreference.dark,
      'black' => AppThemePreference.black,
      _ => AppThemePreference.system,
    };
  }

  Locale _localeFromStorage(String? value) {
    return switch (value) {
      'he' => const Locale('he'),
      _ => const Locale('en'),
    };
  }
}
