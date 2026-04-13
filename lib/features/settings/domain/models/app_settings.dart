enum AppThemePreference { system, light, white, dark, black }

enum ViewerBackgroundPreference { system, light, white, dark, black, sepia }

enum DefaultPdfZoomMode { rememberLast, fitWidth, fitPage, actualSize }

enum StartupBehavior { openLastSession, openHomeScreen }

enum MouseWheelScrollSpeedPreset { relaxed, standard, fast }

class AppSettings {
  const AppSettings({
    this.viewerBackground = ViewerBackgroundPreference.system,
    this.defaultPdfZoomMode = DefaultPdfZoomMode.rememberLast,
    this.mouseWheelScrollSpeed = MouseWheelScrollSpeedPreset.standard,
    this.rememberReadingPosition = true,
    this.startupBehavior = StartupBehavior.openLastSession,
  });

  final ViewerBackgroundPreference viewerBackground;
  final DefaultPdfZoomMode defaultPdfZoomMode;
  final MouseWheelScrollSpeedPreset mouseWheelScrollSpeed;
  final bool rememberReadingPosition;
  final StartupBehavior startupBehavior;

  AppSettings copyWith({
    ViewerBackgroundPreference? viewerBackground,
    DefaultPdfZoomMode? defaultPdfZoomMode,
    MouseWheelScrollSpeedPreset? mouseWheelScrollSpeed,
    bool? rememberReadingPosition,
    StartupBehavior? startupBehavior,
  }) {
    return AppSettings(
      viewerBackground: viewerBackground ?? this.viewerBackground,
      defaultPdfZoomMode: defaultPdfZoomMode ?? this.defaultPdfZoomMode,
      mouseWheelScrollSpeed:
          mouseWheelScrollSpeed ?? this.mouseWheelScrollSpeed,
      rememberReadingPosition:
          rememberReadingPosition ?? this.rememberReadingPosition,
      startupBehavior: startupBehavior ?? this.startupBehavior,
    );
  }
}
