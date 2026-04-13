import 'package:fluent_ui/fluent_ui.dart';

import '../../features/settings/domain/models/app_settings.dart';
import 'settings_service.dart';

class ThemeService extends ChangeNotifier {
  ThemeService(
    this._settingsService, {
    AppThemePreference? initialThemePreference,
    Locale? initialLocale,
  }) : _themePreference =
           initialThemePreference ?? _settingsService.loadThemePreference(),
       _locale = initialLocale ?? _settingsService.loadLocale();

  final SettingsService _settingsService;

  AppThemePreference _themePreference;
  Locale _locale;

  AppThemePreference get themePreference => _themePreference;
  ThemeMode get themeMode => switch (_themePreference) {
    AppThemePreference.light || AppThemePreference.white => ThemeMode.light,
    AppThemePreference.dark || AppThemePreference.black => ThemeMode.dark,
    AppThemePreference.system => ThemeMode.system,
  };
  bool get usesBlackTheme => _themePreference == AppThemePreference.black;
  bool get usesWhiteTheme => _themePreference == AppThemePreference.white;
  Locale get locale => _locale;

  void setThemePreference(AppThemePreference preference) {
    if (_themePreference == preference) {
      return;
    }
    _themePreference = preference;
    _settingsService.saveThemePreference(preference);
    notifyListeners();
  }

  void setLocale(Locale locale) {
    if (_locale == locale) {
      return;
    }
    _locale = locale;
    _settingsService.saveLocale(locale);
    notifyListeners();
  }
}
