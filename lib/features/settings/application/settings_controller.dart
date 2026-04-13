import 'package:fluent_ui/fluent_ui.dart';

import '../../../core/services/app_setting_keys.dart';
import '../../../core/services/settings_service.dart';
import '../domain/models/app_settings.dart';
import '../domain/models/saved_signature.dart';

class SettingsController extends ChangeNotifier {
  SettingsController(
    this._service, {
    AppSettings? initialSettings,
    List<String>? initialSessionPaths,
    String? initialActiveSessionPath,
  }) : _settings = initialSettings ?? _service.loadAppSettings(),
       _savedSessionPaths = List.unmodifiable(
         initialSessionPaths ?? _service.loadSavedSessionPaths(),
       ),
       _savedActiveSessionPath =
           initialActiveSessionPath ?? _service.loadSavedActiveSessionPath(),
       _savedSignatures = List.unmodifiable(_service.loadSavedSignatures());

  final SettingsService _service;

  AppSettings _settings;
  List<String> _savedSessionPaths;
  String? _savedActiveSessionPath;
  List<SavedSignature> _savedSignatures;

  AppSettings get settings => _settings;
  List<SavedSignature> get savedSignatures => _savedSignatures;

  void setViewerBackground(ViewerBackgroundPreference value) {
    _settings = _settings.copyWith(viewerBackground: value);
    _service.writeString(AppSettingKeys.viewerBackground, switch (value) {
      ViewerBackgroundPreference.light => 'light',
      ViewerBackgroundPreference.white => 'white',
      ViewerBackgroundPreference.dark => 'dark',
      ViewerBackgroundPreference.black => 'black',
      ViewerBackgroundPreference.sepia => 'sepia',
      ViewerBackgroundPreference.system => 'system',
    });
    notifyListeners();
  }

  void setDefaultPdfZoomMode(DefaultPdfZoomMode value) {
    _settings = _settings.copyWith(defaultPdfZoomMode: value);
    _service.writeString(AppSettingKeys.defaultPdfZoomMode, switch (value) {
      DefaultPdfZoomMode.fitWidth => 'fit_width',
      DefaultPdfZoomMode.fitPage => 'fit_page',
      DefaultPdfZoomMode.actualSize => 'actual_size',
      DefaultPdfZoomMode.rememberLast => 'remember_last',
    });
    notifyListeners();
  }

  void setMouseWheelScrollSpeed(MouseWheelScrollSpeedPreset value) {
    _settings = _settings.copyWith(mouseWheelScrollSpeed: value);
    _service.writeString(AppSettingKeys.mouseWheelScrollSpeed, switch (value) {
      MouseWheelScrollSpeedPreset.relaxed => 'relaxed',
      MouseWheelScrollSpeedPreset.standard => 'standard',
      MouseWheelScrollSpeedPreset.fast => 'fast',
    });
    notifyListeners();
  }

  void setRememberReadingPosition(bool value) {
    _settings = _settings.copyWith(rememberReadingPosition: value);
    _service.writeBool(AppSettingKeys.rememberReadingPosition, value);
    notifyListeners();
  }

  void setStartupBehavior(StartupBehavior value) {
    _settings = _settings.copyWith(startupBehavior: value);
    _service.writeString(
      AppSettingKeys.startupBehavior,
      value == StartupBehavior.openLastSession
          ? 'open_last_session'
          : 'open_home_screen',
    );
    notifyListeners();
  }

  void resetToDefaults() {
    _service.clearAll();
    _settings = const AppSettings();
    notifyListeners();
  }

  List<String> loadSavedSessionPaths() => _savedSessionPaths;

  String? loadSavedActiveSessionPath() => _savedActiveSessionPath;

  void saveSessionPaths(List<String> paths, {String? activePath}) {
    _savedSessionPaths = List.unmodifiable(paths);
    _savedActiveSessionPath = activePath;
    _service.saveSavedSessionPaths(paths, activePath: activePath);
  }

  void saveSignature(SavedSignature signature) {
    final next = [
      ..._savedSignatures.where((item) => item.id != signature.id),
      signature,
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    _savedSignatures = List.unmodifiable(next);
    _service.saveSavedSignatures(_savedSignatures);
    notifyListeners();
  }

  void deleteSavedSignature(String signatureId) {
    _savedSignatures = List.unmodifiable(
      _savedSignatures.where((item) => item.id != signatureId),
    );
    _service.saveSavedSignatures(_savedSignatures);
    notifyListeners();
  }
}
